import SwiftUI
import UIKit

nonisolated enum SearchResultAccessibilityFormatter {
    static func metadataStatLabel(prefix: String, valueText: String) -> String? {
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedValue = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty, trimmedValue != "-" else { return nil }
        guard !trimmedPrefix.isEmpty else { return trimmedValue }
        return "\(trimmedPrefix) \(trimmedValue)"
    }
}

nonisolated enum SearchLiveBadgePolicy {
    static func statusTitle(isLive: Bool) -> String {
        isLive ? "直播中" : "未开播"
    }
    static func stacksMetaVertically(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
}

struct SearchMetadataLabel: View {
    let text, systemImage: String
    var accessibilityPrefix: String? = nil
    @ViewBuilder var body: some View {
        if !text.isEmpty, text != "-" {
            let base = Label(text, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .monospacedDigit()
                .lineLimit(1)
            if let prefix = accessibilityPrefix,
                let spoken = SearchResultAccessibilityFormatter.metadataStatLabel(prefix: prefix, valueText: text)
            {
                base.accessibilityLabel(spoken)
            } else {
                base
            }
        }
    }
}

struct SearchSoftPill: View {
    let text: String
    let tint: Color
    init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(tint).lineLimit(1).padding(.horizontal, 7).padding(
            .vertical, 3
        ).background(Color(.tertiarySystemFill), in: Capsule())
    }
}

struct SearchPosterCover: View {
    let sourceURLString: String?
    let thumbnailWidth, thumbnailHeight, targetPixelSize: Int
    let size: CGSize
    let placeholderSystemImage: String
    var body: some View {
        CachedRemoteImage(
            url: sourceURLString.flatMap {
                URL(string: $0.biliCoverThumbnailURL(width: thumbnailWidth, height: thumbnailHeight))
            }, fallbackURL: sourceURLString.flatMap(URL.init(string:)), targetPixelSize: targetPixelSize,
            animatesAppearance: false
        ) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)).overlay {
                Image(systemName: placeholderSystemImage).font(.title3).foregroundStyle(.secondary)
            }
        }.frame(width: size.width, height: size.height).videoCoverSurface(
            cornerRadius: 10, shadowLevel: .subtle, emphasizesBorder: true, appliesUnifiedBorder: false
        ).accessibilityHidden(true)
    }
}

struct SearchVideoResultRow: View, Equatable {
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    private let display: VideoCardDisplayModel
    init(video: VideoItem) { self.display = VideoCardDisplayModel(video: video) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.display == rhs.display }
    var body: some View {
        VideoCardBorderedCompactBody(
            display: display, coverSize: videoCoverAspectRatio.compactRowCoverSize,
            leadingMetadata: SearchPresentationPolicy.showsVideoCoverDurationBadge ? .viewCount : .duration,
            showsRecommendReason: false,
            showsCoverDurationBadge: SearchPresentationPolicy.showsVideoCoverDurationBadge,
            usesLightweightCoverDuration: true
        ).equatable()
    }
}

struct SearchVideoResultSkeletonRow: View {
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    var fixedCoverSize: CGSize? = nil
    var cardPadding: CGFloat = 10
    var body: some View {
        let coverSize = fixedCoverSize ?? videoCoverAspectRatio.compactRowCoverSize
        HStack(alignment: .top, spacing: 12) {
            SkeletonBlock(width: coverSize.width, height: coverSize.height, shape: .rounded(12))
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 15, shape: .rounded(5))
                    SkeletonBlock(width: 132, height: 15, shape: .rounded(5))
                }.frame(minHeight: 36, alignment: .topLeading)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(width: 86, height: 12, shape: .capsule)
                    HStack(spacing: 8) {
                        SkeletonBlock(width: 58, height: 11, shape: .capsule)
                        Spacer(minLength: 6)
                        SkeletonBlock(width: 46, height: 11, shape: .capsule)
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }.padding(cardPadding).frame(maxWidth: .infinity, alignment: .topLeading).frame(
            minHeight: max(coverSize.height + cardPadding * 2, 108), alignment: .topLeading
        ).compactVideoResultSurface(cornerRadius: 18).allowsHitTesting(false).accessibilityLabel("正在加载搜索结果")
    }
}

