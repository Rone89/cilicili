import Combine
import SwiftUI

@MainActor final class DynamicWaterfallLayoutPlanner: ObservableObject {
    private var assignedColumnByID: [String: Int] = [:]
    private var columnHeights: [CGFloat] = []
    private var lastColumnCount = 0
    private var lastCardWidth: CGFloat = 0
    private var lastFirstItemID: String?
    private var lastDynamicTypeSize: DynamicTypeSize = .large
    private var cachedCellBuckets: [[DynamicFeedCellModel]] = []
    private var cachedCellCount = -1
    private var cachedLastItemID: String?
    private var cachedRowSpacing: CGFloat = -1
    func columns(
        for items: [DynamicFeedItem], columnCount: Int, cardWidth: CGFloat, rowSpacing: CGFloat = 10,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> [[DynamicFeedItem]] {
        buildColumns(
            entries: items, columnCount: columnCount, cardWidth: cardWidth, rowSpacing: rowSpacing,
            dynamicTypeSize: dynamicTypeSize, id: \.id,
            height: { Self.estimatedCardHeight(for: $0, cardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize) })
    }
    func columns(
        for cells: [DynamicFeedCellModel], columnCount: Int, cardWidth: CGFloat, rowSpacing: CGFloat = 10,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> [[DynamicFeedCellModel]] {
        let count = max(1, columnCount)
        let firstID = cells.first?.id
        let lastID = cells.last?.id
        if !cells.isEmpty, cells.count == cachedCellCount, lastColumnCount == count,
            lastDynamicTypeSize == dynamicTypeSize, abs(lastCardWidth - cardWidth) <= 0.5,
            cachedRowSpacing == rowSpacing, lastFirstItemID == firstID, cachedLastItemID == lastID,
            cachedCellBuckets.count == count
        {
            return cachedCellBuckets
        }
        let buckets = buildColumns(
            entries: cells, columnCount: count, cardWidth: cardWidth, rowSpacing: rowSpacing,
            dynamicTypeSize: dynamicTypeSize, id: \.id,
            height: {
                Self.estimatedCardHeight(
                    for: $0.item, display: $0.display, cardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize)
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
        dynamicTypeSize: DynamicTypeSize, id: (Entry) -> String, height: (Entry) -> CGFloat
    ) -> [[Entry]] {
        let count = max(1, columnCount)
        guard !entries.isEmpty else {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: nil, dynamicTypeSize: dynamicTypeSize)
            return Array(repeating: [], count: count)
        }
        let firstID = entries.first.map(id)
        if lastColumnCount != count || lastDynamicTypeSize != dynamicTypeSize || abs(lastCardWidth - cardWidth) > 2
            || (lastFirstItemID != nil && lastFirstItemID != firstID) || entries.count < assignedColumnByID.count
        {
            reset(columnCount: count, cardWidth: cardWidth, firstItemID: firstID, dynamicTypeSize: dynamicTypeSize)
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
        columnCount: Int, cardWidth: CGFloat, firstItemID: String?, dynamicTypeSize: DynamicTypeSize = .large
    ) {
        assignedColumnByID.removeAll(keepingCapacity: true)
        columnHeights = Array(repeating: 0, count: columnCount)
        lastColumnCount = columnCount
        lastDynamicTypeSize = dynamicTypeSize
        lastCardWidth = cardWidth
        lastFirstItemID = firstItemID
        cachedCellBuckets = []
        cachedCellCount = -1
        cachedLastItemID = nil
        cachedRowSpacing = -1
    }
    static func visualAspectRatio(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> CGFloat? {
        if let firstImage = primaryImageItem(for: item, display: display) {
            if let size = firstImage.originalPixelSize, size.height > 0 {
                return min(max(size.width / size.height, 0.72), 1.42)
            }
            return 0.85
        }
        if display.video != nil || display.pgc != nil || display.live != nil || display.paidVideo != nil { return 1.55 }
        if item.article?.cover != nil || item.opusArticle?.cover != nil { return 1.33 }
        if let original = item.original,
            original.archive?.cover != nil || original.live?.cover != nil
                || original.modules?.moduleDynamic?.major?.article?.cover != nil
        {
            return 1.55
        }
        return nil
    }
    static func primaryImageItem(for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel) -> DynamicImageItem? {
        display.imageItems.first ?? item.original?.imageItems.first(where: { $0.normalizedURL != nil })
    }
    static func estimatedCardHeight(
        for item: DynamicFeedItem, cardWidth: CGFloat, dynamicTypeSize: DynamicTypeSize = .large
    ) -> CGFloat {
        estimatedCardHeight(
            for: item, display: DynamicFeedCardDisplayModel(item: item), cardWidth: cardWidth,
            dynamicTypeSize: dynamicTypeSize)
    }
    static func estimatedCardHeight(
        for item: DynamicFeedItem, display: DynamicFeedCardDisplayModel, cardWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> CGFloat {
        let safeWidth = max(cardWidth, 140)
        let headline = headlineText(for: item, display: display)
        let titleHeight = DynamicGridCardMetrics.headlineLineAreaHeight(for: dynamicTypeSize)
        let footerHeight =
            DynamicGridCardMetrics.titleToMetadataSpacing + DynamicGridCardMetrics.metadataRowHeight(for: dynamicTypeSize)
            + DynamicGridCardMetrics.contentInset
        if let ratio = visualAspectRatio(for: item, display: display), ratio > 0 {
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
        let candidates: [String?] = [
            display.video?.title, display.pgc?.title, display.live?.title, display.paidContent?.title,
            item.article?.title ?? item.opusArticle?.title, display.topLevelDisplayText,
            item.original.flatMap { DynamicTextSegment.displayText(from: $0.textSegments) },
            item.original?.archive?.title,
        ]
        for candidate in candidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return ""
    }
}

enum DynamicGridCardMetrics {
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
        return ceil(max(authorHeight, countHeight) + 8)
    }
    static func mediaHeight(forCardWidth cardWidth: CGFloat) -> CGFloat {
        (max(cardWidth, 1) / videoAspectRatio).rounded()
    }
    static func textOnlyBodyHeight(forCardWidth cardWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        mediaHeight(forCardWidth: cardWidth) + coverToTitleSpacing + headlineLineAreaHeight(for: dynamicTypeSize)
    }
}

struct DynamicWaterfallFeedView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
            rowSpacing: DynamicGridCardMetrics.rowSpacing, dynamicTypeSize: dynamicTypeSize)
        HStack(alignment: .top, spacing: DynamicGridCardMetrics.columnSpacing) {
            ForEach(0..<columns.count, id: \.self) { columnIndex in
                LazyVStack(spacing: DynamicGridCardMetrics.rowSpacing) {
                    ForEach(columns[columnIndex]) { cell in
                        DynamicWaterfallCard(item: cell.item, display: cell.display, api: api, cardWidth: cardWidth)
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
                    item: cell.item, display: cell.display, api: api, cardWidth: cardWidth, uniformVideoCardHeight: true
                ).dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id) {
                    await viewModel.loadMoreIfNeeded(current: cell.item)
                }
            }
        }.padding(.top, 8).accessibilityIdentifier("dynamic.feed.uniformGrid")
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
            if !isDrawPhoto && abs(aspectRatio - (16.0 / 9.0)) < 0.12 {
                normalized.biliCoverThumbnailURL(width: bucket, height: Int((Double(bucket) * 9.0 / 16.0).rounded()))
            } else { normalized.biliImageThumbnailURL(maxSide: bucket) }
        let resolvedURL = URL(string: thumbnailString) ?? fallbackURL
        return DynamicWaterfallCoverRequest(
            url: resolvedURL, fallbackURL: resolvedURL == fallbackURL ? nil : fallbackURL, targetPixelSize: bucket)
    }
}

private struct DynamicWaterfallCard: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
        item: DynamicFeedItem, display: DynamicFeedCardDisplayModel? = nil, api: BiliAPIClient, cardWidth: CGFloat,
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
        let aspectRatio =
            uniformVideoCardHeight
            ? (coverSource != nil ? DynamicGridCardMetrics.videoAspectRatio : nil)
            : DynamicWaterfallLayoutPlanner.visualAspectRatio(for: item, display: resolvedDisplay)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openCardDestination) {
                VStack(alignment: .leading, spacing: 0) {
                    mediaHeader
                    if coverRequest != nil, uniformVideoCardHeight || !headline.isEmpty { coveredHeadline }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            footerRow.padding(.horizontal, DynamicGridCardMetrics.contentInset).padding(
                .top, DynamicGridCardMetrics.titleToMetadataSpacing
            ).padding(.bottom, DynamicGridCardMetrics.contentInset)
        }.frame(width: cardWidth, alignment: .leading).videoCardBorderedSurface(
            cornerRadius: cardCornerRadius, showsShadow: false, usesGroupedSurface: true
        ).accessibilityElement(children: .contain).accessibilityIdentifier(
            uniformVideoCardHeight
                ? "dynamic.uniformGrid.card.\(display.dynamicID)" : "dynamic.waterfall.card.\(display.dynamicID)")
    }
    @ViewBuilder private var mediaHeader: some View {
        if let coverRequest, let ratio = resolvedMediaAspectRatio, ratio > 0 {
            let mediaHeight = (cardWidth / ratio).rounded()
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
                    Text(badge).appTypography(.badge, fallback: .caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(
                            Capsule().fill(display.live != nil ? appTintColor.opacity(0.90) : Color.black.opacity(0.55))
                        ).padding(7)
                }
            }.overlay(alignment: .bottomTrailing) {
                if let duration = bottomRightDurationText {
                    Text(duration).appTypography(.badge, fallback: .caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2.5).background(
                            Capsule().fill(Color.black.opacity(0.62))
                        ).padding(7)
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
                ? DynamicGridCardMetrics.textOnlyBodyHeight(forCardWidth: cardWidth, dynamicTypeSize: dynamicTypeSize)
                : nil, alignment: .topLeading
        ).clipped().background(Color(.tertiarySystemFill).opacity(0.4))
    }
    private var footerRow: some View {
        let targetHeight = max(DynamicGridCardMetrics.metadataRowHeight(for: dynamicTypeSize), 36)
        return HStack(spacing: 8) {
            Button {
                if let owner = display.authorOwner { openVideoOwnerRouteAction?(owner) }
            } label: {
                HStack(spacing: DynamicGridCardMetrics.metadataItemSpacing) {
                    BilibiliUPBadge(size: DynamicGridCardMetrics.authorBadgeSize, color: CommentPalette.secondaryMeta)
                    Text(display.authorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                        .foregroundStyle(CommentPalette.authorName).lineLimit(1)
                }.frame(minHeight: targetHeight, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(display.authorOwner == nil)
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
                }.padding(.horizontal, 4).frame(minWidth: 36, minHeight: targetHeight, alignment: .trailing)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(isMutatingLike)
                .accessibilityLabel(likeState.isLiked ? "取消点赞" : "点赞")
                .accessibilityValue(likeState.likeCount > 0 ? "\(likeState.likeCount) 赞" : "")
                .accessibilityAddTraits(likeState.isLiked ? .isSelected : [])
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
            Haptics.medium()
            return
        }
        guard !isMutatingLike else { return }
        let previous = likeState
        let target = previous.toggled()
        isMutatingLike = true
        Haptics.light()
        withAnimation(.snappy(duration: 0.2)) { likeState = target }
        Task { @MainActor in
            do { try await dependencies.api.setDynamicLike(dynamicID: display.dynamicID, liked: target.isLiked) } catch
            {
                Haptics.medium()
                withAnimation(.snappy(duration: 0.2)) { likeState = previous }
            }
            isMutatingLike = false
        }
    }
}
