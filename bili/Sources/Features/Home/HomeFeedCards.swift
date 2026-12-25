import Foundation
import SwiftUI
import UIKit

struct HomeVideoCellModel: Identifiable, Equatable {
    let id: String
    let index: Int
    let video: VideoItem
    let display: VideoCardDisplayModel
    init(video: VideoItem, index: Int) {
        self.id = video.id
        self.index = index
        self.video = video
        self.display = VideoCardDisplayModel(video: video)
    }
}

nonisolated struct HomeVideoCellSignature: Equatable {
    let bvid, title: String
    let pic: String?
    let duration, pubdate, ownerID: Int?
    let ownerName, ownerFace: String?
    let view, width, height, rotate: Int?
    let recommendReason: String?
    let recommendationFeedback: HomeRecommendationFeedbackMetadata?
    init(video: VideoItem) {
        bvid = video.bvid
        title = video.title
        pic = video.pic
        duration = video.duration
        pubdate = video.pubdate
        ownerID = video.owner?.mid
        ownerName = video.owner?.name
        ownerFace = video.owner?.face
        view = video.stat?.view
        width = video.dimension?.width
        height = video.dimension?.height
        rotate = video.dimension?.rotate
        recommendReason = video.recommendReason
        recommendationFeedback = video.recommendationFeedback
    }
}

struct HomeVideoCellCacheEntry {
    let signature: HomeVideoCellSignature
    let cell: HomeVideoCellModel
}

struct HomeFeedCellStore {
    private var cache: [String: HomeVideoCellCacheEntry] = [:]
    private var lastCells: [HomeVideoCellModel] = []
    mutating func update(with videos: [VideoItem]) -> [HomeVideoCellModel] {
        if videos.isEmpty {
            cache.removeAll(keepingCapacity: false)
            lastCells.removeAll(keepingCapacity: false)
            return []
        }
        // Fast O(Δ) path for pure append (loadMore) when prefix matches existing cells verbatim.
        let existingCount = lastCells.count
        if existingCount > 0, videos.count >= existingCount,
            lastCells[0].id == videos[0].id,
            lastCells[existingCount - 1].id == videos[existingCount - 1].id
        {
            var prefixMatches = true
            for index in 0..<existingCount {
                if lastCells[index].id != videos[index].id
                    || HomeVideoCellSignature(video: lastCells[index].video)
                        != HomeVideoCellSignature(video: videos[index])
                {
                    prefixMatches = false
                    break
                }
            }
            if prefixMatches {
                if videos.count == existingCount {
                    return lastCells
                }
                var extended = lastCells
                extended.reserveCapacity(videos.count)
                for index in existingCount..<videos.count {
                    let video = videos[index]
                    let signature = HomeVideoCellSignature(video: video)
                    let cell = HomeVideoCellModel(video: video, index: index)
                    cache[video.id] = HomeVideoCellCacheEntry(signature: signature, cell: cell)
                    extended.append(cell)
                }
                lastCells = extended
                return extended
            }
        }
        var nextCache = [String: HomeVideoCellCacheEntry](minimumCapacity: videos.count)
        let cells = videos.enumerated().map { index, video in
            let signature = HomeVideoCellSignature(video: video)
            if let cached = cache[video.id], cached.signature == signature, cached.cell.index == index {
                nextCache[video.id] = cached
                return cached.cell
            }
            let cell = HomeVideoCellModel(video: video, index: index)
            nextCache[video.id] = HomeVideoCellCacheEntry(signature: signature, cell: cell)
            return cell
        }
        cache = nextCache
        lastCells = cells
        return cells
    }
}

nonisolated enum HomeSingleColumnTitlePolicy {
    static let defaultLineLimit: Int = 2
}