extension View {
    func searchVideoContextMenu(
        video: VideoItem, showsOwnerAction: Bool = true, showsWatchLaterAction: Bool = true,
        onActionFeedback: ((Bool, String) -> Void)? = nil
    ) -> some View {
        modifier(
            SearchVideoContextMenuModifier(
                video: video, showsOwnerAction: showsOwnerAction, showsWatchLaterAction: showsWatchLaterAction,
                onActionFeedback: onActionFeedback))
    }
}

private struct SearchVideoContextMenuModifier: ViewModifier {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let video: VideoItem
    let showsOwnerAction: Bool
    let showsWatchLaterAction: Bool
    let onActionFeedback: ((Bool, String) -> Void)?
    func body(content: Content) -> some View {
        let shareURL = URL(string: "https://www.bilibili.com/video/\(video.bvid)")
        content.contextMenu {
            if showsWatchLaterAction || (showsOwnerAction && (video.owner?.mid ?? 0) > 0 && openVideoOwnerRoute != nil) {
                Section {
                    if showsWatchLaterAction {
                        Button("添加到稍后再看", systemImage: "clock.badge.plus") {
                            Task { await addToWatchLater() }
                        }
                    }
                    if showsOwnerAction, let owner = video.owner, owner.mid > 0, let openVideoOwnerRoute {
                        Button("查看 UP 主空间", systemImage: "person.crop.circle") {
                            openVideoOwnerRoute(owner)
                        }
                    }
                }
            }
            Section {
                if let shareURL {
                    Button("复制视频链接", systemImage: "link") {
                        copyText(shareURL.absoluteString, message: "已复制视频链接")
                    }
                }
                if !video.bvid.isEmpty {
                    Button("复制 BV 号", systemImage: "doc.on.doc") {
                        copyText(video.bvid, message: "已复制 \(video.bvid)")
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label("分享视频", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }
    private func copyText(_ text: String, message: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        AccessibilityNotification.Announcement(message).post()
        onActionFeedback?(true, message)
    }
    private func addToWatchLater() async {
        guard let aid = video.aid, aid > 0 else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, "当前视频暂不支持稍后再看")
            return
        }
        do {
            let context = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
            try await dependencies.api.setWatchLater(aid: aid, added: true, context: context)
            Haptics.success()
            onActionFeedback?(true, "已添加到稍后再看")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, error.localizedDescription)
        }
    }
}

struct SearchResultRouteRow: View {
    @Environment(\.openPgcSeasonRouteAction) private var openPgcSeasonRoute
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let result: SearchResultItem
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    var body: some View {
        switch result {
        case .video(let video):
            VideoRouteLink(video) { SearchVideoResultRow(video: video) }
                .searchVideoContextMenu(video: video, onActionFeedback: onActionFeedback)
        case .live(let room):
            NavigationLink(value: room.asLiveRoom()) { liveRoomRow(room) }
                .contextMenu { liveRoomContextMenu(room) }
        case .user(let user):
            VideoOwnerRouteLink(owner: user.owner) { SearchUserResultRow(user: user) }
                .contextMenu { userContextMenu(user) }
        case .bangumi(let media):
            mediaRouteRow(media: media, kind: "番剧")
                .contextMenu { mediaContextMenu(media) }
        case .movie(let media):
            mediaRouteRow(media: media, kind: "影视")
                .contextMenu { mediaContextMenu(media) }
        case .article(let article):
            articleRouteRow(article)
                .contextMenu { articleContextMenu(article) }
        }
    }
    private func copyText(_ text: String, message: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        AccessibilityNotification.Announcement(message).post()
        onActionFeedback?(true, message)
    }
    @ViewBuilder private func liveRoomContextMenu(_ room: SearchLiveRoomItem) -> some View {
        let roomURL = URL(string: "https://live.bilibili.com/\(room.roomID)")
        if room.uid > 0, let openVideoOwnerRoute {
            Section {
                Button("查看主播空间", systemImage: "person.crop.circle") {
                    openVideoOwnerRoute(
                        VideoOwner(
                            mid: room.uid, name: SearchPresentationPolicy.liveRoomDisplayAnchor(room.uname),
                            face: room.uface?.normalizedBiliURL()))
                }
            }
        }
        Section {
            if let roomURL {
                Button("复制直播间链接", systemImage: "link") {
                    copyText(roomURL.absoluteString, message: "已复制直播间链接")
                }
            }
            if room.roomID > 0 {
                Button("复制房间号（\(room.roomID)）", systemImage: "doc.on.doc") {
                    copyText(String(room.roomID), message: "已复制房间号 \(room.roomID)")
                }
            }
            if let roomURL {
                ShareLink(item: roomURL) {
                    Label("分享直播间", systemImage: "square.and.arrow.up")
                }
            }
        }
    }
    @ViewBuilder private func userContextMenu(_ user: SearchUserItem) -> some View {
        let spaceURL = URL(string: "https://space.bilibili.com/\(user.mid)")
        if user.mid > 0 {
            Button("复制 UID（\(user.mid)）", systemImage: "doc.on.doc") {
                copyText(String(user.mid), message: "已复制 UID \(user.mid)")
            }
        }
        if let spaceURL {
            Button("复制空间链接", systemImage: "link") {
                copyText(spaceURL.absoluteString, message: "已复制空间链接")
            }
            ShareLink(item: spaceURL) {
                Label("分享个人空间", systemImage: "square.and.arrow.up")
            }
        }
    }
    @ViewBuilder private func articleContextMenu(_ article: SearchArticleItem) -> some View {
        if let url = article.destinationURL {
            Button("复制专栏链接", systemImage: "link") {
                copyText(url.absoluteString, message: "已复制专栏链接")
            }
            ShareLink(item: url) {
                Label("分享专栏", systemImage: "square.and.arrow.up")
            }
        }
    }
    @ViewBuilder private func mediaContextMenu(_ media: SearchMediaItem) -> some View {
        if let url = media.destinationURL {
            Button("复制链接", systemImage: "link") {
                copyText(url.absoluteString, message: "已复制链接")
            }
            ShareLink(item: url) {
                Label("分享", systemImage: "square.and.arrow.up")
            }
        }
    }
    @ViewBuilder private func mediaRouteRow(media: SearchMediaItem, kind: String) -> some View {
        let row = SearchMediaResultRow(media: media, kind: kind)
        if let route = PgcSeasonRoute(media: media) {
            if let openPgcSeasonRoute {
                Button {
                    openPgcSeasonRoute(route)
                } label: {
                    row
                }.buttonStyle(.plain)
            } else {
                NavigationLink(value: route) { row }
            }
        } else if let url = media.destinationURL {
            AppLinkButton(url: url) { row }
        } else {
            row
        }
    }
    @ViewBuilder private func articleRouteRow(_ article: SearchArticleItem) -> some View {
        let row = SearchArticleResultRow(article: article)
        if let route = article.articleRoute, route.supportsNativeReader {
            NavigationLink(value: route) { row }.buttonStyle(.plain)
        } else if let url = article.destinationURL {
            AppLinkButton(url: url) { row }
        } else {
            row
        }
    }
    private func liveRoomRow(_ room: SearchLiveRoomItem) -> some View {
        let displayTitle = SearchPresentationPolicy.liveRoomDisplayTitle(room.title)
        let displayAnchor = SearchPresentationPolicy.liveRoomDisplayAnchor(room.uname)
        let coverString = room.resolvedCoverURL?.absoluteString
        let isLive = room.liveStatus == 1
        let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
        let backing = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(forcesHighContrast: forcesHighContrast)
        let stroke = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(forcesHighContrast: forcesHighContrast)
        let stacksVertically = SearchLiveBadgePolicy.stacksMetaVertically(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topLeading) {
                CachedRemoteImage(
                    url: coverString.flatMap { URL(string: $0.biliCoverThumbnailURL(width: 280, height: 176)) },
                    fallbackURL: room.resolvedCoverURL, targetPixelSize: 280, animatesAppearance: false
                ) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill)).overlay {
                        Image(systemName: "play.tv").font(.title3).foregroundStyle(.secondary)
                    }
                }.frame(width: 140, height: 88).videoCoverSurface(
                    cornerRadius: 10, shadowLevel: .subtle, emphasizesBorder: true, appliesUnifiedBorder: false
                ).accessibilityHidden(true)
                HStack(spacing: 4) {
                    Circle()
                        .fill(isLive ? Color(red: 1.0, green: 0.27, blue: 0.23) : Color(.systemGray2))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(SearchLiveBadgePolicy.statusTitle(isLive: isLive))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 6.5).padding(.vertical, 2.5)
                .background(Color.black.opacity(backing), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(
                        Color.white.opacity(stroke), lineWidth: forcesHighContrast ? 0.75 : 0.5)
                }
                .padding(6)
            }.frame(width: 140, height: 88)
            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle).font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle").font(.caption).accessibilityHidden(true)
                    Text(displayAnchor).lineLimit(1)
                }.font(.caption).foregroundStyle(.secondary)
                if stacksVertically {
                    VStack(alignment: .leading, spacing: 3) {
                        if let cateName = room.cateName, !cateName.isEmpty { Text(cateName).lineLimit(1) }
                        if let online = room.online, online > 0 {
                            Label(BiliFormatters.compactCount(online), systemImage: "eye")
                                .monospacedDigit()
                                .accessibilityLabel("\(online) 人在线")
                        }
                    }.font(.caption2).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        if let cateName = room.cateName, !cateName.isEmpty { Text(cateName).lineLimit(1) }
                        if let online = room.online, online > 0 {
                            Label(BiliFormatters.compactCount(online), systemImage: "eye")
                                .monospacedDigit()
                                .accessibilityLabel("\(online) 人在线")
                        }
                    }.font(.caption2).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 2).accessibilityElement(children: .combine).accessibilityIdentifier(
            "search.live.row.\(room.roomID)")
    }
}

