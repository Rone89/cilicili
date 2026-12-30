import SwiftUI
import UIKit

struct VideoDetailDetailPageContext {
    let tab: VideoDetailContentTab
    let layoutWidth: CGFloat
    let topInset: CGFloat
    let bottomInset: CGFloat
    let minimumPlayerHeight: CGFloat
    let standardHorizontalInset: CGFloat
    let topContentPadding: CGFloat
    let isActive: Bool
    let mountsSecondaryContent: Bool
    let contentRevision: Int
    let tabSwipeDriver: VideoDetailTabSwipeDriver?
    let contentTapGuard: VideoDetailContentTapGuard?
    let sheetDriver: VideoDetailContentSheetDriver?
    let showsBottomEdgeEffect: Bool
    let showsTopEdgeEffect: Bool
    let showsVerticalScrollIndicator: Bool
    let usesSheetChrome: Bool
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
}

@MainActor struct VideoDetailDetailCellEnvironment {
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    let colorScheme: ColorScheme
    let appContentColorScheme: ColorScheme?
    let appThemeTintColor: Color
    let appThemeTintFillColor: Color
    let dynamicTypeSize: DynamicTypeSize
    let actionButtonStyle: VideoDetailActionButtonStyle
    let showsActionCounts: Bool
    let videoCoverAspectRatio: VideoCoverAspectRatio
    let standardHorizontalInset: CGFloat
    let isDuoUnfoldedInnerDisplay: Bool
    let markRelatedVideoNavigation: ((VideoItem) -> Void)?
    let openVideo: ((VideoItem) -> Void)?
    let prewarmVideoRoute: ((VideoItem) -> Void)?
    let openAppURL: ((URL) -> Void)?
    let openSearchKeyword: ((String) -> Void)?
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let shouldAllowVideoRouteTap: (() -> Bool)?
    let commentContentOwnerMID: Int?
    let onToast: ((String) -> Void)?

    init(
        dependencies: AppDependencies, libraryStore: LibraryStore, sessionStore: SessionStore,
        colorScheme: ColorScheme, appContentColorScheme: ColorScheme?, appThemeTintColor: Color,
        appThemeTintFillColor: Color? = nil, dynamicTypeSize: DynamicTypeSize,
        actionButtonStyle: VideoDetailActionButtonStyle, showsActionCounts: Bool,
        videoCoverAspectRatio: VideoCoverAspectRatio, standardHorizontalInset: CGFloat,
        isDuoUnfoldedInnerDisplay: Bool, markRelatedVideoNavigation: ((VideoItem) -> Void)?,
        openVideo: ((VideoItem) -> Void)?, prewarmVideoRoute: ((VideoItem) -> Void)?,
        openAppURL: ((URL) -> Void)?, openSearchKeyword: ((String) -> Void)? = nil,
        openVideoOwnerRoute: ((VideoOwner) -> Void)?,
        shouldAllowVideoRouteTap: (() -> Bool)?, commentContentOwnerMID: Int?,
        onToast: ((String) -> Void)? = nil
    ) {
        self.dependencies = dependencies
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        self.colorScheme = colorScheme
        self.appContentColorScheme = appContentColorScheme
        self.appThemeTintColor = appThemeTintColor
        self.appThemeTintFillColor = appThemeTintFillColor ?? appThemeTintColor
        self.dynamicTypeSize = dynamicTypeSize
        self.actionButtonStyle = actionButtonStyle
        self.showsActionCounts = showsActionCounts
        self.videoCoverAspectRatio = videoCoverAspectRatio
        self.standardHorizontalInset = standardHorizontalInset
        self.isDuoUnfoldedInnerDisplay = isDuoUnfoldedInnerDisplay
        self.markRelatedVideoNavigation = markRelatedVideoNavigation
        self.openVideo = openVideo
        self.prewarmVideoRoute = prewarmVideoRoute
        self.openAppURL = openAppURL
        self.openSearchKeyword = openSearchKeyword
        self.openVideoOwnerRoute = openVideoOwnerRoute
        self.shouldAllowVideoRouteTap = shouldAllowVideoRouteTap
        self.commentContentOwnerMID = commentContentOwnerMID
        self.onToast = onToast
    }
}

@MainActor final class VideoDetailRelatedPreloadState {
    var preloadedVideoIDs = Set<String>()
    func reset() { preloadedVideoIDs.removeAll() }
}

