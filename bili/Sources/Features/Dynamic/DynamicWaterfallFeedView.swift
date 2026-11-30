import Combine
import SwiftUI

/// Deterministic incremental shortest-column masonry planner for Dynamic waterfall feeds.
///
/// Existing items keep their assigned column across `loadMore` pagination so cards
/// never jump horizontally when new pages append. Rebalancing only occurs when
/// `columnCount` changes or the feed resets/refreshes.
@MainActor
final class DynamicWaterfallLayoutPlanner: ObservableObject {
    private var assignedColumnByID: [String: Int] = [:]
    private var columnHeights: [CGFloat] = []
    private var lastColumnCount = 0
    private var lastCardWidth: CGFloat = 0
    private var lastFirstItemID: String?
    private var cachedCellBuckets: [[DynamicFeedCellModel]] = []
    private var cachedCellCount = -1
    private var cachedLastItemID: String?
    private var cachedRowSpacing: CGFloat = -1

    func columns(
        for items: [DynamicFeedItem],
        columnCount: Int,
        cardWidth: CGFloat,
        rowSpacing: CGFloat = 10
    ) -> [[DynamicFeedItem]] {
        let count = max(1, columnCount)
        guard !items.isEmpty else {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: nil)
            return Array(repeating: [], count: count)
        }

        let firstID = items.first?.id
        let needsFullReset =
            lastColumnCount != count
            || abs(lastCardWidth - cardWidth) > 2
            || (lastFirstItemID != nil && lastFirstItemID != firstID)
            || items.count < assignedColumnByID.count

