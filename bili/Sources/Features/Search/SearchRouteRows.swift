import SwiftUI

struct SearchResultRouteRow: View {
    let result: SearchResultItem

    var body: some View {
        switch result {
        case .video(let video):
            VideoRouteLink(video) {
                SearchVideoResultRow(video: video)
            }
        case .live(let room):
            NavigationLink(value: room.asLiveRoom()) {
                SearchLiveRoomResultRow(room: room)
            }
        case .user(let user):
            VideoOwnerRouteLink(owner: user.owner) {
                SearchUserResultRow(user: user)
            }
        case .bangumi(let media):
            SearchInternalMediaRouteRow(media: media, kind: "番剧")
        case .movie(let media):
            SearchInternalMediaRouteRow(media: media, kind: "影视")
        case .article(let article):
            SearchArticleRouteRow(article: article)
        }
    }
}

private struct SearchInternalMediaRouteRow: View {
    let media: SearchMediaItem
    let kind: String
    @Environment(\.openPgcSeasonRouteAction) private var openPgcSeasonRoute

    var body: some View {
        if let route = PgcSeasonRoute(media: media) {
            if let openPgcSeasonRoute {
                Button {
                    openPgcSeasonRoute(route)
                } label: {
                    SearchMediaResultRow(media: media, kind: kind)
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: route) {
                    SearchMediaResultRow(media: media, kind: kind)
                }
            }
        } else if let url = media.destinationURL {
            AppLinkButton(url: url) {
                SearchMediaResultRow(media: media, kind: kind)
            }
        } else {
            SearchMediaResultRow(media: media, kind: kind)
        }
    }
}

private struct SearchArticleRouteRow: View {
    let article: SearchArticleItem

    var body: some View {
        if let route = article.articleRoute, route.supportsNativeReader {
            NavigationLink(value: route) {
                SearchArticleResultRow(article: article)
            }
            .buttonStyle(.plain)
        } else if let url = article.destinationURL {
            AppLinkButton(url: url) {
                SearchArticleResultRow(article: article)
            }
        } else {
            SearchArticleResultRow(article: article)
        }
    }
}


private struct SearchLiveRoomResultRow: View {
    let room: SearchLiveRoomItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topLeading) {
                AsyncImage(url: room.resolvedCoverURL) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.18)
                }
                .frame(width: 148, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(room.liveStatus == 1 ? "直播中" : "未开播")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (room.liveStatus == 1 ? Color.pink : Color.black.opacity(0.65)),
                        in: Capsule()
                    )
                    .padding(6)
            }
            .frame(width: 148, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                Text(room.title.isEmpty ? "直播间 \(room.roomID)" : room.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle")
                        .font(.caption)
                    Text(room.uname.isEmpty ? "UID \(room.uid)" : room.uname)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    if let cateName = room.cateName, !cateName.isEmpty {
                        Text(cateName)
                            .lineLimit(1)
                    }
                    if let online = room.online, online > 0 {
                        Label("\(online)", systemImage: "eye")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("search.live.row.\(room.roomID)")
    }
}