extension View {
    func applyingDetailCellEnvironment(_ env: VideoDetailDetailCellEnvironment) -> some View {
        self.environmentObject(env.dependencies)
            .environmentObject(env.libraryStore).environment(env.libraryStore)
            .environmentObject(env.sessionStore)
            .environment(\.colorScheme, env.appContentColorScheme ?? env.colorScheme)
            .environment(\.appContentColorScheme, env.appContentColorScheme)
            .environment(\.appThemeTintColor, env.appThemeTintColor)
            .environment(\.appThemeTintFillColor, env.appThemeTintFillColor)
            .environment(\.dynamicTypeSize, env.dynamicTypeSize)
            .environment(\.videoDetailActionButtonStyle, env.actionButtonStyle)
            .environment(\.showsVideoDetailActionCounts, env.showsActionCounts)
            .environment(\.videoCoverAspectRatio, env.videoCoverAspectRatio)
            .environment(\.videoDetailStandardHorizontalInset, env.standardHorizontalInset)
            .environment(\.isDuoUnfoldedInnerDisplay, env.isDuoUnfoldedInnerDisplay)
            .environment(\.markRelatedVideoNavigation, env.markRelatedVideoNavigation)
            .environment(\.openVideoAction, EnvironmentHandler.wrapping(env.openVideo))
            .environment(\.prewarmVideoRouteAction, EnvironmentHandler.wrapping(env.prewarmVideoRoute))
            .environment(\.openAppURLAction, EnvironmentHandler.wrapping(env.openAppURL))
            .environment(\.openSearchKeywordAction, EnvironmentHandler.wrapping(env.openSearchKeyword))
            .environment(\.openVideoOwnerRouteAction, EnvironmentHandler.wrapping(env.openVideoOwnerRoute))
            .environment(\.shouldAllowVideoRouteTap, EnvironmentHandler.wrapping(env.shouldAllowVideoRouteTap))
            .environment(\.commentContentOwnerMID, env.commentContentOwnerMID)
    }
}

nonisolated enum VideoDetailSummaryBlockID: Int, Hashable, Sendable {
    case primary = 0
    case info = 1
    case actions = 2
    case expandedDescription = 3
    case ugcSeason = 4
    case pageMenu = 5
}

nonisolated enum VideoDetailSummarySpacingPolicy {
    static let titleToMetadata: CGFloat = 6
    static let metadataToInlineDescription: CGFloat = 10
    static let infoToActions: CGFloat = 10
    static let compactOwnerToActions: CGFloat = 14
    static let actionsToDescription: CGFloat = 16
    static let overviewToCard: CGFloat = 16
    static let cardToCard: CGFloat = 12
    static let noticeTopSpacing: CGFloat = 12
    static let defaultBlockSpacing: CGFloat = PlaybackDetailContentMetrics.spacing

    static func spacing(
        after previous: VideoDetailSummaryBlockID,
        before next: VideoDetailSummaryBlockID
    ) -> CGFloat {
        switch (previous, next) {
        case (.info, .actions):
            return infoToActions
        case (.actions, .expandedDescription):
            return actionsToDescription
        case (_, .ugcSeason), (_, .pageMenu):
            return (previous == .ugcSeason || previous == .pageMenu) ? cardToCard : overviewToCard
        default:
            return defaultBlockSpacing
        }
    }
}

struct VideoDetailSummaryBlock {
    let id: VideoDetailSummaryBlockID
    let estimatedHeight: CGFloat
    let content: AnyView
    let nativeInfo: VideoDetailNativeInfoSpec?
    let nativeActions: VideoDetailNativeActionsSpec?
    let nativeCompactEntry: VideoDetailNativeCompactEntrySpec?
    let contentSignature: String?
    init(
        id: VideoDetailSummaryBlockID, estimatedHeight: CGFloat, content: AnyView,
        nativeInfo: VideoDetailNativeInfoSpec? = nil,
        nativeActions: VideoDetailNativeActionsSpec? = nil,
        nativeCompactEntry: VideoDetailNativeCompactEntrySpec? = nil,
        contentSignature: String? = nil
    ) {
        self.id = id
        self.estimatedHeight = estimatedHeight
        self.content = content
        self.nativeInfo = nativeInfo
        self.nativeActions = nativeActions
        self.nativeCompactEntry = nativeCompactEntry
        self.contentSignature = contentSignature
    }
}

@MainActor enum VideoDetailSummaryBlockBuilder {
    static func makeBlocks(
        viewModel: VideoDetailViewModel, detail: VideoItem, layoutWidth: CGFloat,
        standardHorizontalInset: CGFloat, runtimeSettings: VideoDetailRuntimeSettingsSnapshot,
        onShowNetworkDiagnostics: @escaping () -> Void, onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void, onOpenDanmakuComposer: (() -> Void)? = nil
    ) -> [VideoDetailSummaryBlock] {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let contentWidth = PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset)
        if detail.isPGCEpisode {
            let pgcView = AnyView(
                VideoDetailPgcEpisodeSection(
                    detail: detail, api: viewModel.api,
                    defaultExpandDescription: runtimeSettings.defaultExpandDescriptionEnabled,
                    tagsStore: viewModel.descriptionRenderStore,
                    showsTags: runtimeSettings.showsVideoDetailTags,
                    watchedProgressLookup: { [weak viewModel] bvid, duration in
                        viewModel?.api.libraryStore.localCompletionRatio(for: bvid, fallbackDuration: duration)
                    },
                    onResolvedSeason: { [weak viewModel] season in
                        viewModel?.scheduleTagsLoadIfNeeded(fromPgcSeason: season)
                    },
                    selectEpisode: { [weak viewModel] in viewModel?.selectPgcEpisode($0) }
                ) {
                    VideoDetailSummaryCard(
                        viewModel: viewModel, contentWidth: contentWidth,
                        showsNetworkDiagnosticsButton: runtimeSettings.showsNetworkDiagnosticsButton,
                        showsVideoInfo: false,
                        defaultExpandDescription: runtimeSettings.defaultExpandDescriptionEnabled,
                        showsTags: runtimeSettings.showsVideoDetailTags,
                        onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        onOpenDanmakuComposer: onOpenDanmakuComposer)
                }
                .padding(.horizontal, inset)
                .frame(width: layoutWidth, alignment: .leading)
                .accessibilityIdentifier("video.detail.summary"))
            return [VideoDetailSummaryBlock(id: .primary, estimatedHeight: 240, content: pgcView)]
        }

