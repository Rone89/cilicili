import Combine
import SwiftUI
import UIKit

nonisolated enum DynamicWaterfallCardPresentationPolicy {
    /// Minimum horizontal tap width for footer action controls (expanded hit area without inflating card height).
    static let footerControlMinimumSize: CGFloat = 44
    /// Invisible vertical hit-area expansion around compact footer controls so tapping remains effortless
    /// while keeping visual spacing identical to Home's bordered adaptive card (`5pt` gap + `10pt` bottom inset).
    static let footerTapVerticalExpansion: CGFloat = 10
    static let usesMicroCapsuleCoverBadges = true
    static let usesDotAndTextLiveBadge = true

    static func cardAccessibilityLabel(
        authorName: String, headline: String, badgeText: String?, durationText: String?
    ) -> String {
        var parts = [String]()
        let trimmedAuthor = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAuthor.isEmpty, trimmedAuthor != "未知用户" { parts.append(trimmedAuthor) }
        if let badgeText, !badgeText.isEmpty { parts.append(badgeText) }
        let trimmedHeadline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeadline.isEmpty { parts.append(trimmedHeadline) }
        if let durationText, !durationText.isEmpty { parts.append("时长 \(durationText)") }
        return parts.isEmpty ? "动态卡片" : parts.joined(separator: "，")
    }
}

private struct DynamicWaterfallCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onPress: () -> Void
    var onRelease: (() -> Void)? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.94 : 1)
            .scaleEffect((!reduceMotion && configuration.isPressed) ? 0.985 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { wasPressed, isPressed in
                if isPressed {
                    onPress()
                } else if wasPressed {
                    onRelease?()
                }
            }
    }
}

