import SwiftUI

struct LiveRoomCard: View {
    let room: LiveRoom

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LiveRoomCardCover(
                coverURL: coverURL,
                fallbackCoverURL: fallbackCoverURL,
                avatarCoverFallbackURL: avatarCoverFallbackURL
            )
            .videoCardBorderedCover(cornerRadius: 16)

            LiveRoomCardMetadataRow(
                title: title,
                anchorName: anchorName
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(anchorName)")
    }

    private var coverURL: URL? {
        primaryCoverURLString
            .map { $0.biliCoverThumbnailURL(width: 420, height: 236) }
            .flatMap(URL.init(string:))
    }

    private var fallbackCoverURL: URL? {
        fallbackCoverURLString
            .map { $0.biliCoverThumbnailURL(width: 420, height: 236) }
            .flatMap(URL.init(string:))
    }

    private var avatarCoverFallbackURL: URL? {
        guard let face = room.face?.normalizedBiliURL() else { return nil }
        return URL(string: face.biliAvatarThumbnailURL(size: 240))
    }

    private var primaryCoverURLString: String? {
        room.coverCandidates.first
    }

    private var fallbackCoverURLString: String? {
        room.coverCandidates.dropFirst().first
    }

    private var title: String {
        room.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "直播间"
    }

    private var anchorName: String {
        room.uname.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "UP 主"
    }

}