nonisolated enum HomeFeedMarkerAndPaginationPolicy {
    static let keepsDoubleColumnGridCard = true
    static let doubleColumnCardTitle = "上次看到这里"
    static let doubleColumnCardSubtitle = "轻点获取新推荐"
    static let retryFooterMinimumHeight: CGFloat = 44

    static func stacksSingleColumnMarkerText(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
}

@MainActor private enum HomeVideoActivitySharePresenter {
    static func present(url: URL, title: String) {
        guard let root = UIApplication.shared.playbackDetailForegroundKeyWindow?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        let items: [Any] = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [url] : [title, url]
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }
}

nonisolated enum HomeVideoCardContextMenuPolicy {
    static func previewCornerRadius(for mode: HomeFeedLayout) -> CGFloat {
        switch mode {
        case .borderedSingleColumn: 20
        case .singleColumn, .borderedDoubleColumn: 16
        case .doubleColumn: 15
        }
    }

    static func normalizedBVID(for video: VideoItem) -> String? {
        let trimmed = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("BV") ? trimmed : nil
    }

    static func shareURL(for video: VideoItem) -> URL? {
        if let bvid = normalizedBVID(for: video) {
            return URL(string: "https://www.bilibili.com/video/\(bvid)")
        }
        if let aid = video.aid, aid > 0 {
            return URL(string: "https://www.bilibili.com/video/av\(aid)")
        }
        return nil
    }

    static func hasAnyMenuAction(
        for video: VideoItem, cardMenuActions: HomeVideoCardMenuActions?,
        recommendationFeedback: HomeRecommendationFeedbackActions?
    ) -> Bool {
        if let cardMenuActions {
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 { return true }
            if (video.owner?.mid ?? 0) > 0 { return true }
            if shareURL(for: video) != nil || normalizedBVID(for: video) != nil { return true }
            if cardMenuActions.localNegativeFeedback != nil { return true }
        }
        if let recommendationFeedback {
            if (video.owner?.mid ?? 0) > 0 { return true }
            if recommendationFeedback.canSubmit, video.recommendationFeedback?.hasReasons == true { return true }
        }
        return false
    }
}

struct HomeVideoCardLocalFeedbackActions {
    let dislikeVideo: (VideoItem) -> Void
    var reduceRegionTitle: ((VideoItem) -> String?)? = nil
    var reduceRegion: ((VideoItem) -> Void)? = nil
    var blockOwnerLocally: ((VideoOwner) -> Void)? = nil
    var explainRecommendation: ((VideoItem) -> Void)? = nil
}

struct HomeVideoCardMenuActions {
    let canAddWatchLater: Bool
    let addToWatchLater: (VideoItem) async -> Void
    let openOwnerSpace: (VideoOwner) -> Void
    let onCopyText: (String, String) -> Void
    var onShareVideo: ((URL, String) -> Void)? = nil
    var localNegativeFeedback: HomeVideoCardLocalFeedbackActions? = nil
}

struct HomeFeedContentActions {
    let onVideoSelect: ((VideoItem) -> Void)?
    let onVideoTap: (VideoItem) -> Void
    let onVideoPress: (VideoItem) -> Void
    let onCardAppear: (VideoItem, Int) -> Void
    let onCardDisappear: (VideoItem) -> Void
    let onLoadMore: (VideoItem) async -> Void
    var onRetryLoadMore: () async -> Void = {}
    let onRefreshFromLastSeenMarker: () async -> Void
    var cardMenuActions: HomeVideoCardMenuActions? = nil
    var recommendationFeedback: HomeRecommendationFeedbackActions? = nil
}

struct PressPreloadButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onPress: () -> Void
    var onRelease: (() -> Void)? = nil
    init(onPress: @escaping () -> Void, onRelease: (() -> Void)? = nil) {
        self.onPress = onPress
        self.onRelease = onRelease
    }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.94 : 1).scaleEffect(
            (!reduceMotion && configuration.isPressed) ? 0.985 : 1
        ).animation(reduceMotion ? nil : .smooth(duration: 0.12), value: configuration.isPressed).onChange(
            of: configuration.isPressed
        ) { wasPressed, isPressed in
            if isPressed {
                onPress()
            } else if wasPressed {
                onRelease?()
            }
        }
    }
}

extension View {
    @ViewBuilder func homeLoadMoreTask(if shouldAttachTask: Bool, id: String, action: @escaping () async -> Void)
        -> some View
    { if shouldAttachTask { task(id: id) { await action() } } else { self } }
    fileprivate func homeFeedCardLifecycle(
        cell: HomeVideoCellModel, isLoadMoreTrigger: Bool, actions: HomeFeedContentActions
    ) -> some View {
        onAppear { actions.onCardAppear(cell.video, cell.index) }.onDisappear { actions.onCardDisappear(cell.video) }
            .homeLoadMoreTask(if: isLoadMoreTrigger, id: cell.id) {
                await actions.onLoadMore(cell.video)
            }
    }
}

enum HomeFeedPaginationSentinel {
    static func triggerIDs(in cells: [HomeVideoCellModel], window: Int = HomeViewModel.paginationPrefetchWindow)
        -> Set<String>
    {
        guard let last = cells.last else { return [] }
        let safeWindow = max(1, window)
        let sentinel = cells[max(0, cells.count - safeWindow)]
        return sentinel.id == last.id ? [last.id] : [sentinel.id, last.id]
    }
}

