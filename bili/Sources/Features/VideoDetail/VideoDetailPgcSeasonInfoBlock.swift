import SwiftUI

struct VideoDetailPgcSeasonInfoBlock: View {
    let season: PgcSeasonInfo
    let detail: VideoItem
    let defaultExpanded: Bool

    @Environment(\.appThemeTintColor) private var appTintColor
    @State private var isDescriptionExpanded: Bool

    init(
        season: PgcSeasonInfo,
        detail: VideoItem,
        defaultExpanded: Bool = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    ) {
        self.season = season
        self.detail = detail
        self.defaultExpanded = defaultExpanded
        _isDescriptionExpanded = State(initialValue: defaultExpanded)
    }

    private var episodeCount: Int {
        season.selectableEpisodes.count
    }

    private var descriptionText: String? {
        normalizedText(season.evaluate)
    }

    private var subtitleText: String? {
        normalizedText(season.subtitle)
    }

    private var effectiveIsDescriptionExpanded: Bool {
        defaultExpanded || isDescriptionExpanded
    }

    private var needsDescriptionExpansion: Bool {
        guard let descriptionText else { return false }
        return descriptionText.count > 88 || descriptionText.contains("\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PgcSeasonInfoCover(coverURLString: season.normalizedCover)

                VStack(alignment: .leading, spacing: 7) {
                    Text(season.displayTitle)
                        .appTypography(.videoDetailTitle, fallback: .headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        if let score = season.rating?.displayScore {
                            Label("评分 \(score)", systemImage: "star.fill")
                                .foregroundStyle(.orange)
                        }

                        if episodeCount > 0 {
                            Text("共 \(episodeCount) 集")
                        }
                    }
                    .appTypography(.commentMeta, fallback: .caption)
                    .monospacedDigit()
                    .foregroundStyle(CommentPalette.secondaryMeta)

                    if let subtitleText {
                        Text(subtitleText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let descriptionText {
                VStack(alignment: .leading, spacing: 6) {
                    Text(descriptionText)
                        .appTypography(.videoDetailBody, fallback: .subheadline)
                        .lineSpacing(3.5)
                        .foregroundStyle(CommentPalette.authorName)
                        .lineLimit(effectiveIsDescriptionExpanded ? nil : 3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            VideoDetailTheme.surface,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )

                    if needsDescriptionExpansion && !defaultExpanded {
                        Button(isDescriptionExpanded ? "收起简介" : "展开简介") {
                            withAnimation(.snappy(duration: 0.22)) {
                                isDescriptionExpanded.toggle()
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(appTintColor)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("番剧 \(season.displayTitle)")
        .onChange(of: season.seasonID) { oldValue, newValue in
            guard oldValue != newValue else { return }
            isDescriptionExpanded = defaultExpanded
        }
        .onChange(of: defaultExpanded) { _, newValue in
            isDescriptionExpanded = newValue
        }
    }

    private func normalizedText(_ text: String?) -> String? {
        let value = (text ?? "")
            .removingHTMLTags()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

private struct PgcSeasonInfoCover: View {
    let coverURLString: String?

    var body: some View {
        let normalized = coverURLString?.normalizedBiliURL()
        let fallbackURL = normalized.flatMap(URL.init(string:))
        let thumbnailURL = normalized
            .map { $0.biliImageThumbnailURL(maxSide: 360) }
            .flatMap(URL.init(string:)) ?? fallbackURL
        CachedRemoteImage(
            url: thumbnailURL,
            fallbackURL: thumbnailURL == fallbackURL ? nil : fallbackURL,
            targetPixelSize: 360,
            animatesAppearance: true
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            BiliMediaPlaceholder(style: .video, iconSize: 24)
        }
        .frame(width: 88, height: 118)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}