        if needsFullReset {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: firstID)
        } else if lastFirstItemID == nil {
            lastFirstItemID = firstID
        }

        var buckets = Array(repeating: [DynamicFeedItem](), count: count)
        if columnHeights.count != count {
            columnHeights = Array(repeating: 0, count: count)
        }

        var activeIDs = Set<String>()
        activeIDs.reserveCapacity(items.count)

        for item in items {
            activeIDs.insert(item.id)
            let columnIndex: Int
            if let existing = assignedColumnByID[item.id], existing >= 0, existing < count {
                columnIndex = existing
            } else {
                columnIndex = shortestColumnIndex(in: columnHeights)
                assignedColumnByID[item.id] = columnIndex
                let itemHeight = Self.estimatedCardHeight(for: item, cardWidth: cardWidth)
                columnHeights[columnIndex] += itemHeight + rowSpacing
            }
            buckets[columnIndex].append(item)
        }

        if assignedColumnByID.count > activeIDs.count {
            assignedColumnByID = assignedColumnByID.filter { activeIDs.contains($0.key) }
        }

        return buckets
    }

    func columns(
        for cells: [DynamicFeedCellModel],
        columnCount: Int,
        cardWidth: CGFloat,
        rowSpacing: CGFloat = 10
    ) -> [[DynamicFeedCellModel]] {
        let count = max(1, columnCount)
        guard !cells.isEmpty else {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: nil)
            return Array(repeating: [], count: count)
        }

        let firstID = cells.first?.id
        let lastID = cells.last?.id
        if cells.count == cachedCellCount,
           lastColumnCount == count,
           abs(lastCardWidth - cardWidth) <= 0.5,
           cachedRowSpacing == rowSpacing,
           lastFirstItemID == firstID,
           cachedLastItemID == lastID,
           cachedCellBuckets.count == count {
            return cachedCellBuckets
        }

        let needsFullReset =
            lastColumnCount != count
            || abs(lastCardWidth - cardWidth) > 2
            || (lastFirstItemID != nil && lastFirstItemID != firstID)
            || cells.count < assignedColumnByID.count

        if needsFullReset {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: firstID)
        } else if lastFirstItemID == nil {
            lastFirstItemID = firstID
        }

        var buckets = Array(repeating: [DynamicFeedCellModel](), count: count)
        if columnHeights.count != count {
            columnHeights = Array(repeating: 0, count: count)
        }

        var activeIDs = Set<String>()
        activeIDs.reserveCapacity(cells.count)

        for cell in cells {
            activeIDs.insert(cell.id)
            let columnIndex: Int
            if let existing = assignedColumnByID[cell.id], existing >= 0, existing < count {
                columnIndex = existing
            } else {
                columnIndex = shortestColumnIndex(in: columnHeights)
                assignedColumnByID[cell.id] = columnIndex
                let itemHeight = Self.estimatedCardHeight(
                    for: cell.item,
                    display: cell.display,
                    cardWidth: cardWidth
                )
                columnHeights[columnIndex] += itemHeight + rowSpacing
            }
            buckets[columnIndex].append(cell)
        }

        if assignedColumnByID.count > activeIDs.count {
            assignedColumnByID = assignedColumnByID.filter { activeIDs.contains($0.key) }
        }

        cachedCellBuckets = buckets
        cachedCellCount = cells.count
        cachedLastItemID = lastID
        cachedRowSpacing = rowSpacing
        return buckets
    }

    private func reset(columnCount: Int, cardWidth: CGFloat, firstItemID: String?) {
        assignedColumnByID.removeAll(keepingCapacity: true)
        columnHeights = Array(repeating: 0, count: columnCount)
        lastColumnCount = columnCount
        lastCardWidth = cardWidth
        lastFirstItemID = firstItemID
        cachedCellBuckets = []
        cachedCellCount = -1
        cachedLastItemID = nil
        cachedRowSpacing = -1
    }

    private func shortestColumnIndex(in heights: [CGFloat]) -> Int {
        var bestIndex = 0
        var bestHeight = heights.first ?? 0
        for index in 1..<heights.count where heights[index] < bestHeight {
            bestHeight = heights[index]
            bestIndex = index
        }
        return bestIndex
    }

    /// Computes a deterministic visual aspect ratio (width / height) clamped to
    /// Xiaohongshu-friendly bounds `[0.72, 1.55]` so tall images don't starve
    /// neighboring columns and loading causes zero vertical layout jump.
    static func visualAspectRatio(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> CGFloat? {
        if let firstImage = primaryImageItem(for: item, display: display) {
            if let size = firstImage.originalPixelSize, size.height > 0 {
                let raw = size.width / size.height
                return min(max(raw, 0.72), 1.42)
            }
            return 0.85
        }
        if display.video != nil || display.pgc != nil || display.live != nil || display.paidVideo != nil {
            return 1.55
        }
        if item.article?.cover != nil || item.opusArticle?.cover != nil {
            return 1.33
        }
        if let original = item.original,
           original.archive?.cover != nil
               || original.live?.cover != nil
               || original.modules?.moduleDynamic?.major?.article?.cover != nil {
            return 1.55
        }
        return nil
    }

    static func primaryImageItem(
        for item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel
    ) -> DynamicImageItem? {
        if let own = display.imageItems.first {
            return own
        }
        if let original = item.original {
            return original.imageItems.first(where: { $0.normalizedURL != nil })
        }
        return nil
    }

    static func estimatedCardHeight(for item: DynamicFeedItem, cardWidth: CGFloat) -> CGFloat {
        estimatedCardHeight(
            for: item,
            display: DynamicFeedCardDisplayModel(item: item),
            cardWidth: cardWidth
        )
    }

    static func estimatedCardHeight(
        for item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel,
        cardWidth: CGFloat
    ) -> CGFloat {
        let safeWidth = max(cardWidth, 140)
        let headline = headlineText(for: item, display: display)
        let visualHeight: CGFloat
        let hasVisualCover: Bool
        if let ratio = visualAspectRatio(for: item, display: display), ratio > 0 {
            visualHeight = (safeWidth / ratio).rounded()
            hasVisualCover = true
        } else {
            hasVisualCover = false
            let style = DynamicTextOnlyCardStyle.resolve(for: headline, isUniformGrid: false)
            switch style.tier {
            case .ultraShort, .short:
                visualHeight = 76
            case .medium:
                visualHeight = 96
            case .long:
                visualHeight = 122
            }
        }
        let textHeight: CGFloat = (hasVisualCover && !headline.isEmpty) ? 38 : 0
        let footerHeight: CGFloat = 34
        return visualHeight + textHeight + footerHeight + 14
    }

    static func headlineText(
        for item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel
    ) -> String {
        if let title = display.video?.title.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let title = display.pgc?.title.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let title = display.live?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let title = display.paidContent?.title.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let title = (item.article?.title ?? item.opusArticle?.title)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return title
        }
        if let text = display.topLevelDisplayText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return text
        }
        if let origText = item.original.flatMap({ DynamicTextSegment.displayText(from: $0.textSegments) })?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !origText.isEmpty {
            return origText
        }
        if let origTitle = item.original?.archive?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !origTitle.isEmpty {
            return origTitle
        }
        return ""
    }
}