struct SearchArticleResultRow: View {
    let article: SearchArticleItem
    var body: some View {
        let publishDate = BiliFormatters.publishDate(article.pubTime)
        HStack(alignment: .top, spacing: 10) {
            SearchPosterCover(
                sourceURLString: article.imageURLs.first?.normalizedBiliURL(), thumbnailWidth: 228,
                thumbnailHeight: 228, targetPixelSize: 228, size: CGSize(width: 78, height: 78),
                placeholderSystemImage: "doc.text")
            VStack(alignment: .leading, spacing: 5) {
                Text(article.title).appTypography(.compactVideoTitle, fallback: .subheadline.weight(.semibold))
                    .foregroundStyle(.primary).lineLimit(2)
                HStack(spacing: 8) {
                    if let author = article.author, !author.isEmpty { Text(author) }
                    if publishDate != "-" { Text(publishDate) }
                }.appTypography(.metadata, fallback: .caption).foregroundStyle(.secondary).lineLimit(1)
                if let description = article.description, !description.isEmpty {
                    Text(description.removingHTMLTags()).appTypography(.settingsSubtitle, fallback: .caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 12) {
                    SearchMetadataLabel(
                        text: BiliFormatters.compactCount(article.view), systemImage: "eye",
                        accessibilityPrefix: "阅读")
                    SearchMetadataLabel(
                        text: BiliFormatters.compactCount(article.reply), systemImage: "bubble.left",
                        accessibilityPrefix: "评论")
                    SearchMetadataLabel(
                        text: BiliFormatters.compactCount(article.like), systemImage: "hand.thumbsup",
                        accessibilityPrefix: "点赞")
                }.appTypography(.tertiaryMetadata, fallback: .caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct SearchMediaResultRow: View {
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let media: SearchMediaItem
    let kind: String
    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 10) {
            SearchPosterCover(
                sourceURLString: media.cover, thumbnailWidth: 216, thumbnailHeight: 288, targetPixelSize: 288,
                size: CGSize(width: 76, height: 102), placeholderSystemImage: "film")
            VStack(alignment: .leading, spacing: 5) {
                Text(media.title).appTypography(.compactVideoTitle, fallback: .subheadline.weight(.semibold))
                    .foregroundStyle(.primary).lineLimit(2)
                if isAX {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            SearchSoftPill(media.typeName ?? kind)
                            if let rating = media.rating, !rating.isEmpty {
                                SearchSoftPill("\(rating)分", tint: softBadgeTextColor)
                            }
                        }
                        if let indexShow = media.indexShow, !indexShow.isEmpty {
                            Text(indexShow).lineLimit(2)
                        }
                    }.appTypography(.metadata, fallback: .caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        SearchSoftPill(media.typeName ?? kind)
                        if let rating = media.rating, !rating.isEmpty {
                            SearchSoftPill("\(rating)分", tint: softBadgeTextColor)
                        }
                        if let indexShow = media.indexShow, !indexShow.isEmpty { Text(indexShow) }
                    }.appTypography(.metadata, fallback: .caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let stylesText = media.stylesText, !stylesText.isEmpty {
                    Text(stylesText).appTypography(.tertiaryMetadata, fallback: .caption2).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let description = media.description, !description.isEmpty {
                    Text(description.removingHTMLTags()).appTypography(.settingsSubtitle, fallback: .caption)
                        .foregroundStyle(.secondary).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct SearchUserResultRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let user: SearchUserItem
    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 10) {
            AvatarRemoteImage(urlString: user.face, pixelSize: 112) {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }.frame(width: 54, height: 54).clipShape(Circle()).overlay { Circle().stroke(.quaternary, lineWidth: 0.7) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if isAX {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(user.name).appTypography(.author, fallback: .subheadline.weight(.semibold))
                            .foregroundStyle(.primary).lineLimit(2)
                        if user.isFollowing == true {
                            Label("已关注", systemImage: "checkmark.circle.fill").appTypography(
                                .badge, fallback: .caption2.weight(.semibold)
                            ).foregroundStyle(appTintColor)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(user.name).appTypography(.author, fallback: .subheadline.weight(.semibold))
                            .foregroundStyle(.primary).lineLimit(1)
                        if user.isFollowing == true {
                            Label("已关注", systemImage: "checkmark.circle.fill").appTypography(
                                .badge, fallback: .caption2.weight(.semibold)
                            ).foregroundStyle(appTintColor)
                        }
                    }
                }
                Group {
                    if let sign = user.sign, !sign.isEmpty {
                        Text(sign)
                    } else if let desc = user.officialDescription, !desc.isEmpty {
                        Text(desc)
                    }
                }.appTypography(.settingsSubtitle, fallback: .caption).foregroundStyle(.secondary)
                    .lineLimit(isAX ? 2 : 1)
                    .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    SearchMetadataLabel(
                        text: BiliFormatters.compactCount(user.fans), systemImage: "person.2",
                        accessibilityPrefix: "粉丝")
                    SearchMetadataLabel(
                        text: BiliFormatters.compactCount(user.videos), systemImage: "play.square.stack",
                        accessibilityPrefix: "投稿")
                }.appTypography(.tertiaryMetadata, fallback: .caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        }.foregroundStyle(.primary).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