struct HomeFeedContentSection: View {
    let metrics: HomeFeedLayoutMetrics
    let cells: [HomeVideoCellModel]
    let lastSeenMarkerIndex: Int?
    let isLoadingMore: Bool
    var loadMoreErrorMessage: String? = nil
    let actions: HomeFeedContentActions
    var viewportHeight: CGFloat? = nil
    private var loadMoreTriggerCellIDs: Set<String> {
        HomeFeedPaginationSentinel.triggerIDs(in: cells, window: HomeViewModel.paginationPrefetchWindow)
    }
    private var visibleLastSeenMarkerIndex: Int? {
        guard let lastSeenMarkerIndex, lastSeenMarkerIndex > 0, lastSeenMarkerIndex < cells.count else { return nil }
        return lastSeenMarkerIndex
    }
    var body: some View {
        if cells.isEmpty {
            HomeFeedSkeletonSection(metrics: metrics, viewportHeight: viewportHeight)
        } else if metrics.mode.isDoubleColumn {
            let triggerIDs = loadMoreTriggerCellIDs
            LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                ForEach(cells) { cell in
                    if visibleLastSeenMarkerIndex == cell.index {
                        HomeFeedLastSeenMarkerCard(metrics: metrics, action: actions.onRefreshFromLastSeenMarker)
                    }
                    HomeFeedDoubleColumnCard(
                        metrics: metrics, cell: cell, isLoadMoreTrigger: triggerIDs.contains(cell.id), actions: actions
                    ).equatable()
                }
                if isLoadingMore {
                    InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 8).gridCellColumns(
                        metrics.feedColumns.count)
                } else if let loadMoreErrorMessage {
                    HomeFeedLoadMoreRetryFooter(
                        errorMessage: loadMoreErrorMessage, action: actions.onRetryLoadMore
                    ).gridCellColumns(metrics.feedColumns.count)
                }
            }.id(metrics.feedColumns.count).adaptiveCenteredFeedContainer(
                maxWidth: metrics.maxContentWidth, horizontalInset: metrics.feedHorizontalPadding)
        } else {
            singleColumnBody
        }
    }
    private var singleColumnBody: some View {
        Group {
            if metrics.singleColumnColumns.count > 1 {
                if let markerIndex = visibleLastSeenMarkerIndex,
                    let splitOffset = cells.firstIndex(where: { $0.index == markerIndex })
                {
                    let before = Array(cells.prefix(splitOffset))
                    let after = Array(cells.dropFirst(splitOffset))
                    LazyVStack(spacing: metrics.singleColumnGridSpacing) {
                        if !before.isEmpty { singleColumnGrid(cells: before, includesLoadingMore: false) }
                        HomeFeedLastSeenMarkerCard(metrics: metrics, action: actions.onRefreshFromLastSeenMarker)
                        if !after.isEmpty || isLoadingMore {
                            singleColumnGrid(cells: after, includesLoadingMore: isLoadingMore)
                        }
                    }
                } else {
                    singleColumnGrid(cells: cells, includesLoadingMore: isLoadingMore)
                }
            } else {
                let triggerIDs = loadMoreTriggerCellIDs
                LazyVStack(spacing: 0) {
                    ForEach(cells) { cell in
                        if visibleLastSeenMarkerIndex == cell.index {
                            HomeFeedLastSeenMarkerCard(metrics: metrics, action: actions.onRefreshFromLastSeenMarker)
                                .padding(.vertical, metrics.mode == .borderedSingleColumn ? 6 : 8)
                        }
                        HomeFeedSingleColumnCard(
                            metrics: metrics, cell: cell, isFirstCell: cell.id == cells.first?.id,
                            isLoadMoreTrigger: triggerIDs.contains(cell.id), actions: actions
                        ).equatable()
                    }
                    if isLoadingMore {
                        InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 8)
                    } else if let loadMoreErrorMessage {
                        HomeFeedLoadMoreRetryFooter(
                            errorMessage: loadMoreErrorMessage, action: actions.onRetryLoadMore)
                    }
                }
            }
        }.adaptiveCenteredFeedContainer(
            maxWidth: metrics.maxContentWidth, horizontalInset: metrics.singleColumnHorizontalPadding
        ).padding(.top, 0).padding(.bottom, 18)
    }
    private func singleColumnGrid(cells gridCells: [HomeVideoCellModel], includesLoadingMore: Bool) -> some View {
        let triggerIDs = loadMoreTriggerCellIDs
        return LazyVGrid(columns: metrics.singleColumnColumns, alignment: .leading, spacing: metrics.singleColumnGridSpacing) {
            ForEach(gridCells) { cell in
                HomeFeedSingleColumnCard(
                    metrics: metrics, cell: cell, isFirstCell: cell.id == cells.first?.id,
                    isLoadMoreTrigger: triggerIDs.contains(cell.id), actions: actions
                ).equatable()
            }
            if includesLoadingMore {
                InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 8).gridCellColumns(
                    metrics.singleColumnColumns.count)
            } else if let loadMoreErrorMessage {
                HomeFeedLoadMoreRetryFooter(
                    errorMessage: loadMoreErrorMessage, action: actions.onRetryLoadMore
                ).gridCellColumns(metrics.singleColumnColumns.count)
            }
        }
    }
}

private struct HomeFeedSingleColumnCard: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let cell: HomeVideoCellModel
    let isFirstCell: Bool
    let isLoadMoreTrigger: Bool
    let actions: HomeFeedContentActions
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.metrics == rhs.metrics && lhs.cell == rhs.cell && lhs.isFirstCell == rhs.isFirstCell
            && lhs.isLoadMoreTrigger == rhs.isLoadMoreTrigger
            && lhs.actions.cardMenuActions?.canAddWatchLater == rhs.actions.cardMenuActions?.canAddWatchLater
            && lhs.actions.recommendationFeedback?.isBusy == rhs.actions.recommendationFeedback?.isBusy
    }
    var body: some View {
        HomeFeedVideoCardButton(metrics: metrics, video: cell.video, display: cell.display, actions: actions).padding(
            .top, metrics.mode == .borderedSingleColumn ? 6 : (isFirstCell ? 0 : 9)
        ).padding(.bottom, metrics.mode == .borderedSingleColumn ? 6 : 14).homeFeedCardLifecycle(
            cell: cell, isLoadMoreTrigger: isLoadMoreTrigger, actions: actions)
    }
}

private struct HomeFeedDoubleColumnCard: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let cell: HomeVideoCellModel
    let isLoadMoreTrigger: Bool
    let actions: HomeFeedContentActions
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.metrics == rhs.metrics && lhs.cell == rhs.cell
            && lhs.isLoadMoreTrigger == rhs.isLoadMoreTrigger
            && lhs.actions.cardMenuActions?.canAddWatchLater == rhs.actions.cardMenuActions?.canAddWatchLater
            && lhs.actions.recommendationFeedback?.isBusy == rhs.actions.recommendationFeedback?.isBusy
    }
    var body: some View {
        HomeFeedVideoCardButton(metrics: metrics, video: cell.video, display: cell.display, actions: actions)
            .homeFeedCardLifecycle(cell: cell, isLoadMoreTrigger: isLoadMoreTrigger, actions: actions)
    }
}