enum DynamicTextOnlyCardStyle {
    enum Tier: Equatable {
        case ultraShort
        case short
        case medium
        case long
    }

    struct Metrics {
        let tier: Tier
        let fontSize: CGFloat
        let fontWeight: Font.Weight
        let lineSpacing: CGFloat
        let lineLimit: Int?
        let textAlignment: TextAlignment
        let textFrameAlignment: Alignment
        let containerAlignment: Alignment
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        let waterfallMinHeight: CGFloat
        let showsQuoteOrnament: Bool
    }

    static func resolve(for text: String, isUniformGrid: Bool) -> Metrics {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let charCount = trimmed.count
        let newlineCount = trimmed.reduce(into: 0) { count, character in
            if character.isNewline { count += 1 }
        }

        if charCount <= 10 && newlineCount == 0 {
            return Metrics(
                tier: .ultraShort,
                fontSize: 21,
                fontWeight: .semibold,
                lineSpacing: 3,
                lineLimit: 3,
                textAlignment: .center,
                textFrameAlignment: .center,
                containerAlignment: .center,
                horizontalPadding: 14,
                verticalPadding: 14,
                waterfallMinHeight: 76,
                showsQuoteOrnament: true
            )
        }

        if charCount <= 24 && newlineCount <= 1 {
            return Metrics(
                tier: .short,
                fontSize: 17.5,
                fontWeight: .semibold,
                lineSpacing: 3.5,
                lineLimit: 4,
                textAlignment: .center,
                textFrameAlignment: .center,
                containerAlignment: .center,
                horizontalPadding: 14,
                verticalPadding: 14,
                waterfallMinHeight: 78,
                showsQuoteOrnament: true
            )
        }

        if charCount <= 56 && newlineCount <= 2 {
            return Metrics(
                tier: .medium,
                fontSize: 15,
                fontWeight: .medium,
                lineSpacing: 3,
                lineLimit: isUniformGrid ? nil : 5,
                textAlignment: .leading,
                textFrameAlignment: .leading,
                containerAlignment: isUniformGrid ? .center : .topLeading,
                horizontalPadding: 12,
                verticalPadding: 12,
                waterfallMinHeight: 82,
                showsQuoteOrnament: isUniformGrid
            )
        }

        return Metrics(
            tier: .long,
            fontSize: 13.5,
            fontWeight: .regular,
            lineSpacing: 2.5,
            lineLimit: isUniformGrid ? nil : 5,
            textAlignment: .leading,
            textFrameAlignment: .leading,
            containerAlignment: .topLeading,
            horizontalPadding: 11,
            verticalPadding: 11,
            waterfallMinHeight: 88,
            showsQuoteOrnament: false
        )
    }
}

struct DynamicWaterfallFeedView: View {
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat
    let columnCount: Int
    @StateObject private var planner = DynamicWaterfallLayoutPlanner()

    private let columnSpacing: CGFloat = 12
    private let rowSpacing: CGFloat = 12

    private var cardWidth: CGFloat {
        let count = CGFloat(max(1, columnCount))
        let totalSpacing = columnSpacing * max(0, count - 1)
        return max(floor((contentWidth - totalSpacing) / count), 120)
    }

    private var lastItemID: String? {
        cells.last?.id
    }

    private var prefetchTriggerID: String? {
        DynamicFeedPaginationSentinel.triggerID(in: cells)
    }