        let nativeInfoSpec = VideoDetailNativeInfoSpec(
            descriptionStore: viewModel.descriptionRenderStore,
            defaultExpanded: runtimeSettings.defaultExpandDescriptionEnabled,
            showsTags: runtimeSettings.showsVideoDetailTags,
            commentTimestampJumpContext: viewModel.commentTimestampJumpContext)
        let actionHandlers = VideoDetailActionStripHandlers.make(
            viewModel: viewModel,
            onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker,
            onOpenDanmakuComposer: onOpenDanmakuComposer)
        let nativeActionsSpec = VideoDetailNativeActionsSpec(
            descriptionStore: viewModel.descriptionRenderStore,
            interactionStore: viewModel.interactionRenderStore,
            placeholderStore: viewModel.playbackRenderStore.placeholderStore,
            aid: detail.aid,
            showsNetworkDiagnosticsButton: runtimeSettings.showsNetworkDiagnosticsButton,
            onFollow: actionHandlers.onFollow,
            onFollowMID: actionHandlers.onFollowMID,
            onLike: actionHandlers.onLike,
            onCoin: actionHandlers.onCoin,
            onFavorite: actionHandlers.onFavorite,
            onRepost: actionHandlers.onRepost,
            onTripleAction: actionHandlers.onTripleAction,
            onOpenDanmakuComposer: actionHandlers.onOpenDanmakuComposer,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics,
            onRetryPlayURL: actionHandlers.onRetryPlayURL,
            onNoticeMessage: actionHandlers.onNoticeMessage)
        var blocks: [VideoDetailSummaryBlock] = [
            VideoDetailSummaryBlock(
                id: .info, estimatedHeight: 92, content: AnyView(EmptyView()), nativeInfo: nativeInfoSpec),
            VideoDetailSummaryBlock(
                id: .actions, estimatedHeight: VideoDetailActionStrip.Metrics.rowHeight,
                content: AnyView(EmptyView()), nativeActions: nativeActionsSpec),
        ]
        if runtimeSettings.defaultExpandDescriptionEnabled {
            blocks.append(
                VideoDetailSummaryBlock(
                    id: .expandedDescription, estimatedHeight: 44, content: AnyView(EmptyView()),
                    nativeInfo: nativeInfoSpec))
        }

        if detail.prefersPGCPlaceholder {
            blocks.append(
                VideoDetailSummaryBlock(
                    id: .ugcSeason, estimatedHeight: 74,
                    content: AnyView(
                        VideoDetailCompactEpisodePlaceholderCard()
                            .padding(.horizontal, inset)
                            .frame(width: layoutWidth, alignment: .leading)),
                    contentSignature: "pgcPlaceholder:\(Int(contentWidth.rounded()))"))
        } else {
            if let season = detail.ugcSeason, season.episodes.count > 1 {
                let built = VideoDetailSelectionDataCache.ugcSeasonEntryData(season: season, detail: detail)
                let resolvedTitle = season.displayTitle ?? "全部合集"
                let seasonSpec = VideoDetailNativeCompactEntrySpec(
                    sectionTitle: "合集", sheetTitle: resolvedTitle, countUnit: "集",
                    collectionTitle: season.displayTitle, items: built.items, sections: built.sections,
                    sheetItemsProvider: { [weak viewModel] in
                        VideoDetailUgcSeasonSection.buildSelectionData(
                            season: season, detail: detail,
                            watchedProgressLookup: { bvid, duration in
                                viewModel?.api.libraryStore.localCompletionRatio(for: bvid, fallbackDuration: duration)
                            }
                        ).items
                    },
                    accessibilityIdentifier: "video.detail.seasonMenu.compact",
                    selectItem: { [weak viewModel] item in
                        if let video = item.selectVideo { viewModel?.selectUgcSeasonEpisode(video) }
                    })
                blocks.append(
                    VideoDetailSummaryBlock(
                        id: .ugcSeason, estimatedHeight: 72, content: AnyView(EmptyView()),
                        nativeCompactEntry: seasonSpec))
            }
            let pageStore = viewModel.playbackRenderStore.pageSelectorStore
            if pageStore.shouldShowPageSelector {
                let items = VideoDetailSelectionDataCache.pageItems(
                    pages: pageStore.pages, selectedCID: pageStore.selectedCID,
                    fallbackCoverURL: pageStore.coverDisplay?.sourceCoverURL?.absoluteString)
                let pageSpec = VideoDetailNativeCompactEntrySpec(
                    sectionTitle: "分P", sheetTitle: "全部分P", countUnit: "P",
                    items: items, accessibilityIdentifier: "video.detail.pageMenu.compact",
                    pageSelectorStore: pageStore,
                    selectItem: { [weak viewModel, weak pageStore] item in
                        if let page = pageStore?.pages.first(where: { $0.cid == item.id }) {
                            viewModel?.selectPage(page)
                        }
                    })
                blocks.append(
                    VideoDetailSummaryBlock(
                        id: .pageMenu, estimatedHeight: 72, content: AnyView(EmptyView()),
                        nativeCompactEntry: pageSpec))
            }
        }
        return blocks
    }
}