struct HomeFeedVideoCardButton: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let video: VideoItem
    let display: VideoCardDisplayModel
    let actions: HomeFeedContentActions
    var showsRecommendReason = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.metrics == rhs.metrics && lhs.video == rhs.video && lhs.display == rhs.display
            && lhs.showsRecommendReason == rhs.showsRecommendReason
            && lhs.actions.cardMenuActions?.canAddWatchLater == rhs.actions.cardMenuActions?.canAddWatchLater
            && lhs.actions.recommendationFeedback?.canSubmit == rhs.actions.recommendationFeedback?.canSubmit
            && lhs.actions.recommendationFeedback?.canSynchronizeBlock
                == rhs.actions.recommendationFeedback?.canSynchronizeBlock
            && lhs.actions.recommendationFeedback?.isBusy == rhs.actions.recommendationFeedback?.isBusy
    }
    var body: some View {
        cardButton.modifier(
            HomeRecommendationFeedbackMenu(
                video: video, metrics: metrics, cardMenuActions: actions.cardMenuActions,
                actions: actions.recommendationFeedback,
                onTap: { (actions.onVideoSelect ?? actions.onVideoTap)(video) },
                onPress: { actions.onVideoPress(video) }))
    }
    @ViewBuilder private var cardButton: some View {
        if let onVideoSelect = actions.onVideoSelect {
            Button {
                onVideoSelect(video)
            } label: {
                HomeFeedVideoCardLabel(metrics: metrics, display: display, showsRecommendReason: showsRecommendReason)
            }.buttonStyle(
                PressPreloadButtonStyle(
                    onPress: { actions.onVideoPress(video) },
                    onRelease: { VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: video.bvid) }))
        } else {
            Button {
                actions.onVideoTap(video)
            } label: {
                HomeFeedVideoCardLabel(metrics: metrics, display: display, showsRecommendReason: showsRecommendReason)
            }.buttonStyle(
                PressPreloadButtonStyle(
                    onPress: { actions.onVideoPress(video) },
                    onRelease: { VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: video.bvid) }))
        }
    }
}

struct HomeFeedVideoCardLabel: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let display: VideoCardDisplayModel
    var showsAuthorIdentity = true
    var usesGenericAuthorIcon = true
    var showsRecommendReason = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.metrics == rhs.metrics && lhs.display == rhs.display && lhs.showsAuthorIdentity == rhs.showsAuthorIdentity
            && lhs.usesGenericAuthorIcon == rhs.usesGenericAuthorIcon
            && lhs.showsRecommendReason == rhs.showsRecommendReason
    }
    var body: some View {
        switch metrics.mode {
        case .singleColumn:
            YouTubeStyleVideoFeedCardView(
                display: display, usesGenericAuthorIcon: usesGenericAuthorIcon, placesViewAndPublishTimeTrailing: true,
                fixedCoverAspectRatio: metrics.coverAspectRatio.ratio,
                fixedCoverSize: metrics.singleColumnFixedCoverSize, coverMaximumPixelLength: 720,
                usesHomeTypography: true, titleLineLimit: HomeSingleColumnTitlePolicy.defaultLineLimit,
                usesLightweightCoverDuration: true
            ).equatable()
        case .borderedSingleColumn:
            VideoCardBorderedCompactBody(
                display: display,
                coverSize: metrics.borderedSingleColumnCoverSize ?? metrics.coverAspectRatio.compactRowCoverSize,
                usesGenericAuthorIcon: usesGenericAuthorIcon, showsRecommendReason: showsRecommendReason,
                usesHomeTypography: true,
                usesLightweightCoverDuration: true
            ).equatable()
        case .doubleColumn:
            VideoCardView(
                display: display, showsPublishTimeInAuthorRow: true, showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon, surfaceStyle: .blended,
                coverAspectRatio: metrics.coverAspectRatio.ratio, fixedCoverSize: metrics.doubleColumnFixedCoverSize,
                coverMaximumPixelLength: 480, usesLightweightCoverDuration: true,
                showsRecommendReason: showsRecommendReason
            ).equatable()
        case .borderedDoubleColumn:
            VideoCardView(
                display: display, showsPublishTimeInAuthorRow: true, showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon, surfaceStyle: .bordered,
                coverAspectRatio: metrics.coverAspectRatio.ratio, fixedCoverSize: metrics.doubleColumnFixedCoverSize,
                coverMaximumPixelLength: 480, usesLightweightCoverDuration: true,
                showsRecommendReason: showsRecommendReason
            ).equatable()
        }
    }
}

