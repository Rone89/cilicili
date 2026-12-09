import SwiftUI

private struct DynamicArticleFeedContextKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var dynamicArticleFeedContext: Bool {
        get { self[DynamicArticleFeedContextKey.self] }
        set { self[DynamicArticleFeedContextKey.self] = newValue }
    }
}

enum DynamicFeedMediaMetrics { static let coverCornerRadius: CGFloat = 16 }

struct FixedAspectPreview<Content: View>: View {
    let aspectRatio: CGFloat
    @ViewBuilder let content: () -> Content
    var body: some View { content().frame(maxWidth: .infinity).aspectRatio(aspectRatio, contentMode: .fit).clipped() }
}

struct DynamicFeedVideoCover: View {
    let display: VideoCardDisplayModel
    var body: some View {
        FixedAspectPreview(aspectRatio: 16 / 9) {
            AdaptiveVideoCoverImage(
                display: display, style: .maxSide, playBadge: VideoCoverPlayBadge(size: 34, iconSize: 14))
        }.videoCoverSurface(cornerRadius: DynamicFeedMediaMetrics.coverCornerRadius, shadowLevel: nil)
    }
}

struct DynamicVideoTitleText: View {
    enum Style {
        case feed, compact
        var font: Font { FeedTypography.titleFont }
        var typographyRole: AppTypography.Role { self == .feed ? .feedVideoTitle : .compactVideoTitle }
    }
    let title: String
    let style: Style
    let lineLimit: Int
    init(_ title: String, style: Style, lineLimit: Int = 2) {
        self.title = title
        self.style = style
        self.lineLimit = lineLimit
    }
    var body: some View {
        Text(DynamicTextLineBreakStyle.attributedString(for: title, lineLimit: lineLimit)).appTypography(
            style.typographyRole
        ).foregroundStyle(.primary).lineLimit(lineLimit).truncationMode(.tail).allowsTightening(true)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).fixedSize(
                horizontal: false, vertical: true
            ).layoutPriority(1).accessibilityLabel(title)
    }
}

struct DynamicForwardUnavailableView: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle").font(.caption.weight(.semibold))
            Text("原动态不可见或已删除").font(.footnote)
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(9).background(
            Color(.tertiarySystemGroupedBackground)
        ).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

// MARK: - Original Forwarded Preview

