import Combine
import SwiftUI
import UIKit

@MainActor final class VideoDetailRelatedVideoLifetime {
    private(set) var videoID: String
    private(set) var generation = UUID()
    private(set) var preloadState = VideoDetailRelatedPreloadState()

    init(videoID: String) { self.videoID = videoID }

    func isCurrent(_ generation: UUID) -> Bool { self.generation == generation }

    @discardableResult
    func transition(to videoID: String) -> Bool {
        guard self.videoID != videoID else { return false }
        self.videoID = videoID
        invalidate()
        return true
    }

    func invalidate() {
        generation = UUID()
        // A cancelled preload may still write through its binding after a new video is mounted.
        preloadState = VideoDetailRelatedPreloadState()
    }
}

@MainActor final class RelatedImagePrefetchTasks {
    private var tasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]

    func contains(_ id: String) -> Bool { tasks[id] != nil }

    @discardableResult
    func start(_ id: String, load: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard !contains(id) else { return nil }
        let token = UUID()
        let task = Task(priority: .utility) { [weak self] in
            defer {
                // Cancellation can already have released this ID for a new load.
                if self?.tasks[id]?.token == token { self?.tasks[id] = nil }
            }
            guard !Task.isCancelled else { return }
            await load()
        }
        tasks[id] = (token, task)
        return task
    }

    func cancel(_ id: String) { tasks.removeValue(forKey: id)?.task.cancel() }

    func cancelAll() {
        for entry in tasks.values { entry.task.cancel() }
        tasks.removeAll()
    }
}

@MainActor struct VideoDetailDetailCollectionViewHost: UIViewRepresentable {
    let store: VideoDetailRelatedRenderStore
    let detailBVID: String
    let usesPGCPlaceholderPresentation: Bool
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let summaryBlocks: [VideoDetailSummaryBlock]
    let cellEnvironment: VideoDetailDetailCellEnvironment
    let context: VideoDetailDetailPageContext
    let retryRelated: () async -> Void
    let onPresentSelectionSheet: ((VideoDetailNativeSelectionSheetPayload) -> Void)?
    init(
        store: VideoDetailRelatedRenderStore, detailBVID: String, usesPGCPlaceholderPresentation: Bool,
        runtimeSettings: VideoDetailRuntimeSettingsSnapshot, summaryBlocks: [VideoDetailSummaryBlock],
        cellEnvironment: VideoDetailDetailCellEnvironment, context: VideoDetailDetailPageContext,
        retryRelated: @escaping () async -> Void,
        onPresentSelectionSheet: ((VideoDetailNativeSelectionSheetPayload) -> Void)? = nil
    ) {
        self.store = store
        self.detailBVID = detailBVID
        self.usesPGCPlaceholderPresentation = usesPGCPlaceholderPresentation
        self.runtimeSettings = runtimeSettings
        self.summaryBlocks = summaryBlocks
        self.cellEnvironment = cellEnvironment
        self.context = context
        self.retryRelated = retryRelated
        self.onPresentSelectionSheet = onPresentSelectionSheet
    }
    init(
        store: VideoDetailRelatedRenderStore, detailBVID: String, usesPGCPlaceholderPresentation: Bool,
        runtimeSettings: VideoDetailRuntimeSettingsSnapshot, summaryContent: AnyView,
        cellEnvironment: VideoDetailDetailCellEnvironment, context: VideoDetailDetailPageContext,
        retryRelated: @escaping () async -> Void,
        onPresentSelectionSheet: ((VideoDetailNativeSelectionSheetPayload) -> Void)? = nil
    ) {
        self.init(
            store: store, detailBVID: detailBVID, usesPGCPlaceholderPresentation: usesPGCPlaceholderPresentation,
            runtimeSettings: runtimeSettings,
            summaryBlocks: [VideoDetailSummaryBlock(id: .primary, estimatedHeight: 220, content: summaryContent)],
            cellEnvironment: cellEnvironment, context: context, retryRelated: retryRelated,
            onPresentSelectionSheet: onPresentSelectionSheet)
    }
    func makeCoordinator() -> Coordinator { Coordinator(props: coordinatorProps) }
    func makeUIView(context: Context) -> VideoDetailDetailCollectionContainerView {
        let collectionView = context.coordinator.makeCollectionView()
        let container = VideoDetailDetailCollectionContainerView(
            collectionView: collectionView, usesSheetChrome: self.context.usesSheetChrome,
            contentTapGuard: self.context.contentTapGuard)
        context.coordinator.attach(to: collectionView, in: container, scrollAdjustment: self.context.scrollAdjustment)
        return container
    }
    func updateUIView(_ container: VideoDetailDetailCollectionContainerView, context: Context) {
        container.touchTravelObserver.tapGuard = self.context.contentTapGuard
        context.coordinator.update(
            props: coordinatorProps, container: container, scrollAdjustment: self.context.scrollAdjustment)
    }
    static func dismantleUIView(_ container: VideoDetailDetailCollectionContainerView, coordinator: Coordinator) {
        container.touchTravelObserver.tapGuard = nil
        if container.usesSheetChrome {
            container.slideView.removeGestureRecognizer(container.touchTravelObserver)
        }
        coordinator.detach(from: container)
    }
    private var coordinatorProps: Coordinator.Props {
        Coordinator.Props(
            store: store, detailBVID: detailBVID, usesPGCPlaceholderPresentation: usesPGCPlaceholderPresentation,
            runtimeSettings: runtimeSettings, summaryBlocks: summaryBlocks, cellEnvironment: cellEnvironment,
            context: context, retryRelated: retryRelated, onPresentSelectionSheet: onPresentSelectionSheet)
    }
}

@MainActor extension VideoDetailDetailCollectionViewHost {
    nonisolated enum Section: Int, Hashable, Sendable {
        case summary = 0
        case relatedHeader = 1
        case relatedContent = 2
    }

    nonisolated enum Item: Hashable, Sendable {
        case summaryBlock(VideoDetailSummaryBlockID)
        case relatedHeader
        case relatedVideo(String)
        case placeholder(Int)
        case failed(String)
        case empty
    }

    final class Coordinator: NSObject, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
        struct Props {
            let store: VideoDetailRelatedRenderStore
            let detailBVID: String
            let usesPGCPlaceholderPresentation: Bool
            let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
            let summaryBlocks: [VideoDetailSummaryBlock]
            let cellEnvironment: VideoDetailDetailCellEnvironment
            let context: VideoDetailDetailPageContext
            let retryRelated: () async -> Void
            let onPresentSelectionSheet: ((VideoDetailNativeSelectionSheetPayload) -> Void)?
        }

        private static func summaryReuseID(for blockID: VideoDetailSummaryBlockID) -> String {
            switch blockID {
            case .primary: "detail.summary.primary.cell"
            case .info: "detail.summary.info.cell"
            case .actions: "detail.summary.actions.cell"
            case .expandedDescription: "detail.summary.expandedDescription.cell"
            case .ugcSeason: "detail.summary.season.cell"
            case .pageMenu: "detail.summary.page.cell"
            }
        }
        private static let nativeInfoCellReuseID = "detail.summary.nativeInfo.cell"
        private static let nativeActionsCellReuseID = "detail.summary.nativeActions.cell"
        private static let nativeExpandedDescriptionCellReuseID = "detail.summary.nativeExpandedDescription.cell"
        private static let nativeCompactEntryCellReuseID = "detail.summary.nativeCompactEntry.cell"
        private static let headerCellReuseID = "detail.related.nativeHeader.cell"
        private static let relatedRowCellReuseID = "detail.related.nativeRow.cell"
        private static let placeholderCellReuseID = "detail.related.nativePlaceholder.cell"
        private static let stateCellReuseID = "detail.related.nativeState.cell"

        private var props: Props
        private weak var containerView: VideoDetailDetailCollectionContainerView?
        private weak var collectionView: VideoDetailDetailCollectionView?
        private var dataSource: UICollectionViewDiffableDataSource<Section, Item>?
        private var storeCancellable: AnyCancellable?
        private var descriptionCancellable: AnyCancellable?
        private weak var subscribedDescriptionStore: VideoDetailDescriptionRenderStore?
        private var pageSelectorCancellable: AnyCancellable?
        private weak var subscribedPageSelectorStore: VideoDetailPageSelectorRenderStore?
        private var interactionCancellable: AnyCancellable?
        private weak var subscribedInteractionStore: VideoDetailInteractionRenderStore?
        private var placeholderCancellable: AnyCancellable?
        private weak var subscribedPlaceholderStore: VideoDetailPlayerPlaceholderRenderStore?
        private var watchLaterCancellable: AnyCancellable?
        private weak var subscribedLibraryStore: LibraryStore?
        private var sessionCancellable: AnyCancellable?
        private weak var subscribedSessionStore: SessionStore?
        private var nativeActionsStateController = VideoDetailNativeActionsStateController()
        private var isNativeInfoExpanded = false
        private var lastNativeInfoVideoIdentity = ""
        private var lastInfoContentSizeCategory: UIContentSizeCategory?
        private var pendingDeferredInfoLayoutRefresh = false
        private var pendingDeferredSummarySnapshotRefresh = false
        private var cachedNativeInfoLayout: VideoDetailNativeInfoMeasuredLayout?
        private var cachedNativeActionsLayout: VideoDetailNativeActionsLayout?
        private var cachedNativeExpandedDescriptionLayout: VideoDetailNativeExpandedDescriptionLayout?
        private var cachedNativeCompactEntryLayouts: [VideoDetailSummaryBlockID: VideoDetailNativeCompactEntryLayout] = [:]
        private var lastConfiguredSummarySignatures: [VideoDetailSummaryBlockID: String] = [:]
        private let prefetchTasks = RelatedImagePrefetchTasks()
        private var deferredPrepareTask: Task<Void, Never>?
        private var preparedRowsConfigKey: String = ""
        private var preloadTask: Task<Void, Never>?
        private var pendingHighlightPrewarmTask: Task<Void, Never>?
        private var triggeredHighlightPrewarmBVID: String?
        private var selectedVideoBVIDDuringHighlight: String?
        private static let highlightPrewarmDebounceNanoseconds: UInt64 = 45_000_000
        private let suppressionScopeID = UUID()
        private var lastScrollPhase: ScrollPhase = .idle
        private let videoLifetime: VideoDetailRelatedVideoLifetime
        private var itemsByID: [String: VideoDetailRelatedDisplayItem] = [:]
        private var preparedRowsByID: [String: VideoDetailRelatedPreparedRow] = [:]
        private var orderedRelatedIDs: [String] = []
        private var isAttached = false
        private var refreshScheduled = false
        private var lastRenderedShowsGridItems = false
        private var lastRenderedColumnCount = 1
        private var lastRenderedHorizontalPadding: CGFloat = 0
        private var lastRenderedTopContentPadding: CGFloat = 0
        private var lastRenderedRowHeight: CGFloat = 0
        private var lastRenderedSummaryBlockIDs: [VideoDetailSummaryBlockID] = []
        private var summaryBlocksByID: [VideoDetailSummaryBlockID: VideoDetailSummaryBlock] = [:]
        private var measuredSummaryHeights: [VideoDetailSummaryBlockID: CGFloat] = [:]
        private var summaryHeightUpdateScheduled = false
        private var pendingSummaryHeightAnimated = false
        private var typographyCache: VideoDetailRelatedTypographyCache?
        private var appliedTopInset: CGFloat = 0
        private var appliedScrollAdjustmentToken: Int?
        private var isApplyingScrollAdjustment = false
        private var virtualScrollOffset: CGFloat = 0
        private var lastReportedVirtualScrollOffset: CGFloat?
        private var pendingReportedScroll: (tab: VideoDetailContentTab, offset: CGFloat)?
        private var isReportScheduled = false
        private var hasUserScrolled = false
        private var isUpdatingView = false