    var body: some View {
        let lastID = lastItemID
        let triggerID = prefetchTriggerID
        let columns = planner.columns(
            for: cells,
            columnCount: columnCount,
            cardWidth: cardWidth,
            rowSpacing: rowSpacing
        )

        HStack(alignment: .top, spacing: columnSpacing) {
            ForEach(0..<columns.count, id: \.self) { columnIndex in
                LazyVStack(spacing: rowSpacing) {
                    ForEach(columns[columnIndex]) { cell in
                        DynamicWaterfallCard(
                            item: cell.item,
                            display: cell.display,
                            api: api,
                            cardWidth: cardWidth
                        )
                        .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                            await viewModel.loadMoreIfNeeded(current: cell.item)
                        }
                    }
                }
                .frame(width: cardWidth)
            }
        }
        .frame(width: contentWidth, alignment: .top)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dynamic.feed.waterfall")
    }
}

enum DynamicUniformGridMetrics {
    static let videoAspectRatio: CGFloat = 16.0 / 9.0
    static let headlineLineAreaHeight: CGFloat = 36
    static let headlineTopPadding: CGFloat = 9
    static let headlineBottomPadding: CGFloat = 5
    static let headlineTotalHeight: CGFloat = headlineLineAreaHeight + headlineTopPadding + headlineBottomPadding

    static func mediaHeight(forCardWidth cardWidth: CGFloat) -> CGFloat {
        (max(cardWidth, 1) / videoAspectRatio).rounded()
    }

    static func textOnlyBodyHeight(forCardWidth cardWidth: CGFloat) -> CGFloat {
        mediaHeight(forCardWidth: cardWidth) + headlineTotalHeight
    }
}

struct DynamicUniformGridFeedView: View {
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat
    let columnCount: Int

    private let columnSpacing: CGFloat = 10

    private var safeColumnCount: Int {
        max(1, columnCount)
    }

    private var cardWidth: CGFloat {
        let totalSpacing = columnSpacing * CGFloat(max(safeColumnCount - 1, 0))
        return max(floor((contentWidth - totalSpacing) / CGFloat(safeColumnCount)), 120)
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(cardWidth), spacing: columnSpacing, alignment: .top),
            count: safeColumnCount
        )
    }

    private var lastItemID: String? {
        cells.last?.id
    }

    private var prefetchTriggerID: String? {
        DynamicFeedPaginationSentinel.triggerID(in: cells)
    }

    var body: some View {
        let lastID = lastItemID
        let triggerID = prefetchTriggerID
        LazyVGrid(columns: gridColumns, alignment: .center, spacing: 10) {
            ForEach(cells) { cell in
                DynamicWaterfallCard(
                    item: cell.item,
                    display: cell.display,
                    api: api,
                    cardWidth: cardWidth,
                    uniformVideoCardHeight: true
                )
                .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                    await viewModel.loadMoreIfNeeded(current: cell.item)
                }
            }
        }
        .padding(.top, 8)
        .accessibilityIdentifier("dynamic.feed.uniformGrid")
    }
}

nonisolated struct DynamicWaterfallCoverRequest: Equatable, Sendable {
    let url: URL
    let fallbackURL: URL?
    let targetPixelSize: Int
}

nonisolated enum DynamicWaterfallCoverThumbnailSizing {
    static func quantizedTargetPixelSize(cardWidth: CGFloat, mediaHeight: CGFloat) -> Int {
        let rawPixels = Int((max(cardWidth, mediaHeight) * 2).rounded())
        if rawPixels <= 540 {
            return 480
        }
        if rawPixels <= 800 {
            return 720
        }
        return 960
    }

    static func resolveCoverRequest(
        rawURLString: String,
        isDrawPhoto: Bool,
        cardWidth: CGFloat,
        mediaHeight: CGFloat,
        aspectRatio: CGFloat
    ) -> DynamicWaterfallCoverRequest? {
        let normalized = rawURLString.normalizedBiliURL()
        guard !normalized.isEmpty,
              let fallbackURL = URL(string: normalized)
        else { return nil }

        let bucket = quantizedTargetPixelSize(cardWidth: cardWidth, mediaHeight: mediaHeight)
        let thumbnailString: String
        if isDrawPhoto {
            thumbnailString = normalized.biliImageThumbnailURL(maxSide: bucket)
        } else if abs(aspectRatio - (16.0 / 9.0)) < 0.12 {
            thumbnailString = normalized.biliCoverThumbnailURL(
                width: bucket,
                height: Int((Double(bucket) * 9.0 / 16.0).rounded())
            )
        } else {
            thumbnailString = normalized.biliImageThumbnailURL(maxSide: bucket)
        }

        let resolvedURL = URL(string: thumbnailString) ?? fallbackURL
        return DynamicWaterfallCoverRequest(
            url: resolvedURL,
            fallbackURL: resolvedURL == fallbackURL ? nil : fallbackURL,
            targetPixelSize: bucket
        )
    }
}