struct DynamicOriginalPreview: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    private let maxTextLines: Int?
    let item: DynamicOriginalItem
    let parentID: String
    let contentWidth: CGFloat?
    let onOpenDetail: (() -> Void)?
    private let video: VideoItem?
    private let live: DynamicLive?
    private let liveRoom: LiveRoom?
    private let paidContent: DynamicPaidContent?
    private let paidVideo: VideoItem?
    private let paidContentRendersAsTextOnly: Bool
    private let paidChargeURL: URL?
    private let authorOwner: VideoOwner?
    private let imageItems: [DynamicImageItem]
    private let textSegments: [DynamicTextSegment]
    private let textInput: DynamicAttributedTextInput
    private let topLevelDisplayText: String?
    init(
        item: DynamicOriginalItem, parentID: String, contentWidth: CGFloat? = nil, maxTextLines: Int? = 5,
        onOpenDetail: (() -> Void)? = nil
    ) {
        self.maxTextLines = maxTextLines
        self.item = item
        self.parentID = parentID
        self.contentWidth = contentWidth
        self.onOpenDetail = onOpenDetail
        self.video = item.archive?.asVideoItem(author: item.author)
        self.live = item.live
        self.liveRoom = item.live?.asLiveRoom(author: item.author)
        self.paidContent = item.paidContent
        self.paidVideo = item.paidContent?.asVideoItem(author: item.author)
        self.paidContentRendersAsTextOnly = item.paidContent?.isChargeArticleLike == true
        self.paidChargeURL = item.paidContent?.chargePageURL(author: item.author)
        self.authorOwner = item.author?.owner
        self.imageItems = item.imageItems.filter { $0.normalizedURL != nil }
        self.textSegments = item.textSegments
        self.textInput = .dynamicFeedBody(segments: item.textSegments, emoteSize: 20, maxLines: maxTextLines)
        self.topLevelDisplayText = DynamicTextSegment.displayText(from: item.textSegments)
    }
    var body: some View {
        let increasedContrast = colorSchemeContrast == .increased
        originalContent.padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground).opacity(increasedContrast ? 1.0 : 0.78))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(appTintColor.opacity(increasedContrast ? 0.92 : 0.58)).frame(width: 3)
                    .padding(.vertical, 10).padding(.leading, 6)
            }.overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                    Color(.separator).opacity(increasedContrast ? 0.42 : 0.10), lineWidth: increasedContrast ? 1 : 0.5)
            }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).dynamicDetailTapAction(
                onOpenDetail, identifier: "dynamic.feed.originalDetailTapArea.\(parentID).\(item.idStr)",
                accessibilityLabel: "查看原动态详情")
    }
    @ViewBuilder private var originalContent: some View {
        let pgc = item.pgc
        let segments = pgc != nil ? (item.modules?.moduleDynamic?.desc?.segments ?? []) : textSegments
        let bodyText = pgc != nil ? DynamicTextSegment.displayText(from: segments) : topLevelDisplayText
        let bodyInput =
            pgc != nil
            ? DynamicAttributedTextInput.dynamicFeedBody(segments: segments, emoteSize: 20, maxLines: maxTextLines)
            : textInput
        let bodyImages = pgc?.bodyImages(from: imageItems) ?? imageItems
        let innerWidth: CGFloat? = contentWidth.map { max(floor($0 - 24), 0) }
        if item.visible == false || (!item.hasDisplayableContent && pgc == nil) {
            DynamicForwardUnavailableView()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let author = item.author {
                    let displayName = author.name ?? "未知用户"
                    let identity = HStack(spacing: 6) {
                        Image(systemName: "quote.opening").font(.caption2.weight(.bold)).foregroundStyle(appTintColor)
                            .accessibilityHidden(true)
                        Text("转发自").font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                        Text("@\(displayName)").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                            .lineLimit(1)
                    }.frame(minHeight: 36, alignment: .leading).padding(.vertical, -4).contentShape(Rectangle())
                    if let authorOwner, authorOwner.mid > 0 {
                        VideoOwnerRouteLink(owner: authorOwner) { identity }
                            .accessibilityLabel("查看原动态作者 \(displayName) 的个人空间")
                    } else {
                        identity
                    }
                }
                if bodyText?.isEmpty == false {
                    DynamicRichTextView(input: bodyInput, preferredWidth: innerWidth, onNonLinkTap: onOpenDetail).frame(
                        maxWidth: .infinity, alignment: .leading
                    ).dynamicCopyableText(bodyText)
                }
                if let pgc {
                    DynamicPGCRouteLink(pgc: pgc, compact: true)
                } else if let paidContent, paidContentRendersAsTextOnly {
                    DynamicPaidArticleTextRouteLink(content: paidContent, chargeURL: paidChargeURL) {
                        DynamicPaidArticleTextPreview(content: paidContent)
                    }
                } else if let paidContent {
                    DynamicPaidContentRouteLink(content: paidContent, video: paidVideo) {
                        DynamicPaidContentPreview(content: paidContent, style: .compact)
                    }
                } else if let video {
                    VideoRouteLink(video) {
                        DynamicArchivePreview(video: video, style: .compact, showsCoverBadges: false)
                    }
                }
                if let live { DynamicLiveRouteLink(room: liveRoom) { DynamicLivePreview(live: live, style: .compact) } }
                if !bodyImages.isEmpty { DynamicImageThumbnailStrip(images: bodyImages, availableWidth: innerWidth) }
            }
        }
    }
}

// MARK: - Archive, Article & PGC Previews