struct HomeFeedSkeletonSection: View {
    let metrics: HomeFeedLayoutMetrics
    var viewportHeight: CGFloat? = nil
    var body: some View {
        let coverRatio = metrics.coverAspectRatio.ratio
        let singleStyle: VideoFeedSkeletonCard.Style =
            metrics.mode == .borderedSingleColumn
            ? .borderedSingleColumn(
                coverSize: metrics.borderedSingleColumnCoverSize ?? metrics.coverAspectRatio.compactRowCoverSize)
            : .singleColumn
        SkeletonLoadingContainer {
            if metrics.mode.isDoubleColumn {
                LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                    ForEach(0..<itemCount, id: \.self) { _ in
                        VideoFeedSkeletonCard(style: .grid, coverAspectRatio: coverRatio)
                    }
                }.adaptiveCenteredFeedContainer(
                    maxWidth: metrics.maxContentWidth, horizontalInset: metrics.feedHorizontalPadding)
            } else {
                Group {
                    if metrics.singleColumnColumns.count > 1 {
                        LazyVGrid(columns: metrics.singleColumnColumns, spacing: metrics.singleColumnGridSpacing) {
                            ForEach(0..<itemCount, id: \.self) { _ in
                                VideoFeedSkeletonCard(style: singleStyle, coverAspectRatio: coverRatio)
                            }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<itemCount, id: \.self) { _ in
                                VideoFeedSkeletonCard(style: singleStyle, coverAspectRatio: coverRatio)
                            }
                        }
                    }
                }.adaptiveCenteredFeedContainer(
                    maxWidth: metrics.maxContentWidth, horizontalInset: metrics.singleColumnHorizontalPadding)
            }
        }.allowsHitTesting(false)
    }
    private var itemCount: Int {
        let columns =
            metrics.mode.isDoubleColumn
            ? max(metrics.doubleColumns.count, 1) : max(metrics.singleColumnColumns.count, 1)
        guard let viewportHeight else {
            return metrics.mode.isDoubleColumn ? max(6, columns * 3) : (metrics.mode == .borderedSingleColumn ? 5 : 3)
        }
        let rowHeight: CGFloat
        let fallbackCount: Int
        if metrics.mode.isDoubleColumn {
            rowHeight = (metrics.doubleColumnFixedCoverSize?.height ?? 0) + 62
            fallbackCount = columns * 6
        } else if metrics.mode == .borderedSingleColumn {
            rowHeight =
                max((metrics.borderedSingleColumnCoverSize?.height ?? metrics.coverAspectRatio.compactRowCoverSize.height) + 20, 108)
                + 12
            fallbackCount = columns * 5
        } else {
            rowHeight = (metrics.singleColumnFixedCoverSize?.height ?? 0) + 65
            fallbackCount = columns * 3
        }
        guard viewportHeight > 0, metrics.singleColumnFixedCoverSize != nil else { return fallbackCount }
        let rows = Int(ceil((viewportHeight + metrics.feedSpacing) / (rowHeight + metrics.feedSpacing))) + 1
        return rows * columns
    }
}

private struct HomeLastSeenMarkerButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.88 : 1)
            .scaleEffect((!reduceMotion && configuration.isPressed) ? 0.98 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: configuration.isPressed)
    }
}

private struct HomeFeedLoadMoreRetryFooter: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let errorMessage: String
    let action: () async -> Void
    var body: some View {
        Button {
            Haptics.light()
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange).accessibilityHidden(true)
                Text("更多内容加载失败，点按重试").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(2).multilineTextAlignment(.center)
                Image(systemName: "arrow.clockwise").font(.caption.weight(.bold)).foregroundStyle(appTintColor)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: HomeFeedMarkerAndPaginationPolicy.retryFooterMinimumHeight)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule()).overlay {
                    Capsule().strokeBorder(
                        Color(.separator).opacity(colorSchemeContrast == .increased ? 0.5 : 0.22),
                        lineWidth: colorSchemeContrast == .increased ? 1 : 0.5)
                }.contentShape(Capsule())
        }.buttonStyle(HomeLastSeenMarkerButtonStyle()).padding(.vertical, 10)
            .accessibilityLabel("更多内容加载失败，点按重试").accessibilityHint(errorMessage)
            .accessibilityIdentifier("home.feed.loadMoreRetry")
            .onAppear { AccessibilityNotification.Announcement("更多内容加载失败，可点按底部按钮重试").post() }
    }
}

struct HomeFeedLastSeenMarkerCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let metrics: HomeFeedLayoutMetrics
    let action: () async -> Void
    var body: some View {
        Button {
            Haptics.light()
            Task { await action() }
        } label: {
            switch metrics.mode {
            case .singleColumn, .borderedSingleColumn:
                singleColumnPillLabel(usesSystemSecondaryFill: metrics.mode == .singleColumn)
            case .doubleColumn:
                VStack(alignment: .leading, spacing: 8) {
                    coverArtwork(
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous),
                        aspectRatio: metrics.coverAspectRatio.ratio
                    )
                        .videoCoverSurface(cornerRadius: 15, shadowLevel: .control)
                    doubleColumnTextStack.padding(.horizontal, 2)
                }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
            case .borderedDoubleColumn:
                VStack(alignment: .leading, spacing: 8) {
                    coverArtwork(
                        in: UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16, style: .continuous),
                        aspectRatio: metrics.coverAspectRatio.ratio
                    ).videoCardBorderedCover(cornerRadius: 16)
                    doubleColumnTextStack.padding(.horizontal, 10).padding(.bottom, 10)
                }.videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true).frame(
                    maxWidth: .infinity, alignment: .topLeading
                ).contentShape(Rectangle())
            }
        }.buttonStyle(HomeLastSeenMarkerButtonStyle()).accessibilityLabel("上次看到这里，轻点获取新推荐")
    }
    private func singleColumnPillLabel(usesSystemSecondaryFill: Bool) -> some View {
        let fill =
            usesSystemSecondaryFill ? Color(.secondarySystemBackground) : Color(.secondarySystemGroupedBackground)
        let stacksText = HomeFeedMarkerAndPaginationPolicy.stacksSingleColumnMarkerText(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return HStack(spacing: 12) {
            if !stacksText { VStack(spacing: 0) { Divider() }.frame(maxWidth: .infinity) }
            Group {
                if stacksText {
                    VStack(spacing: 4) {
                        Text(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle)
                            .foregroundStyle(CommentPalette.secondaryMeta).multilineTextAlignment(.center)
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                            Text(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardSubtitle)
                        }.foregroundStyle(softBadgeTextColor)
                    }.frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 6) {
                        Text(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle)
                            .foregroundStyle(CommentPalette.secondaryMeta)
                        Text("·").foregroundStyle(CommentPalette.tertiaryMeta)
                        HStack(spacing: 3) {
                            Text("轻点刷新")
                            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                                .accessibilityHidden(true)
                        }.foregroundStyle(softBadgeTextColor)
                    }.fixedSize(horizontal: true, vertical: false)
                }
            }.appTypography(.homeCardMeta, fallback: .caption).fontWeight(.medium).padding(.horizontal, 15).padding(
                .vertical, 8
            ).frame(minHeight: 38).background(fill, in: Capsule()).overlay {
                Capsule().strokeBorder(
                    Color(.separator).opacity(colorSchemeContrast == .increased ? 0.5 : 0.22),
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5)
            }
            if !stacksText { VStack(spacing: 0) { Divider() }.frame(maxWidth: .infinity) }
        }.frame(minHeight: 44).frame(maxWidth: .infinity).contentShape(Rectangle())
    }
    private var doubleColumnTextStack: some View {
        VStack(alignment: .leading, spacing: 5) {
            StableVideoTitleText(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle, style: .homeCompact).frame(
                minHeight: StableVideoTitleText.minimumTwoLineHeight(
                    for: .homeCompact, dynamicTypeSize: dynamicTypeSize), alignment: .topLeading
            ).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(softBadgeTextColor).accessibilityHidden(true)
                Text(HomeFeedMarkerAndPaginationPolicy.doubleColumnCardSubtitle)
                    .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(softBadgeTextColor).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func coverArtwork<CoverShape: Shape>(in shape: CoverShape, aspectRatio: CGFloat) -> some View {
        Color.clear.aspectRatio(aspectRatio, contentMode: .fit).overlay {
            ZStack {
                shape.fill(Color(.secondarySystemGroupedBackground))
                shape.fill(
                    LinearGradient(
                        colors: [appTintColor.opacity(0.09), Color(.tertiarySystemFill).opacity(0.45)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(appTintColor.opacity(0.14)).frame(width: 44, height: 44).overlay {
                    Image(systemName: "arrow.clockwise").font(.system(size: 18, weight: .semibold)).foregroundStyle(
                        appTintColor)
                }.overlay {
                    if colorSchemeContrast == .increased {
                        Circle().strokeBorder(appTintColor.opacity(0.65), lineWidth: 1)
                    }
                }
            }
        }.frame(maxWidth: .infinity)
    }
}

struct HomeRecommendationFeedbackActions {
    let canSubmit, canSynchronizeBlock, isBusy: Bool
    let submit: (VideoItem, RecommendationFeedbackKind, RecommendationFeedbackReason) async -> Void
    let block: (VideoOwner, Bool) async -> Void
}

struct HomeRecommendationFeedbackMenu: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let video: VideoItem
    let metrics: HomeFeedLayoutMetrics
    var cardMenuActions: HomeVideoCardMenuActions? = nil
    let actions: HomeRecommendationFeedbackActions?
    let onTap: () -> Void
    let onPress: () -> Void
    @State private var isMenuPresented = false
    @State private var showsBlockConfirmation = false
    @State private var showsFeedbackReasons = false
    func body(content: Content) -> some View {
        if HomeVideoCardContextMenuPolicy.hasAnyMenuAction(
            for: video, cardMenuActions: cardMenuActions, recommendationFeedback: actions)
        {
            content.scaleEffect(isMenuPresented && !reduceMotion ? 0.985 : 1.0).overlay {
                HomeRecommendationMenuInteraction(
                    previewCornerRadius: HomeVideoCardContextMenuPolicy.previewCornerRadius(for: metrics.mode),
                    menu: { nativeMenu() }, onTap: onTap, onPress: onPress,
                    onPresentationChange: { isMenuPresented = $0 }
                ).accessibilityHidden(true)
            }.overlay { if isMenuPresented { selectionHighlight.allowsHitTesting(false).accessibilityHidden(true) } }
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: isMenuPresented)
                .accessibilityElement(children: .combine)
                .accessibilityValue(isMenuPresented ? "菜单已打开" : "").accessibilityActions {
                    if let cardMenuActions {
                        if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                            Button("添加到稍后再看") { Task { await cardMenuActions.addToWatchLater(video) } }
                        }
                        if let owner = video.owner, owner.mid > 0 {
                            Button("查看 UP 主空间") { cardMenuActions.openOwnerSpace(owner) }
                        }
                        if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                            Button("复制视频链接") {
                                cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                            }
                        }
                        if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                            Button("复制 BV 号") {
                                cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                            }
                        }
                        if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                            Button("分享视频") {
                                Haptics.light()
                                if let onShare = cardMenuActions.onShareVideo {
                                    onShare(shareURL, video.title)
                                } else {
                                    HomeVideoActivitySharePresenter.present(url: shareURL, title: video.title)
                                }
                            }
                        }
                        if let localFeedback = cardMenuActions.localNegativeFeedback {
                            if let explain = localFeedback.explainRecommendation {
                                Button("查看推荐依据") { explain(video) }
                            }
                            Button("不感兴趣") { localFeedback.dislikeVideo(video) }
                            if let regionTitle = localFeedback.reduceRegionTitle?(video),
                                let reduceRegion = localFeedback.reduceRegion
                            {
                                Button("减少推荐「\(regionTitle)」分区") { reduceRegion(video) }
                            }
                            if let owner = video.owner, owner.mid > 0,
                                let blockOwner = localFeedback.blockOwnerLocally
                            {
                                Button("仅在本机屏蔽该 UP") { blockOwner(owner) }
                            }
                        }
                    }
                    if let actions {
                        if actions.canSubmit, !actions.isBusy, video.recommendationFeedback?.hasReasons == true {
                            Button("不感兴趣") { showsFeedbackReasons = true }
                        }
                        if (video.owner?.mid ?? 0) > 0, !actions.isBusy {
                            Button("屏蔽该 UP") { showsBlockConfirmation = true }
                        }
                    }
                }.confirmationDialog(blockTitle, isPresented: $showsBlockConfirmation, titleVisibility: .visible) {
                    if let actions, let owner = video.owner {
                        Button("仅在本机屏蔽", role: .destructive) { Task { await actions.block(owner, false) } }
                        if actions.canSynchronizeBlock {
                            Button("拉黑并同步到 Bilibili", role: .destructive) {
                                Task { await actions.block(owner, true) }
                            }
                        }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("之后首页推荐将不再显示该 UP 的内容。")
                }.confirmationDialog("不感兴趣", isPresented: $showsFeedbackReasons, titleVisibility: .visible) {
                    if let actions, let feedback = video.recommendationFeedback {
                        ForEach([RecommendationFeedbackKind.dislike, .feedback], id: \.self) { kind in
                            ForEach(feedback.reasons(for: kind)) { reason in
                                Button(reason.name!) { Task { await actions.submit(video, kind, reason) } }
                            }
                        }
                    }
                    Button("取消", role: .cancel) {}
                }
        } else {
            content
        }
    }
    @ViewBuilder private var selectionHighlight: some View {
        switch metrics.mode {
        case .borderedSingleColumn, .borderedDoubleColumn:
            let radius: CGFloat = metrics.mode == .borderedSingleColumn ? 20 : 16
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(Color.primary.opacity(0.04)).overlay {
                shape.strokeBorder(Color(.label).opacity(0.14), lineWidth: 1)
            }
        case .singleColumn, .doubleColumn:
            let radius: CGFloat = metrics.mode == .singleColumn ? 16 : 15
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            VStack(spacing: 0) {
                shape.fill(Color.primary.opacity(0.05)).overlay {
                    shape.strokeBorder(Color(.label).opacity(0.16), lineWidth: 1)
                }.aspectRatio(16 / 9, contentMode: .fit)
                Spacer(minLength: 0)
            }
        }
    }
    private var blockTitle: String {
        let name = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty || name == "Unknown" || name == "未知用户" ? "屏蔽该 UP？" : "屏蔽「\(name)」？"
    }
    private func nativeMenu() -> UIMenu {
        var sections = [UIMenuElement]()
        if let cardMenuActions {
            var primaryItems = [UIMenuElement]()
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                primaryItems.append(
                    UIAction(title: "添加到稍后再看", image: UIImage(systemName: "clock.badge.plus")) { _ in
                        Task { await cardMenuActions.addToWatchLater(video) }
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                primaryItems.append(
                    UIAction(title: "查看 UP 主空间", image: UIImage(systemName: "person.crop.rectangle")) { _ in
                        cardMenuActions.openOwnerSpace(owner)
                    })
            }
            if !primaryItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: primaryItems))
            }

            var copyItems = [UIMenuElement]()
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "复制视频链接", image: UIImage(systemName: "link")) { _ in
                        cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                    })
            }
            if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                copyItems.append(
                    UIAction(title: "复制 BV 号", image: UIImage(systemName: "number")) { _ in
                        cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "分享视频", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                        Haptics.light()
                        if let onShare = cardMenuActions.onShareVideo {
                            onShare(shareURL, video.title)
                        } else {
                            HomeVideoActivitySharePresenter.present(url: shareURL, title: video.title)
                        }
                    })
            }
            if !copyItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: copyItems))
            }
            if actions == nil, let localFeedback = cardMenuActions.localNegativeFeedback {
                var localItems = [UIMenuElement]()
                if let explain = localFeedback.explainRecommendation {
                    localItems.append(
                        UIAction(title: "查看推荐依据", image: UIImage(systemName: "sparkles")) { _ in
                            explain(video)
                        })
                }
                localItems.append(
                    UIAction(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown")) { _ in
                        localFeedback.dislikeVideo(video)
                    })
                if let regionTitle = localFeedback.reduceRegionTitle?(video),
                    let reduceRegion = localFeedback.reduceRegion
                {
                    localItems.append(
                        UIAction(title: "减少推荐「\(regionTitle)」分区", image: UIImage(systemName: "minus.circle")) { _ in
                            reduceRegion(video)
                        })
                }
                if let owner = video.owner, owner.mid > 0, let blockOwner = localFeedback.blockOwnerLocally {
                    localItems.append(
                        UIAction(
                            title: "仅在本机屏蔽该 UP",
                            image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: [.destructive]
                        ) { _ in
                            blockOwner(owner)
                        })
                }
                if !localItems.isEmpty {
                    sections.append(UIMenu(options: .displayInline, children: localItems))
                }
            }
        }

        if let actions {
            var negativeItems = [UIMenuElement]()
            let attributes: UIMenuElement.Attributes = actions.isBusy ? [.disabled] : []
            if actions.canSubmit, let feedback = video.recommendationFeedback, feedback.hasReasons {
                let groups = [RecommendationFeedbackKind.dislike, .feedback].compactMap { kind -> UIMenu? in
                    let reasons = feedback.reasons(for: kind).map { reason in
                        UIAction(title: reason.name!, attributes: attributes) { _ in
                            Task { await actions.submit(video, kind, reason) }
                        }
                    }
                    guard !reasons.isEmpty else { return nil }
                    return UIMenu(title: kind == .dislike ? "不想看" : "反馈", options: .displayInline, children: reasons)
                }
                negativeItems.append(UIMenu(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown"), children: groups))
            }
            if let owner = video.owner, owner.mid > 0 {
                var blockActions: [UIMenuElement] = [
                    UIAction(
                        title: "仅在本机屏蔽", image: UIImage(systemName: "iphone"),
                        attributes: attributes.union(.destructive)
                    ) { _ in Task { await actions.block(owner, false) } }
                ]
                if actions.canSynchronizeBlock {
                    blockActions.append(
                        UIAction(
                            title: "拉黑并同步到 Bilibili", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: attributes.union(.destructive)
                        ) { _ in Task { await actions.block(owner, true) } })
                }
                let blockSubmenu = UIMenu(
                    title: blockTitle + "\n之后首页推荐将不再显示该 UP 的内容。", options: .displayInline, children: blockActions)
                negativeItems.append(
                    UIMenu(
                        title: "屏蔽该 UP", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                        children: [blockSubmenu]))
            }
            if !negativeItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: negativeItems))
            }
        }
        return UIMenu(children: sections)
    }
}