@MainActor final class DynamicWaterfallLayoutPlanner: ObservableObject {
    private var assignedColumnByID: [String: Int] = [:]
    private var columnHeights: [CGFloat] = []
    private var lastColumnCount = 0
    private var lastCardWidth: CGFloat = 0
    private var lastFirstItemID: String?
    private var lastDynamicTypeSize: DynamicTypeSize = .large
    private var lastVideoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    private var cachedCellBuckets: [[DynamicFeedCellModel]] = []
    private var cachedCellCount = -1
    private var cachedLastItemID: String?
    private var cachedRowSpacing: CGFloat = -1
    func columns(
        for items: [DynamicFeedItem], columnCount: Int, cardWidth: CGFloat, rowSpacing: CGFloat = 10,
        dynamicTypeSize: DynamicTypeSize = .large, videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> [[DynamicFeedItem]] {
        buildColumns(
            entries: items, columnCount: columnCount, cardWidth: cardWidth, rowSpacing: rowSpacing,
            dynamicTypeSize: dynamicTypeSize, videoCoverAspectRatio: videoCoverAspectRatio, id: \.id,
            height: {
                Self.estimatedCardHeight(
                    for: $0, cardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize,
                    videoCoverAspectRatio: videoCoverAspectRatio)
            })
    }
    func columns(
        for cells: [DynamicFeedCellModel], columnCount: Int, cardWidth: CGFloat, rowSpacing: CGFloat = 10,
        dynamicTypeSize: DynamicTypeSize = .large, videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> [[DynamicFeedCellModel]] {
        let count = max(1, columnCount)
        let firstID = cells.first?.id
        let lastID = cells.last?.id
        if !cells.isEmpty, cells.count == cachedCellCount, lastColumnCount == count,
            lastDynamicTypeSize == dynamicTypeSize, lastVideoCoverAspectRatio == videoCoverAspectRatio,
            abs(lastCardWidth - cardWidth) <= 0.5,
            cachedRowSpacing == rowSpacing, lastFirstItemID == firstID, cachedLastItemID == lastID,
            cachedCellBuckets.count == count
        {
            return cachedCellBuckets
        }
        let buckets = buildColumns(
            entries: cells, columnCount: count, cardWidth: cardWidth, rowSpacing: rowSpacing,
            dynamicTypeSize: dynamicTypeSize, videoCoverAspectRatio: videoCoverAspectRatio, id: \.id,
            height: {
                Self.estimatedCardHeight(
                    for: $0.item, display: $0.display, cardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize,
                    videoCoverAspectRatio: videoCoverAspectRatio)
            })
        if !cells.isEmpty {
            cachedCellBuckets = buckets
            cachedCellCount = cells.count
            cachedLastItemID = lastID
            cachedRowSpacing = rowSpacing
        }
        return buckets
    }
    private func buildColumns<Entry>(
        entries: [Entry], columnCount: Int, cardWidth: CGFloat, rowSpacing: CGFloat,
        dynamicTypeSize: DynamicTypeSize, videoCoverAspectRatio: VideoCoverAspectRatio,
        id: (Entry) -> String, height: (Entry) -> CGFloat
    ) -> [[Entry]] {
        let count = max(1, columnCount)
        guard !entries.isEmpty else {
            reset(
                columnCount: count, cardWidth: cardWidth, firstItemID: nil, dynamicTypeSize: dynamicTypeSize,
                videoCoverAspectRatio: videoCoverAspectRatio)
            return Array(repeating: [], count: count)
        }
        let firstID = entries.first.map(id)
        if lastColumnCount != count || lastDynamicTypeSize != dynamicTypeSize
            || lastVideoCoverAspectRatio != videoCoverAspectRatio || abs(lastCardWidth - cardWidth) > 2
            || (lastFirstItemID != nil && lastFirstItemID != firstID) || entries.count < assignedColumnByID.count
        {
            reset(
                columnCount: count, cardWidth: cardWidth, firstItemID: firstID, dynamicTypeSize: dynamicTypeSize,
                videoCoverAspectRatio: videoCoverAspectRatio)
        } else if lastFirstItemID == nil {
            lastFirstItemID = firstID
        }
        var buckets = Array(repeating: [Entry](), count: count)
        if columnHeights.count != count { columnHeights = Array(repeating: 0, count: count) }
        var activeIDs = Set<String>(minimumCapacity: entries.count)
        for entry in entries {
            let entryID = id(entry)
            activeIDs.insert(entryID)
            let columnIndex: Int
            if let existing = assignedColumnByID[entryID], existing >= 0, existing < count {
                columnIndex = existing
            } else {
                columnIndex = columnHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
                assignedColumnByID[entryID] = columnIndex
                columnHeights[columnIndex] += height(entry) + rowSpacing
            }
            buckets[columnIndex].append(entry)
        }
        if assignedColumnByID.count > activeIDs.count {
            assignedColumnByID = assignedColumnByID.filter { activeIDs.contains($0.key) }
        }
        return buckets
    }
    private func reset(
        columnCount: Int, cardWidth: CGFloat, firstItemID: String?, dynamicTypeSize: DynamicTypeSize = .large,
        videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) {
        assignedColumnByID.removeAll(keepingCapacity: true)
        columnHeights = Array(repeating: 0, count: columnCount)
        lastColumnCount = columnCount
        lastDynamicTypeSize = dynamicTypeSize
        lastVideoCoverAspectRatio = videoCoverAspectRatio
        lastCardWidth = cardWidth
        lastFirstItemID = firstItemID
        cachedCellBuckets = []
        cachedCellCount = -1
        cachedLastItemID = nil
        cachedRowSpacing = -1
    }
    static func visualAspectRatio(
        for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel,
        videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> CGFloat? {
        if let firstImage = primaryImageItem(for: item, display: display) {
            if let size = firstImage.originalPixelSize, size.height > 0 {
                return min(max(size.width / size.height, 0.72), 1.42)
            }
            return 0.85
        }
        if display.video != nil || display.pgc != nil || display.paidVideo != nil {
            return videoCoverAspectRatio.ratio
        }
        if display.live != nil {
            return DynamicGridCardMetrics.videoAspectRatio
        }
        if item.article?.cover != nil || item.opusArticle?.cover != nil { return 1.33 }
        if let original = item.original {
            if original.archive?.cover != nil { return videoCoverAspectRatio.ratio }
            if original.live?.cover != nil || original.modules?.moduleDynamic?.major?.article?.cover != nil {
                return DynamicGridCardMetrics.videoAspectRatio
            }
        }
        return nil
    }
    static func primaryImageItem(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> DynamicImageItem? {
        display.imageItems.first ?? item.original?.imageItems.first(where: { $0.normalizedURL != nil })
    }
    static func estimatedCardHeight(
        for item: DynamicFeedItem, cardWidth: CGFloat, dynamicTypeSize: DynamicTypeSize = .large,
        videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> CGFloat {
        estimatedCardHeight(
            for: item, display: DynamicFeedCardDisplayModel(item: item), cardWidth: cardWidth,
            dynamicTypeSize: dynamicTypeSize, videoCoverAspectRatio: videoCoverAspectRatio)
    }
    static func estimatedCardHeight(
        for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel, cardWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large, videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) -> CGFloat {
        let safeWidth = max(cardWidth, 140)
        let headline = headlineText(for: item, display: display)
        let titleHeight = DynamicGridCardMetrics.headlineLineAreaHeight(for: dynamicTypeSize)
        let footerHeight =
            DynamicGridCardMetrics.titleToMetadataSpacing + DynamicGridCardMetrics.metadataRowHeight(for: dynamicTypeSize)
            + DynamicGridCardMetrics.contentInset
        if let ratio = visualAspectRatio(for: item, display: display, videoCoverAspectRatio: videoCoverAspectRatio), ratio > 0 {
            let headlineBlock = headline.isEmpty ? 0 : DynamicGridCardMetrics.coverToTitleSpacing + titleHeight
            return (safeWidth / ratio).rounded() + headlineBlock + footerHeight
        }
        let charactersPerLine = max(Int((safeWidth - 2 * DynamicGridCardMetrics.contentInset) / 14), 1)
        let estimatedLines = headline.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).reduce(0) {
            $0 + max(1, ($1.count + charactersPerLine - 1) / charactersPerLine)
        }
        let lineCount = min(max(estimatedLines, 2), DynamicGridCardMetrics.textPreviewLineLimit)
        let forwardingLabelHeight: CGFloat = item.isForward || item.original != nil ? 20 : 0
        return titleHeight / 2 * CGFloat(lineCount) + 2 * DynamicGridCardMetrics.contentInset + forwardingLabelHeight
            + footerHeight
    }
    static func headlineText(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> String {
        if let value = trimmedNonEmptyHeadline(display.video?.title) { return value }
        if let value = trimmedNonEmptyHeadline(display.pgc?.title) { return value }
        if let value = trimmedNonEmptyHeadline(display.live?.title) { return value }
        if let value = trimmedNonEmptyHeadline(display.paidContent?.title) { return value }
        if let value = trimmedNonEmptyHeadline(item.article?.title ?? item.opusArticle?.title) { return value }
        if let value = trimmedNonEmptyHeadline(display.topLevelDisplayText) { return value }
        if let original = item.original {
            if let value = trimmedNonEmptyHeadline(DynamicTextSegment.displayText(from: original.textSegments)) {
                return value
            }
            if let value = trimmedNonEmptyHeadline(original.archive?.title) { return value }
        }
        return ""
    }
    private static func trimmedNonEmptyHeadline(_ candidate: String?) -> String? {
        guard let candidate, !candidate.isEmpty else { return nil }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum DynamicGridCardMetrics {
    /// Matches Home's bordered adaptive double-column card (`16:9`) so video thumbnails render with zero side cropping.
    static let videoAspectRatio: CGFloat = 16.0 / 9.0
    static let columnSpacing: CGFloat = 12
    static let rowSpacing: CGFloat = 18
    static let contentInset: CGFloat = 10
    static let coverToTitleSpacing: CGFloat = 8
    static let titleToMetadataSpacing: CGFloat = 5
    static let metadataItemSpacing: CGFloat = 5
    static let authorBadgeSize: CGFloat = 14
    static let textPreviewLineLimit = 5
    static func cardWidth(contentWidth: CGFloat, columnCount: Int) -> CGFloat {
        let count = CGFloat(max(1, columnCount))
        return max(floor((contentWidth - columnSpacing * max(0, count - 1)) / count), 120)
    }
    static func headlineLineAreaHeight(for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        StableVideoTitleText.minimumTwoLineHeight(for: .homeCompact, dynamicTypeSize: dynamicTypeSize)
    }
    static func metadataRowHeight(for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let category = dynamicTypeSize.uiContentSizeCategory
        let authorHeight = AppTypography.Role.homeCardAuthor.uiFont(contentSizeCategory: category).lineHeight
        let countHeight = AppTypography.Role.homeCardMeta.uiFont(contentSizeCategory: category).lineHeight
        return ceil(max(authorHeight, countHeight, authorBadgeSize))
    }
    static func mediaHeight(forCardWidth cardWidth: CGFloat, videoAspectRatio: CGFloat = videoAspectRatio) -> CGFloat {
        (max(cardWidth, 1) / max(videoAspectRatio, 0.1)).rounded()
    }
    static func textOnlyBodyHeight(
        forCardWidth cardWidth: CGFloat, dynamicTypeSize: DynamicTypeSize, videoAspectRatio: CGFloat = videoAspectRatio
    ) -> CGFloat {
        mediaHeight(forCardWidth: cardWidth, videoAspectRatio: videoAspectRatio) + coverToTitleSpacing
            + headlineLineAreaHeight(for: dynamicTypeSize)
    }
}

struct DynamicWaterfallFeedView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat
    let columnCount: Int
    @StateObject private var planner = DynamicWaterfallLayoutPlanner()
    var body: some View {
        let effectiveColumns = dynamicTypeSize.isAccessibilitySize ? 1 : max(1, columnCount)
        let cardWidth = DynamicGridCardMetrics.cardWidth(contentWidth: contentWidth, columnCount: effectiveColumns)
        let lastID = cells.last?.id
        let triggerID = DynamicFeedPaginationSentinel.triggerID(in: cells)
        let columns = planner.columns(
            for: cells, columnCount: effectiveColumns, cardWidth: cardWidth,
            rowSpacing: DynamicGridCardMetrics.rowSpacing, dynamicTypeSize: dynamicTypeSize,
            videoCoverAspectRatio: videoCoverAspectRatio)
        HStack(alignment: .top, spacing: DynamicGridCardMetrics.columnSpacing) {
            ForEach(0..<columns.count, id: \.self) { columnIndex in
                LazyVStack(spacing: DynamicGridCardMetrics.rowSpacing) {
                    ForEach(columns[columnIndex]) { cell in
                        DynamicWaterfallCard(
                            item: cell.item, display: cell.display, api: api, cardWidth: cardWidth,
                            videoCoverAspectRatio: videoCoverAspectRatio
                        )
                            .onAppear { viewModel.recordVisibleVideoCard(cell.item) }
                            .onDisappear { viewModel.recordVideoCardDisappearance(cell.item) }
                            .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                                await viewModel.loadMoreIfNeeded(current: cell.item)
                            }
                    }
                }.frame(width: cardWidth)
            }
        }.frame(width: contentWidth, alignment: .top).padding(.top, 8).accessibilityElement(children: .contain)
            .accessibilityIdentifier("dynamic.feed.waterfall")
    }
}

struct DynamicUniformGridFeedView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat
    let columnCount: Int
    var body: some View {
        let safeCount = dynamicTypeSize.isAccessibilitySize ? 1 : max(1, columnCount)
        let cardWidth = DynamicGridCardMetrics.cardWidth(contentWidth: contentWidth, columnCount: safeCount)
        let gridColumns = Array(
            repeating: GridItem(.fixed(cardWidth), spacing: DynamicGridCardMetrics.columnSpacing, alignment: .top),
            count: safeCount)
        let lastID = cells.last?.id
        let triggerID = DynamicFeedPaginationSentinel.triggerID(in: cells)
        LazyVGrid(columns: gridColumns, alignment: .center, spacing: DynamicGridCardMetrics.rowSpacing) {
            ForEach(cells) { cell in
                DynamicWaterfallCard(
                    item: cell.item, display: cell.display, api: api, cardWidth: cardWidth, uniformVideoCardHeight: true,
                    videoCoverAspectRatio: videoCoverAspectRatio
                )
                    .onAppear { viewModel.recordVisibleVideoCard(cell.item) }
                    .onDisappear { viewModel.recordVideoCardDisappearance(cell.item) }
                    .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                        await viewModel.loadMoreIfNeeded(current: cell.item)
                    }
            }
        }.id(safeCount).padding(.top, 8).accessibilityIdentifier("dynamic.feed.uniformGrid")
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
        if rawPixels <= 540 { return 480 }
        return rawPixels <= 800 ? 720 : 960
    }
    static func resolveCoverRequest(
        rawURLString: String, isDrawPhoto: Bool, cardWidth: CGFloat, mediaHeight: CGFloat, aspectRatio: CGFloat
    ) -> DynamicWaterfallCoverRequest? {
        let normalized = rawURLString.normalizedBiliURL()
        guard !normalized.isEmpty, let fallbackURL = URL(string: normalized) else { return nil }
        let bucket = quantizedTargetPixelSize(cardWidth: cardWidth, mediaHeight: mediaHeight)
        let thumbnailString =
            if !isDrawPhoto && aspectRatio > 1.05 {
                normalized.biliCoverThumbnailURL(
                    width: bucket, height: Int((Double(bucket) / Double(aspectRatio)).rounded()))
            } else { normalized.biliImageThumbnailURL(maxSide: bucket) }
        let resolvedURL = URL(string: thumbnailString) ?? fallbackURL
        return DynamicWaterfallCoverRequest(
            url: resolvedURL, fallbackURL: resolvedURL == fallbackURL ? nil : fallbackURL, targetPixelSize: bucket)
    }
}

private struct DynamicWaterfallCard: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dynamicArticleFeedContext) private var articleFeedContext
    @Environment(\.dynamicDetailNavigationPath) private var detailNavigationPath
    @Environment(\.openVideoAction) private var openVideoAction
    @Environment(\.prewarmVideoRouteAction) private var prewarmVideoRouteAction
    @Environment(\.openLiveRoomAction) private var openLiveRoomAction
    @Environment(\.openPgcSeasonRouteAction) private var openPgcSeasonRouteAction
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRouteAction
    let item: DynamicFeedItem
    let api: BiliAPIClient
    let cardWidth: CGFloat
    let uniformVideoCardHeight: Bool
    let videoCoverAspectRatio: VideoCoverAspectRatio
    private let display: DynamicFeedCardDisplayModel
    private let headline: String
    private let resolvedMediaAspectRatio: CGFloat?
    private let coverRequest: DynamicWaterfallCoverRequest?
    @State private var likeState: DynamicLikeDisplayState
    @State private var isMutatingLike = false
    @State private var cardNoticeMessage: String?
    @State private var cardNoticeIsWarning = false
    @State private var cardNoticeTask: Task<Void, Never>?
    @State private var isShowingDeleteConfirmation = false
    @State private var isDeletingDynamic = false
    init(
        item: DynamicFeedItem, display: DynamicFeedCardDisplayModel? = nil, api: BiliAPIClient, cardWidth: CGFloat,
        uniformVideoCardHeight: Bool = false, videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    ) {
        self.item = item
        self.api = api
        self.cardWidth = cardWidth
        self.uniformVideoCardHeight = uniformVideoCardHeight
        self.videoCoverAspectRatio = videoCoverAspectRatio
        let resolvedDisplay = display ?? DynamicFeedCardDisplayModel(item: item)
        self.display = resolvedDisplay
        self.headline = DynamicWaterfallLayoutPlanner.headlineText(for: item, display: resolvedDisplay)
        let coverSource = Self.resolveCoverSource(for: item, display: resolvedDisplay)
        let aspectRatio =
            uniformVideoCardHeight
            ? (coverSource != nil ? videoCoverAspectRatio.ratio : nil)
            : DynamicWaterfallLayoutPlanner.visualAspectRatio(
                for: item, display: resolvedDisplay, videoCoverAspectRatio: videoCoverAspectRatio)
        self.resolvedMediaAspectRatio = aspectRatio
        if let coverSource, let ratio = aspectRatio, ratio > 0 {
            self.coverRequest = DynamicWaterfallCoverThumbnailSizing.resolveCoverRequest(
                rawURLString: coverSource.rawURL, isDrawPhoto: coverSource.isDrawPhoto, cardWidth: cardWidth,
                mediaHeight: (cardWidth / ratio).rounded(), aspectRatio: ratio)
        } else {
            self.coverRequest = nil
        }
        _likeState = State(
            initialValue: DynamicLikeDisplayState(isLiked: item.isLiked, likeCount: resolvedDisplay.initialLikeCount))
    }
    private static func resolveCoverSource(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> (
        rawURL: String, isDrawPhoto: Bool
    )? {
        if let normalized = DynamicWaterfallLayoutPlanner.primaryImageItem(for: item, display: display)?.normalizedURL {
            return (normalized, true)
        }
        let rawCovers: [String?] = [
            display.video?.pic, display.pgc?.cover, display.live?.cover, display.paidVideo?.pic,
            item.article?.cover ?? item.opusArticle?.cover,
            item.original?.archive?.cover ?? item.original?.live?.cover
                ?? item.original?.modules?.moduleDynamic?.major?.article?.cover,
        ]
        guard let cover = rawCovers.lazy.compactMap({ $0?.normalizedBiliURL() }).first(where: { !$0.isEmpty }) else {
            return nil
        }
        return (cover, false)
    }
    private var topRightBadgeText: String? {
        if display.imageItems.count > 1 { return "1/\(display.imageItems.count)" }
        if let first = display.imageItems.first {
            if first.isLivePhotoFlag { return "实况" }
            if first.isAnimatedGIFFlag { return "GIF" }
        }
        if display.live != nil { return "直播中" }
        if display.pgc != nil { return "番剧" }
        if item.isForward || item.original != nil { return "转发" }
        if item.article != nil || (articleFeedContext && item.opusArticle != nil) { return "专栏" }
        return nil
    }
    private var bottomRightDurationText: String? {
        display.videoDisplay?.durationText.nilIfEmpty ?? display.pgc?.durationText?.nilIfEmpty
    }
    private let cardCornerRadius: CGFloat = 16
    private var forcesHighContrastBadge: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openCardDestination) {
                VStack(alignment: .leading, spacing: 0) {
                    mediaHeader
                    if coverRequest != nil, uniformVideoCardHeight || !headline.isEmpty { coveredHeadline }
                }.contentShape(Rectangle())
            }.buttonStyle(
                DynamicWaterfallCardPressStyle(
                    onPress: prewarmCardDestinationIfNeeded,
                    onRelease: {
                        if let bvid = (display.video ?? display.paidVideo)?.bvid {
                            VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: bvid)
                        }
                    }))
                .accessibilityLabel(
                    DynamicWaterfallCardPresentationPolicy.cardAccessibilityLabel(
                        authorName: display.authorName, headline: headline, badgeText: topRightBadgeText,
                        durationText: bottomRightDurationText))
            footerRow.padding(.horizontal, DynamicGridCardMetrics.contentInset).padding(
                .top, DynamicGridCardMetrics.titleToMetadataSpacing
            ).padding(.bottom, DynamicGridCardMetrics.contentInset)
        }.frame(width: cardWidth, alignment: .leading).videoCardBorderedSurface(
            cornerRadius: cardCornerRadius, showsShadow: false, usesGroupedSurface: true
        ).overlay(alignment: .bottom) {
            if let cardNoticeMessage {
                Button {
                    Haptics.light()
                    dismissCardNotice()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: cardNoticeIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(cardNoticeIsWarning ? Color.orange : Color.green)
                            .accessibilityHidden(true)
                        Text(cardNoticeMessage).font(.caption2.weight(.semibold)).foregroundStyle(.primary)
                            .lineLimit(2)
                    }.padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 36)
                        .background {
                            if forcesHighContrastBadge {
                                Capsule().fill(Color(.secondarySystemGroupedBackground))
                            }
                        }
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .overlay {
                            if forcesHighContrastBadge {
                                Capsule().strokeBorder(Color(.separator).opacity(0.55), lineWidth: 1)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).padding(.horizontal, 8).padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                    .accessibilityLabel(cardNoticeMessage).accessibilityHint("轻点关闭提示")
            }
        }.contextMenu {
            cardContextMenuItems
        }.alert("删除动态", isPresented: $isShowingDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { performDeleteDynamic() }
        } message: {
            Text("删除后将无法恢复，确定要删除这条动态吗？")
        }.onDisappear {
            cardNoticeTask?.cancel()
            cardNoticeTask = nil
        }.accessibilityElement(children: .contain).accessibilityIdentifier(
            uniformVideoCardHeight
                ? "dynamic.uniformGrid.card.\(display.dynamicID)" : "dynamic.waterfall.card.\(display.dynamicID)")
    }
    @ViewBuilder private var cardContextMenuItems: some View {
        let shareURL = display.shareURL ?? display.video.flatMap(HomeVideoCardContextMenuPolicy.shareURL(for:))
        let bvid = display.video.flatMap(HomeVideoCardContextMenuPolicy.normalizedBVID(for:))
        Section {
            Button {
                Haptics.light()
                openCardDestination()
            } label: {
                Label(
                    display.video != nil ? "播放视频" : (display.liveRoom != nil ? "进入直播间" : "查看动态详情"),
                    systemImage: display.video != nil
                        ? "play.circle" : (display.liveRoom != nil ? "dot.radiowaves.left.and.right" : "doc.text.magnifyingglass"))
            }
            if let video = display.video, let aid = video.aid, aid > 0, dependencies.sessionStore.isLoggedIn {
                Button {
                    Task { @MainActor in
                        do {
                            let ctx = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
                            try await dependencies.api.setWatchLater(aid: aid, added: true, context: ctx)
                            Haptics.success()
                            showCardNotice("已加稍后再看", isWarning: false)
                        } catch {
                            UINotificationFeedbackGenerator().notificationOccurred(.warning)
                            showCardNotice("添加稍后再看失败", isWarning: true)
                        }
                    }
                } label: {
                    Label("添加到稍后再看", systemImage: "clock.badge.plus")
                }
            }
            if let owner = display.authorOwner, owner.mid > 0, let openVideoOwnerRouteAction {
                Button {
                    Haptics.light()
                    openVideoOwnerRouteAction(owner)
                } label: {
                    Label("查看 UP 主空间", systemImage: "person.crop.rectangle")
                }
            }
        }
        if shareURL != nil || bvid != nil {
            Section {
                if let shareURL {
                    Button {
                        UIPasteboard.general.string = shareURL.absoluteString
                        Haptics.success()
                        showCardNotice("已复制链接", isWarning: false)
                    } label: {
                        Label("复制链接", systemImage: "link")
                    }
                }
                if let bvid {
                    Button {
                        UIPasteboard.general.string = bvid
                        Haptics.success()
                        showCardNotice("已复制 \(bvid)", isWarning: false)
                    } label: {
                        Label("复制 BV 号", systemImage: "number")
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL, subject: Text(display.shareTitle), message: Text(display.shareMessage)) {
                        Label(display.video != nil ? "分享视频" : "分享动态", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        if isOwnedByCurrentUser {
            Section {
                Button(role: .destructive) {
                    guard !isDeletingDynamic else { return }
                    Haptics.light()
                    isShowingDeleteConfirmation = true
                } label: {
                    Label("删除动态", systemImage: "trash")
                }
            }
        }
    }
    private var isOwnedByCurrentUser: Bool {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        return DynamicDeletionPolicy.isOwnedByCurrentUser(
            authorMID: display.authorOwner?.mid,
            currentUserMID: account.accountMID,
            isLoggedIn: account.isLoggedIn
        )
    }
    private func performDeleteDynamic() {
        guard !isDeletingDynamic else { return }
        isDeletingDynamic = true
        Haptics.light()
        Task { @MainActor in
            defer { isDeletingDynamic = false }
            do {
                try await api.deleteDynamic(
                    dynamicID: display.dynamicID, type: display.dynamicType, ridStr: display.ridStr)
                Haptics.success()
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                showCardNotice(error.localizedDescription, isWarning: true)
            }
        }
    }
    @ViewBuilder private var mediaHeader: some View {
        if let coverRequest, let ratio = resolvedMediaAspectRatio, ratio > 0 {
            let mediaHeight = (cardWidth / ratio).rounded()
            let backingOpacity = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
                forcesHighContrast: forcesHighContrastBadge)
            let strokeOpacity = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
                forcesHighContrast: forcesHighContrastBadge)
            ZStack {
                Color(.tertiarySystemFill)
                CachedRemoteImage(
                    url: coverRequest.url, fallbackURL: coverRequest.fallbackURL,
                    targetPixelSize: coverRequest.targetPixelSize, animatesAppearance: false
                ) {
                    $0.resizable().scaledToFill()
                } placeholder: {
                    Color(.tertiarySystemFill)
                }
            }.frame(width: cardWidth, height: mediaHeight).clipped().overlay(alignment: .topTrailing) {
                if let badge = topRightBadgeText {
                    HStack(spacing: 4) {
                        if display.live != nil {
                            Circle()
                                .fill(Color(uiColor: AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()))
                                .frame(width: 5.5, height: 5.5).overlay {
                                    Circle().stroke(.white.opacity(0.75), lineWidth: 0.75)
                                }.accessibilityHidden(true)
                        }
                        Text(badge).monospacedDigit()
                    }.appTypography(.badge, fallback: .caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(
                            Capsule().fill(Color.black.opacity(backingOpacity))
                        ).overlay {
                            Capsule().strokeBorder(
                                Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrastBadge ? 0.8 : 0.5)
                        }.padding(7)
                }
            }.overlay(alignment: .bottomTrailing) {
                if let duration = bottomRightDurationText {
                    Text(duration).appTypography(.badge, fallback: .caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2.5).background(
                            Capsule().fill(Color.black.opacity(backingOpacity))
                        ).overlay {
                            Capsule().strokeBorder(
                                Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrastBadge ? 0.8 : 0.5)
                        }.padding(7)
                }
            }.videoCardBorderedCover(
                in: UnevenRoundedRectangle(
                    topLeadingRadius: cardCornerRadius, topTrailingRadius: cardCornerRadius, style: .continuous))
        } else {
            textOnlyPreview
        }
    }
    private var coveredHeadline: some View {
        let titleHeight = DynamicGridCardMetrics.headlineLineAreaHeight(for: dynamicTypeSize)
        return StableVideoTitleText(headline.isEmpty ? " " : headline, style: .homeCompact).frame(
            minHeight: titleHeight, maxHeight: uniformVideoCardHeight ? titleHeight : nil, alignment: .topLeading
        ).padding(.horizontal, DynamicGridCardMetrics.contentInset).padding(
            .top, DynamicGridCardMetrics.coverToTitleSpacing)
    }
    private var textOnlyPreview: some View {
        let titleHeight = DynamicGridCardMetrics.headlineLineAreaHeight(for: dynamicTypeSize)
        return VStack(alignment: .leading, spacing: DynamicGridCardMetrics.titleToMetadataSpacing) {
            if item.isForward || item.original != nil {
                Text("转发动态").appTypography(.badge, fallback: .caption2.weight(.semibold)).foregroundStyle(
                    CommentPalette.secondaryMeta)
            }
            Text(headline.isEmpty ? "查看动态详情" : headline).appTypography(
                .homeCardTitle, fallback: .subheadline.weight(.semibold)
            ).lineSpacing(StableVideoTitleText.Style.homeCompact.defaultLineSpacing).foregroundStyle(
                CommentPalette.bodyText
            ).lineLimit(DynamicGridCardMetrics.textPreviewLineLimit).multilineTextAlignment(.leading).frame(
                maxWidth: .infinity, minHeight: uniformVideoCardHeight ? nil : titleHeight, alignment: .topLeading)
        }.padding(DynamicGridCardMetrics.contentInset).frame(
            width: cardWidth,
            height: uniformVideoCardHeight
                ? DynamicGridCardMetrics.textOnlyBodyHeight(
                    forCardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize,
                    videoAspectRatio: videoCoverAspectRatio.ratio)
                : nil, alignment: .topLeading
        ).clipped().background(Color(.tertiarySystemFill).opacity(0.4))
    }
    private var footerRow: some View {
        let rowHeight = DynamicGridCardMetrics.metadataRowHeight(for: dynamicTypeSize)
        let tapExpansion = DynamicWaterfallCardPresentationPolicy.footerTapVerticalExpansion
        return HStack(spacing: 8) {
            Button {
                Haptics.light()
                if let owner = display.authorOwner { openVideoOwnerRouteAction?(owner) }
            } label: {
                HStack(spacing: DynamicGridCardMetrics.metadataItemSpacing) {
                    BilibiliUPBadge(size: DynamicGridCardMetrics.authorBadgeSize, color: CommentPalette.secondaryMeta)
                    Text(display.authorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                        .foregroundStyle(CommentPalette.authorName).lineLimit(1)
                }
                .frame(minHeight: rowHeight, alignment: .leading)
                .padding(.vertical, tapExpansion)
                .contentShape(Rectangle())
                .padding(.vertical, -tapExpansion)
            }.buttonStyle(.plain).disabled(display.authorOwner == nil)
                .accessibilityLabel("查看 \(display.authorName) 的个人空间")
            Spacer(minLength: 8)
            Button(action: toggleLike) {
                HStack(spacing: 4) {
                    Image(systemName: likeState.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup").font(
                        .caption.weight(.medium)
                    ).foregroundStyle(likeState.isLiked ? appTintColor : CommentPalette.secondaryMeta)
                    if likeState.likeCount > 0 {
                        Text(BiliFormatters.compactCount(likeState.likeCount)).appTypography(
                            .homeCardMeta, fallback: .caption
                        ).monospacedDigit().foregroundStyle(
                            likeState.isLiked ? appTintColor : CommentPalette.secondaryMeta
                        ).lineLimit(1)
                    }
                }
                .padding(.leading, 4)
                .frame(
                    minWidth: DynamicWaterfallCardPresentationPolicy.footerControlMinimumSize,
                    minHeight: rowHeight, alignment: .trailing
                )
                .padding(.vertical, tapExpansion)
                .contentShape(Rectangle())
                .padding(.vertical, -tapExpansion)
            }.buttonStyle(.plain).disabled(isMutatingLike)
                .accessibilityLabel(likeState.isLiked ? "取消点赞" : "点赞")
                .accessibilityValue(likeState.likeCount > 0 ? "\(likeState.likeCount) 赞" : "")
                .accessibilityAddTraits(likeState.isLiked ? .isSelected : [])
        }
    }
    private func prewarmCardDestinationIfNeeded() {
        if let video = display.video ?? display.paidVideo {
            prewarmVideoRouteAction?(video)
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
        if let route = display.pgc?.playbackRoute {
            openPgcSeasonRouteAction?(route)
            return
        }
        let article = item.article ?? (articleFeedContext ? item.opusArticle : nil)
        if !item.isForward, item.original == nil, let route = article?.route(from: item), route.supportsNativeReader,
            let detailNavigationPath
        {
            detailNavigationPath.wrappedValue.append(route)
            return
        }
        detailNavigationPath?.wrappedValue.append(DynamicDetailTarget.loaded(item))
    }
    private func toggleLike() {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        guard account.isLoggedIn else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showCardNotice("请先登录账号", isWarning: true)
            return
        }
        guard !isMutatingLike else { return }
        let previous = likeState
        let target = previous.toggled()
        isMutatingLike = true
        Haptics.light()
        if reduceMotion {
            likeState = target
        } else {
            withAnimation(.snappy(duration: 0.2)) { likeState = target }
        }
        Task { @MainActor in
            do { try await dependencies.api.setDynamicLike(dynamicID: display.dynamicID, liked: target.isLiked) } catch
            {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                if reduceMotion {
                    likeState = previous
                } else {
                    withAnimation(.snappy(duration: 0.2)) { likeState = previous }
                }
                showCardNotice("点赞失败，请重试", isWarning: true)
            }
            isMutatingLike = false
        }
    }
    private func showCardNotice(_ message: String, isWarning: Bool) {
        AccessibilityNotification.Announcement(message).post()
        cardNoticeTask?.cancel()
        cardNoticeIsWarning = isWarning
        if reduceMotion {
            cardNoticeMessage = message
        } else {
            withAnimation(.snappy(duration: 0.18)) { cardNoticeMessage = message }
        }
        let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        let duration = DynamicActionBarAccessibilityPolicy.noticeDurationSeconds(
            isAssistiveTechnologyRunning: isAssistive)
        cardNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            dismissCardNotice()
        }
    }
    private func dismissCardNotice() {
        cardNoticeTask?.cancel()
        cardNoticeTask = nil
        if reduceMotion {
            cardNoticeMessage = nil
        } else {
            withAnimation(.snappy(duration: 0.16)) { cardNoticeMessage = nil }
        }
    }
}