struct DynamicArchivePreview: View {
    enum Style { case large, compact }
    private static let compactCoverSize = CGSize(width: 118, height: 66)
    let video: VideoItem
    let display: VideoCardDisplayModel
    var style: Style = .large
    var showsHeader = true
    var showsCoverBadges = true
    init(video: VideoItem, style: Style = .large, showsHeader: Bool = true, showsCoverBadges: Bool = true) {
        self.video = video
        self.display = VideoCardDisplayModel(video: video)
        self.style = style
        self.showsHeader = showsHeader
        self.showsCoverBadges = showsCoverBadges
    }
    var body: some View {
        switch style {
        case .large:
            YouTubeStyleVideoFeedCardView(
                display: display, showsMetadataSummary: false, showsPlayBadge: true, fixedCoverAspectRatio: 16 / 9,
                usesHomeTypography: true, titleLineLimit: 2
            ).accessibilityElement(children: .combine).accessibilityLabel("视频 \(video.title)")
        case .compact:
            HStack(spacing: 10) {
                FixedAspectPreview(aspectRatio: 16 / 9) {
                    AdaptiveVideoCoverImage(
                        display: display, style: .exactCrop, fixedSize: Self.compactCoverSize,
                        showsDurationBadge: showsCoverBadges,
                        playBadge: showsCoverBadges ? VideoCoverPlayBadge(size: 28, iconSize: 12) : nil)
                }.background(BiliMediaPlaceholder(style: .video, iconSize: 16)).videoCoverSurface(
                    cornerRadius: 16, shadowLevel: nil
                ).frame(width: Self.compactCoverSize.width, height: Self.compactCoverSize.height)
                VStack(alignment: .leading, spacing: 7) {
                    DynamicVideoTitleText(video.title, style: .compact, lineLimit: 2)
                    HStack(spacing: 10) {
                        if let ownerName = video.owner?.name, !ownerName.isEmpty { Text(ownerName).lineLimit(1) }
                    }.appTypography(.homeCardAuthor, fallback: .caption).foregroundStyle(CommentPalette.authorName)
                }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }.padding(8).background(Color(.secondarySystemGroupedBackground)).clipShape(
                RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct DynamicArticlePreview: View {
    let article: DynamicArticle
    var item: DynamicFeedItem?
    var body: some View {
        if let route = article.route(from: item), route.supportsNativeReader {
            NavigationLink(value: route) { content }.buttonStyle(.plain).accessibilityHint("打开专栏全文")
        } else if let url = article.url {
            AppLinkButton(url: url) { content }.accessibilityHint("打开专栏全文")
        } else {
            content
        }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let cover = article.cover?.normalizedBiliURL(), let fallbackURL = URL(string: cover) {
                let thumbnailURL = URL(string: cover.biliCoverThumbnailURL(width: 640, height: 360)) ?? fallbackURL
                FixedAspectPreview(aspectRatio: 16 / 9) {
                    CachedRemoteImage(
                        url: thumbnailURL, fallbackURL: thumbnailURL == fallbackURL ? nil : fallbackURL,
                        targetPixelSize: 640, animatesAppearance: false
                    ) {
                        $0.resizable().scaledToFill()
                    } placeholder: {
                        BiliMediaPlaceholder(style: .video, iconSize: 20)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }.videoCoverSurface(cornerRadius: 16, shadowLevel: .control)
            }
            Text(article.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
            if let summary = article.summary, summary != article.title {
                Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            Label("查看专栏", systemImage: "doc.text").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DynamicPGCRouteLink: View {
    let pgc: DynamicPGC
    var compact = false
    @Environment(\.openPgcSeasonRouteAction) private var openSeason
    @State private var selectedRoute: PgcSeasonRoute?
    @ViewBuilder var body: some View {
        let baseContent = Group {
            if let route = pgc.playbackRoute {
                Button {
                    if let openSeason { openSeason(route) } else { selectedRoute = route }
                } label: {
                    DynamicPGCPreview(pgc: pgc, compact: compact)
                }.buttonStyle(.plain).accessibilityHint("打开对应番剧分集")
            } else if let url = pgc.jumpURL {
                AppLinkButton(url: url) { DynamicPGCPreview(pgc: pgc, compact: compact) }.accessibilityHint("打开番剧链接")
            } else {
                DynamicPGCPreview(pgc: pgc, compact: compact)
            }
        }.accessibilityIdentifier("dynamic.pgc.card.\(pgc.episodeID ?? pgc.seasonID ?? 0)")
        if openSeason != nil {
            baseContent
        } else {
            baseContent.navigationDestination(item: $selectedRoute) { PgcSeasonPlaybackRouteView(route: $0) }
        }
    }
}

private struct DynamicPGCPreview: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let pgc: DynamicPGC
    let compact: Bool
    var body: some View {
        Group {
            if compact {
                HStack(alignment: .top, spacing: 10) {
                    cover.frame(width: 118, height: 66)
                    details
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    cover
                    details
                }
            }
        }.accessibilityElement(children: .combine).accessibilityLabel("番剧 \(pgc.title)")
    }
    private var cover: some View {
        let pixelWidth = compact ? 420 : 960
        return FixedAspectPreview(aspectRatio: 16 / 9) {
            ZStack {
                CachedRemoteImage(
                    url: pgc.cover.flatMap {
                        URL(string: $0.biliCoverThumbnailURL(width: pixelWidth, height: pixelWidth * 9 / 16))
                    }, fallbackURL: pgc.cover.flatMap(URL.init(string:)), targetPixelSize: pixelWidth,
                    animatesAppearance: false
                ) {
                    $0.resizable().scaledToFill()
                } phasePlaceholder: { phase, _ in
                    BiliMediaPlaceholder(style: .video, phase: phase, iconSize: 17)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                VideoCoverBottomScrim()
                if pgc.playbackRoute != nil || pgc.jumpURL != nil {
                    VideoCoverPlayBadge(size: 28, iconSize: 12).padding(8).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                if let duration = pgc.durationText {
                    VideoCoverDurationBadge(duration).padding(8).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                if let badge = pgc.badgeText {
                    Text(badge).font(.caption2.weight(.semibold)).lineLimit(1).padding(.horizontal, 6).padding(
                        .vertical, 3
                    ).videoCoverBadgeBackground(style: .regular, in: Capsule()).padding(8).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
        }.videoCoverSurface(cornerRadius: compact ? 8 : 16, shadowLevel: .control)
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            DynamicVideoTitleText(pgc.title, style: compact ? .compact : .feed)
            HStack(spacing: 12) {
                if let play = pgc.playText { Label(play, systemImage: "play") }
                if let danmaku = pgc.danmakuText { Label(danmaku, systemImage: "text.bubble") }
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            if pgc.playbackRoute == nil && pgc.jumpURL == nil {
                Text("暂无可用的播放入口").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Live & Paid Content Previews

struct DynamicLiveRouteLink<Label: View>: View {
    let room: LiveRoom?
    @ViewBuilder let label: () -> Label
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @State private var selectedRoom: LiveRoom?
    @ViewBuilder var body: some View {
        let baseButton = Button {
            if let openLiveRoom { if let room { openLiveRoom(room) } } else { selectedRoom = room }
        } label: {
            label()
        }.buttonStyle(.plain).contentShape(Rectangle()).disabled(room == nil).opacity(room == nil ? 0.72 : 1)
        if openLiveRoom != nil {
            baseButton
        } else {
            baseButton.navigationDestination(item: $selectedRoom) { LiveRoomDetailView(seedRoom: $0) }
        }
    }
}

struct DynamicLivePreview: View {
    enum Style { case large, compact }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let live: DynamicLive
    var style: Style = .large
    private var forcesHighContrastBadge: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        Group {
            switch style {
            case .large:
                VStack(alignment: .leading, spacing: 10) {
                    cover
                    titleView.padding(.horizontal, 10)
                    metadataView.padding(.horizontal, 10).padding(.bottom, 10)
                }.background(Color(.secondarySystemGroupedBackground)).clipShape(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                ).overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                        Color(.separator).opacity(0.10), lineWidth: 0.5)
                }
            case .compact:
                HStack(spacing: 10) {
                    cover.frame(width: 118, height: 118 * 9 / 16)
                    VStack(alignment: .leading, spacing: 7) {
                        titleView
                        metadataView
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(8).background(Color(.secondarySystemGroupedBackground)).clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }.accessibilityElement(children: .combine).accessibilityLabel("直播 \(live.displayTitle)")
    }
    private var cover: some View {
        let sourceURLString = live.normalizedCoverURL
        return FixedAspectPreview(aspectRatio: 16 / 9) {
            ZStack(alignment: .topLeading) {
                Color.clear
                CachedRemoteImage(
                    url: sourceURLString.flatMap { URL(string: $0.biliCoverThumbnailURL(width: 420, height: 236)) },
                    fallbackURL: sourceURLString.flatMap(URL.init(string:)), targetPixelSize: 420,
                    animatesAppearance: false
                ) {
                    $0.resizable().scaledToFill()
                } phasePlaceholder: { phase, _ in
                    BiliMediaPlaceholder(style: .video, phase: phase, iconSize: 17)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                let isLiveStatus = live.statusText.contains("直播")
                let backingOpacity = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
                    forcesHighContrast: forcesHighContrastBadge)
                let strokeOpacity = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
                    forcesHighContrast: forcesHighContrastBadge)
                HStack(spacing: 4) {
                    Circle()
                        .fill(
                            isLiveStatus
                                ? Color(uiColor: AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor())
                                : Color.secondary
                        ).frame(width: 5.5, height: 5.5).overlay {
                            Circle().stroke(.white.opacity(0.75), lineWidth: 0.75)
                        }.accessibilityHidden(true)
                    Text(live.statusText)
                }.font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 7)
                    .padding(.vertical, 3).background(Color.black.opacity(backingOpacity), in: Capsule()).overlay {
                        Capsule().strokeBorder(
                            Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrastBadge ? 0.8 : 0.5)
                    }.padding(8)
            }
        }.background(BiliMediaPlaceholder(style: .video, iconSize: 17)).videoCoverSurface(
            cornerRadius: 12, shadowLevel: .regular)
    }
    private var titleView: some View {
        Text(live.displayTitle).appTypography(
            style == .large ? .feedVideoTitle : .compactVideoTitle,
            fallback: style == .large ? .system(size: 16, weight: .semibold) : .subheadline.weight(.semibold)
        ).foregroundStyle(.primary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
    private var metadataView: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Label(live.statusText, systemImage: "dot.radiowaves.left.and.right").foregroundStyle(appTintColor)
                    HStack(spacing: 8) {
                        if let viewerText = live.viewerText { Text(viewerText) }
                        if let areaName = live.areaName, !areaName.isEmpty { Text(areaName).lineLimit(1) }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Label(live.statusText, systemImage: "dot.radiowaves.left.and.right").foregroundStyle(appTintColor)
                    if let viewerText = live.viewerText { Text(viewerText) }
                    if let areaName = live.areaName, !areaName.isEmpty { Text(areaName).lineLimit(1) }
                }.lineLimit(1)
            }
        }.appTypography(.metadata, fallback: .system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
    }
}

struct DynamicPaidArticleTextPreview: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let content: DynamicPaidContent
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(content.title).appTypography(.feedVideoTitle).foregroundStyle(.primary).lineLimit(3).fixedSize(
                horizontal: false, vertical: true)
            if let subtitle = content.subtitle, !subtitle.isEmpty {
                Text(subtitle).appTypography(.dynamicBody).foregroundStyle(.secondary).lineLimit(3).fixedSize(
                    horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Text(content.badgeText)
                if content.isLocked { Text("需解锁") }
            }.font(.caption.weight(.semibold)).foregroundStyle(appTintColor).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine).accessibilityLabel(
            "\(content.badgeText) \(content.title)")
    }
}

struct DynamicPaidContentPreview: View {
    enum Style { case large, compact }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let content: DynamicPaidContent
    var style: Style = .large
    private var forcesHighContrastBadge: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        Group {
            switch style {
            case .large:
                VStack(alignment: .leading, spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 7) {
                        titleView
                        metadataView
                    }.padding(.horizontal, 10).padding(.bottom, 10)
                }.background(Color(.secondarySystemGroupedBackground)).clipShape(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                ).overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(
                        Color(.separator).opacity(0.10), lineWidth: 0.5)
                }
            case .compact:
                HStack(spacing: 10) {
                    cover.frame(width: 118, height: 118 * 9 / 16)
                    VStack(alignment: .leading, spacing: 7) {
                        titleView
                        metadataView
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(8).background(Color(.secondarySystemGroupedBackground)).clipShape(
                    RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }.accessibilityElement(children: .combine).accessibilityLabel("\(content.badgeText) \(content.title)")
    }
    private var cover: some View {
        FixedAspectPreview(aspectRatio: 16 / 9) {
            ZStack {
                BiliMediaPlaceholder(style: .video, iconSize: 17)
                if let coverURLString = content.normalizedCoverURL {
                    CachedRemoteImage(
                        url: URL(string: coverURLString.biliCoverThumbnailURL(width: 640, height: 360)),
                        fallbackURL: URL(string: coverURLString), targetPixelSize: 640, animatesAppearance: false
                    ) {
                        $0.resizable().scaledToFill()
                    } phasePlaceholder: { phase, _ in
                        BiliMediaPlaceholder(style: .video, phase: phase, iconSize: 17)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }
                VideoCoverBottomScrim()
                if content.kind == .video {
                    VideoCoverPlayBadge(size: style == .large ? 34 : 28, iconSize: style == .large ? 14 : 12).padding(
                        style == .large ? 8 : 6
                    ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                let badgeOpacity = DynamicContentLayerBadgePolicy.backingOpacity(
                    forcesHighContrast: forcesHighContrastBadge)
                let strokeOpacity = DynamicContentLayerBadgePolicy.strokeOpacity(
                    forcesHighContrast: forcesHighContrastBadge)
                Label(content.badgeText, systemImage: content.isChargeExclusive ? "bolt.fill" : "sparkles").font(
                    .caption2.weight(.semibold)
                ).labelStyle(.titleAndIcon).foregroundStyle(.white).lineLimit(1).padding(
                    .horizontal, 8
                ).padding(.vertical, 4).background(Color.black.opacity(badgeOpacity), in: Capsule()).overlay {
                    Capsule().strokeBorder(
                        Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrastBadge ? 0.8 : 0.5)
                }.padding(style == .large ? 10 : 7).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.videoCoverSurface(cornerRadius: style == .large ? 16 : 10, shadowLevel: style == .large ? .control : .regular)
    }
    private var titleView: some View {
        Text(content.title).appTypography(.feedVideoTitle).foregroundStyle(.primary).lineLimit(2).fixedSize(
            horizontal: false, vertical: true)
    }
    private var metadataView: some View {
        let (kindText, kindIcon): (String, String) =
            switch content.kind {
            case .video: ("视频", "play.rectangle.fill")
            case .article: ("专栏", "doc.text.fill")
            case .course: ("课程", "graduationcap.fill")
            case .collection: ("合集", "rectangle.stack.fill")
            case .unknown: ("内容", "sparkles")
            }
        return HStack(spacing: 8) {
            Label(kindText, systemImage: kindIcon).foregroundStyle(
                content.isChargeExclusive ? appTintColor : .secondary)
            if let subtitle = content.subtitle, !subtitle.isEmpty { Text(subtitle).lineLimit(1) }
            if content.isLocked { Label("需解锁", systemImage: "lock.fill").foregroundStyle(appTintColor) }
        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
}

struct DynamicPaidContentRouteLink<Label: View>: View {
    let content: DynamicPaidContent
    let video: VideoItem?
    @ViewBuilder let label: () -> Label
    @Environment(\.openURL) private var openURL
    var body: some View {
        if let video {
            VideoRouteLink(video) { label() }
        } else if let url = content.normalizedJumpURL {
            Button {
                openURL(url)
            } label: {
                label()
            }.buttonStyle(.plain).contentShape(Rectangle())
        } else {
            label().opacity(0.78)
        }
    }
}

struct DynamicPaidArticleTextRouteLink<Label: View>: View {
    let content: DynamicPaidContent
    let chargeURL: URL?
    @ViewBuilder let label: () -> Label
    @Environment(\.openURL) private var openURL
    var body: some View {
        if let chargeURL {
            Button {
                openURL(chargeURL)
            } label: {
                label()
            }.buttonStyle(.plain).contentShape(Rectangle())
        } else {
            label()
        }
    }
}