private struct HomeRecommendationMenuInteraction: UIViewRepresentable {
    let previewCornerRadius: CGFloat
    let menu: () -> UIMenu
    let onTap: () -> Void
    let onPress: () -> Void
    let onPresentationChange: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.backgroundColor = .clear
        button.isAccessibilityElement = false
        button.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        button.addTarget(context.coordinator, action: #selector(Coordinator.press), for: .touchDown)
        button.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        return button
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
    func updateUIView(_ button: UIButton, context: Context) { context.coordinator.parent = self }
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var parent: HomeRecommendationMenuInteraction
        private var isPresentingMenu = false
        private var cachedSnapshotView: UIView?
        init(_ parent: HomeRecommendationMenuInteraction) { self.parent = parent }
        @objc func tap() { if !isPresentingMenu { parent.onTap() } }
        @objc func press() { parent.onPress() }
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            isPresentingMenu = true
            cachedSnapshotView = makeCardSnapshotView(for: interaction)
            return UIContextMenuConfiguration(identifier: "homeRecommendation" as NSString, previewProvider: nil) {
                [weak self] _ in self?.parent.menu()
            }
        }
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
            highlightPreviewForItemWithIdentifier identifier: NSCopying
        ) -> UITargetedPreview? { cardPreview(interaction) }
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
            dismissalPreviewForItemWithIdentifier identifier: NSCopying
        ) -> UITargetedPreview? { cardPreview(interaction) }
        private func makeCardSnapshotView(for interaction: UIContextMenuInteraction) -> UIView? {
            guard let source = interaction.view, let window = source.window,
                source.bounds.width > 4, source.bounds.height > 4
            else { return nil }
            let rectInWindow = source.convert(source.bounds, to: window)
            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: source.bounds.size, format: format)
            let image = renderer.image { ctx in
                UIColor.systemBackground.setFill()
                ctx.fill(CGRect(origin: .zero, size: source.bounds.size))
                window.drawHierarchy(
                    in: CGRect(
                        x: -rectInWindow.minX, y: -rectInWindow.minY,
                        width: window.bounds.width, height: window.bounds.height),
                    afterScreenUpdates: false)
            }
            let imageView = UIImageView(image: image)
            imageView.frame = CGRect(origin: .zero, size: source.bounds.size)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerCurve = .continuous
            imageView.layer.cornerRadius = parent.previewCornerRadius
            return imageView
        }
        private func cardPreview(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let source = interaction.view, let window = source.window else { return nil }
            let previewView =
                cachedSnapshotView
                ?? makeCardSnapshotView(for: interaction)
                ?? UIView(frame: CGRect(origin: .zero, size: CGSize(width: max(source.bounds.width, 1), height: max(source.bounds.height, 1))))
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(
                roundedRect: previewView.bounds, cornerRadius: parent.previewCornerRadius)
            let center = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: window)
            return UITargetedPreview(
                view: previewView, parameters: parameters, target: UIPreviewTarget(container: window, center: center))
        }
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: (any UIContextMenuInteractionAnimating)?
        ) { parent.onPresentationChange(true) }
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
            animator: (any UIContextMenuInteractionAnimating)?
        ) {
            parent.onPresentationChange(false)
            if let animator {
                animator.addCompletion { [weak self] in
                    self?.isPresentingMenu = false
                    self?.cachedSnapshotView = nil
                }
            } else {
                isPresentingMenu = false
                cachedSnapshotView = nil
            }
        }
    }
}