private struct DynamicWaterfallCard: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicArticleFeedContext) private var articleFeedContext
    @Environment(\.dynamicDetailNavigationPath) private var detailNavigationPath
    @Environment(\.openVideoAction) private var openVideoAction
    @Environment(\.openLiveRoomAction) private var openLiveRoomAction
    @Environment(\.openPgcSeasonRouteAction) private var openPgcSeasonRouteAction
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRouteAction

    let item: DynamicFeedItem
    let api: BiliAPIClient
    let cardWidth: CGFloat
    let uniformVideoCardHeight: Bool

    private let display: DynamicFeedCardDisplayModel
    private let headline: String
    private let resolvedMediaAspectRatio: CGFloat?
    private let coverRequest: DynamicWaterfallCoverRequest?
    @State private var likeState: DynamicLikeDisplayState
    @State private var isMutatingLike = false

    init(
        item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel? = nil,
        api: BiliAPIClient,
        cardWidth: CGFloat,
        uniformVideoCardHeight: Bool = false
    ) {
        self.item = item
        self.api = api
        self.cardWidth = cardWidth
        self.uniformVideoCardHeight = uniformVideoCardHeight
        let resolvedDisplay = display ?? DynamicFeedCardDisplayModel(item: item)
        self.display = resolvedDisplay
        self.headline = DynamicWaterfallLayoutPlanner.headlineText(for: item, display: resolvedDisplay)
        let coverSource = Self.resolveCoverSource(for: item, display: resolvedDisplay)
        let aspectRatio: CGFloat?
        if uniformVideoCardHeight {
            aspectRatio = coverSource != nil ? DynamicUniformGridMetrics.videoAspectRatio : nil
        } else {
            aspectRatio = DynamicWaterfallLayoutPlanner.visualAspectRatio(for: item, display: resolvedDisplay)
        }
        self.resolvedMediaAspectRatio = aspectRatio
        if let coverSource, let ratio = aspectRatio, ratio > 0 {
            let mediaHeight = (cardWidth / ratio).rounded()
            self.coverRequest = DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: coverSource.rawURL,
                isDrawPhoto: coverSource.isDrawPhoto,
                cardWidth: cardWidth,
                mediaHeight: mediaHeight,
                aspectRatio: ratio
            )
        } else {
            self.coverRequest = nil
        }
        _likeState = State(initialValue: DynamicLikeDisplayState(
            isLiked: item.isLiked,
            likeCount: resolvedDisplay.initialLikeCount
        ))
    }

    private static func resolveCoverSource(
        for item: DynamicFeedItem,
        display: DynamicFeedCardDisplayModel
    ) -> (rawURL: String, isDrawPhoto: Bool)? {
        if let image = DynamicWaterfallLayoutPlanner.primaryImageItem(for: item, display: display),
           let normalized = image.normalizedURL {
            return (normalized, true)
        }
        if let cover = display.video?.pic?.normalizedBiliURL() {
            return (cover, false)
        }
        if let cover = display.pgc?.cover?.normalizedBiliURL() {
            return (cover, false)
        }
        if let cover = display.live?.cover?.normalizedBiliURL() {
            return (cover, false)
        }
        if let cover = display.paidVideo?.pic?.normalizedBiliURL() {
            return (cover, false)
        }
        if let cover = (item.article?.cover ?? item.opusArticle?.cover)?.normalizedBiliURL() {
            return (cover, false)
        }
        if let cover = (item.original?.archive?.cover
            ?? item.original?.live?.cover
            ?? item.original?.modules?.moduleDynamic?.major?.article?.cover)?.normalizedBiliURL() {
            return (cover, false)
        }
        return nil
    }

    private var coverURL: URL? {
        coverRequest?.url
    }

    private var mediaAspectRatio: CGFloat? {
        resolvedMediaAspectRatio
    }

    private var topRightBadgeText: String? {
        if display.imageItems.count > 1 {
            return "1/\(display.imageItems.count)"
        }
        if let first = display.imageItems.first {
            if first.isLivePhotoFlag { return "实况" }
            if first.isAnimatedGIFFlag { return "GIF" }
        }
        if display.live != nil {
            return "直播中"
        }
        if display.pgc != nil {
            return "番剧"
        }
        if item.isForward || item.original != nil {
            return "转发"
        }
        if item.article != nil || (articleFeedContext && item.opusArticle != nil) {
            return "专栏"
        }
        return nil
    }

    private var bottomRightDurationText: String? {
        if let duration = display.videoDisplay?.durationText, !duration.isEmpty {
            return duration
        }
        if let text = display.pgc?.durationText, !text.isEmpty {
            return text
        }
        return nil
    }

    private let cardCornerRadius: CGFloat = 16

    private var coverShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: cardCornerRadius,
            topTrailingRadius: cardCornerRadius,
            style: .continuous
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openCardDestination) {
                VStack(alignment: .leading, spacing: 0) {
                    mediaHeader

                    if uniformVideoCardHeight {
                        if coverURL != nil {
                            Text(headline.isEmpty ? " " : headline)
                                .appTypography(.homeCardTitle, fallback: .subheadline.weight(.semibold))
                                .foregroundStyle(CommentPalette.bodyText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: DynamicUniformGridMetrics.headlineLineAreaHeight,
                                    maxHeight: DynamicUniformGridMetrics.headlineLineAreaHeight,
                                    alignment: .topLeading
                                )
                                .padding(.horizontal, 10)
                                .padding(.top, DynamicUniformGridMetrics.headlineTopPadding)
                                .padding(.bottom, DynamicUniformGridMetrics.headlineBottomPadding)
                        }
                    } else if !headline.isEmpty, coverURL != nil {
                        Text(headline)
                            .appTypography(.homeCardTitle, fallback: .subheadline.weight(.semibold))
                            .foregroundStyle(CommentPalette.bodyText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.top, 9)
                            .padding(.bottom, 5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            footerRow
                .padding(.horizontal, 10)
                .padding(.top, uniformVideoCardHeight ? 4 : (coverURL == nil ? 8 : 4))
                .padding(.bottom, 10)
        }
        .frame(width: cardWidth, alignment: .leading)
        .videoCardBorderedSurface(cornerRadius: cardCornerRadius, showsShadow: false, usesGroupedSurface: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            uniformVideoCardHeight
                ? "dynamic.uniformGrid.card.\(display.dynamicID)"
                : "dynamic.waterfall.card.\(display.dynamicID)"
        )
    }

    @ViewBuilder
    private var mediaHeader: some View {
        if let coverRequest, let ratio = mediaAspectRatio, ratio > 0 {
            let mediaHeight = (cardWidth / ratio).rounded()
            ZStack {
                Color(.tertiarySystemFill)
                CachedRemoteImage(
                    url: coverRequest.url,
                    fallbackURL: coverRequest.fallbackURL,
                    targetPixelSize: coverRequest.targetPixelSize,
                    animatesAppearance: false
                ) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Color(.tertiarySystemFill)
                }
            }
            .frame(width: cardWidth, height: mediaHeight)
            .clipped()
            .overlay(alignment: .topTrailing) {
                if let badge = topRightBadgeText {
                    Text(badge)
                        .appTypography(.badge, fallback: .caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(display.live != nil ? appTintColor.opacity(0.90) : Color.black.opacity(0.55))
                        )
                        .padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let duration = bottomRightDurationText {
                    Text(duration)
                        .appTypography(.badge, fallback: .caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.62))
                        )
                        .padding(7)
                }
            }
            .videoCardBorderedCover(in: coverShape)
        } else {
            let bodyText = headline.isEmpty ? "查看动态详情" : headline
            let style = DynamicTextOnlyCardStyle.resolve(
                for: bodyText,
                isUniformGrid: uniformVideoCardHeight
            )
            let isForwardCard = item.isForward || item.original != nil

            ZStack(alignment: style.containerAlignment) {
                if style.showsQuoteOrnament {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.08))
                        .padding(.leading, 11)
                        .padding(.top, isForwardCard ? 32 : 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityHidden(true)
                }

                if isForwardCard {
                    Text("转发动态")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .padding(.leading, 11)
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                Text(bodyText)
                    .font(.system(size: style.fontSize, weight: style.fontWeight))
                    .lineSpacing(style.lineSpacing)
                    .foregroundStyle(.primary)
                    .lineLimit(style.lineLimit)
                    .multilineTextAlignment(style.textAlignment)
                    .frame(maxWidth: .infinity, alignment: style.textFrameAlignment)
                    .padding(.horizontal, style.horizontalPadding)
                    .padding(.top, isForwardCard ? max(style.verticalPadding, 32) : style.verticalPadding)
                    .padding(.bottom, style.verticalPadding)
            }
            .frame(
                width: cardWidth,
                height: uniformVideoCardHeight ? DynamicUniformGridMetrics.textOnlyBodyHeight(forCardWidth: cardWidth) : nil,
                alignment: style.containerAlignment
            )
            .frame(minHeight: uniformVideoCardHeight ? nil : style.waterfallMinHeight, alignment: style.containerAlignment)
            .clipped()
            .background(
                LinearGradient(
                    colors: [
                        Color(.tertiarySystemFill).opacity(0.68),
                        Color(.tertiarySystemFill).opacity(0.32),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(.separator).opacity(0.22))
                    .frame(height: 0.5)
            }
        }
    }

    private var footerRow: some View {
        HStack(spacing: 6) {
            Button {
                if let owner = display.authorOwner {
                    openVideoOwnerRouteAction?(owner)
                }
            } label: {
                HStack(spacing: 5) {
                    AvatarRemoteImage(urlString: display.authorAvatarURLString, pixelSize: 64) {
                        Circle()
                            .fill(Color(.tertiarySystemFill))
                    }
                    .frame(width: 18, height: 18)
                    .clipShape(Circle())

                    Text(display.authorName)
                        .appTypography(.homeCardMeta, fallback: .caption)
                        .foregroundStyle(CommentPalette.authorName)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .disabled(display.authorOwner == nil)

            Spacer(minLength: 4)

            Button(action: toggleLike) {
                HStack(spacing: 3) {
                    Image(systemName: likeState.isLiked ? "heart.fill" : "heart")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(likeState.isLiked ? appTintColor : CommentPalette.secondaryMeta)
                    if likeState.likeCount > 0 {
                        Text(BiliFormatters.compactCount(likeState.likeCount))
                            .appTypography(.homeCardMeta, fallback: .caption)
                            .monospacedDigit()
                            .foregroundStyle(likeState.isLiked ? appTintColor : CommentPalette.secondaryMeta)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isMutatingLike)
            .accessibilityLabel(likeState.isLiked ? "取消点赞" : "点赞")
        }
    }

    private func openCardDestination() {
        if let video = display.video ?? display.paidVideo {
            openVideoAction?(video)
            return
        }
        if let liveRoom = display.liveRoom {
            openLiveRoomAction?(liveRoom)
            return
        }
        if let pgc = display.pgc, let route = pgc.playbackRoute {
            openPgcSeasonRouteAction?(route)
            return
        }
        let article = item.article ?? (articleFeedContext ? item.opusArticle : nil)
        if !item.isForward,
           item.original == nil,
           let article,
           let route = article.route(from: item),
           route.supportsNativeReader,
           let detailNavigationPath {
            detailNavigationPath.wrappedValue.append(route)
            return
        }
        if let detailNavigationPath {
            detailNavigationPath.wrappedValue.append(DynamicDetailTarget.loaded(item))
        }
    }

    private func toggleLike() {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction,
            multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled
        )
        guard account.isLoggedIn, !isMutatingLike else { return }

        let previous = likeState
        let target = previous.toggled()
        isMutatingLike = true
        withAnimation(.snappy(duration: 0.2)) {
            likeState = target
        }

        Task { @MainActor in
            do {
                try await dependencies.api.setDynamicLike(
                    dynamicID: display.dynamicID,
                    liked: target.isLiked
                )
            } catch {
                withAnimation(.snappy(duration: 0.2)) {
                    likeState = previous
                }
            }
            isMutatingLike = false
        }
    }
}