@MainActor struct VideoDetailDetailUIKitPage: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.appThemeTintFillColor) private var appThemeTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    @Environment(\.showsVideoDetailActionCounts) private var showsActionCounts
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.markRelatedVideoNavigation) private var markRelatedVideoNavigation
    @Environment(\.openVideoAction) private var openVideo
    @Environment(\.prewarmVideoRouteAction) private var prewarmVideoRoute
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openSearchKeywordAction) private var openSearchKeyword
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.shouldAllowVideoRouteTap) private var shouldAllowVideoRouteTap
    @Environment(\.videoDetailSplitColumnOverlay) private var splitOverlay
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let summaryBlocks: [VideoDetailSummaryBlock]
    let context: VideoDetailDetailPageContext
    let retryRelated: () async -> Void
    @State private var presentedSelectionSheet: VideoDetailNativeSelectionSheetPayload?
    var body: some View {
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: colorScheme, appContentColorScheme: appContentColorScheme, appThemeTintColor: appThemeTintColor,
            appThemeTintFillColor: appThemeTintFillColor,
            dynamicTypeSize: dynamicTypeSize, actionButtonStyle: actionButtonStyle, showsActionCounts: showsActionCounts,
            videoCoverAspectRatio: videoCoverAspectRatio, standardHorizontalInset: context.standardHorizontalInset,
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
            markRelatedVideoNavigation: markRelatedVideoNavigation, openVideo: openVideo?.closure,
            prewarmVideoRoute: prewarmVideoRoute?.closure, openAppURL: openAppURL?.closure,
            openSearchKeyword: openSearchKeyword?.closure,
            openVideoOwnerRoute: openVideoOwnerRoute?.closure,
            shouldAllowVideoRouteTap: shouldAllowVideoRouteTap?.action,
            commentContentOwnerMID: viewModel.detail.owner?.mid,
            onToast: { [weak viewModel] message in
                viewModel?.transientFeedbackToast = VideoDetailTransientToast(message: message)
            })
        let sheetContext = splitOverlay?.videoSheetContext ?? videoSheetContext
        VideoDetailDetailCollectionViewHost(
            store: viewModel.relatedRenderStore, detailBVID: viewModel.detail.bvid,
            usesPGCPlaceholderPresentation: viewModel.detail.usesPGCPlaceholderPresentation,
            runtimeSettings: runtimeSettings, summaryBlocks: summaryBlocks, cellEnvironment: cellEnvironment,
            context: context, retryRelated: retryRelated,
            onPresentSelectionSheet: { presentedSelectionSheet = $0 }
        )
        .appFullWidthVideoSheet(
            item: $presentedSelectionSheet,
            context: sheetContext,
            kind: .mediumOrLarge,
            anchorsToSplitPlayerColumn: true,
            splitSelectionItemCount: { $0.items.count }
        ) { payload in
            VideoDetailCompactSelectionSheet(
                sectionTitle: payload.sheetTitle,
                searchCategoryTitle: payload.sectionTitle,
                items: payload.items,
                sections: payload.sections,
                selectItem: payload.selectItem)
        }
    }
}

@MainActor final class VideoDetailDetailCollectionView: UICollectionView {
    var onLayout: (() -> Void)?
    var enforcesVerticalPanPolicy = true
    private var lastLayoutBoundsSize: CGSize = .zero
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutBoundsSize {
            lastLayoutBoundsSize = bounds.size
            onLayout?()
        }
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if enforcesVerticalPanPolicy, gestureRecognizer === panGestureRecognizer,
            !VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: panGestureRecognizer.velocity(in: self),
                translation: panGestureRecognizer.translation(in: self))
        {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    nonisolated static func shouldStopDecelerationOnTouch(
        contentOffsetY: CGFloat, minOffsetY: CGFloat, maxOffsetY: CGFloat, isDecelerating: Bool
    ) -> Bool {
        guard isDecelerating else { return false }
        return contentOffsetY >= minOffsetY && contentOffsetY <= maxOffsetY
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        let minY = -adjustedContentInset.top
        let maxY = max(minY, contentSize.height + adjustedContentInset.bottom - bounds.height)
        guard Self.shouldStopDecelerationOnTouch(
            contentOffsetY: contentOffset.y, minOffsetY: minY, maxOffsetY: maxY, isDecelerating: isDecelerating)
        else { return }
        setContentOffset(contentOffset, animated: false)
    }
}