        init(props: Props) {
            self.props = props
            videoLifetime = VideoDetailRelatedVideoLifetime(videoID: props.detailBVID)
            super.init()
        }

        func makeCollectionView() -> VideoDetailDetailCollectionView {
            let layout = makeCompositionalLayout()
            let view = VideoDetailDetailCollectionView(frame: .zero, collectionViewLayout: layout)
            view.backgroundColor = .clear
            view.alwaysBounceVertical = true
            view.alwaysBounceHorizontal = false
            view.showsVerticalScrollIndicator = props.context.showsVerticalScrollIndicator
            view.showsHorizontalScrollIndicator = false
            view.contentInsetAdjustmentBehavior = .never
            view.keyboardDismissMode = .onDrag
            view.selfSizingInvalidation = .enabled
            view.enforcesVerticalPanPolicy = props.context.usesSheetChrome
            if props.context.showsTopEdgeEffect {
                view.topEdgeEffect.style = .automatic
                view.topEdgeEffect.isHidden = false
            }
            view.accessibilityIdentifier = "video.detail.collection"
            view.delegate = self
            view.prefetchDataSource = self
            return view
        }

        private func currentRelatedLayout(forWidth width: CGFloat? = nil) -> VideoDetailRelatedListLayout {
            let resolvedWidth = max(width ?? collectionView?.bounds.width ?? props.context.layoutWidth, 1)
            return VideoDetailRelatedListLayout(
                layoutWidth: resolvedWidth, horizontalPadding: props.context.standardHorizontalInset,
                isAccessibilityDynamicType: props.cellEnvironment.dynamicTypeSize.isAccessibilitySize,
                coverAspectRatio: props.cellEnvironment.videoCoverAspectRatio)
        }

        private func currentContentSizeCategory() -> UIContentSizeCategory {
            collectionView?.traitCollection.preferredContentSizeCategory
                ?? UIApplication.shared.preferredContentSizeCategory
        }

        private func currentTypographyCache() -> VideoDetailRelatedTypographyCache {
            let category = currentContentSizeCategory()
            if let existing = typographyCache, existing.contentSizeCategory == category {
                return existing
            }
            let created = VideoDetailRelatedTypographyCache(contentSizeCategory: category)
            typographyCache = created
            return created
        }

        private func deterministicRelatedRowHeight(for layout: VideoDetailRelatedListLayout) -> CGFloat {
            let typography = currentTypographyCache()
            let bodyHeight = max(layout.coverSize.height, typography.textColumnHeight)
            return ceil(bodyHeight) + VideoDetailRelatedStyle.rowVerticalPadding * 2
        }

        private func relatedHeaderHeight(displayScale: CGFloat) -> CGFloat {
            let hairline = 1 / max(displayScale, 2)
            return ceil(
                hairline + VideoDetailRelatedStyle.headerTopPadding + currentTypographyCache().headerFont.lineHeight)
        }

        private func currentNativeInfoSpec() -> VideoDetailNativeInfoSpec? {
            summaryBlocksByID[.info]?.nativeInfo ?? props.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo
        }

        private func currentNativeActionsSpec() -> VideoDetailNativeActionsSpec? {
            summaryBlocksByID[.actions]?.nativeActions
                ?? props.summaryBlocks.first(where: { $0.id == .actions })?.nativeActions
        }

        private func recomputeNativeActionsLayout(forWidth width: CGFloat? = nil) -> VideoDetailNativeActionsLayout? {
            guard let spec = currentNativeActionsSpec() else {
                cachedNativeActionsLayout = nil
                return nil
            }
            nativeActionsStateController.syncFromStores(interactionStore: spec.interactionStore)
            let resolvedWidth = max(width ?? collectionView?.bounds.width ?? props.context.layoutWidth, 1)
            let layout = VideoDetailNativeActionsLayoutCalculator.measure(
                spec: spec,
                layoutWidth: resolvedWidth,
                standardHorizontalInset: props.context.standardHorizontalInset,
                isDuoUnfoldedInnerDisplay: props.cellEnvironment.isDuoUnfoldedInnerDisplay,
                actionButtonStyle: props.cellEnvironment.actionButtonStyle,
                showsActionCounts: props.cellEnvironment.showsActionCounts,
                contentSizeCategory: currentContentSizeCategory(),
                isAccessibilityDynamicType: props.cellEnvironment.dynamicTypeSize.isAccessibilitySize,
                activeFallbackMessage: nativeActionsStateController.visibleFallbackMessage,
                activeInteractionMessage: nativeActionsStateController.activeInteractionMessage(
                    from: spec.interactionStore))
            cachedNativeActionsLayout = layout
            measuredSummaryHeights[.actions] = layout.totalHeight
            return layout
        }

        private func applyNativeActionsUpdate(animated: Bool) {
            guard let collectionView, let spec = currentNativeActionsSpec() else { return }
            let previousHeight = cachedNativeActionsLayout?.totalHeight
            guard let newLayout = recomputeNativeActionsLayout(forWidth: collectionView.bounds.width) else { return }
            if let indexPath = dataSource?.indexPath(for: .summaryBlock(.actions)),
                let cell = collectionView.cellForItem(at: indexPath) as? VideoDetailActionsNativeCollectionViewCell
            {
                cell.configure(
                    layout: newLayout,
                    spec: spec,
                    environment: props.cellEnvironment,
                    stateController: nativeActionsStateController,
                    animatedTransitions: animated)
            }
            let heightChanged = previousHeight.map { abs($0 - newLayout.totalHeight) > 0.5 } ?? false
            if heightChanged, !collectionView.isTracking && !collectionView.isDecelerating {
                if animated, !UIAccessibility.isReduceMotionEnabled {
                    UIView.animate(
                        withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction]
                    ) {
                        collectionView.performBatchUpdates(nil)
                        collectionView.layoutIfNeeded()
                    }
                } else {
                    UIView.performWithoutAnimation {
                        collectionView.collectionViewLayout.invalidateLayout()
                        collectionView.layoutIfNeeded()
                    }
                }
                updateBottomInset(in: collectionView)
            }
        }

        private func recomputeNativeInfoLayout(forWidth width: CGFloat? = nil) -> VideoDetailNativeInfoMeasuredLayout? {
            guard let spec = currentNativeInfoSpec() else {
                cachedNativeInfoLayout = nil
                cachedNativeExpandedDescriptionLayout = nil
                return nil
            }
            let resolvedWidth = max(width ?? collectionView?.bounds.width ?? props.context.layoutWidth, 1)
            let contentSizeCategory = currentContentSizeCategory()
            let appThemeTintColor = UIColor(props.cellEnvironment.appThemeTintColor)
            let layout = VideoDetailNativeInfoLayoutCalculator.measure(
                store: spec.descriptionStore,
                isExpanded: isNativeInfoExpanded,
                defaultExpanded: spec.defaultExpanded,
                omitsExpandedContent: spec.defaultExpanded,
                showsTags: spec.showsTags,
                layoutWidth: resolvedWidth,
                standardHorizontalInset: props.context.standardHorizontalInset,
                isDuoUnfoldedInnerDisplay: props.cellEnvironment.isDuoUnfoldedInnerDisplay,
                contentSizeCategory: contentSizeCategory,
                appThemeTintColor: appThemeTintColor,
                timestampDurationLimitSeconds: spec.commentTimestampJumpContext?.videoDurationSeconds)
            lastInfoContentSizeCategory = contentSizeCategory
            cachedNativeInfoLayout = layout
            measuredSummaryHeights[.info] = layout.totalHeight

            if spec.defaultExpanded {
                let expandedLayout = VideoDetailNativeExpandedDescriptionLayoutCalculator.measure(
                    store: spec.descriptionStore,
                    showsTags: spec.showsTags,
                    layoutWidth: resolvedWidth,
                    standardHorizontalInset: props.context.standardHorizontalInset,
                    contentSizeCategory: contentSizeCategory,
                    appThemeTintColor: appThemeTintColor,
                    timestampDurationLimitSeconds: spec.commentTimestampJumpContext?.videoDurationSeconds)
                cachedNativeExpandedDescriptionLayout = expandedLayout
                if expandedLayout.hasContent {
                    measuredSummaryHeights[.expandedDescription] = expandedLayout.totalHeight
                } else {
                    measuredSummaryHeights.removeValue(forKey: .expandedDescription)
                }
            } else {
                cachedNativeExpandedDescriptionLayout = nil
                measuredSummaryHeights.removeValue(forKey: .expandedDescription)
            }
            return layout
        }

        private func recomputeNativeCompactEntryLayout(
            for blockID: VideoDetailSummaryBlockID, width: CGFloat? = nil
        ) -> VideoDetailNativeCompactEntryLayout? {
            guard let spec = summaryBlocksByID[blockID]?.nativeCompactEntry
                ?? props.summaryBlocks.first(where: { $0.id == blockID })?.nativeCompactEntry
            else {
                cachedNativeCompactEntryLayouts.removeValue(forKey: blockID)
                return nil
            }
            let resolvedWidth = max(width ?? collectionView?.bounds.width ?? props.context.layoutWidth, 1)
            let layout = VideoDetailNativeCompactEntryLayoutCalculator.measure(
                spec: spec,
                layoutWidth: resolvedWidth,
                standardHorizontalInset: props.context.standardHorizontalInset,
                contentSizeCategory: currentContentSizeCategory())
            cachedNativeCompactEntryLayouts[blockID] = layout
            measuredSummaryHeights[blockID] = layout.totalHeight
            return layout
        }

        private func resolvedSummaryHeight(for blockID: VideoDetailSummaryBlockID) -> CGFloat {
            if blockID == .info, currentNativeInfoSpec() != nil {
                if let cached = cachedNativeInfoLayout, cached.totalHeight > 1 { return cached.totalHeight }
                if let measured = recomputeNativeInfoLayout() { return measured.totalHeight }
            }
            if blockID == .actions, currentNativeActionsSpec() != nil {
                if let cached = cachedNativeActionsLayout, cached.totalHeight > 1 { return cached.totalHeight }
                if let measured = recomputeNativeActionsLayout() { return measured.totalHeight }
            }
            if blockID == .expandedDescription, currentNativeInfoSpec()?.defaultExpanded == true {
                if let cached = cachedNativeExpandedDescriptionLayout, cached.hasContent { return cached.totalHeight }
                _ = recomputeNativeInfoLayout()
                if let cached = cachedNativeExpandedDescriptionLayout, cached.hasContent { return cached.totalHeight }
            }
            if summaryBlocksByID[blockID]?.nativeCompactEntry != nil {
                if let cached = cachedNativeCompactEntryLayouts[blockID], cached.totalHeight > 1 {
                    return cached.totalHeight
                }
                if let measured = recomputeNativeCompactEntryLayout(for: blockID) { return measured.totalHeight }
            }
            if let measured = measuredSummaryHeights[blockID], measured > 1 { return measured }
            return summaryBlocksByID[blockID]?.estimatedHeight ?? 120
        }

        private func handleNativeInfoURLTap(_ url: URL) {
            if let jump = BiliCommentTimestampExtractor.parseLinkURL(url),
                let ctx = currentNativeInfoSpec()?.commentTimestampJumpContext
            {
                Haptics.light()
                ctx.onSeek(TimeInterval(jump.seconds), jump.label)
            } else {
                props.cellEnvironment.openAppURL?(url)
            }
        }

        private func handleNativeTagSearch(_ keyword: String) {
            let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            props.cellEnvironment.openSearchKeyword?(trimmed)
        }

        private func handleNativeToast(_ message: String) {
            props.cellEnvironment.onToast?(message)
        }

        private func toggleNativeInfoExpansion() {
            guard let spec = currentNativeInfoSpec(), !spec.defaultExpanded else { return }
            isNativeInfoExpanded.toggle()
            guard let collectionView, let newLayout = recomputeNativeInfoLayout(forWidth: collectionView.bounds.width)
            else { return }
            if let indexPath = dataSource?.indexPath(for: .summaryBlock(.info)),
                let cell = collectionView.cellForItem(at: indexPath) as? VideoDetailInfoNativeCollectionViewCell
            {
                cell.configure(
                    layout: newLayout, contentSizeCategory: currentContentSizeCategory(),
                    appThemeTintColor: UIColor(props.cellEnvironment.appThemeTintColor), animatedChevron: true,
                    onToggleExpand: { [weak self] in self?.toggleNativeInfoExpansion() },
                    onURLTap: { [weak self] url in self?.handleNativeInfoURLTap(url) },
                    onTagSearch: { [weak self] keyword in self?.handleNativeTagSearch(keyword) },
                    onToast: { [weak self] message in self?.handleNativeToast(message) })
            }
            if UIAccessibility.isReduceMotionEnabled {
                UIView.performWithoutAnimation {
                    collectionView.collectionViewLayout.invalidateLayout()
                    collectionView.layoutIfNeeded()
                }
            } else {
                UIView.animate(
                    withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    collectionView.performBatchUpdates(nil)
                    collectionView.layoutIfNeeded()
                }
            }
            updateBottomInset(in: collectionView)
        }

        private func flushDeferredInfoLayoutRefreshIfNeeded(in collectionView: UICollectionView) {
            guard pendingDeferredInfoLayoutRefresh || pendingDeferredSummarySnapshotRefresh,
                !collectionView.isTracking, !collectionView.isDecelerating
            else { return }
            let needsSnapshotRefresh = pendingDeferredSummarySnapshotRefresh
            pendingDeferredSummarySnapshotRefresh = false
            pendingDeferredInfoLayoutRefresh = false
            if needsSnapshotRefresh {
                refreshSnapshot(reloadAll: false)
                UIView.performWithoutAnimation {
                    collectionView.layoutIfNeeded()
                }
                return
            }
            if UIAccessibility.isReduceMotionEnabled {
                UIView.performWithoutAnimation {
                    collectionView.collectionViewLayout.invalidateLayout()
                    collectionView.layoutIfNeeded()
                }
            } else {
                UIView.animate(
                    withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    collectionView.performBatchUpdates(nil)
                    collectionView.layoutIfNeeded()
                }
            }
            updateBottomInset(in: collectionView)
        }

        private func applyNativeInfoStoreUpdate() {
            guard let spec = currentNativeInfoSpec() else {
                if currentNativeActionsSpec() != nil {
                    applyNativeActionsUpdate(animated: false)
                }
                return
            }
            let identity = spec.descriptionStore.videoIdentity
            if !lastNativeInfoVideoIdentity.isEmpty, !identity.isEmpty, lastNativeInfoVideoIdentity != identity {
                isNativeInfoExpanded = spec.defaultExpanded
            }
            if !identity.isEmpty { lastNativeInfoVideoIdentity = identity }

            guard let collectionView else { return }
            let previousHeight = cachedNativeInfoLayout?.totalHeight
            let previousHasExpandedDesc = cachedNativeExpandedDescriptionLayout?.hasContent ?? false
            let previousExpandedDescHeight = cachedNativeExpandedDescriptionLayout?.totalHeight
            guard let newLayout = recomputeNativeInfoLayout(forWidth: collectionView.bounds.width) else { return }
            let currentHasExpandedDesc = cachedNativeExpandedDescriptionLayout?.hasContent ?? false
            let currentExpandedDescHeight = cachedNativeExpandedDescriptionLayout?.totalHeight
            let appThemeTintColor = UIColor(props.cellEnvironment.appThemeTintColor)

            if let indexPath = dataSource?.indexPath(for: .summaryBlock(.info)),
                let cell = collectionView.cellForItem(at: indexPath) as? VideoDetailInfoNativeCollectionViewCell
            {
                cell.configure(
                    layout: newLayout, contentSizeCategory: currentContentSizeCategory(),
                    appThemeTintColor: appThemeTintColor, animatedChevron: false,
                    onToggleExpand: { [weak self] in self?.toggleNativeInfoExpansion() },
                    onURLTap: { [weak self] url in self?.handleNativeInfoURLTap(url) },
                    onTagSearch: { [weak self] keyword in self?.handleNativeTagSearch(keyword) },
                    onToast: { [weak self] message in self?.handleNativeToast(message) })
            }
            if previousHasExpandedDesc != currentHasExpandedDesc {
                if collectionView.isTracking || collectionView.isDecelerating {
                    pendingDeferredSummarySnapshotRefresh = true
                    pendingDeferredInfoLayoutRefresh = true
                } else {
                    refreshSnapshot(reloadAll: false)
                }
                return
            }
            if let expandedLayout = cachedNativeExpandedDescriptionLayout, expandedLayout.hasContent,
                let indexPath = dataSource?.indexPath(for: .summaryBlock(.expandedDescription)),
                let cell = collectionView.cellForItem(at: indexPath)
                    as? VideoDetailExpandedDescriptionCollectionViewCell
            {
                cell.configure(
                    layout: expandedLayout, contentSizeCategory: currentContentSizeCategory(),
                    appThemeTintColor: appThemeTintColor,
                    onURLTap: { [weak self] url in self?.handleNativeInfoURLTap(url) },
                    onTagSearch: { [weak self] keyword in self?.handleNativeTagSearch(keyword) },
                    onToast: { [weak self] message in self?.handleNativeToast(message) })
            }
            let infoHeightChanged = previousHeight.map { abs($0 - newLayout.totalHeight) > 0.5 } ?? false
            let expandedHeightChanged: Bool = {
                switch (previousExpandedDescHeight, currentExpandedDescHeight) {
                case (let prev?, let curr?): return abs(prev - curr) > 0.5
                case (nil, .some), (.some, nil): return true
                case (nil, nil): return false
                }
            }()
            if infoHeightChanged || expandedHeightChanged {
                if collectionView.isTracking || collectionView.isDecelerating {
                    pendingDeferredInfoLayoutRefresh = true
                } else if !isUpdatingView && !UIAccessibility.isReduceMotionEnabled {
                    UIView.animate(
                        withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction]
                    ) {
                        collectionView.performBatchUpdates(nil)
                        collectionView.layoutIfNeeded()
                    }
                    updateBottomInset(in: collectionView)
                } else {
                    UIView.performWithoutAnimation {
                        collectionView.collectionViewLayout.invalidateLayout()
                        collectionView.layoutIfNeeded()
                    }
                    updateBottomInset(in: collectionView)
                }
            }
            if currentNativeActionsSpec() != nil {
                applyNativeActionsUpdate(animated: false)
            }
        }

        private func makePreparedRow(
            for item: VideoDetailRelatedDisplayItem, layout: VideoDetailRelatedListLayout, displayScale: CGFloat,
            typography: VideoDetailRelatedTypographyCache, maxPixels: Int, targetPixelSize: Int,
            textWidth: CGFloat, badgeMaxWidth: CGFloat,
            titleAttributes: [NSAttributedString.Key: Any], badgeAttributes: [NSAttributedString.Key: Any]
        ) -> VideoDetailRelatedPreparedRow {
            let display = item.display
            let statsText = VideoCompactRelatedMetadataFormatter.relatedStatsText(
                viewText: display.viewText, publishTimeText: display.publishTimeText)
            let durationText = display.durationText.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasDuration = !durationText.isEmpty && durationText != "-"
            let primaryURL = display.coverThumbnailURL(
                fitting: layout.coverSize, scale: displayScale, maximumPixelLength: maxPixels)
            let fallbackURL = display.sourceCoverURL
            let requestKey = "\(primaryURL?.absoluteString ?? fallbackURL?.absoluteString ?? "")|\(targetPixelSize)"

            let titleRect = (display.title as NSString).boundingRect(
                with: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: titleAttributes, context: nil)
            let titleHeight = min(
                max(ceil(titleRect.height), ceil(typography.titleFont.lineHeight)), typography.titleMaxTwoLineHeight)

            let badgeW: CGFloat
            let badgeH: CGFloat
            if hasDuration {
                let badgeRect = (durationText as NSString).boundingRect(
                    with: CGSize(width: badgeMaxWidth, height: 24),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: badgeAttributes, context: nil)
                badgeW = ceil(badgeRect.width) + 10
                badgeH = ceil(badgeRect.height) + 4
            } else {
                badgeW = 0
                badgeH = 0
            }

            return VideoDetailRelatedPreparedRow(
                item: item, statsText: statsText, durationText: durationText, hasDuration: hasDuration,
                primaryURL: primaryURL, fallbackURL: fallbackURL, targetPixelSize: targetPixelSize,
                requestKey: requestKey, titleHeight: titleHeight,
                durationBadgeWidth: badgeW, durationBadgeHeight: badgeH)
        }

        private func preparedRow(
            for id: String, layout: VideoDetailRelatedListLayout, displayScale: CGFloat
        ) -> VideoDetailRelatedPreparedRow? {
            if let cached = preparedRowsByID[id] { return cached }
            guard let item = itemsByID[id] else { return nil }
            let typography = currentTypographyCache()
            let prefersConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
            let maxPixels =
                prefersConservative
                ? VideoDetailRelatedStyle.conservativeCoverMaximumPixelLength
                : VideoDetailRelatedStyle.standardCoverMaximumPixelLength
            let targetPixelSize = String.biliThumbnailMaxPixelSide(
                fitting: layout.coverSize, scale: displayScale, maximumPixelLength: maxPixels)
            let textWidth = max(layout.itemWidth - layout.coverSize.width - 12, 1)
            let badgeMaxWidth = max(layout.coverSize.width - 14, 1)
            let row = makePreparedRow(
                for: item, layout: layout, displayScale: displayScale, typography: typography, maxPixels: maxPixels,
                targetPixelSize: targetPixelSize, textWidth: textWidth, badgeMaxWidth: badgeMaxWidth,
                titleAttributes: [.font: typography.titleFont], badgeAttributes: [.font: typography.badgeFont])
            preparedRowsByID[id] = row
            return row
        }

        private func rebuildPreparedRows(
            from items: [VideoDetailRelatedDisplayItem], layout: VideoDetailRelatedListLayout, displayScale: CGFloat
        ) {
            deferredPrepareTask?.cancel()
            deferredPrepareTask = nil

            let typography = currentTypographyCache()
            let prefersConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
            let maxPixels =
                prefersConservative
                ? VideoDetailRelatedStyle.conservativeCoverMaximumPixelLength
                : VideoDetailRelatedStyle.standardCoverMaximumPixelLength
            let targetPixelSize = String.biliThumbnailMaxPixelSide(
                fitting: layout.coverSize, scale: displayScale, maximumPixelLength: maxPixels)
            let textWidth = max(layout.itemWidth - layout.coverSize.width - 12, 1)
            let badgeMaxWidth = max(layout.coverSize.width - 14, 1)
            let configKey =
                "\(Int(textWidth.rounded()))|\(Int(layout.coverSize.width.rounded()))|\(Int(displayScale.rounded()))|\(typography.contentSizeCategory.rawValue)|\(prefersConservative)"
            let canReuseExisting = preparedRowsConfigKey == configKey
            preparedRowsConfigKey = configKey

            let titleAttributes: [NSAttributedString.Key: Any] = [.font: typography.titleFont]
            let badgeAttributes: [NSAttributedString.Key: Any] = [.font: typography.badgeFont]

            var next = Dictionary<String, VideoDetailRelatedPreparedRow>(minimumCapacity: items.count)
            var deferredItems: [VideoDetailRelatedDisplayItem] = []
            let syncLimit = VideoDetailRelatedStyle.initialSyncPrepareRowLimit

            for (index, item) in items.enumerated() {
                if canReuseExisting, let existing = preparedRowsByID[item.id], existing.item == item {
                    next[item.id] = existing
                    continue
                }
                if index < syncLimit {
                    next[item.id] = makePreparedRow(
                        for: item, layout: layout, displayScale: displayScale, typography: typography,
                        maxPixels: maxPixels, targetPixelSize: targetPixelSize, textWidth: textWidth,
                        badgeMaxWidth: badgeMaxWidth, titleAttributes: titleAttributes,
                        badgeAttributes: badgeAttributes)
                } else {
                    deferredItems.append(item)
                }
            }
            preparedRowsByID = next

            guard !deferredItems.isEmpty else { return }
            let expectedConfigKey = configKey
            let generation = videoLifetime.generation
            deferredPrepareTask = Task(priority: .utility) { @MainActor [weak self] in
                await Task.yield()
                guard let self, !Task.isCancelled, self.videoLifetime.isCurrent(generation),
                    self.preparedRowsConfigKey == expectedConfigKey
                else { return }
                let chunkSize = 4
                for (offset, item) in deferredItems.enumerated() {
                    if Task.isCancelled || !self.videoLifetime.isCurrent(generation)
                        || self.preparedRowsConfigKey != expectedConfigKey { return }
                    if self.preparedRowsByID[item.id] == nil {
                        self.preparedRowsByID[item.id] = self.makePreparedRow(
                            for: item, layout: layout, displayScale: displayScale, typography: typography,
                            maxPixels: maxPixels, targetPixelSize: targetPixelSize, textWidth: textWidth,
                            badgeMaxWidth: badgeMaxWidth, titleAttributes: titleAttributes,
                            badgeAttributes: badgeAttributes)
                    }
                    if (offset + 1) % chunkSize == 0 {
                        await Task.yield()
                    }
                }
                guard !Task.isCancelled, self.videoLifetime.isCurrent(generation),
                    self.preparedRowsConfigKey == expectedConfigKey
                else { return }
                self.deferredPrepareTask = nil
            }
        }

        private func handleSummaryMeasuredHeight(_ height: CGFloat, for blockID: VideoDetailSummaryBlockID) {
            let hadPreviousMeasurement = measuredSummaryHeights[blockID] != nil
            let current = measuredSummaryHeights[blockID] ?? summaryBlocksByID[blockID]?.estimatedHeight ?? 120
            guard abs(height - current) > 0.5 else { return }
            measuredSummaryHeights[blockID] = height
            let shouldAnimate =
                hadPreviousMeasurement && !isUpdatingView && !UIAccessibility.isReduceMotionEnabled
            if shouldAnimate {
                pendingSummaryHeightAnimated = true
            }
            guard !summaryHeightUpdateScheduled else { return }
            summaryHeightUpdateScheduled = true
            let generation = videoLifetime.generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.videoLifetime.isCurrent(generation) else { return }
                let animate = self.pendingSummaryHeightAnimated
                self.summaryHeightUpdateScheduled = false
                self.pendingSummaryHeightAnimated = false
                guard let collectionView = self.collectionView else { return }
                guard !collectionView.isTracking && !collectionView.isDecelerating else { return }
                if animate {
                    UIView.animate(
                        withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction]
                    ) {
                        collectionView.performBatchUpdates(nil)
                        collectionView.layoutIfNeeded()
                    }
                } else {
                    UIView.performWithoutAnimation {
                        collectionView.collectionViewLayout.invalidateLayout()
                        collectionView.layoutIfNeeded()
                    }
                }
                self.updateBottomInset(in: collectionView)
            }
        }

        private func makeCompositionalLayout() -> UICollectionViewCompositionalLayout {
            let configuration = UICollectionViewCompositionalLayoutConfiguration()
            configuration.scrollDirection = .vertical
            return UICollectionViewCompositionalLayout(
                sectionProvider: { [weak self] sectionIndex, environment in
                    guard let self else { return nil }
                    guard let sectionID = self.dataSource?.sectionIdentifier(for: sectionIndex) else { return nil }
                    let width = max(environment.container.effectiveContentSize.width, self.props.context.layoutWidth, 1)
                    let relatedLayout = self.currentRelatedLayout(forWidth: width)
                    switch sectionID {
                    case .summary:
                        let blockIDs =
                            self.lastRenderedSummaryBlockIDs.isEmpty ? [.primary] : self.lastRenderedSummaryBlockIDs
                        var totalHeight: CGFloat = 0
                        let subitems: [NSCollectionLayoutItem] = blockIDs.enumerated().map { index, blockID in
                            let itemHeight = self.resolvedSummaryHeight(for: blockID)
                            let gapAfter: CGFloat =
                                index + 1 < blockIDs.count
                                ? VideoDetailSummarySpacingPolicy.spacing(after: blockID, before: blockIDs[index + 1])
                                : 0
                            totalHeight += itemHeight + gapAfter
                            let item = NSCollectionLayoutItem(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0),
                                    heightDimension: .absolute(itemHeight)))
                            if gapAfter > 0 {
                                item.edgeSpacing = NSCollectionLayoutEdgeSpacing(
                                    leading: nil, top: nil, trailing: nil, bottom: .fixed(gapAfter))
                            }
                            return item
                        }
                        let group = NSCollectionLayoutGroup.vertical(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0),
                                heightDimension: .absolute(max(totalHeight, 1))),
                            subitems: subitems)
                        group.interItemSpacing = .fixed(0)
                        let section = NSCollectionLayoutSection(group: group)
                        section.contentInsetsReference = .none
                        section.contentInsets = NSDirectionalEdgeInsets(
                            top: self.props.context.topContentPadding, leading: 0, bottom: 0, trailing: 0)
                        return section
                    case .relatedHeader:
                        let displayScale = self.collectionView?.traitCollection.displayScale ?? 3
                        let headerHeight = self.relatedHeaderHeight(displayScale: displayScale)
                        let item = NSCollectionLayoutItem(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(headerHeight)))
                        let group = NSCollectionLayoutGroup.vertical(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(headerHeight)),
                            subitems: [item])
                        let section = NSCollectionLayoutSection(group: group)
                        section.contentInsetsReference = .none
                        section.contentInsets = NSDirectionalEdgeInsets(
                            top: VideoDetailRelatedStyle.sectionTopPadding, leading: relatedLayout.horizontalPadding,
                            bottom: VideoDetailRelatedStyle.sectionSpacing, trailing: relatedLayout.horizontalPadding)
                        return section
                    case .relatedContent:
                        if self.lastRenderedShowsGridItems {
                            let rowHeight = self.deterministicRelatedRowHeight(for: relatedLayout)
                            if relatedLayout.columnCount > 1 {
                                let itemWidth = 1.0 / CGFloat(relatedLayout.columnCount)
                                let item = NSCollectionLayoutItem(
                                    layoutSize: NSCollectionLayoutSize(
                                        widthDimension: .fractionalWidth(itemWidth),
                                        heightDimension: .absolute(rowHeight)))
                                let group = NSCollectionLayoutGroup.horizontal(
                                    layoutSize: NSCollectionLayoutSize(
                                        widthDimension: .fractionalWidth(1.0),
                                        heightDimension: .absolute(rowHeight)),
                                    repeatingSubitem: item, count: relatedLayout.columnCount)
                                group.interItemSpacing = .fixed(VideoDetailRelatedStyle.gridColumnSpacing)
                                let section = NSCollectionLayoutSection(group: group)
                                section.contentInsetsReference = .none
                                section.interGroupSpacing = VideoDetailRelatedStyle.gridRowSpacing
                                section.contentInsets = NSDirectionalEdgeInsets(
                                    top: 0, leading: relatedLayout.horizontalPadding,
                                    bottom: VideoDetailRelatedStyle.sectionBottomPadding,
                                    trailing: relatedLayout.horizontalPadding)
                                return section
                            } else {
                                let item = NSCollectionLayoutItem(
                                    layoutSize: NSCollectionLayoutSize(
                                        widthDimension: .fractionalWidth(1.0),
                                        heightDimension: .absolute(rowHeight)))
                                let group = NSCollectionLayoutGroup.vertical(
                                    layoutSize: NSCollectionLayoutSize(
                                        widthDimension: .fractionalWidth(1.0),
                                        heightDimension: .absolute(rowHeight)),
                                    subitems: [item])
                                let section = NSCollectionLayoutSection(group: group)
                                section.contentInsetsReference = .none
                                section.interGroupSpacing = 0
                                section.contentInsets = NSDirectionalEdgeInsets(
                                    top: 0, leading: relatedLayout.horizontalPadding,
                                    bottom: VideoDetailRelatedStyle.sectionBottomPadding,
                                    trailing: relatedLayout.horizontalPadding)
                                return section
                            }
                        } else {
                            let item = NSCollectionLayoutItem(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(140)))
                            let group = NSCollectionLayoutGroup.vertical(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(140)),
                                subitems: [item])
                            let section = NSCollectionLayoutSection(group: group)
                            section.contentInsetsReference = .none
                            section.interGroupSpacing = 0
                            section.contentInsets = NSDirectionalEdgeInsets(
                                top: 0, leading: relatedLayout.horizontalPadding,
                                bottom: VideoDetailRelatedStyle.sectionBottomPadding,
                                trailing: relatedLayout.horizontalPadding)
                            return section
                        }
                    }
                }, configuration: configuration)
        }

        func attach(
            to view: VideoDetailDetailCollectionView, in container: VideoDetailDetailCollectionContainerView,
            scrollAdjustment: VideoDetailScrollAdjustment?
        ) {
            guard !isAttached else { return }
            isAttached = true
            containerView = container
            collectionView = view
            view.onLayout = { [weak self] in self?.handleCollectionViewLayout() }
            for blockID in [VideoDetailSummaryBlockID.primary, .info, .actions, .expandedDescription, .ugcSeason, .pageMenu] {
                view.register(
                    VideoDetailSummaryCollectionViewCell.self,
                    forCellWithReuseIdentifier: Self.summaryReuseID(for: blockID))
            }
            view.register(
                VideoDetailInfoNativeCollectionViewCell.self, forCellWithReuseIdentifier: Self.nativeInfoCellReuseID)
            view.register(
                VideoDetailActionsNativeCollectionViewCell.self,
                forCellWithReuseIdentifier: Self.nativeActionsCellReuseID)
            view.register(
                VideoDetailExpandedDescriptionCollectionViewCell.self,
                forCellWithReuseIdentifier: Self.nativeExpandedDescriptionCellReuseID)
            nativeActionsStateController.onStateChanged = { [weak self] animated in
                self?.applyNativeActionsUpdate(animated: animated)
            }
            view.register(
                VideoDetailCompactEntryNativeCollectionViewCell.self,
                forCellWithReuseIdentifier: Self.nativeCompactEntryCellReuseID)
            view.register(
                VideoDetailRelatedHeaderCollectionViewCell.self, forCellWithReuseIdentifier: Self.headerCellReuseID)
            view.register(
                VideoDetailRelatedNativeCollectionViewCell.self,
                forCellWithReuseIdentifier: Self.relatedRowCellReuseID)
            view.register(
                VideoDetailRelatedPlaceholderCollectionViewCell.self,
                forCellWithReuseIdentifier: Self.placeholderCellReuseID)
            view.register(
                VideoDetailRelatedStateCollectionViewCell.self, forCellWithReuseIdentifier: Self.stateCellReuseID)

            let dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: view) {
                [weak self] collectionView, indexPath, item in
                guard let self else { return nil }
                return self.dequeueAndConfigureCell(in: collectionView, at: indexPath, item: item)
            }
            self.dataSource = dataSource

            appliedTopInset = props.context.sheetDriver != nil ? 0 : max(props.context.topInset, 0)
            let resolvedBottom = max(props.context.bottomInset, 0)
            view.contentInset = UIEdgeInsets(top: appliedTopInset, left: 0, bottom: resolvedBottom, right: 0)
            view.verticalScrollIndicatorInsets = UIEdgeInsets(
                top: appliedTopInset, left: 0, bottom: resolvedBottom, right: 0)
            view.contentOffset = CGPoint(x: 0, y: -appliedTopInset)
            if props.context.usesSheetChrome {
                view.isHidden = !props.context.isActive
                view.accessibilityElementsHidden = !props.context.isActive
                container.sheetChrome.setActiveTab(props.context.isActive)
                container.sheetChrome.configureBottomEdgeEffect(
                    enabled: props.context.showsBottomEdgeEffect, isActiveContent: props.context.isActive)
                container.sheetChrome.attach(to: props.context.sheetDriver)
                syncTabSwipeRegistration(collectionView: view, container: container, resetTransform: false)
            }

            subscribeToStore()
            refreshSnapshot(reloadAll: true)
            applyScrollAdjustmentIfNeeded(scrollAdjustment, in: view)
        }

        func detach(from container: VideoDetailDetailCollectionContainerView) {
            if container.usesSheetChrome {
                container.sheetChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
                container.sheetChrome.detach()
                props.context.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
            }
            storeCancellable?.cancel()
            storeCancellable = nil
            descriptionCancellable?.cancel()
            descriptionCancellable = nil
            subscribedDescriptionStore = nil
            pageSelectorCancellable?.cancel()
            pageSelectorCancellable = nil
            subscribedPageSelectorStore = nil
            interactionCancellable?.cancel()
            interactionCancellable = nil
            subscribedInteractionStore = nil
            placeholderCancellable?.cancel()
            placeholderCancellable = nil
            subscribedPlaceholderStore = nil
            watchLaterCancellable?.cancel()
            watchLaterCancellable = nil
            subscribedLibraryStore = nil
            sessionCancellable?.cancel()
            sessionCancellable = nil
            subscribedSessionStore = nil
            nativeActionsStateController.onStateChanged = nil
            nativeActionsStateController.cancelTasks()
            nativeActionsStateController = VideoDetailNativeActionsStateController()
            videoLifetime.invalidate()
            deferredPrepareTask?.cancel()
            deferredPrepareTask = nil
            refreshScheduled = false
            summaryHeightUpdateScheduled = false
            pendingSummaryHeightAnimated = false
            isReportScheduled = false
            pendingReportedScroll = nil
            cancelAllPrefetchTasks()
            preloadTask?.cancel()
            preloadTask = nil
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            triggeredHighlightPrewarmBVID = nil
            selectedVideoBVIDDuringHighlight = nil
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scope) }
            collectionView?.onLayout = nil
            collectionView?.delegate = nil
            collectionView?.prefetchDataSource = nil
            containerView = nil
            collectionView = nil
            dataSource = nil
            isAttached = false
        }

        private func resetForVideoChangeIfNeeded() {
            guard videoLifetime.transition(to: props.detailBVID) else { return }
            cancelAllPrefetchTasks()
            deferredPrepareTask?.cancel()
            deferredPrepareTask = nil
            preparedRowsConfigKey = ""
            preparedRowsByID.removeAll()
            itemsByID.removeAll()
            orderedRelatedIDs.removeAll()
            preloadTask?.cancel()
            preloadTask = nil
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            triggeredHighlightPrewarmBVID = nil
            selectedVideoBVIDDuringHighlight = nil
            measuredSummaryHeights.removeAll()
            refreshScheduled = false
            summaryHeightUpdateScheduled = false
            pendingSummaryHeightAnimated = false
            isReportScheduled = false
            pendingReportedScroll = nil
            lastReportedVirtualScrollOffset = nil
            cachedNativeInfoLayout = nil
            cachedNativeActionsLayout = nil
            cachedNativeExpandedDescriptionLayout = nil
            cachedNativeCompactEntryLayouts.removeAll()
            lastConfiguredSummarySignatures.removeAll()
            lastInfoContentSizeCategory = nil
            pendingDeferredInfoLayoutRefresh = false
            pendingDeferredSummarySnapshotRefresh = false
            nativeActionsStateController.onStateChanged = nil
            nativeActionsStateController.resetForVideoChange()
            nativeActionsStateController = VideoDetailNativeActionsStateController()
            if isAttached {
                nativeActionsStateController.onStateChanged = { [weak self] animated in
                    self?.applyNativeActionsUpdate(animated: animated)
                }
            }
            let infoSpec = props.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo
            isNativeInfoExpanded = infoSpec?.defaultExpanded ?? false
            lastNativeInfoVideoIdentity = infoSpec?.descriptionStore.videoIdentity ?? ""
        }

        func update(
            props: Props, container: VideoDetailDetailCollectionContainerView,
            scrollAdjustment: VideoDetailScrollAdjustment?
        ) {
            isUpdatingView = true
            defer { isUpdatingView = false }
            containerView = container
            let previousProps = self.props
            self.props = props

            resetForVideoChangeIfNeeded()
            let previousDefaultExpand =
                previousProps.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo?.defaultExpanded
            let currentDefaultExpand =
                props.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo?.defaultExpanded
            let previousShowsTags =
                previousProps.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo?.showsTags
            let currentShowsTags =
                props.summaryBlocks.first(where: { $0.id == .info })?.nativeInfo?.showsTags
            if let currentDefaultExpand, previousDefaultExpand != currentDefaultExpand {
                isNativeInfoExpanded = currentDefaultExpand
            }
            if previousProps.store !== props.store {
                subscribeToStore()
            }
            subscribeToDescriptionStoreIfNeeded()
            subscribeToActionsStoresIfNeeded()
            subscribeToPageSelectorStoreIfNeeded()

            guard let collectionView else { return }
            collectionView.showsVerticalScrollIndicator = props.context.showsVerticalScrollIndicator
            if props.context.usesSheetChrome {
                container.sheetChrome.setActiveTab(props.context.isActive)
                container.sheetChrome.attach(to: props.context.sheetDriver)
                if previousProps.context.tabSwipeDriver !== props.context.tabSwipeDriver {
                    previousProps.context.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
                }
                syncTabSwipeRegistration(collectionView: collectionView, container: container, resetTransform: true)
                if props.context.tabSwipeDriver?.isTransitionActive != true {
                    container.sheetChrome.configureBottomEdgeEffect(
                        enabled: props.context.showsBottomEdgeEffect, isActiveContent: props.context.isActive)
                }
            }

            let targetTopInset = props.context.sheetDriver != nil ? 0 : max(props.context.topInset, 0)
            let topInsetChanged = abs(appliedTopInset - targetTopInset) > 0.5
            if topInsetChanged {
                appliedTopInset = targetTopInset
                collectionView.contentInset.top = appliedTopInset
                collectionView.verticalScrollIndicatorInsets.top = appliedTopInset
            }
            updateBottomInset(in: collectionView)

            let layoutMetricsChanged =
                abs(previousProps.context.layoutWidth - props.context.layoutWidth) > 0.5
                || abs(previousProps.context.standardHorizontalInset - props.context.standardHorizontalInset) > 0.5
                || abs(previousProps.context.topContentPadding - props.context.topContentPadding) > 0.5
                || previousProps.cellEnvironment.videoCoverAspectRatio != props.cellEnvironment.videoCoverAspectRatio
                || previousProps.cellEnvironment.dynamicTypeSize != props.cellEnvironment.dynamicTypeSize
                || previousProps.cellEnvironment.colorScheme != props.cellEnvironment.colorScheme
                || previousProps.cellEnvironment.appContentColorScheme != props.cellEnvironment.appContentColorScheme
                || previousProps.cellEnvironment.appThemeTintColor != props.cellEnvironment.appThemeTintColor
                || previousProps.cellEnvironment.appThemeTintFillColor != props.cellEnvironment.appThemeTintFillColor
                || previousProps.cellEnvironment.actionButtonStyle != props.cellEnvironment.actionButtonStyle
                || previousProps.cellEnvironment.showsActionCounts != props.cellEnvironment.showsActionCounts
                || previousProps.cellEnvironment.isDuoUnfoldedInnerDisplay != props.cellEnvironment.isDuoUnfoldedInnerDisplay
                || previousDefaultExpand != currentDefaultExpand
                || previousShowsTags != currentShowsTags
                || previousProps.runtimeSettings.showsVideoDetailTags != props.runtimeSettings.showsVideoDetailTags
                || lastInfoContentSizeCategory != currentContentSizeCategory()
            let structureChanged =
                previousProps.usesPGCPlaceholderPresentation != props.usesPGCPlaceholderPresentation
                || previousProps.detailBVID != props.detailBVID
                || previousProps.store !== props.store
            let summaryBlockIDsChanged =
                previousProps.summaryBlocks.map(\.id) != props.summaryBlocks.map(\.id)
            let secondaryMountChanged =
                previousProps.context.mountsSecondaryContent != props.context.mountsSecondaryContent
            let summaryRevisionChanged = previousProps.context.contentRevision != props.context.contentRevision

            if layoutMetricsChanged || structureChanged {
                refreshSnapshot(reloadAll: true)
            } else {
                if secondaryMountChanged || summaryBlockIDsChanged {
                    refreshSnapshot(reloadAll: false)
                }
                if summaryRevisionChanged {
                    reconfigureSummaryCellsIfVisible()
                }
            }

            if props.context.usesSheetChrome, !collectionView.isTracking && !collectionView.isDecelerating {
                if topInsetChanged {
                    applyVirtualScrollOffset(virtualScrollOffset, to: collectionView)
                }
            }
            applyScrollAdjustmentIfNeeded(scrollAdjustment, in: collectionView)
        }

        private func subscribeToStore() {
            storeCancellable?.cancel()
            storeCancellable = props.store.$snapshot.sink { [weak self] _ in
                Task { @MainActor in self?.scheduleSnapshotRefresh() }
            }
            subscribeToDescriptionStoreIfNeeded()
            subscribeToActionsStoresIfNeeded()
            subscribeToPageSelectorStoreIfNeeded()
        }

        private func subscribeToActionsStoresIfNeeded() {
            guard let spec = currentNativeActionsSpec() else {
                interactionCancellable?.cancel()
                interactionCancellable = nil
                subscribedInteractionStore = nil
                placeholderCancellable?.cancel()
                placeholderCancellable = nil
                subscribedPlaceholderStore = nil
                watchLaterCancellable?.cancel()
                watchLaterCancellable = nil
                subscribedLibraryStore = nil
                sessionCancellable?.cancel()
                sessionCancellable = nil
                subscribedSessionStore = nil
                return
            }
            if subscribedInteractionStore !== spec.interactionStore {
                subscribedInteractionStore = spec.interactionStore
                interactionCancellable?.cancel()
                interactionCancellable = spec.interactionStore.snapshotPublisher.dropFirst().sink { [weak self] _ in
                    Task { @MainActor in self?.applyNativeActionsUpdate(animated: true) }
                }
            }
            if subscribedPlaceholderStore !== spec.placeholderStore {
                subscribedPlaceholderStore = spec.placeholderStore
                placeholderCancellable?.cancel()
                placeholderCancellable = spec.placeholderStore.snapshotPublisher.dropFirst().sink { [weak self] _ in
                    Task { @MainActor in self?.applyNativeActionsUpdate(animated: true) }
                }
            }
            let libraryStore = props.cellEnvironment.libraryStore
            if subscribedLibraryStore !== libraryStore {
                subscribedLibraryStore = libraryStore
                watchLaterCancellable?.cancel()
                watchLaterCancellable = libraryStore.$accountWatchLaterChangeRevision.removeDuplicates().dropFirst()
                    .sink { [weak self] _ in
                        Task { @MainActor in
                            self?.nativeActionsStateController.invalidateWatchLaterCache()
                            self?.applyNativeActionsUpdate(animated: false)
                        }
                    }
            }
            let sessionStore = props.cellEnvironment.sessionStore
            if subscribedSessionStore !== sessionStore {
                subscribedSessionStore = sessionStore
                sessionCancellable?.cancel()
                sessionCancellable = sessionStore.objectWillChange.sink { [weak self] _ in
                    Task { @MainActor in self?.applyNativeActionsUpdate(animated: false) }
                }
            }
        }

        private func subscribeToPageSelectorStoreIfNeeded() {
            let store =
                summaryBlocksByID[.pageMenu]?.nativeCompactEntry?.pageSelectorStore
                ?? props.summaryBlocks.first(where: { $0.id == .pageMenu })?.nativeCompactEntry?.pageSelectorStore
            guard let store else {
                pageSelectorCancellable?.cancel()
                pageSelectorCancellable = nil
                subscribedPageSelectorStore = nil
                return
            }
            guard subscribedPageSelectorStore !== store else { return }
            subscribedPageSelectorStore = store
            pageSelectorCancellable?.cancel()
            pageSelectorCancellable = store.objectWillChange.sink { [weak self] _ in
                Task { @MainActor in self?.applyNativeCompactEntryUpdate(for: .pageMenu) }
            }
        }

        private func applyNativeCompactEntryUpdate(for blockID: VideoDetailSummaryBlockID) {
            guard let collectionView, let spec = summaryBlocksByID[blockID]?.nativeCompactEntry else { return }
            guard let layout = recomputeNativeCompactEntryLayout(for: blockID, width: collectionView.bounds.width)
            else { return }
            if let indexPath = dataSource?.indexPath(for: .summaryBlock(blockID)),
                let cell = collectionView.cellForItem(at: indexPath)
                    as? VideoDetailCompactEntryNativeCollectionViewCell
            {
                cell.configure(
                    layout: layout,
                    onOpenSheet: { [weak self] in
                        self?.props.onPresentSelectionSheet?(spec.makeSheetPayload())
                    },
                    onStepItem: spec.selectItem)
            }
        }

        private func subscribeToDescriptionStoreIfNeeded() {
            let store = currentNativeInfoSpec()?.descriptionStore ?? currentNativeActionsSpec()?.descriptionStore
            guard let store else {
                descriptionCancellable?.cancel()
                descriptionCancellable = nil
                subscribedDescriptionStore = nil
                return
            }
            guard subscribedDescriptionStore !== store else { return }
            subscribedDescriptionStore = store
            if let infoSpec = currentNativeInfoSpec() {
                isNativeInfoExpanded = infoSpec.defaultExpanded
            }
            lastNativeInfoVideoIdentity = store.videoIdentity
            descriptionCancellable?.cancel()
            descriptionCancellable = store.$snapshot.dropFirst().sink { [weak self] _ in
                Task { @MainActor in self?.applyNativeInfoStoreUpdate() }
            }
        }

        private func scheduleSnapshotRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            let generation = videoLifetime.generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.videoLifetime.isCurrent(generation) else { return }
                self.refreshScheduled = false
                self.refreshSnapshot(reloadAll: false)
            }
        }

        private func handleCollectionViewLayout() {
            guard let collectionView else { return }
            let layout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            let rowHeight = deterministicRelatedRowHeight(for: layout)
            let categoryChanged = lastInfoContentSizeCategory != currentContentSizeCategory()
            if categoryChanged || layout.columnCount != lastRenderedColumnCount
                || abs(layout.horizontalPadding - lastRenderedHorizontalPadding) > 0.5
                || abs(rowHeight - lastRenderedRowHeight) > 0.5
            {
                refreshSnapshot(reloadAll: true)
            } else {
                updateBottomInset(in: collectionView)
            }
        }

        private func updateBottomInset(in collectionView: UICollectionView) {
            let baseBottom = max(props.context.bottomInset, 0)
            var resolvedBottom = baseBottom
            if props.context.usesSheetChrome, props.context.sheetDriver == nil, collectionView.bounds.height > 10 {
                let minHeight = VideoDetailShellLayout.scrollContentMinimumHeight(
                    viewportHeight: collectionView.bounds.height, expandedPlayerHeight: appliedTopInset,
                    minimumPlayerHeight: props.context.minimumPlayerHeight)
                let contentHeight = collectionView.collectionViewLayout.collectionViewContentSize.height
                if contentHeight > 0 {
                    let needed = minHeight - contentHeight - appliedTopInset
                    resolvedBottom = max(baseBottom, needed)
                }
            }
            if abs(collectionView.contentInset.bottom - resolvedBottom) > 0.5 {
                collectionView.contentInset.bottom = resolvedBottom
            }
            if abs(collectionView.verticalScrollIndicatorInsets.bottom - baseBottom) > 0.5 {
                collectionView.verticalScrollIndicatorInsets.bottom = baseBottom
            }
        }

        private func reconfigureSummaryCellsIfVisible() {
            guard let collectionView, let dataSource else { return }
            summaryBlocksByID = Dictionary(uniqueKeysWithValues: props.summaryBlocks.map { ($0.id, $0) })
            for block in props.summaryBlocks {
                guard let indexPath = dataSource.indexPath(for: .summaryBlock(block.id)) else { continue }
                if block.id == .info, block.nativeInfo != nil {
                    applyNativeInfoStoreUpdate()
                    continue
                }
                if block.id == .actions, block.nativeActions != nil {
                    applyNativeActionsUpdate(animated: false)
                    continue
                }
                if block.nativeCompactEntry != nil {
                    applyNativeCompactEntryUpdate(for: block.id)
                    continue
                }
                guard let cell = collectionView.cellForItem(at: indexPath) as? VideoDetailSummaryCollectionViewCell
                else { continue }
                let blockID = block.id
                if let signature = block.contentSignature, lastConfiguredSummarySignatures[blockID] == signature {
                    continue
                }
                if let signature = block.contentSignature {
                    lastConfiguredSummarySignatures[blockID] = signature
                } else {
                    lastConfiguredSummarySignatures.removeValue(forKey: blockID)
                }
                cell.configure(
                    rootView: AnyView(
                        block.content
                            .fixedSize(horizontal: false, vertical: true)
                            .applyingDetailCellEnvironment(props.cellEnvironment)),
                    onMeasuredHeightChange: { [weak self] height in
                        self?.handleSummaryMeasuredHeight(height, for: blockID)
                    })
            }
        }

        private func refreshSnapshot(reloadAll: Bool) {
            guard let collectionView, let dataSource else { return }
            let snapshotState = props.store.snapshot
            let relatedItems = snapshotState.relatedItems
            itemsByID = Dictionary(uniqueKeysWithValues: relatedItems.map { ($0.id, $0) })
            orderedRelatedIDs = relatedItems.map(\.id)

            let showsRelatedSection = !props.usesPGCPlaceholderPresentation
            let presentationKind: VideoDetailRelatedEmptyStatePolicy.PresentationKind
            if !props.context.mountsSecondaryContent {
                presentationKind = .loading
            } else {
                presentationKind = VideoDetailRelatedEmptyStatePolicy.presentationKind(
                    itemCount: relatedItems.count, state: snapshotState.state)
            }

            let showsGridItems: Bool
            switch presentationKind {
            case .items, .loading: showsGridItems = true
            case .empty, .failed: showsGridItems = false
            }

            summaryBlocksByID = Dictionary(uniqueKeysWithValues: props.summaryBlocks.map { ($0.id, $0) })
            if reloadAll {
                lastConfiguredSummarySignatures.removeAll()
                cachedNativeInfoLayout = nil
                cachedNativeExpandedDescriptionLayout = nil
                cachedNativeActionsLayout = nil
                cachedNativeCompactEntryLayouts.removeAll()
                pendingDeferredInfoLayoutRefresh = false
                pendingDeferredSummarySnapshotRefresh = false
            }
            _ = recomputeNativeInfoLayout(forWidth: collectionView.bounds.width)
            _ = recomputeNativeActionsLayout(forWidth: collectionView.bounds.width)
            for block in props.summaryBlocks where block.nativeCompactEntry != nil {
                _ = recomputeNativeCompactEntryLayout(for: block.id, width: collectionView.bounds.width)
            }
            let summaryBlockIDs = props.summaryBlocks.compactMap { block -> VideoDetailSummaryBlockID? in
                if block.id == .expandedDescription, block.nativeInfo != nil {
                    return cachedNativeExpandedDescriptionLayout?.hasContent == true ? .expandedDescription : nil
                }
                return block.id
            }

            let relatedLayout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            let displayScale = collectionView.traitCollection.displayScale > 0
                ? collectionView.traitCollection.displayScale : 3
            rebuildPreparedRows(from: relatedItems, layout: relatedLayout, displayScale: displayScale)
            let rowHeight = deterministicRelatedRowHeight(for: relatedLayout)
            let layoutConfigChanged =
                showsGridItems != lastRenderedShowsGridItems
                || summaryBlockIDs != lastRenderedSummaryBlockIDs
                || relatedLayout.columnCount != lastRenderedColumnCount
                || abs(relatedLayout.horizontalPadding - lastRenderedHorizontalPadding) > 0.5
                || abs(props.context.topContentPadding - lastRenderedTopContentPadding) > 0.5
                || abs(rowHeight - lastRenderedRowHeight) > 0.5
            lastRenderedShowsGridItems = showsGridItems
            lastRenderedSummaryBlockIDs = summaryBlockIDs
            lastRenderedColumnCount = relatedLayout.columnCount
            lastRenderedHorizontalPadding = relatedLayout.horizontalPadding
            lastRenderedTopContentPadding = props.context.topContentPadding
            lastRenderedRowHeight = rowHeight

            var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
            snapshot.appendSections([.summary])
            snapshot.appendItems(summaryBlockIDs.map { .summaryBlock($0) }, toSection: .summary)

            if showsRelatedSection {
                snapshot.appendSections([.relatedHeader, .relatedContent])
                snapshot.appendItems([.relatedHeader], toSection: .relatedHeader)
                switch presentationKind {
                case .items:
                    snapshot.appendItems(relatedItems.map { .relatedVideo($0.id) }, toSection: .relatedContent)
                case .loading:
                    let placeholders = (0..<VideoDetailRelatedStyle.placeholderCount).map { Item.placeholder($0) }
                    snapshot.appendItems(placeholders, toSection: .relatedContent)
                case .failed(let message):
                    snapshot.appendItems([.failed(message)], toSection: .relatedContent)
                case .empty:
                    snapshot.appendItems([.empty], toSection: .relatedContent)
                }
            }

            if layoutConfigChanged {
                collectionView.collectionViewLayout.invalidateLayout()
            }
            if reloadAll {
                dataSource.applySnapshotUsingReloadData(snapshot)
            } else {
                let previousSnapshot = dataSource.snapshot()
                var itemsToReconfigure: [Item] = []
                if previousSnapshot.indexOfItem(.relatedHeader) != nil, snapshot.indexOfItem(.relatedHeader) != nil {
                    itemsToReconfigure.append(.relatedHeader)
                }
                if !itemsToReconfigure.isEmpty {
                    snapshot.reconfigureItems(itemsToReconfigure)
                }
                dataSource.apply(snapshot, animatingDifferences: false)
            }
            updateBottomInset(in: collectionView)
        }

        private func dequeueAndConfigureCell(
            in collectionView: UICollectionView, at indexPath: IndexPath, item: Item
        ) -> UICollectionViewCell {
            let relatedLayout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            switch item {
            case .summaryBlock(let blockID):
                if blockID == .info, let block = summaryBlocksByID[blockID], block.nativeInfo != nil {
                    let cell =
                        collectionView.dequeueReusableCell(
                            withReuseIdentifier: Self.nativeInfoCellReuseID, for: indexPath)
                        as! VideoDetailInfoNativeCollectionViewCell
                    if let layout = cachedNativeInfoLayout ?? recomputeNativeInfoLayout(forWidth: collectionView.bounds.width) {
                        cell.configure(
                            layout: layout, contentSizeCategory: currentContentSizeCategory(),
                            appThemeTintColor: UIColor(props.cellEnvironment.appThemeTintColor), animatedChevron: false,
                            onToggleExpand: { [weak self] in self?.toggleNativeInfoExpansion() },
                            onURLTap: { [weak self] url in self?.handleNativeInfoURLTap(url) },
                            onTagSearch: { [weak self] keyword in self?.handleNativeTagSearch(keyword) },
                            onToast: { [weak self] message in self?.handleNativeToast(message) })
                    }
                    return cell
                }
                if blockID == .actions, let block = summaryBlocksByID[blockID], let spec = block.nativeActions {
                    let cell =
                        collectionView.dequeueReusableCell(
                            withReuseIdentifier: Self.nativeActionsCellReuseID, for: indexPath)
                        as! VideoDetailActionsNativeCollectionViewCell
                    if let layout = cachedNativeActionsLayout
                        ?? recomputeNativeActionsLayout(forWidth: collectionView.bounds.width)
                    {
                        cell.configure(
                            layout: layout,
                            spec: spec,
                            environment: props.cellEnvironment,
                            stateController: nativeActionsStateController,
                            animatedTransitions: false)
                    }
                    return cell
                }
                if blockID == .expandedDescription, let block = summaryBlocksByID[blockID], block.nativeInfo != nil {
                    let cell =
                        collectionView.dequeueReusableCell(
                            withReuseIdentifier: Self.nativeExpandedDescriptionCellReuseID, for: indexPath)
                        as! VideoDetailExpandedDescriptionCollectionViewCell
                    if cachedNativeExpandedDescriptionLayout == nil {
                        _ = recomputeNativeInfoLayout(forWidth: collectionView.bounds.width)
                    }
                    if let expandedLayout = cachedNativeExpandedDescriptionLayout {
                        cell.configure(
                            layout: expandedLayout, contentSizeCategory: currentContentSizeCategory(),
                            appThemeTintColor: UIColor(props.cellEnvironment.appThemeTintColor),
                            onURLTap: { [weak self] url in self?.handleNativeInfoURLTap(url) },
                            onTagSearch: { [weak self] keyword in self?.handleNativeTagSearch(keyword) },
                            onToast: { [weak self] message in self?.handleNativeToast(message) })
                    }
                    return cell
                }
                if let block = summaryBlocksByID[blockID], let spec = block.nativeCompactEntry {
                    let cell =
                        collectionView.dequeueReusableCell(
                            withReuseIdentifier: Self.nativeCompactEntryCellReuseID, for: indexPath)
                        as! VideoDetailCompactEntryNativeCollectionViewCell
                    if let layout = cachedNativeCompactEntryLayouts[blockID]
                        ?? recomputeNativeCompactEntryLayout(for: blockID, width: collectionView.bounds.width)
                    {
                        cell.configure(
                            layout: layout,
                            onOpenSheet: { [weak self] in
                                self?.props.onPresentSelectionSheet?(spec.makeSheetPayload())
                            },
                            onStepItem: spec.selectItem)
                    }
                    return cell
                }
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: Self.summaryReuseID(for: blockID), for: indexPath)
                    as! VideoDetailSummaryCollectionViewCell
                if let block = summaryBlocksByID[blockID] {
                    let generation = videoLifetime.generation
                    if let signature = block.contentSignature {
                        lastConfiguredSummarySignatures[blockID] = signature
                    }
                    cell.configure(
                        rootView: AnyView(
                            block.content
                                .fixedSize(horizontal: false, vertical: true)
                                .applyingDetailCellEnvironment(props.cellEnvironment)),
                        onMeasuredHeightChange: { [weak self] height in
                            guard let self, self.videoLifetime.isCurrent(generation) else { return }
                            self.handleSummaryMeasuredHeight(height, for: blockID)
                        })
                }
                return cell
            case .relatedHeader:
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.headerCellReuseID, for: indexPath)
                    as! VideoDetailRelatedHeaderCollectionViewCell
                let snapshot = props.store.snapshot
                let showsLoading =
                    !props.context.mountsSecondaryContent
                    || (snapshot.relatedItems.isEmpty && (snapshot.state == .idle || snapshot.state.isLoading))
                cell.configure(isLoading: showsLoading, font: currentTypographyCache().headerFont)
                return cell
            case .relatedVideo(let id):
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: Self.relatedRowCellReuseID, for: indexPath)
                    as! VideoDetailRelatedNativeCollectionViewCell
                let displayScale = collectionView.traitCollection.displayScale > 0
                    ? collectionView.traitCollection.displayScale : 3
                if let prepared = preparedRow(for: id, layout: relatedLayout, displayScale: displayScale) {
                    cell.configure(
                        prepared: prepared, layout: relatedLayout, showsDivider: false,
                        typography: currentTypographyCache(), displayScale: displayScale)
                }
                return cell
            case .placeholder:
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: Self.placeholderCellReuseID, for: indexPath)
                    as! VideoDetailRelatedPlaceholderCollectionViewCell
                cell.configure(layout: relatedLayout, showsDivider: false)
                return cell
            case .failed(let message):
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.stateCellReuseID, for: indexPath)
                    as! VideoDetailRelatedStateCollectionViewCell
                let timedOut = props.store.lastLoadTimedOut
                let retry = props.retryRelated
                cell.configure(
                    systemImage: "rectangle.stack.badge.exclamationmark", title: "相关推荐加载失败",
                    message: timedOut ? "相关推荐加载超时，可以稍后重试。" : message,
                    tintColor: UIColor(props.cellEnvironment.appThemeTintColor),
                    contentSizeCategory: currentContentSizeCategory(),
                    onRetry: { Task { await retry() } })
                return cell
            case .empty:
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.stateCellReuseID, for: indexPath)
                    as! VideoDetailRelatedStateCollectionViewCell
                let retry = props.retryRelated
                cell.configure(
                    systemImage: "rectangle.stack", title: "暂无相关推荐", message: "当前暂无可展示的相关视频",
                    tintColor: UIColor(props.cellEnvironment.appThemeTintColor),
                    contentSizeCategory: currentContentSizeCategory(),
                    onRetry: { Task { await retry() } })
                return cell
            }
        }

        // MARK: - Selection, Highlight, Preload & Native ContextMenu

        private func relatedVideo(at indexPath: IndexPath) -> VideoItem? {
            guard case .relatedVideo(let id) = dataSource?.itemIdentifier(for: indexPath) else { return nil }
            return itemsByID[id]?.video
        }

        func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
            relatedVideo(at: indexPath) != nil
        }

        func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
            guard let video = relatedVideo(at: indexPath) else { return }
            selectedVideoBVIDDuringHighlight = nil
            pendingHighlightPrewarmTask?.cancel()
            triggeredHighlightPrewarmBVID = nil
            pendingHighlightPrewarmTask = Task { @MainActor [weak self, weak collectionView] in
                try? await Task.sleep(nanoseconds: Self.highlightPrewarmDebounceNanoseconds)
                guard let self, !Task.isCancelled else { return }
                if let collectionView, collectionView.isDragging || collectionView.isDecelerating { return }
                self.pendingHighlightPrewarmTask = nil
                self.triggeredHighlightPrewarmBVID = video.bvid
                self.props.cellEnvironment.prewarmVideoRoute?(video)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            guard let video = relatedVideo(at: indexPath) else { return }
            if selectedVideoBVIDDuringHighlight != video.bvid, triggeredHighlightPrewarmBVID == video.bvid {
                triggeredHighlightPrewarmBVID = nil
                VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: video.bvid)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            guard let video = relatedVideo(at: indexPath) else { return }
            guard props.cellEnvironment.shouldAllowVideoRouteTap?() ?? true else { return }
            selectedVideoBVIDDuringHighlight = video.bvid
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            if triggeredHighlightPrewarmBVID != video.bvid {
                triggeredHighlightPrewarmBVID = video.bvid
                props.cellEnvironment.prewarmVideoRoute?(video)
            }
            props.cellEnvironment.markRelatedVideoNavigation?(video)
            props.cellEnvironment.openVideo?(video)
        }

        func collectionView(
            _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath
        ) {
            guard videoLifetime.preloadState.preloadedVideoIDs.isEmpty, preloadTask == nil,
                let video = relatedVideo(at: indexPath)
            else { return }
            let api = props.cellEnvironment.dependencies.api
            let runtimeSettings = props.runtimeSettings
            let state = videoLifetime.preloadState
            let generation = videoLifetime.generation
            preloadTask = Task { @MainActor [weak self] in
                defer {
                    if !Task.isCancelled, let self, self.videoLifetime.isCurrent(generation) {
                        self.preloadTask = nil
                    }
                }
                guard !Task.isCancelled, self?.videoLifetime.isCurrent(generation) == true else { return }
                let binding = Binding<Set<String>>(
                    get: { state.preloadedVideoIDs },
                    set: { state.preloadedVideoIDs = $0 })
                await VideoDetailRelatedPreloadActions(
                    preloadedVideoIDs: binding, api: api, runtimeSettings: runtimeSettings
                ).beginPreloadIfNeeded(video)
            }
        }

        func collectionView(
            _ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let video = relatedVideo(at: indexPath) else { return nil }
            let env = props.cellEnvironment
            let trimmedBVID = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            let shareURL = trimmedBVID.isEmpty ? nil : URL(string: "https://www.bilibili.com/video/\(trimmedBVID)")
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak collectionView] _ in
                var topActions: [UIAction] = []
                if let aid = video.aid, aid > 0, env.sessionStore.isLoggedIn {
                    topActions.append(
                        UIAction(title: "添加到稍后再看", image: UIImage(systemName: "clock.badge.plus")) { _ in
                            Task { @MainActor in
                                do {
                                    let ctx = try await env.dependencies.api.libraryManagementContext(
                                        purpose: .historyRead)
                                    try await env.dependencies.api.setWatchLater(aid: aid, added: true, context: ctx)
                                    Haptics.success()
                                    UIAccessibility.post(notification: .announcement, argument: "已添加到稍后再看")
                                } catch {
                                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                    UIAccessibility.post(notification: .announcement, argument: "添加到稍后再看失败")
                                }
                            }
                        })
                }
                if let owner = video.owner, owner.mid > 0, let openOwner = env.openVideoOwnerRoute {
                    topActions.append(
                        UIAction(title: "查看 UP 主空间", image: UIImage(systemName: "person.crop.rectangle")) { _ in
                            openOwner(owner)
                        })
                }

                var shareActions: [UIAction] = []
                if let shareURL {
                    shareActions.append(
                        UIAction(title: "复制视频链接", image: UIImage(systemName: "link")) { _ in
                            UIPasteboard.general.string = shareURL.absoluteString
                            Haptics.success()
                            UIAccessibility.post(notification: .announcement, argument: "已复制视频链接")
                        })
                    shareActions.append(
                        UIAction(title: "分享视频", image: UIImage(systemName: "square.and.arrow.up")) {
                            [weak collectionView] _ in
                            guard let rootVC = collectionView?.window?.rootViewController else { return }
                            var topVC = rootVC
                            while let presented = topVC.presentedViewController { topVC = presented }
                            let sheet = UIActivityViewController(activityItems: [shareURL], applicationActivities: nil)
                            if let popover = sheet.popoverPresentationController, let collectionView {
                                popover.sourceView = collectionView
                                popover.sourceRect = CGRect(origin: point, size: CGSize(width: 1, height: 1))
                            }
                            topVC.present(sheet, animated: true)
                        })
                }

                var sections: [UIMenuElement] = []
                if !topActions.isEmpty {
                    sections.append(UIMenu(title: "", options: .displayInline, children: topActions))
                }
                if !shareActions.isEmpty {
                    sections.append(UIMenu(title: "", options: .displayInline, children: shareActions))
                }
                return UIMenu(title: "", children: sections)
            }
        }

        // MARK: - Prefetching

        private func cancelAllPrefetchTasks() {
            prefetchTasks.cancelAll()
        }

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            guard let dataSource, !PlaybackEnvironment.current.shouldPreferConservativePlayback else { return }
            let displayScale = collectionView.traitCollection.displayScale > 0
                ? collectionView.traitCollection.displayScale : 3
            let memoryStore = RemoteImageDecodedMemoryStore.shared

            let relatedLayout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            for indexPath in indexPaths {
                guard case .relatedVideo(let id) = dataSource.itemIdentifier(for: indexPath),
                    !prefetchTasks.contains(id),
                    let prepared = preparedRow(for: id, layout: relatedLayout, displayScale: displayScale)
                else { continue }
                if let primaryURL = prepared.primaryURL,
                    memoryStore.image(
                        for: primaryURL, scale: displayScale, targetPixelSize: prepared.targetPixelSize) != nil
                {
                    continue
                }
                guard let url = prepared.primaryURL ?? prepared.fallbackURL else { continue }
                let targetPixelSize = prepared.targetPixelSize

                prefetchTasks.start(id) {
                    _ = await RemoteImageCache.shared.load(
                        url: url, scale: displayScale, targetPixelSize: targetPixelSize, priority: .prefetch)
                }
            }
        }

        func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
            guard let dataSource else { return }
            for indexPath in indexPaths {
                guard case .relatedVideo(let id) = dataSource.itemIdentifier(for: indexPath) else { continue }
                prefetchTasks.cancel(id)
            }
        }

        // MARK: - Tab Swipe & Scroll Coordination

        private func syncTabSwipeRegistration(
            collectionView: VideoDetailDetailCollectionView, container: VideoDetailDetailCollectionContainerView,
            resetTransform: Bool
        ) {
            if let tabSwipeDriver = props.context.tabSwipeDriver {
                tabSwipeDriver.registerDetailViews(
                    slideView: container.slideView, scrollView: collectionView, hostingView: collectionView,
                    isActive: props.context.isActive,
                    alignScrollOffset: { [weak self, weak collectionView] offset in
                        guard let self, let collectionView else { return }
                        self.applyVirtualScrollOffset(offset, to: collectionView)
                    })
            } else {
                if resetTransform {
                    container.slideView.transform = .identity
                    collectionView.isHidden = !props.context.isActive
                    collectionView.accessibilityElementsHidden = !props.context.isActive
                }
                container.slideView.isHidden = !props.context.isActive
                container.slideView.isUserInteractionEnabled = props.context.isActive
            }
        }

        private func applyScrollAdjustmentIfNeeded(
            _ scrollAdjustment: VideoDetailScrollAdjustment?, in scrollView: UIScrollView
        ) {
            guard let scrollAdjustment, scrollAdjustment.tab == props.context.tab,
                appliedScrollAdjustmentToken != scrollAdjustment.token
            else { return }
            appliedScrollAdjustmentToken = scrollAdjustment.token
            applyVirtualScrollOffset(scrollAdjustment.offset, to: scrollView)
        }

        private func updateScrollPhase(_ phase: ScrollPhase) {
            guard phase != lastScrollPhase || phase == .tracking else { return }
            lastScrollPhase = phase
            props.context.onScrollPhaseChange?(props.context.tab, phase)
            let isSuppressed = FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(isSuppressed, for: scope) }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            if let activeBVID = triggeredHighlightPrewarmBVID {
                triggeredHighlightPrewarmBVID = nil
                VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(
                    forBVID: activeBVID, graceNanoseconds: 0)
            }
            hasUserScrolled = true
            if props.context.usesSheetChrome {
                containerView?.sheetChrome.handleInnerWillBeginDragging(scrollView)
            }
            updateScrollPhase(.tracking)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard props.context.usesSheetChrome, !isApplyingScrollAdjustment else { return }
            if containerView?.sheetChrome.isSyncingInnerScroll == true { return }
            guard hasUserScrolled else {
                applyVirtualScrollOffset(0, to: scrollView)
                return
            }
            if containerView?.sheetChrome.coordinateInnerDidScroll(scrollView) == true {
                virtualScrollOffset = max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
                return
            }
            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            virtualScrollOffset = max(0, clampedOffsetY - minY)
            reportScrollOffset(
                tab: props.context.tab, offset: virtualScrollOffset,
                immediately: !isUpdatingView && (scrollView.isDragging || scrollView.isDecelerating))
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if props.context.usesSheetChrome, !decelerate {
                containerView?.sheetChrome.handleInnerDidEndScroll()
            }
            if !decelerate, let collectionView = scrollView as? UICollectionView {
                flushDeferredInfoLayoutRefreshIfNeeded(in: collectionView)
            }
            updateScrollPhase(decelerate ? .decelerating : .idle)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if props.context.usesSheetChrome {
                containerView?.sheetChrome.handleInnerDidEndScroll()
                let minY = -scrollView.contentInset.top
                let maxOffsetY = max(
                    minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
                let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
                if !scrollView.isTracking && !scrollView.isDragging {
                    applyVirtualScrollOffset(max(0, clampedOffsetY - minY), to: scrollView)
                }
                if hasUserScrolled { reportScrollOffset(tab: props.context.tab, offset: virtualScrollOffset, immediately: true) }
            }
            if let collectionView = scrollView as? UICollectionView {
                flushDeferredInfoLayoutRefreshIfNeeded(in: collectionView)
            }
            updateScrollPhase(.idle)
        }

        private func applyVirtualScrollOffset(_ offset: CGFloat, to scrollView: UIScrollView) {
            let normalizedOffset = max(offset, 0)
            virtualScrollOffset = normalizedOffset
            let contentOffsetY = normalizedOffset - scrollView.contentInset.top
            guard abs(scrollView.contentOffset.y - contentOffsetY) > 0.5 else { return }
            isApplyingScrollAdjustment = true
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: contentOffsetY), animated: false)
            isApplyingScrollAdjustment = false
        }

        private func reportScrollOffset(tab: VideoDetailContentTab, offset: CGFloat, immediately: Bool = false) {
            guard lastReportedVirtualScrollOffset.map({ abs($0 - offset) > 0.5 }) ?? true else { return }
            lastReportedVirtualScrollOffset = offset
            if immediately {
                pendingReportedScroll = nil
                props.context.onScrollOffsetChange?(tab, offset)
                return
            }
            pendingReportedScroll = (tab, offset)
            guard !isReportScheduled else { return }
            isReportScheduled = true
            let generation = videoLifetime.generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.videoLifetime.isCurrent(generation) else { return }
                self.isReportScheduled = false
                guard let pending = self.pendingReportedScroll else { return }
                self.pendingReportedScroll = nil
                self.props.context.onScrollOffsetChange?(pending.tab, pending.offset)
            }
        }
    }
}