@MainActor final class VideoDetailDetailCollectionContainerView: UIView {
    let usesSheetChrome: Bool
    let sheetChrome = VideoDetailNestedSheetChrome()
    let slideView = UIView()
    let collectionView: VideoDetailDetailCollectionView
    let touchTravelObserver: VideoDetailTouchTravelObserverGestureRecognizer
    init(
        collectionView: VideoDetailDetailCollectionView, usesSheetChrome: Bool,
        contentTapGuard: VideoDetailContentTapGuard? = nil
    ) {
        self.usesSheetChrome = usesSheetChrome
        self.collectionView = collectionView
        self.touchTravelObserver = VideoDetailTouchTravelObserverGestureRecognizer(tapGuard: contentTapGuard)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        if usesSheetChrome {
            slideView.backgroundColor = UIColor(VideoDetailTheme.background)
            slideView.addGestureRecognizer(touchTravelObserver)
            sheetChrome.install(in: self, wrapping: slideView, innerScrollView: collectionView)
            slideView.addSubview(collectionView)
            NSLayoutConstraint.activate([
                collectionView.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
                collectionView.topAnchor.constraint(equalTo: slideView.topAnchor),
                collectionView.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
            ])
        } else {
            addSubview(collectionView)
            NSLayoutConstraint.activate([
                collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
                collectionView.topAnchor.constraint(equalTo: topAnchor),
                collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if usesSheetChrome { sheetChrome.layoutDidChange(bounds: bounds) }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if usesSheetChrome {
            guard !slideView.isHidden, slideView.isUserInteractionEnabled else { return nil }
        }
        return super.hitTest(point, with: event)
    }
}

private func monospacedDigitUIFont(from font: UIFont) -> UIFont {
    let descriptor = font.fontDescriptor.addingAttributes([
        .featureSettings: [
            [
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]
        ]
    ])
    return UIFont(descriptor: descriptor, size: font.pointSize)
}

@MainActor final class VideoDetailSummaryCollectionViewCell: UICollectionViewCell {
    private var hostingController: UIHostingController<AnyView>?
    private var measuredContentHeight: CGFloat = 0
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = false
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        syncHostedFrameWithoutAnimation()
    }
    private func syncHostedFrameWithoutAnimation() {
        guard let hostedView = hostingController?.view else { return }
        let width = contentView.bounds.width
        let height = max(measuredContentHeight, contentView.bounds.height)
        let targetFrame = CGRect(x: 0, y: 0, width: width, height: height)
        guard hostedView.frame != targetFrame else { return }
        UIView.performWithoutAnimation {
            hostedView.frame = targetFrame
            hostedView.layoutIfNeeded()
        }
    }
    func configure(rootView: AnyView, onMeasuredHeightChange: @escaping (CGFloat) -> Void) {
        let measuredRoot = AnyView(
            rootView
                .onGeometryChange(for: CGFloat.self) { proxy in
                    ceil(proxy.size.height)
                } action: { [weak self] _, newHeight in
                    guard newHeight.isFinite, newHeight > 1 else { return }
                    self?.measuredContentHeight = newHeight
                    self?.syncHostedFrameWithoutAnimation()
                    onMeasuredHeightChange(newHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        if let hostingController {
            hostingController.rootView = measuredRoot
            syncHostedFrameWithoutAnimation()
            return
        }
        let controller = UIHostingController(rootView: measuredRoot)
        controller.sizingOptions = []
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        controller.view.clipsToBounds = false
        controller.view.translatesAutoresizingMaskIntoConstraints = true
        contentView.addSubview(controller.view)
        hostingController = controller
        syncHostedFrameWithoutAnimation()
    }
}

struct VideoDetailRelatedTypographyCache {
    let contentSizeCategory: UIContentSizeCategory
    let headerFont: UIFont
    let titleFont: UIFont
    let authorFont: UIFont
    let statsFont: UIFont
    let badgeFont: UIFont
    let titleMaxTwoLineHeight: CGFloat
    let authorLineHeight: CGFloat
    let statsLineHeight: CGFloat
    let textColumnHeight: CGFloat

    init(contentSizeCategory: UIContentSizeCategory) {
        self.contentSizeCategory = contentSizeCategory
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let baseHeader = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        headerFont = UIFont.systemFont(ofSize: baseHeader.pointSize, weight: .semibold)
        titleFont = AppTypography.Role.relatedVideoTitle.uiFont(contentSizeCategory: contentSizeCategory)
        authorFont = AppTypography.Role.compactAuthor.uiFont(contentSizeCategory: contentSizeCategory)
        statsFont = monospacedDigitUIFont(
            from: AppTypography.Role.commentMeta.uiFont(contentSizeCategory: contentSizeCategory))
        badgeFont = monospacedDigitUIFont(
            from: AppTypography.Role.badge.uiFont(contentSizeCategory: contentSizeCategory))
        titleMaxTwoLineHeight = ceil(titleFont.lineHeight * 2)
        authorLineHeight = ceil(authorFont.lineHeight)
        statsLineHeight = ceil(statsFont.lineHeight)
        let titleMinBlock = max(VideoDetailRelatedStyle.rowTitleMinHeight, titleMaxTwoLineHeight)
        textColumnHeight = titleMinBlock + 5 + authorLineHeight + 5 + statsLineHeight
    }
}

private let videoDetailRelatedPlaceholderFillColor = UIColor(Color(.tertiarySystemFill).opacity(0.64))

struct VideoDetailRelatedPreparedRow {
    let item: VideoDetailRelatedDisplayItem
    let statsText: String
    let durationText: String
    let hasDuration: Bool
    let primaryURL: URL?
    let fallbackURL: URL?
    let targetPixelSize: Int
    let requestKey: String
    let titleHeight: CGFloat
    let durationBadgeWidth: CGFloat
    let durationBadgeHeight: CGFloat
}

@MainActor final class VideoDetailRelatedHeaderCollectionViewCell: UICollectionViewCell {
    private let dividerView = UIView()
    private let titleLabel = UILabel()
    private let indicator = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let bg = UIColor(VideoDetailTheme.background)
        backgroundColor = bg
        contentView.backgroundColor = bg

        dividerView.backgroundColor = .separator
        contentView.addSubview(dividerView)

        titleLabel.text = "相关推荐"
        titleLabel.textColor = .label
        titleLabel.backgroundColor = bg
        titleLabel.isOpaque = true
        titleLabel.numberOfLines = 1
        contentView.addSubview(titleLabel)

        indicator.color = .secondaryLabel
        indicator.hidesWhenStopped = true
        indicator.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        contentView.addSubview(indicator)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(isLoading: Bool, font: UIFont) {
        if titleLabel.font != font { titleLabel.font = font }
        if isLoading {
            if !indicator.isAnimating { indicator.startAnimating() }
        } else {
            if indicator.isAnimating { indicator.stopAnimating() }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let hairline = 1 / max(traitCollection.displayScale, 2)
        dividerView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)

        let titleY = hairline + VideoDetailRelatedStyle.headerTopPadding
        let titleHeight = ceil(titleLabel.font.lineHeight)
        let indicatorSize: CGFloat = 18
        let trailingReserve: CGFloat = indicator.isAnimating ? (indicatorSize + VideoDetailRelatedStyle.headerSpacing) : 0
        titleLabel.frame = CGRect(
            x: 0, y: titleY, width: max(bounds.width - trailingReserve, 1), height: titleHeight)
        indicator.center = CGPoint(x: bounds.width - indicatorSize * 0.5, y: titleY + titleHeight * 0.5)
    }
}

@MainActor final class VideoDetailRelatedNativeCollectionViewCell: UICollectionViewCell {
    private let coverImageView = UIImageView()
    private let durationBadgeBackground = UIView()
    private let durationLabel = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let statsLabel = UILabel()
    private let dividerView = UIView()

    private var coverSize: CGSize = CGSize(width: 148, height: 83)
    private var dividerLeadingPadding: CGFloat = 160
    private var showsDivider = false
    private var precomputedTitleHeight: CGFloat = 36
    private var durationBadgeWidth: CGFloat = 0
    private var durationBadgeHeight: CGFloat = 0
    private var authorLineHeight: CGFloat = 16
    private var statsLineHeight: CGFloat = 15
    private let imageLoader = BiliNativeRemoteImageLoader()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let bg = UIColor(VideoDetailTheme.background)
        backgroundColor = bg
        contentView.backgroundColor = bg

        coverImageView.backgroundColor = videoDetailRelatedPlaceholderFillColor
        coverImageView.layer.cornerRadius = VideoDetailRelatedStyle.coverCornerRadius
        coverImageView.layer.cornerCurve = .continuous
        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        contentView.addSubview(coverImageView)

        durationBadgeBackground.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        durationBadgeBackground.layer.cornerRadius = 5
        durationBadgeBackground.layer.cornerCurve = .continuous
        durationBadgeBackground.clipsToBounds = true
        contentView.addSubview(durationBadgeBackground)

        durationLabel.textColor = .white
        durationLabel.textAlignment = .center
        durationLabel.numberOfLines = 1
        durationBadgeBackground.addSubview(durationLabel)

        titleLabel.textColor = .label
        titleLabel.backgroundColor = bg
        titleLabel.isOpaque = true
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        authorLabel.textColor = UIColor(CommentPalette.previewAuthorName)
        authorLabel.backgroundColor = bg
        authorLabel.isOpaque = true
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(authorLabel)

        statsLabel.textColor = UIColor(CommentPalette.secondaryMeta)
        statsLabel.backgroundColor = bg
        statsLabel.isOpaque = true
        statsLabel.numberOfLines = 1
        statsLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(statsLabel)

        dividerView.backgroundColor = .separator
        contentView.addSubview(dividerView)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoader.cancel()
        coverImageView.image = nil
        contentView.alpha = 1
    }

    override var isHighlighted: Bool {
        didSet {
            contentView.alpha = isHighlighted ? 0.72 : 1
        }
    }

    func configure(
        prepared: VideoDetailRelatedPreparedRow, layout: VideoDetailRelatedListLayout, showsDivider: Bool,
        typography: VideoDetailRelatedTypographyCache, displayScale: CGFloat
    ) {
        self.coverSize = layout.coverSize
        self.dividerLeadingPadding = layout.dividerLeadingPadding
        self.showsDivider = showsDivider
        self.precomputedTitleHeight = prepared.titleHeight
        self.durationBadgeWidth = prepared.durationBadgeWidth
        self.durationBadgeHeight = prepared.durationBadgeHeight
        self.authorLineHeight = typography.authorLineHeight
        self.statsLineHeight = typography.statsLineHeight

        let display = prepared.item.display
        if titleLabel.font != typography.titleFont { titleLabel.font = typography.titleFont }
        if titleLabel.text != display.title { titleLabel.text = display.title }

        if authorLabel.font != typography.authorFont { authorLabel.font = typography.authorFont }
        if authorLabel.text != display.authorName { authorLabel.text = display.authorName }

        if statsLabel.font != typography.statsFont { statsLabel.font = typography.statsFont }
        if statsLabel.text != prepared.statsText { statsLabel.text = prepared.statsText }
        statsLabel.isHidden = prepared.statsText.isEmpty

        durationBadgeBackground.isHidden = !prepared.hasDuration
        if prepared.hasDuration {
            if durationLabel.font != typography.badgeFont { durationLabel.font = typography.badgeFont }
            if durationLabel.text != prepared.durationText { durationLabel.text = prepared.durationText }
        }

        dividerView.isHidden = !showsDivider
        accessibilityLabel = display.accessibilitySummary

        let request = BiliNativeRemoteImageRequest(
            cacheKey: prepared.requestKey,
            primaryURL: prepared.primaryURL,
            fallbackURL: prepared.fallbackURL,
            scale: displayScale,
            targetPixelSize: prepared.targetPixelSize,
            priority: .visible)
        imageLoader.load(
            request,
            hasDisplayedImage: coverImageView.image != nil,
            onClear: {
                coverImageView.image = nil
            },
            onImage: { [weak self] resolved in
                self?.coverImageView.image = resolved
            })

        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let topPad = VideoDetailRelatedStyle.rowVerticalPadding
        let coverFrame = CGRect(x: 0, y: topPad, width: coverSize.width, height: coverSize.height)
        coverImageView.frame = coverFrame

        if !durationBadgeBackground.isHidden {
            let badgeW = durationBadgeWidth
            let badgeH = durationBadgeHeight
            durationBadgeBackground.frame = CGRect(
                x: coverFrame.maxX - badgeW - 7,
                y: coverFrame.maxY - badgeH - 7,
                width: badgeW, height: badgeH)
            durationLabel.frame = durationBadgeBackground.bounds.insetBy(dx: 5, dy: 2)
        }

        let textX = coverFrame.maxX + 12
        let textWidth = max(bounds.width - textX, 1)
        titleLabel.frame = CGRect(x: textX, y: topPad, width: textWidth, height: precomputedTitleHeight)

        let bottomAnchor = max(coverFrame.maxY, bounds.height - topPad - (showsDivider ? 1 : 0))

        if statsLabel.isHidden {
            authorLabel.frame = CGRect(
                x: textX, y: bottomAnchor - authorLineHeight, width: textWidth, height: authorLineHeight)
        } else {
            let statsY = bottomAnchor - statsLineHeight
            statsLabel.frame = CGRect(x: textX, y: statsY, width: textWidth, height: statsLineHeight)
            let authorY = statsY - 5 - authorLineHeight
            authorLabel.frame = CGRect(x: textX, y: authorY, width: textWidth, height: authorLineHeight)
        }

        if showsDivider {
            let hairline = 1 / max(traitCollection.displayScale, 2)
            dividerView.frame = CGRect(
                x: dividerLeadingPadding, y: bounds.height - hairline,
                width: max(bounds.width - dividerLeadingPadding, 0), height: hairline)
        }
    }
}

@MainActor final class VideoDetailRelatedPlaceholderCollectionViewCell: UICollectionViewCell {
    private let coverBlock = UIView()
    private let titleLine1 = UIView()
    private let titleLine2 = UIView()
    private let authorLine = UIView()
    private let statsLine = UIView()
    private let dividerView = UIView()

    private var coverSize: CGSize = CGSize(width: 148, height: 83)
    private var dividerLeadingPadding: CGFloat = 160
    private var showsDivider = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        isUserInteractionEnabled = false

        let fillColor = videoDetailRelatedPlaceholderFillColor
        coverBlock.backgroundColor = fillColor
        coverBlock.layer.cornerRadius = VideoDetailRelatedStyle.coverCornerRadius
        coverBlock.layer.cornerCurve = .continuous
        contentView.addSubview(coverBlock)

        for block in [titleLine1, titleLine2, authorLine, statsLine] {
            block.backgroundColor = fillColor
            block.layer.cornerRadius = 4
            block.layer.cornerCurve = .continuous
            contentView.addSubview(block)
        }
        dividerView.backgroundColor = .separator
        contentView.addSubview(dividerView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(layout: VideoDetailRelatedListLayout, showsDivider: Bool) {
        self.coverSize = layout.coverSize
        self.dividerLeadingPadding = layout.dividerLeadingPadding
        self.showsDivider = showsDivider
        dividerView.isHidden = !showsDivider
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = contentView.bounds
        let topPad = VideoDetailRelatedStyle.rowVerticalPadding
        let coverFrame = CGRect(x: 0, y: topPad, width: coverSize.width, height: coverSize.height)
        coverBlock.frame = coverFrame

        let textX = coverFrame.maxX + 12
        let textWidth = max(bounds.width - textX, 1)
        titleLine1.frame = CGRect(x: textX, y: topPad, width: textWidth, height: 15)
        titleLine2.frame = CGRect(x: textX, y: topPad + 19, width: min(156, textWidth), height: 15)
        let bottomAnchor = max(coverFrame.maxY, bounds.height - topPad - (showsDivider ? 1 : 0))
        statsLine.frame = CGRect(x: textX, y: bottomAnchor - 11, width: min(64, textWidth), height: 11)
        authorLine.frame = CGRect(x: textX, y: statsLine.frame.minY - 5 - 12, width: min(118, textWidth), height: 12)

        if showsDivider {
            let hairline = 1 / max(traitCollection.displayScale, 2)
            dividerView.frame = CGRect(
                x: dividerLeadingPadding, y: bounds.height - hairline,
                width: max(bounds.width - dividerLeadingPadding, 0), height: hairline)
        }
    }
}

@MainActor final class VideoDetailRelatedStateCollectionViewCell: UICollectionViewCell {
    private let stackView = UIStackView()
    private let titleRow = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private var onRetry: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        stackView.axis = .vertical
        stackView.alignment = .center
        stackView.spacing = VideoDetailRelatedStyle.retrySpacing
        stackView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stackView)

        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 6
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .scaleAspectFit
        titleLabel.textColor = .secondaryLabel
        titleLabel.numberOfLines = 1
        titleRow.addArrangedSubview(iconView)
        titleRow.addArrangedSubview(titleLabel)
        stackView.addArrangedSubview(titleRow)

        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 2
        messageLabel.textAlignment = .center
        stackView.addArrangedSubview(messageLabel)

        retryButton.addAction(
            UIAction { [weak self] _ in self?.onRetry?() }, for: .touchUpInside)
        stackView.addArrangedSubview(retryButton)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stackView.topAnchor.constraint(
                equalTo: contentView.topAnchor, constant: VideoDetailRelatedStyle.retryVerticalPadding),
            stackView.bottomAnchor.constraint(
                equalTo: contentView.bottomAnchor, constant: -VideoDetailRelatedStyle.retryVerticalPadding),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        systemImage: String, title: String, message: String, tintColor: UIColor,
        contentSizeCategory: UIContentSizeCategory, onRetry: @escaping () -> Void
    ) {
        self.onRetry = onRetry
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let subheadline = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: subheadline.pointSize, weight: .semibold)
        iconView.image = UIImage(systemName: systemImage, withConfiguration: symbolConfig)
        titleLabel.font = UIFont.systemFont(ofSize: subheadline.pointSize, weight: .semibold)
        titleLabel.text = title
        messageLabel.font = caption
        messageLabel.text = message

        var buttonConfig = UIButton.Configuration.bordered()
        buttonConfig.cornerStyle = .capsule
        buttonConfig.baseForegroundColor = tintColor
        buttonConfig.baseBackgroundColor = tintColor.withAlphaComponent(0.14)
        buttonConfig.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: caption.pointSize, weight: .semibold))
        buttonConfig.imagePadding = 6
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        var attributedTitle = AttributedString("重新加载")
        attributedTitle.font = Font.caption.weight(.semibold)
        buttonConfig.attributedTitle = attributedTitle
        retryButton.configuration = buttonConfig
    }
}
