import Combine
import QuartzCore
import SwiftUI
import UIKit

@MainActor struct VideoDetailCommentsCellEnvironment {
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let appTintColor: Color
    let commentBodyCollapseLineLimit, commentInlineReplyExpandThreshold: Int
    let commentLikeTarget: CommentLikeTarget?
    let commentTimestampJumpContext: CommentTimestampJumpContext?
    let commentModerationContext: CommentModerationContext?
    let commentActionCoordinator: CommentActionCoordinator?
    let openAppURL: ((URL) -> Void)?
    var openVideoOwnerRoute: ((VideoOwner) -> Void)? = nil
    var shouldAllowVideoRouteTap: (() -> Bool)? = nil
}

@MainActor struct VideoDetailCommentsTableViewHost: UIViewRepresentable {
    let store: VideoDetailCommentsRenderStore
    let actions: VideoDetailCommentsSectionActions
    let style: CommentSectionStyle
    let horizontalPadding: CGFloat
    var trailingPadding: CGFloat? = nil
    let ownerMID: Int?
    let diagnosticsMetricsID: String
    let cellEnvironment: VideoDetailCommentsCellEnvironment
    let context: VideoDetailCommentsPageContext
    func makeCoordinator() -> Coordinator { Coordinator(props: coordinatorProps) }
    func makeUIView(context: Context) -> VideoDetailCommentsTableContainerView {
        let tableView = Coordinator.makeTableView()
        tableView.delegate = context.coordinator
        tableView.prefetchDataSource = context.coordinator
        let container = VideoDetailCommentsTableContainerView(
            tableView: tableView, contentTapGuard: self.context.contentTapGuard,
            usesStandaloneSheetLayout: self.context.usesAutomaticSheetSafeArea)
        context.coordinator.attach(to: tableView, in: container, scrollAdjustment: self.context.scrollAdjustment)
        return container
    }
    func updateUIView(_ view: VideoDetailCommentsTableContainerView, context: Context) {
        view.touchTravelObserver.tapGuard = self.context.contentTapGuard
        context.coordinator.update(
            props: coordinatorProps, container: view, scrollAdjustment: self.context.scrollAdjustment)
    }
    static func dismantleUIView(_ view: VideoDetailCommentsTableContainerView, coordinator: Coordinator) {
        view.touchTravelObserver.tapGuard = nil
        view.slideView.removeGestureRecognizer(view.touchTravelObserver)
        coordinator.detach(from: view)
    }
    private var coordinatorProps: Coordinator.Props {
        let effectiveTrailing = trailingPadding ?? horizontalPadding
        return Coordinator.Props(
            store: store, actions: actions, style: style, horizontalPadding: horizontalPadding,
            likeButtonTrailingPadding: max(effectiveTrailing - horizontalPadding, 0), ownerMID: ownerMID,
            diagnosticsMetricsID: diagnosticsMetricsID, cellEnvironment: cellEnvironment, tab: context.tab,
            topInset: context.topInset, bottomInset: context.bottomInset,
            minimumPlayerHeight: context.minimumPlayerHeight, isActive: context.isActive,
            showsInlineHeader: context.showsInlineHeader,
            usesAutomaticSheetSafeArea: context.usesAutomaticSheetSafeArea,
            tableAccessibilityIdentifier: context.tableAccessibilityIdentifier,
            tabSwipeDriver: context.tabSwipeDriver, sheetDriver: context.sheetDriver,
            showsBottomEdgeEffect: context.showsBottomEdgeEffect, onScrollOffsetChange: context.onScrollOffsetChange,
            onScrollPhaseChange: context.onScrollPhaseChange)
    }
}

@MainActor final class VideoDetailCommentsTableContainerView: UIView {
    let sheetChrome = VideoDetailNestedSheetChrome()
    let slideView = UIView()
    let tableView: VideoDetailCommentsTableView
    let touchTravelObserver: VideoDetailTouchTravelObserverGestureRecognizer
    let usesStandaloneSheetLayout: Bool
    init(
        tableView: VideoDetailCommentsTableView, contentTapGuard: VideoDetailContentTapGuard? = nil,
        usesStandaloneSheetLayout: Bool = false
    ) {
        self.tableView = tableView
        self.touchTravelObserver = VideoDetailTouchTravelObserverGestureRecognizer(tapGuard: contentTapGuard)
        self.usesStandaloneSheetLayout = usesStandaloneSheetLayout
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        if usesStandaloneSheetLayout {
            slideView.backgroundColor = .clear
            slideView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(slideView)
            NSLayoutConstraint.activate([
                slideView.leadingAnchor.constraint(equalTo: leadingAnchor),
                slideView.trailingAnchor.constraint(equalTo: trailingAnchor),
                slideView.topAnchor.constraint(equalTo: topAnchor),
                slideView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        } else {
            slideView.backgroundColor = UIColor(VideoDetailTheme.background)
            slideView.addGestureRecognizer(touchTravelObserver)
            sheetChrome.install(in: self, wrapping: slideView, innerScrollView: tableView)
        }
        tableView.translatesAutoresizingMaskIntoConstraints = false
        slideView.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: slideView.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if !usesStandaloneSheetLayout {
            sheetChrome.layoutDidChange(bounds: bounds)
        }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !slideView.isHidden, slideView.isUserInteractionEnabled else { return nil }
        return super.hitTest(point, with: event)
    }
}

@MainActor final class VideoDetailCommentsTableView: UITableView {
    var onLayout: (() -> Void)?
    private var lastLayoutBoundsSize: CGSize = .zero
    private var lastLayoutDisplayScale: CGFloat = 0
    override init(frame: CGRect, style: UITableView.Style) { super.init(frame: frame, style: style) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutBoundsSize || traitCollection.displayScale != lastLayoutDisplayScale {
            lastLayoutBoundsSize = bounds.size
            lastLayoutDisplayScale = traitCollection.displayScale
            onLayout?()
        }
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
            !VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: panGestureRecognizer.velocity(in: self),
                translation: panGestureRecognizer.translation(in: self))
        {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        let minY = -adjustedContentInset.top
        let maxY = max(minY, contentSize.height + adjustedContentInset.bottom - bounds.height)
        guard VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
            contentOffsetY: contentOffset.y, minOffsetY: minY, maxOffsetY: maxY, isDecelerating: isDecelerating)
        else { return }
        setContentOffset(contentOffset, animated: false)
    }
}

@MainActor extension VideoDetailCommentsTableViewHost {
    final class Coordinator: NSObject, UITableViewDelegate, UITableViewDataSourcePrefetching {
        nonisolated enum Item: Hashable {
            case header
            case loading
            case error(String)
            case reloadPrompt
            case empty
            case spacer
            case comment(Int)
            case footer
            var isUnavailableState: Bool {
                switch self {
                case .empty, .reloadPrompt, .error: true
                default: false
                }
            }
        }
        struct Props {
            let store: VideoDetailCommentsRenderStore
            let actions: VideoDetailCommentsSectionActions
            let style: CommentSectionStyle
            let horizontalPadding: CGFloat
            let likeButtonTrailingPadding: CGFloat
            let ownerMID: Int?
            let diagnosticsMetricsID: String
            let cellEnvironment: VideoDetailCommentsCellEnvironment
            let tab: VideoDetailContentTab
            let topInset, bottomInset, minimumPlayerHeight: CGFloat
            let isActive: Bool
            let showsInlineHeader: Bool
            let usesAutomaticSheetSafeArea: Bool
            let tableAccessibilityIdentifier: String
            let tabSwipeDriver: VideoDetailTabSwipeDriver?
            let sheetDriver: VideoDetailContentSheetDriver?
            let showsBottomEdgeEffect: Bool
            let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
            let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
        }
        private enum SectionID { static let main = 0 }
        private struct HeaderSignature: Equatable {
            let replyCountText: String?
            let selectedSort: CommentSort
            let inputDisable: Bool
            let inputDisableText: String?
        }
        private struct FooterSignature: Equatable {
            let loadMoreState: LoadingState
            let hasMoreComments: Bool
            let foldCard: CommentFoldCard?
            let isLoadingFoldedComments: Bool
        }
        private static let headerCellReuseIdentifier = "comments.header.cell"
        private static let skeletonCellReuseIdentifier = "comments.skeleton.cell"
        private static let unavailableCellReuseIdentifier = "comments.unavailable.cell"
        private static let footerCellReuseIdentifier = "comments.footer.cell"
        private static let spacerCellReuseIdentifier = "comments.spacer.cell"
        private static let commentCellReuseIdentifier = "comments.row.cell"
        private static let defaultEstimatedRowHeight: CGFloat = 96
        static let logsHeightDebug = ProcessInfo.processInfo.arguments.contains("--ui-test-comment-pagination")
        private var props: Props
        private weak var containerView: VideoDetailCommentsTableContainerView?
        private weak var tableView: VideoDetailCommentsTableView?
        private var dataSource: UITableViewDiffableDataSource<Int, Item>?
        private var storeCancellable, translationCancellable, likeCancellable, memoryWarningCancellable: AnyCancellable?
        private var cachedLongPressActionsEnabled = false
        private var cachedInteractionAccountScope = "guest"
        private var deferredSeedTask: Task<Void, Never>?
        private let mediaPrefetcher = VideoDetailCommentMediaPrefetcher()
        private var pendingDeferredSeedItems: [Item] = []
        private var pendingDeferredSeedWidth: CGFloat = 0
        private var lastErrorItem: Item?
        private var needsRelayoutOnActivation = false
        private var isAttached = false
        private var refreshScheduled = false
        private var layoutAdjustmentScheduled = false
        private var itemsByID: [Int: VideoDetailCommentDisplayItem] = [:]
        private var expandedCommentIDs: Set<Int> = []
        private var lastHeaderSignature: HeaderSignature?
        private var lastFooterSignature: FooterSignature?
        private var lastSelectedSort: CommentSort?
        private var lastAppliedItemsRevision: Int?
        private var lastContentState: CommentsSectionContentState?
        private var appliedTopInset: CGFloat = 0
        private var lastAdjustmentToken: Int?
        private var pendingScrollAdjustment: VideoDetailScrollAdjustment?
        private var pendingVirtualOffset: CGFloat?
        private var isApplyingSwipeScrollOffset = false
        private var lastReportedVirtualOffset: CGFloat?
        private var lastPhase: ScrollPhase = .idle
        private var requestedLoadMoreToken: Int?
        private var requestedLoadMoreAt: CFTimeInterval = 0
        private var requestedFoldCardOffset: String?
        private var previousLoadMoreState: LoadingState = .idle
        private var consecutiveLoadMoreFailures = 0
        private var cachedRowHeights: [Item: CGFloat] = [:]
        private var seededHeights: [Item: CGFloat] = [:]
        private var measuredCommentLayouts = VideoDetailCommentMeasuredLayoutCache<VideoDetailCommentNativeMeasuredLayout>()
        private var commentTypographyCache: VideoDetailCommentNativeTypographyCache?
        private var lastCachedWidth: CGFloat = 0
        private var lastEmptyStateMinimumHeight: CGFloat = 0
        private var suppressionScopeID = UUID()
        private(set) var diffableApplyCountForTesting = 0
        var lastPrefetchBatchIDsForTesting: [Int] { mediaPrefetcher.lastRequest?.commentIDs ?? [] }
        var seededHeightCountForTesting: Int { seededHeights.count }
        var cachedHeightCountForTesting: Int { cachedRowHeights.count }
        var measuredCommentLayoutCountForTesting: Int { measuredCommentLayouts.count }
        func seededHeightForTesting(commentID: Int) -> CGFloat? { seededHeights[.comment(commentID)] }
        init(props: Props) {
            self.props = props
            super.init()
        }
        static func makeTableView() -> VideoDetailCommentsTableView {
            let view = VideoDetailCommentsTableView(frame: .zero, style: .plain)
            view.backgroundColor = .clear
            view.separatorStyle = .none
            view.rowHeight = UITableView.automaticDimension
            view.estimatedRowHeight = Coordinator.defaultEstimatedRowHeight
            view.sectionHeaderHeight = 0
            view.sectionFooterHeight = 0
            view.contentInsetAdjustmentBehavior = .never
            view.insetsContentViewsToSafeArea = false
            view.alwaysBounceVertical = true
            view.showsVerticalScrollIndicator = false
            view.showsHorizontalScrollIndicator = false
            view.keyboardDismissMode = .onDrag
            view.accessibilityIdentifier = "comments.list"
            return view
        }
        func attach(
            to view: VideoDetailCommentsTableView, in container: VideoDetailCommentsTableContainerView,
            scrollAdjustment: VideoDetailScrollAdjustment?
        ) {
            guard !isAttached else { return }
            isAttached = true
            containerView = container
            tableView = view
            view.prefetchDataSource = self
            view.onLayout = { [weak self] in self?.scheduleLayoutAdjustment() }
            view.register(
                VideoDetailCommentHeaderNativeTableViewCell.self,
                forCellReuseIdentifier: Self.headerCellReuseIdentifier)
            view.register(
                VideoDetailCommentSkeletonNativeTableViewCell.self,
                forCellReuseIdentifier: Self.skeletonCellReuseIdentifier)
            view.register(
                VideoDetailCommentUnavailableNativeTableViewCell.self,
                forCellReuseIdentifier: Self.unavailableCellReuseIdentifier)
            view.register(
                VideoDetailCommentFooterNativeTableViewCell.self,
                forCellReuseIdentifier: Self.footerCellReuseIdentifier)
            view.register(
                VideoDetailCommentSpacerNativeTableViewCell.self,
                forCellReuseIdentifier: Self.spacerCellReuseIdentifier)
            view.register(
                VideoDetailCommentNativeTableViewCell.self, forCellReuseIdentifier: Self.commentCellReuseIdentifier)
            let dataSource = UITableViewDiffableDataSource<Int, Item>(tableView: view) {
                [weak self] tableView, indexPath, item in
                guard let self else { return nil }
                return self.dequeueAndConfigureCell(in: tableView, at: indexPath, for: item)
            }
            self.dataSource = dataSource
            view.accessibilityIdentifier = props.tableAccessibilityIdentifier
            if props.usesAutomaticSheetSafeArea {
                appliedTopInset = 0
                view.contentInsetAdjustmentBehavior = .automatic
                view.insetsContentViewsToSafeArea = true
                view.showsVerticalScrollIndicator = true
                view.topEdgeEffect.style = .soft
                view.topEdgeEffect.isHidden = false
            } else {
                appliedTopInset = props.sheetDriver != nil ? 0 : max(props.topInset, 0)
                view.contentInset = UIEdgeInsets(top: appliedTopInset, left: 0, bottom: max(props.bottomInset, 0), right: 0)
                view.verticalScrollIndicatorInsets.top = appliedTopInset
                view.contentOffset = CGPoint(x: 0, y: -appliedTopInset)
                container.sheetChrome.setActiveTab(props.isActive)
                container.sheetChrome.configureBottomEdgeEffect(
                    enabled: props.showsBottomEdgeEffect, isActiveContent: props.isActive)
                container.sheetChrome.attach(to: props.sheetDriver)
            }
            syncTabSwipeRegistration(tableView: view, container: container, resetTransform: false)
            refreshInteractionContextCache()
            subscribeToStore()
            memoryWarningCancellable?.cancel()
            memoryWarningCancellable = NotificationCenter.default
                .publisher(for: UIApplication.didReceiveMemoryWarningNotification)
                .sink { [weak self] _ in
                    self?.handleMemoryWarning()
                }
            refreshSnapshot(reloadData: true)
            lastSelectedSort = props.store.selectedSort
            if !props.usesAutomaticSheetSafeArea {
                pendingVirtualOffset = 0
                if let scrollAdjustment, scrollAdjustment.tab == props.tab { pendingScrollAdjustment = scrollAdjustment }
            }
            scheduleLayoutAdjustment()
        }
        func detach(from container: VideoDetailCommentsTableContainerView) {
            container.sheetChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
            container.sheetChrome.detach()
            props.tabSwipeDriver?.unregisterCommentsViews(slideView: container.slideView)
            storeCancellable?.cancel()
            storeCancellable = nil
            translationCancellable?.cancel()
            translationCancellable = nil
            likeCancellable?.cancel()
            likeCancellable = nil
            memoryWarningCancellable?.cancel()
            memoryWarningCancellable = nil
            deferredSeedTask?.cancel()
            deferredSeedTask = nil
            mediaPrefetcher.cancel()
            tableView?.onLayout = nil
            tableView?.delegate = nil
            tableView?.prefetchDataSource = nil
            containerView = nil
            isAttached = false
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scope) }
        }
        func update(
            props: Props, container: VideoDetailCommentsTableContainerView,
            scrollAdjustment: VideoDetailScrollAdjustment?
        ) {
            containerView = container
            let collapseLineLimitChanged =
                self.props.cellEnvironment.commentBodyCollapseLineLimit
                != props.cellEnvironment.commentBodyCollapseLineLimit
                || self.props.cellEnvironment.commentInlineReplyExpandThreshold
                    != props.cellEnvironment.commentInlineReplyExpandThreshold
            let paddingChanged =
                abs(self.props.horizontalPadding - props.horizontalPadding) > 0.5
                || abs(self.props.likeButtonTrailingPadding - props.likeButtonTrailingPadding) > 0.5
            let layoutChanged =
                self.props.style != props.style || paddingChanged
                || self.props.ownerMID != props.ownerMID || collapseLineLimitChanged
                || self.props.cellEnvironment.appTintColor != props.cellEnvironment.appTintColor
                || self.props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds
                    != props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds
            let showsInlineHeaderChanged = self.props.showsInlineHeader != props.showsInlineHeader
            let activeChanged = self.props.isActive != props.isActive
            let previousDriver = self.props.tabSwipeDriver
            let previousGrabberPadding = self.props.sheetDriver?.configuration.isCompactStacked == true
            let storeChanged = props.store !== self.props.store
            self.props = props
            refreshInteractionContextCache()
            let currentGrabberPadding = props.sheetDriver?.configuration.isCompactStacked == true
            if !props.usesAutomaticSheetSafeArea {
                container.sheetChrome.setActiveTab(props.isActive)
                container.sheetChrome.attach(to: props.sheetDriver)
            }
            let headerPaddingChanged = previousGrabberPadding != currentGrabberPadding
            if previousDriver !== props.tabSwipeDriver {
                previousDriver?.unregisterCommentsViews(slideView: container.slideView)
            }
            syncTabSwipeRegistration(tableView: tableView, container: container, resetTransform: true)
            if !props.usesAutomaticSheetSafeArea, props.tabSwipeDriver?.isTransitionActive != true {
                container.sheetChrome.configureBottomEdgeEffect(
                    enabled: props.showsBottomEdgeEffect, isActiveContent: props.isActive)
            }
            if storeChanged {
                expandedCommentIDs.removeAll()
                if Self.logsHeightDebug { NSLog("CILICILI-HEIGHT clearAll storeChanged") }
                deferredSeedTask?.cancel()
                deferredSeedTask = nil
                pendingDeferredSeedItems = []
                pendingDeferredSeedWidth = 0
                mediaPrefetcher.cancel()
                lastErrorItem = nil
                needsRelayoutOnActivation = !props.isActive
                cachedRowHeights.removeAll()
                seededHeights.removeAll()
                measuredCommentLayouts.removeAll()
                subscribeToStore()
                lastSelectedSort = props.store.selectedSort
                lastHeaderSignature = nil
                lastFooterSignature = nil
                lastAppliedItemsRevision = nil
                lastContentState = nil
                refreshSnapshot(reloadData: true)
            } else if showsInlineHeaderChanged {
                cachedRowHeights[.header] = nil
                seededHeights[.header] = nil
                lastHeaderSignature = nil
                if !props.isActive { needsRelayoutOnActivation = true }
                refreshSnapshot(reloadData: true)
            }
            if layoutChanged || headerPaddingChanged {
                if layoutChanged {
                    measuredCommentLayouts.removeAll()
                }
                if collapseLineLimitChanged || paddingChanged {
                    deferredSeedTask?.cancel()
                    deferredSeedTask = nil
                    pendingDeferredSeedItems = []
                    pendingDeferredSeedWidth = 0
                    cachedRowHeights.removeAll()
                    seededHeights.removeAll()
                    if !props.isActive { needsRelayoutOnActivation = true }
                    if let tableView, tableView.bounds.width > 10 {
                        let items = makeItems(store: props.store, itemsByID: itemsByID)
                        seedMissingItems(items: items, width: tableView.bounds.width)
                    }
                } else if headerPaddingChanged {
                    cachedRowHeights[.header] = nil
                    seededHeights[.header] = nil
                    if !props.isActive { needsRelayoutOnActivation = true }
                    if let tableView, tableView.bounds.width > 10 {
                        seedMissingItems(items: [.header], width: tableView.bounds.width)
                    }
                }
                if let dataSource {
                    dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
                } else {
                    tableView?.reloadData()
                }
            }
            if activeChanged {
                if props.isActive {
                    relayoutForVisibilityIfNeeded(forceEvenIfInactive: false)
                    triggerPaginationIfFooterVisibleOrShort()
                } else {
                    deferredSeedTask?.cancel()
                    deferredSeedTask = nil
                    pendingDeferredSeedItems = []
                    pendingDeferredSeedWidth = 0
                    mediaPrefetcher.cancel()
                }
                if props.tabSwipeDriver == nil { updateAccessibility() }
            }
            if let scrollAdjustment, scrollAdjustment.tab == props.tab, scrollAdjustment.token != lastAdjustmentToken {
                pendingScrollAdjustment = scrollAdjustment
            }
            scheduleLayoutAdjustment()
        }
        private func syncTabSwipeRegistration(
            tableView: VideoDetailCommentsTableView?, container: VideoDetailCommentsTableContainerView,
            resetTransform: Bool
        ) {
            if let tableView, let tabSwipeDriver = props.tabSwipeDriver {
                tabSwipeDriver.registerCommentsViews(
                    slideView: container.slideView, tableView: tableView, isActive: props.isActive,
                    alignScrollOffset: { [weak self] offset in self?.alignVirtualScrollOffsetForSwipe(offset) })
            } else {
                if resetTransform { container.slideView.transform = .identity }
                updateAccessibility()
            }
        }
        private func subscribeToStore() {
            storeCancellable = props.store.$snapshot.dropFirst().sink { [weak self] snapshot in
                Task { @MainActor in
                    self?.trackLoadMoreStateTransition(snapshot.loadMoreState)
                    self?.scheduleSnapshotRefresh()
                }
            }
            translationCancellable = CommentTranslationStore.shared.translationToggledPublisher
                .merge(with: CommentTranslationStore.shared.entryChangedPublisher)
                .sink { [weak self] rpid in
                    self?.invalidateAndReloadCommentHeight(rpid)
                }
            likeCancellable = CommentLikeStateStore.shared.didChange.sink { [weak self] change in
                self?.handleExternalLikeStateChange(key: change.key, state: change.state)
            }
        }
        private func refreshInteractionContextCache() {
            cachedLongPressActionsEnabled = UserDefaults.standard.bool(
                forKey: CommentInteractionSettings.longPressActionsEnabledKey)
            let snap = props.cellEnvironment.dependencies.sessionStore.credentialSnapshot(
                for: .interaction, multiAccountEnabled: props.cellEnvironment.libraryStore.multiAccountEnabled)
            cachedInteractionAccountScope = snap.accountMID.map(String.init) ?? "guest"
        }
        private func handleExternalLikeStateChange(key: CommentLikeEntryKey, state: CommentLikeDisplayState) {
            guard let dataSource, let tableView,
                let indexPath = dataSource.indexPath(for: .comment(key.rpid)),
                let cell = tableView.cellForRow(at: indexPath) as? VideoDetailCommentNativeTableViewCell
            else { return }
            cell.applyExternalLikeStateChange(key: key, state: state)
        }
        private func trackLoadMoreStateTransition(_ state: LoadingState) {
            let previous = previousLoadMoreState
            previousLoadMoreState = state
            guard state != previous else { return }
            if state.isLoading { return }
            if case .failed = state, previous.isLoading {
                consecutiveLoadMoreFailures += 1
                if Self.logsHeightDebug {
                    NSLog("CILICILI-HEIGHT loadMore failed streak=%d", consecutiveLoadMoreFailures)
                }
            } else if previous.isLoading {
                consecutiveLoadMoreFailures = 0
            }
            requestedLoadMoreToken = nil
            requestedLoadMoreAt = 0
        }
        private func scheduleSnapshotRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.refreshSnapshot()
            }
        }
        private func evictStructuralHeights(headerChanged: Bool, footerChanged: Bool) {
            let beforeCount = cachedRowHeights.count
            cachedRowHeights.removeValue(forKey: .loading)
            cachedRowHeights.removeValue(forKey: .empty)
            cachedRowHeights.removeValue(forKey: .reloadPrompt)
            cachedRowHeights.removeValue(forKey: .spacer)
            seededHeights.removeValue(forKey: .loading)
            seededHeights.removeValue(forKey: .empty)
            seededHeights.removeValue(forKey: .reloadPrompt)
            seededHeights.removeValue(forKey: .spacer)
            if let lastErrorItem {
                cachedRowHeights.removeValue(forKey: lastErrorItem)
                seededHeights.removeValue(forKey: lastErrorItem)
                self.lastErrorItem = nil
            }
            if headerChanged {
                cachedRowHeights.removeValue(forKey: .header)
                seededHeights.removeValue(forKey: .header)
            }
            if footerChanged {
                cachedRowHeights.removeValue(forKey: .footer)
                seededHeights.removeValue(forKey: .footer)
            }
            if Self.logsHeightDebug, cachedRowHeights.count != beforeCount {
                NSLog("CILICILI-HEIGHT evictedStructural %d -> %d", beforeCount, cachedRowHeights.count)
            }
        }
        private func refreshSnapshot(reloadData: Bool = false) {
            guard let dataSource else { return }
            refreshInteractionContextCache()
            let store = props.store
            let sortChanged = lastSelectedSort != nil && lastSelectedSort != store.selectedSort
            let headerSignature = HeaderSignature(
                replyCountText: store.replyCountText, selectedSort: store.selectedSort,
                inputDisable: store.inputDisable, inputDisableText: store.inputDisableText)
            let footerSignature = FooterSignature(
                loadMoreState: store.loadMoreState, hasMoreComments: store.hasMoreComments,
                foldCard: store.foldCard, isLoadingFoldedComments: store.isLoadingFoldedComments)
            let headerChanged = lastHeaderSignature != nil && lastHeaderSignature != headerSignature
            let footerChanged = lastFooterSignature != nil && lastFooterSignature != footerSignature
            let shouldShowLoadingPlaceholder =
                store.state.isLoading || (store.state == .idle && !store.didCompleteInitialLoad)
            let currentContentState = CommentsSectionContentState(
                store: store, shouldShowLoadingPlaceholder: shouldShowLoadingPlaceholder)

            // O(1) fast path: when comment items haven't changed and the list remains in .loaded state,
            // only reconfigure .header / .footer without rebuilding or diffing all N comments.
            if !reloadData, !sortChanged,
                lastAppliedItemsRevision == store.itemsRevision,
                lastContentState == .loaded, currentContentState == .loaded
            {
                evictStructuralHeights(
                    headerChanged: headerChanged || !props.showsInlineHeader,
                    footerChanged: footerChanged)
                var reconfiguredTargets: [Item] = []
                if props.showsInlineHeader, headerChanged {
                    reconfiguredTargets.append(.header)
                }
                if footerChanged {
                    reconfiguredTargets.append(.footer)
                }
                if !reconfiguredTargets.isEmpty {
                    let canSeedNow = VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                        isActive: props.isActive || props.tabSwipeDriver?.isTransitionActive == true,
                        width: tableView?.bounds.width ?? 0)
                    if canSeedNow, let tableView, tableView.bounds.width > 10 {
                        for target in reconfiguredTargets where seededHeights[target] == nil {
                            measureSeedHeight(for: target, width: tableView.bounds.width)
                        }
                    }
                    var snapshot = dataSource.snapshot()
                    let validTargets = reconfiguredTargets.filter { snapshot.indexOfItem($0) != nil }
                    if !validTargets.isEmpty {
                        snapshot.reconfigureItems(validTargets)
                        dataSource.apply(snapshot, animatingDifferences: false)
                        diffableApplyCountForTesting += 1
                        if let tableView {
                            UIView.performWithoutAnimation {
                                tableView.beginUpdates()
                                tableView.endUpdates()
                            }
                        }
                    }
                }
                lastHeaderSignature = headerSignature
                lastFooterSignature = footerSignature
                if let requestedToken = requestedLoadMoreToken, requestedToken != store.comments.count {
                    requestedLoadMoreToken = nil
                    requestedLoadMoreAt = 0
                }
                if store.foldCard == nil {
                    requestedFoldCardOffset = nil
                }
                lastSelectedSort = store.selectedSort
                triggerPaginationIfFooterVisibleOrShort()
                return
            }

            let newItemsByID = Self.makeItemsByID(store.commentItems)
            let previousItemsByID = itemsByID
            itemsByID = newItemsByID
            let items = makeItems(store: store, itemsByID: newItemsByID)
            PlayerMetricsLog.record(
                .manifestStage, metricsID: props.diagnosticsMetricsID,
                message: "commentsRefresh sort=\(store.selectedSort.rawValue)" + " items=\(items.count)"
                    + " offset=\(Int(tableView?.contentOffset.y ?? 0))"
                    + " size=\(Int(tableView?.contentSize.height ?? 0))"
                    + " bounds=\(Int(tableView?.bounds.height ?? 0))"
                    + " insetTop=\(Int(tableView?.contentInset.top ?? 0))"
                    + " width=\(Int(tableView?.bounds.width ?? 0))")
            evictStructuralHeights(
                headerChanged: reloadData || sortChanged || headerChanged || !props.showsInlineHeader,
                footerChanged: reloadData || sortChanged || footerChanged)
            lastErrorItem = items.first {
                if case .error = $0 { return true }
                return false
            }
            lastEmptyStateMinimumHeight = emptyStateMinimumHeight
            let reconfiguredTargets: [Item]
            var previousTargetHeights: [Item: CGFloat] = [:]
            var needsHeightInvalidation = false
            if reloadData || sortChanged {
                measuredCommentLayouts.removeAll()
                reconfiguredTargets = []
            } else {
                let previousSnapshotIDs = Set(dataSource.snapshot().itemIdentifiers)
                var targets: [Item] = []
                if !previousItemsByID.isEmpty {
                    for item in items {
                        guard case .comment(let id) = item, previousSnapshotIDs.contains(item),
                            let previous = previousItemsByID[id], let current = newItemsByID[id], previous != current
                        else { continue }
                        targets.append(item)
                    }
                }
                if props.showsInlineHeader, headerChanged, previousSnapshotIDs.contains(.header),
                    items.contains(.header)
                {
                    targets.append(.header)
                }
                if footerChanged, previousSnapshotIDs.contains(.footer), items.contains(.footer) {
                    targets.append(.footer)
                }
                for target in targets {
                    if let previousHeight = cachedRowHeights[target] ?? seededHeights[target] {
                        previousTargetHeights[target] = previousHeight
                    }
                    cachedRowHeights.removeValue(forKey: target)
                    seededHeights.removeValue(forKey: target)
                    if case .comment(let id) = target {
                        measuredCommentLayouts.removeValue(forKey: id)
                    }
                    if target == .header || target == .footer { needsHeightInvalidation = true }
                }
                reconfiguredTargets = targets
            }
            let canSeedNow = VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                isActive: props.isActive || props.tabSwipeDriver?.isTransitionActive == true,
                width: tableView?.bounds.width ?? 0)
            if !canSeedNow {
                needsRelayoutOnActivation = true
            }
            if let tableView, tableView.bounds.width > 10 {
                seedMissingItems(
                    items: items, width: tableView.bounds.width,
                    forceEvenIfInactive: props.tabSwipeDriver?.isTransitionActive == true)
                if canSeedNow {
                    for target in reconfiguredTargets {
                        if seededHeights[target] == nil {
                            switch target {
                            case .comment, .header, .footer:
                                measureSeedHeight(for: target, width: tableView.bounds.width)
                            default: break
                            }
                        }
                        if case .comment = target {
                            let oldHeight = previousTargetHeights[target]
                            let newHeight = seededHeights[target]
                            if oldHeight == nil || newHeight == nil || abs((oldHeight ?? 0) - (newHeight ?? 0)) > 0.5 {
                                needsHeightInvalidation = true
                            }
                        }
                    }
                }
            }
            var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
            snapshot.appendSections([SectionID.main])
            snapshot.appendItems(items)
            if sortChanged {
                pendingVirtualOffset = max(0, (tableView?.contentOffset.y ?? 0) + (tableView?.contentInset.top ?? 0))
            }
            if reloadData || sortChanged {
                dataSource.applySnapshotUsingReloadData(snapshot)
                diffableApplyCountForTesting += 1
            } else {
                if !reconfiguredTargets.isEmpty {
                    snapshot.reconfigureItems(reconfiguredTargets)
                }
                dataSource.apply(snapshot, animatingDifferences: false)
                diffableApplyCountForTesting += 1
                if needsHeightInvalidation, let tableView {
                    UIView.performWithoutAnimation {
                        tableView.beginUpdates()
                        tableView.endUpdates()
                    }
                }
            }
            lastHeaderSignature = headerSignature
            lastFooterSignature = footerSignature
            lastAppliedItemsRevision = store.itemsRevision
            lastContentState = currentContentState
            if reloadData || sortChanged {
                requestedLoadMoreToken = nil
                requestedLoadMoreAt = 0
                requestedFoldCardOffset = nil
                consecutiveLoadMoreFailures = 0
            } else {
                if let requestedToken = requestedLoadMoreToken, requestedToken != store.comments.count {
                    requestedLoadMoreToken = nil
                    requestedLoadMoreAt = 0
                }
                if store.foldCard == nil {
                    requestedFoldCardOffset = nil
                }
            }
            if sortChanged { scheduleLayoutAdjustment() }
            lastSelectedSort = store.selectedSort
            preheatViewportMedia(items: items)
            triggerPaginationIfFooterVisibleOrShort()
        }
        private static func makeItemsByID(_ commentItems: [VideoDetailCommentDisplayItem]) -> [Int:
            VideoDetailCommentDisplayItem]
        {
            var result: [Int: VideoDetailCommentDisplayItem] = [:]
            result.reserveCapacity(commentItems.count)
            for item in commentItems where result[item.id] == nil { result[item.id] = item }
            return result
        }
        private func makeItems(store: VideoDetailCommentsRenderStore, itemsByID: [Int: VideoDetailCommentDisplayItem])
            -> [Item]
        {
            var items: [Item] = props.showsInlineHeader ? [.header] : []
            let shouldShowLoadingPlaceholder =
                store.state.isLoading || (store.state == .idle && !store.didCompleteInitialLoad)
            let contentState = CommentsSectionContentState(
                store: store, shouldShowLoadingPlaceholder: shouldShowLoadingPlaceholder)
            switch contentState {
            case .loading: items.append(.loading)
            case .failed(let message): items.append(.error(message))
            case .empty: items.append(.empty)
            case .reloadPrompt: items.append(.reloadPrompt)
            case .spacer: items.append(.spacer)
            case .loaded:
                var seen = Set<Int>()
                seen.reserveCapacity(itemsByID.count)
                for item in store.commentItems where seen.insert(item.id).inserted { items.append(.comment(item.id)) }
                items.append(.footer)
            }
            return items
        }
        private func dequeueAndConfigureCell(
            in tableView: UITableView, at indexPath: IndexPath, for item: Item
        ) -> UITableViewCell {
            let category = currentContentSizeCategory()
            let displayScale = currentDisplayScale()
            switch item {
            case .comment(let id):
                guard let displayItem = itemsByID[id] else {
                    return tableView.dequeueReusableCell(withIdentifier: Self.spacerCellReuseIdentifier, for: indexPath)
                }
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.commentCellReuseIdentifier, for: indexPath)
                if let rowCell = cell as? VideoDetailCommentNativeTableViewCell {
                    let resolvedWidth = max(
                        tableView.bounds.width > 10 ? tableView.bounds.width : lastCachedWidth, 320)
                    let layout =
                        measuredCommentLayouts.value(forKey: id)
                        ?? measureNativeCommentLayout(for: id, displayItem: displayItem, width: resolvedWidth)
                    let actions = props.actions
                    rowCell.configure(
                        displayItem: displayItem,
                        layout: layout,
                        typography: currentCommentTypographyCache(),
                        cellEnvironment: props.cellEnvironment,
                        ownerMID: props.ownerMID,
                        displayScale: displayScale,
                        longPressActionsEnabled: cachedLongPressActionsEnabled,
                        interactionAccountScope: cachedInteractionAccountScope,
                        showReplies: { actions.showReplies(displayItem.comment) },
                        showReplyInThread: { targetReply in
                            actions.showReply(displayItem.comment, targetReply: targetReply)
                        },
                        replyToComment: actions.replyToComment,
                        onExpandText: expandedCommentIDs.contains(id)
                            ? nil : { [weak self] in self?.expandCommentText(id) },
                        onTranslationStateChanged: { [weak self] in
                            self?.invalidateAndReloadCommentHeight(id)
                        },
                        onEmotesLoaded: { [weak self] in
                            self?.handleCommentEmotesLoaded(id)
                        })
                }
                return cell

            case .header:
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.headerCellReuseIdentifier, for: indexPath)
                if let headerCell = cell as? VideoDetailCommentHeaderNativeTableViewCell {
                    headerCell.configure(
                        selectedSort: props.store.selectedSort,
                        replyCountText: props.store.replyCountText,
                        isInputDisabled: props.store.inputDisable,
                        disabledPlaceholder: props.store.inputDisableText,
                        horizontalPadding: props.horizontalPadding,
                        trailingPadding: props.horizontalPadding + props.likeButtonTrailingPadding,
                        contentSizeCategory: category,
                        onOpenCommentComposer: props.actions.openCommentComposer,
                        selectSort: props.actions.selectCommentSortAction)
                }
                return cell

            case .loading:
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.skeletonCellReuseIdentifier, for: indexPath)
                if let skeletonCell = cell as? VideoDetailCommentSkeletonNativeTableViewCell {
                    skeletonCell.configure(
                        horizontalPadding: props.horizontalPadding,
                        likeButtonTrailingPadding: props.likeButtonTrailingPadding,
                        displayScale: displayScale)
                }
                return cell

            case .empty:
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.unavailableCellReuseIdentifier, for: indexPath)
                if let unavailableCell = cell as? VideoDetailCommentUnavailableNativeTableViewCell {
                    unavailableCell.configure(
                        kind: .empty(
                            openCommentComposer: props.store.inputDisable ? nil : props.actions.openCommentComposer),
                        horizontalPadding: props.horizontalPadding,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                        contentSizeCategory: category)
                }
                return cell

            case .reloadPrompt:
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.unavailableCellReuseIdentifier, for: indexPath)
                if let unavailableCell = cell as? VideoDetailCommentUnavailableNativeTableViewCell {
                    unavailableCell.configure(
                        kind: .reloadPrompt(retry: props.actions.retryCommentsAction),
                        horizontalPadding: props.horizontalPadding,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                        contentSizeCategory: category)
                }
                return cell

            case .error(let message):
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.unavailableCellReuseIdentifier, for: indexPath)
                if let unavailableCell = cell as? VideoDetailCommentUnavailableNativeTableViewCell {
                    unavailableCell.configure(
                        kind: .failed(message: message, retry: props.actions.retryCommentsAction),
                        horizontalPadding: props.horizontalPadding,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                        contentSizeCategory: category)
                }
                return cell

            case .spacer:
                return tableView.dequeueReusableCell(withIdentifier: Self.spacerCellReuseIdentifier, for: indexPath)

            case .footer:
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: Self.footerCellReuseIdentifier, for: indexPath)
                if let footerCell = cell as? VideoDetailCommentFooterNativeTableViewCell {
                    footerCell.configure(
                        displayState: currentFooterDisplayState(),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        loadMore: props.actions.loadMoreCommentsAction,
                        loadFoldedComments: props.actions.loadFoldedCommentsAction)
                }
                return cell
            }
        }
        private func currentFooterDisplayState() -> CommentListFooterDisplayState {
            CommentListFooterDisplayState.resolve(
                loadMoreState: props.store.loadMoreState,
                hasMoreComments: props.store.hasMoreComments,
                foldCard: props.store.foldCard,
                isLoadingFoldedComments: props.store.isLoadingFoldedComments)
        }
        private func currentContentSizeCategory() -> UIContentSizeCategory {
            tableView?.traitCollection.preferredContentSizeCategory
                ?? UIApplication.shared.preferredContentSizeCategory
        }
        private func currentDisplayScale() -> CGFloat {
            let scale = tableView?.traitCollection.displayScale ?? 0
            return scale > 0 ? scale : 3
        }
        private func expandCommentText(_ id: Int) {
            guard expandedCommentIDs.insert(id).inserted else { return }
            invalidateAndReloadCommentHeight(id)
        }
        private func handleCommentEmotesLoaded(_ id: Int) {
            let item = Item.comment(id)
            let previousHeight = cachedRowHeights[item] ?? seededHeights[item]
            measuredCommentLayouts.removeValue(forKey: id)
            guard let displayItem = itemsByID[id], let tableView, tableView.bounds.width > 10 else {
                cachedRowHeights[item] = nil
                seededHeights[item] = nil
                return
            }
            let updatedLayout = measureNativeCommentLayout(
                for: id, displayItem: displayItem, width: tableView.bounds.width)
            let updatedHeight = max(updatedLayout.totalHeight.rounded(.up), 1)
            seededHeights[item] = updatedHeight
            if let previousHeight, abs(previousHeight - updatedHeight) > 0.5 {
                cachedRowHeights[item] = updatedHeight
                UIView.performWithoutAnimation {
                    tableView.beginUpdates()
                    tableView.endUpdates()
                }
            }
        }
        private func invalidateAndReloadCommentHeight(_ id: Int) {
            let item = Item.comment(id)
            guard let dataSource, let tableView, dataSource.indexPath(for: item) != nil else { return }
            cachedRowHeights[item] = nil
            seededHeights[item] = nil
            measuredCommentLayouts.removeValue(forKey: id)
            if VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                isActive: props.isActive, width: tableView.bounds.width)
            {
                measureSeedHeight(for: item, width: tableView.bounds.width)
            }
            var snapshot = dataSource.snapshot()
            snapshot.reloadItems([item])
            dataSource.apply(snapshot, animatingDifferences: false)
            diffableApplyCountForTesting += 1
        }
        private var emptyStateMinimumHeight: CGFloat {
            guard let tableView, tableView.bounds.height > 120 else { return 240 }
            return max(tableView.bounds.height - props.bottomInset - 120, 240)
        }
        private func updateAccessibility() {
            if props.tabSwipeDriver?.isTransitionActive == true { return }
            containerView?.slideView.isHidden = !props.isActive
            containerView?.slideView.isUserInteractionEnabled = props.isActive
            tableView?.isHidden = !props.isActive
            tableView?.isUserInteractionEnabled = props.isActive
            tableView?.accessibilityElementsHidden = !props.isActive
        }
        private func alignVirtualScrollOffsetForSwipe(_ offset: CGFloat) {
            isApplyingSwipeScrollOffset = true
            defer { isApplyingSwipeScrollOffset = false }
            relayoutForVisibilityIfNeeded(forceEvenIfInactive: true)
            setVirtualOffset(offset)
        }
        private func relayoutForVisibilityIfNeeded(forceEvenIfInactive: Bool) {
            guard let tableView, tableView.bounds.width > 10 else { return }
            let items = dataSource?.snapshot().itemIdentifiers ?? makeItems(store: props.store, itemsByID: itemsByID)
            guard !items.isEmpty else { return }
            let hadUnseededVisibleRows = (tableView.indexPathsForVisibleRows ?? []).contains { indexPath in
                guard let item = dataSource?.itemIdentifier(for: indexPath) else { return false }
                return seededHeights[item] == nil
            }
            seedImmediateItems(items: items, width: tableView.bounds.width, forceEvenIfInactive: forceEvenIfInactive)
            let hasMismatchedVisibleCellHeight = (tableView.indexPathsForVisibleRows ?? []).contains { indexPath in
                guard let item = dataSource?.itemIdentifier(for: indexPath),
                    let targetHeight = cachedRowHeights[item] ?? seededHeights[item],
                    let cell = tableView.cellForRow(at: indexPath)
                else { return false }
                return abs(cell.frame.height - targetHeight) > 0.5
            }
            if needsRelayoutOnActivation || hadUnseededVisibleRows || hasMismatchedVisibleCellHeight {
                needsRelayoutOnActivation = false
                UIView.performWithoutAnimation {
                    tableView.beginUpdates()
                    tableView.endUpdates()
                    tableView.layoutIfNeeded()
                }
            }
            seedMissingItems(items: items, width: tableView.bounds.width, forceEvenIfInactive: forceEvenIfInactive)
            preheatViewportMedia(items: items)
        }
        private func scheduleLayoutAdjustment() {
            guard !layoutAdjustmentScheduled else { return }
            layoutAdjustmentScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.layoutAdjustmentScheduled = false
                self.applyLayoutAdjustments()
            }
        }
        private func applyLayoutAdjustments() {
            guard let tableView, tableView.bounds.height > 0 else { return }
            handleWidthChangeIfAny(in: tableView)
            if mediaPrefetcher.needsGeometryUpdate(
                tableWidth: tableView.bounds.width, horizontalPadding: props.horizontalPadding,
                contentLeadingOffset: CommentRowMetrics.contentLeadingOffset, displayScale: currentDisplayScale())
            {
                mediaPrefetcher.cancel()
                if let items = dataSource?.snapshot().itemIdentifiers { preheatViewportMedia(items: items) }
            }
            handleEmptyStateHeightChangeIfAny(in: tableView)
            applyTopInsetIfNeeded()
            if let pendingScrollAdjustment {
                self.pendingScrollAdjustment = nil
                lastAdjustmentToken = pendingScrollAdjustment.token
                pendingVirtualOffset = pendingScrollAdjustment.offset
            }
            updateBottomInsetForMinimumContentHeight(in: tableView)
            if let pendingVirtualOffset { setVirtualOffset(pendingVirtualOffset) }
        }
        private func handleWidthChangeIfAny(in tableView: UITableView) {
            let width = tableView.bounds.width
            guard width > 10, abs(width - lastCachedWidth) > 0.5 else { return }
            lastCachedWidth = width
            lastEmptyStateMinimumHeight = emptyStateMinimumHeight
            if Self.logsHeightDebug { NSLog("CILICILI-HEIGHT clearAll width=%.1f", width) }
            cachedRowHeights.removeAll()
            seededHeights.removeAll()
            measuredCommentLayouts.removeAll()
            if !props.isActive && props.tabSwipeDriver?.isTransitionActive != true {
                needsRelayoutOnActivation = true
            }
            let items = makeItems(store: props.store, itemsByID: itemsByID)
            seedMissingItems(
                items: items, width: width, forceEvenIfInactive: props.tabSwipeDriver?.isTransitionActive == true)
            tableView.reloadData()
        }
        private func handleEmptyStateHeightChangeIfAny(in tableView: UITableView) {
            let targetHeight = emptyStateMinimumHeight
            guard abs(targetHeight - lastEmptyStateMinimumHeight) > 0.5 else { return }
            lastEmptyStateMinimumHeight = targetHeight
            guard let dataSource, tableView.bounds.width > 10 else { return }
            let unavailableItems = dataSource.snapshot().itemIdentifiers.filter(\.isUnavailableState)
            guard !unavailableItems.isEmpty else { return }
            for item in unavailableItems {
                cachedRowHeights[item] = nil
                seededHeights[item] = nil
                measureSeedHeight(for: item, width: tableView.bounds.width)
            }
            var snapshot = dataSource.snapshot()
            snapshot.reloadItems(unavailableItems)
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        private func updateBottomInsetForMinimumContentHeight(in tableView: UITableView) {
            guard !props.usesAutomaticSheetSafeArea else { return }
            let baseBottomInset = max(props.bottomInset, 0)
            let targetBottomInset: CGFloat
            if props.sheetDriver != nil {
                targetBottomInset = baseBottomInset
            } else {
                let minimumContentExtent = max(tableView.bounds.height - props.minimumPlayerHeight, 0)
                let extraBottomInset = max(0, minimumContentExtent - tableView.contentSize.height - baseBottomInset)
                targetBottomInset = baseBottomInset + extraBottomInset
            }
            guard abs(tableView.contentInset.bottom - targetBottomInset) > 0.5 else { return }
            var inset = tableView.contentInset
            inset.bottom = targetBottomInset
            if Self.logsHeightDebug {
                NSLog(
                    "CILICILI-HEIGHT inset.bottom %.1f -> %.1f size=%.1f bounds=%.1f", tableView.contentInset.bottom,
                    targetBottomInset, tableView.contentSize.height, tableView.bounds.height)
            }
            tableView.contentInset = inset
            tableView.verticalScrollIndicatorInsets.bottom = baseBottomInset
        }
        private func applyTopInsetIfNeeded() {
            guard !props.usesAutomaticSheetSafeArea, props.sheetDriver == nil, let tableView else { return }
            let newTopInset = max(props.topInset, 0)
            guard abs(newTopInset - appliedTopInset) > 0.5 else { return }
            appliedTopInset = newTopInset
            tableView.contentInset.top = newTopInset
            setVirtualOffset(max(0, lastReportedVirtualOffset ?? 0))
        }
        private func scrollOffsetBounds(in scrollView: UIScrollView) -> (minY: CGFloat, maxY: CGFloat) {
            let minY = -scrollView.contentInset.top
            return (minY, max(minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height))
        }
        private func setVirtualOffset(_ offset: CGFloat) {
            guard let tableView else { return }
            guard tableView.bounds.height > 0 else {
                pendingVirtualOffset = offset
                return
            }
            let (minY, maxY) = scrollOffsetBounds(in: tableView)
            let targetY = offset - tableView.contentInset.top
            guard targetY <= maxY + 0.5 else {
                pendingVirtualOffset = offset
                return
            }
            pendingVirtualOffset = nil
            let clampedY = min(max(targetY, minY), maxY)
            lastReportedVirtualOffset = max(0, clampedY - minY)
            guard abs(tableView.contentOffset.y - clampedY) > 0.5 else { return }
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x, y: clampedY), animated: false)
        }
        private func reportScrollOffset(in scrollView: UIScrollView) {
            let (minY, maxY) = scrollOffsetBounds(in: scrollView)
            let clampedY = min(max(scrollView.contentOffset.y, minY), maxY)
            let virtualOffset = max(0, clampedY - minY)
            if let lastReportedVirtualOffset, abs(lastReportedVirtualOffset - virtualOffset) <= 0.5 { return }
            lastReportedVirtualOffset = virtualOffset
            if scrollView.isDragging || scrollView.isDecelerating {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { props.onScrollOffsetChange?(props.tab, virtualOffset) }
            } else {
                props.onScrollOffsetChange?(props.tab, virtualOffset)
            }
        }
        private func reportPhase(_ phase: ScrollPhase) {
            guard phase != lastPhase || phase == .tracking else { return }
            lastPhase = phase
            if phase == .idle, mediaPrefetcher.lastRequest == nil, let items = dataSource?.snapshot().itemIdentifiers {
                preheatViewportMedia(items: items)
            }
            props.onScrollPhaseChange?(props.tab, phase)
            let isSuppressed = FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(isSuppressed, for: scope) }
        }
        private func requestLoadMorePage() {
            let store = props.store
            guard props.isActive, store.hasMoreComments, !store.state.isLoading, !store.loadMoreState.isLoading
            else { return }
            if case .failed = store.loadMoreState { return }
            let token = store.comments.count
            let now = CACurrentMediaTime()
            if requestedLoadMoreToken == token,
                !VideoDetailCommentPaginationTriggerPolicy.shouldAllowLoadMoreRetryAfterStaleToken(
                    elapsedSinceRequest: now - requestedLoadMoreAt)
            {
                return
            }
            requestedLoadMoreToken = token
            requestedLoadMoreAt = now
            if Self.logsHeightDebug { NSLog("CILICILI-HEIGHT loadMoreRequest count=%d", token) }
            props.actions.loadMoreCommentsAction()
        }
        private func requestFoldedCommentsPageIfNeeded() {
            let store = props.store
            let isLoadMoreFailed: Bool = {
                if case .failed = store.loadMoreState { return true }
                return false
            }()
            guard
                VideoDetailCommentPaginationTriggerPolicy.shouldAutoExpandMainListFoldCard(
                    hasMoreComments: store.hasMoreComments,
                    foldCard: store.foldCard,
                    isLoadingMore: store.loadMoreState.isLoading,
                    isLoadingFoldedComments: store.isLoadingFoldedComments,
                    isLoadMoreFailed: isLoadMoreFailed,
                    lastRequestedOffset: requestedFoldCardOffset,
                    isActive: props.isActive),
                let offset = store.foldCard?.offset
            else { return }
            requestedFoldCardOffset = offset
            props.actions.loadFoldedCommentsAction()
        }
        private func isFooterCurrentlyVisible() -> Bool {
            guard let tableView, let dataSource, let visible = tableView.indexPathsForVisibleRows else {
                return false
            }
            return visible.contains { dataSource.itemIdentifier(for: $0) == .footer }
        }
        private func triggerPaginationIfFooterVisibleOrShort() {
            guard props.isActive else { return }
            let store = props.store
            let footerVisible = isFooterCurrentlyVisible()
            if store.hasMoreComments {
                guard footerVisible, !store.comments.isEmpty, consecutiveLoadMoreFailures == 0 else { return }
                requestLoadMorePage()
            } else if store.foldCard != nil {
                let isShortList =
                    store.comments.count < VideoDetailCommentPaginationTriggerPolicy.mainListMinimumCommentsForEarlyTrigger
                guard isShortList || footerVisible else { return }
                requestFoldedCommentsPageIfNeeded()
            }
        }
        private func triggerPaginationIfNearBottom(in scrollView: UIScrollView) {
            guard props.isActive else { return }
            let nearBottom = VideoDetailCommentPaginationTriggerPolicy.isNearBottom(
                contentOffsetY: scrollView.contentOffset.y,
                contentHeight: scrollView.contentSize.height,
                boundsHeight: scrollView.bounds.height,
                bottomInset: scrollView.contentInset.bottom)
            guard nearBottom || isFooterCurrentlyVisible() else { return }
            if props.store.hasMoreComments {
                requestLoadMorePage()
            } else if props.store.foldCard != nil {
                requestFoldedCommentsPageIfNeeded()
            }
        }
        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return UITableView.automaticDimension }
            if let cachedHeight = cachedRowHeights[item] { return cachedHeight }
            if let seededHeight = seededHeights[item] { return seededHeight }
            if tableView.bounds.width > 10, props.isActive || props.tabSwipeDriver?.isTransitionActive == true {
                measureSeedHeight(for: item, width: tableView.bounds.width)
                if let measured = seededHeights[item] { return measured }
            }
            return UITableView.automaticDimension
        }
        func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return Self.defaultEstimatedRowHeight }
            return cachedRowHeights[item] ?? seededHeights[item] ?? Self.defaultEstimatedRowHeight
        }
        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return }
            if case .comment(let id) = item {
                if let displayItem = itemsByID[id],
                    CommentInlineReplyExpandPolicy.needsPreviewHydration(
                        embeddedReplyCount: displayItem.display.replyPreviews.count,
                        visibleReplyCount: displayItem.display.visibleReplyCount,
                        threshold: props.cellEnvironment.commentInlineReplyExpandThreshold)
                {
                    props.actions.hydrateReplyPreviews?(displayItem.comment)
                }
            } else {
                PlayerMetricsLog.record(
                    .manifestStage, metricsID: props.diagnosticsMetricsID,
                    message: "commentsRow \(String(describing: item)) height=\(cell.frame.height)")
            }
            if case .footer = item {
                if props.store.hasMoreComments {
                    requestLoadMorePage()
                } else {
                    requestFoldedCommentsPageIfNeeded()
                }
            } else if case .comment = item {
                let totalRowCount = tableView.numberOfRows(inSection: indexPath.section)
                if VideoDetailCommentPaginationTriggerPolicy.shouldTriggerMainListEarlyLoadMore(
                    rowIndex: indexPath.row,
                    totalRowCount: totalRowCount,
                    commentCount: props.store.comments.count,
                    hasMoreComments: props.store.hasMoreComments,
                    isLoadingMore: props.store.loadMoreState.isLoading,
                    consecutiveFailures: consecutiveLoadMoreFailures,
                    isActive: props.isActive)
                {
                    requestLoadMorePage()
                } else if !props.store.hasMoreComments, props.store.foldCard != nil,
                    indexPath.row >= max(0, totalRowCount - 1 - VideoDetailCommentPaginationTriggerPolicy.mainListLeadRows)
                {
                    requestFoldedCommentsPageIfNeeded()
                }
            }
            guard case .comment = item, props.isActive, let seed = seededHeights[item] else { return }
            let height = cell.frame.height
            guard height > 1 else { return }
            if abs(height - seed) > max(80, seed * 0.6) {
                if Self.logsHeightDebug, case .comment(let id) = item {
                    NSLog("CILICILI-HEIGHT rejected id=%d frame=%.1f seed=%.1f", id, height, seed)
                }
                return
            }
            if let previousHeight = cachedRowHeights[item], Self.logsHeightDebug, case .comment(let id) = item,
                abs(previousHeight - height) > 0.5
            {
                NSLog("CILICILI-HEIGHT changed id=%d cached=%.1f now=%.1f", id, previousHeight, height)
            }
            cachedRowHeights[item] = height
        }
        private func currentCommentTypographyCache() -> VideoDetailCommentNativeTypographyCache {
            let category = currentContentSizeCategory()
            if let existing = commentTypographyCache, existing.contentSizeCategory == category {
                return existing
            }
            let created = VideoDetailCommentNativeTypographyCache(contentSizeCategory: category)
            commentTypographyCache = created
            return created
        }
        private func measureNativeCommentLayout(
            for id: Int, displayItem: VideoDetailCommentDisplayItem, width: CGFloat
        ) -> VideoDetailCommentNativeMeasuredLayout {
            let displayScale = currentDisplayScale()
            let layout = VideoDetailCommentNativeLayoutCalculator.measure(
                displayItem: displayItem,
                isTextExpanded: expandedCommentIDs.contains(id),
                tableWidth: width,
                horizontalPadding: props.horizontalPadding,
                likeButtonTrailingPadding: props.likeButtonTrailingPadding,
                style: props.style,
                ownerMID: props.ownerMID,
                typography: currentCommentTypographyCache(),
                appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                collapseLineLimit: props.cellEnvironment.commentBodyCollapseLineLimit,
                inlineReplyExpandThreshold: props.cellEnvironment.commentInlineReplyExpandThreshold,
                videoDurationSeconds: props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds,
                displayScale: displayScale)
            measuredCommentLayouts.setValue(layout, forKey: id)
            return layout
        }
        private func handleMemoryWarning() {
            measuredCommentLayouts.removeAll()
        }
        private func measureSeedHeight(for item: Item, width: CGFloat) {
            guard width > 10 else { return }
            let category = currentContentSizeCategory()
            let displayScale = currentDisplayScale()
            switch item {
            case .comment(let id):
                guard let displayItem = itemsByID[id] else {
                    seededHeights[item] = 1
                    return
                }
                let layout =
                    measuredCommentLayouts.value(forKey: id)
                    ?? measureNativeCommentLayout(for: id, displayItem: displayItem, width: width)
                seededHeights[item] = max(layout.totalHeight.rounded(.up), 1)
            case .header:
                seededHeights[item] = max(
                    VideoDetailCommentHeaderNativeTableViewCell.measureHeight(contentSizeCategory: category), 1)
            case .loading:
                seededHeights[item] = max(
                    VideoDetailCommentSkeletonNativeTableViewCell.measureHeight(displayScale: displayScale), 1)
            case .empty:
                seededHeights[item] = max(
                    VideoDetailCommentUnavailableNativeTableViewCell.measureHeight(
                        kind: .empty(
                            openCommentComposer: props.store.inputDisable ? nil : props.actions.openCommentComposer),
                        width: width,
                        horizontalPadding: props.horizontalPadding,
                        minimumHeight: emptyStateMinimumHeight,
                        contentSizeCategory: category),
                    1)
            case .reloadPrompt:
                seededHeights[item] = max(
                    VideoDetailCommentUnavailableNativeTableViewCell.measureHeight(
                        kind: .reloadPrompt(retry: props.actions.retryCommentsAction),
                        width: width,
                        horizontalPadding: props.horizontalPadding,
                        minimumHeight: emptyStateMinimumHeight,
                        contentSizeCategory: category),
                    1)
            case .error(let message):
                seededHeights[item] = max(
                    VideoDetailCommentUnavailableNativeTableViewCell.measureHeight(
                        kind: .failed(message: message, retry: props.actions.retryCommentsAction),
                        width: width,
                        horizontalPadding: props.horizontalPadding,
                        minimumHeight: emptyStateMinimumHeight,
                        contentSizeCategory: category),
                    1)
            case .spacer:
                seededHeights[item] = VideoDetailCommentSpacerNativeTableViewCell.fixedHeight
            case .footer:
                seededHeights[item] = max(
                    VideoDetailCommentFooterNativeTableViewCell.measureHeight(
                        displayState: currentFooterDisplayState(), contentSizeCategory: category),
                    1)
            }
        }
        private func seedImmediateItems(items: [Item], width: CGFloat, forceEvenIfInactive: Bool = false) {
            guard VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                isActive: props.isActive || forceEvenIfInactive, width: width)
            else { return }
            let visibleRows = tableView?.indexPathsForVisibleRows?.map(\.row) ?? []
            let visibleRange: ClosedRange<Int>? = {
                guard let minRow = visibleRows.min(), let maxRow = visibleRows.max() else { return nil }
                return minRow...maxRow
            }()
            let partition = VideoDetailCommentHeightSeedPlanner.partition(
                items: items, alreadySeeded: Set(seededHeights.keys), visibleIndices: visibleRange, immediateBudget: 8,
                viewportBuffer: 2)
            for item in partition.immediate { measureSeedHeight(for: item, width: width) }
        }
        private func seedMissingItems(items: [Item], width: CGFloat, forceEvenIfInactive: Bool = false) {
            deferredSeedTask?.cancel()
            deferredSeedTask = nil
            pendingDeferredSeedItems = []
            pendingDeferredSeedWidth = 0
            guard VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                isActive: props.isActive || forceEvenIfInactive, width: width)
            else { return }
            let visibleRows = tableView?.indexPathsForVisibleRows?.map(\.row) ?? []
            let visibleRange: ClosedRange<Int>? = {
                guard let minRow = visibleRows.min(), let maxRow = visibleRows.max() else { return nil }
                return minRow...maxRow
            }()
            let partition = VideoDetailCommentHeightSeedPlanner.partition(
                items: items, alreadySeeded: Set(seededHeights.keys), visibleIndices: visibleRange, immediateBudget: 8,
                viewportBuffer: 4)
            for item in partition.immediate { measureSeedHeight(for: item, width: width) }
            guard props.isActive else { return }
            let alreadySeededSet = Set(seededHeights.keys)
            let offscreenSeededCount: Int = {
                guard let visibleRange, !items.isEmpty else { return 0 }
                let lower = max(0, min(visibleRange.lowerBound, items.count - 1))
                let upper = max(lower, min(visibleRange.upperBound, items.count - 1))
                let visibleItems = Set(items[lower...upper])
                return alreadySeededSet.subtracting(visibleItems).count
            }()
            let deferredBudget = max(
                0, VideoDetailCommentHeightSeedingPolicy.maxDeferredSeedCount - offscreenSeededCount)
            let deferredWindow = VideoDetailCommentHeightSeedingPolicy.selectDeferredWindow(
                items: items, alreadySeeded: alreadySeededSet, visibleIndices: visibleRange,
                maxCount: deferredBudget)
            guard !deferredWindow.isEmpty else { return }
            pendingDeferredSeedItems = deferredWindow
            pendingDeferredSeedWidth = width
            scheduleDeferredSeedingIfIdle()
        }
        private func scheduleDeferredSeedingIfIdle() {
            guard props.isActive, deferredSeedTask == nil, !pendingDeferredSeedItems.isEmpty, let tableView,
                !tableView.isDragging, !tableView.isDecelerating
            else { return }
            let targetWidth = pendingDeferredSeedWidth
            let targetHorizontalPadding = props.horizontalPadding
            let targetLikeButtonTrailingPadding = props.likeButtonTrailingPadding
            deferredSeedTask = Task { @MainActor [weak self] in
                defer { self?.deferredSeedTask = nil }
                while let self, !Task.isCancelled, self.isAttached, self.props.isActive,
                    !self.pendingDeferredSeedItems.isEmpty,
                    abs(self.lastCachedWidth - targetWidth) <= 0.5,
                    abs(self.props.horizontalPadding - targetHorizontalPadding) <= 0.5,
                    abs(self.props.likeButtonTrailingPadding - targetLikeButtonTrailingPadding) <= 0.5,
                    let tableView = self.tableView,
                    !tableView.isDragging, !tableView.isDecelerating
                {
                    try? await Task.sleep(nanoseconds: VideoDetailCommentHeightSeedingPolicy.deferredChunkSleepNanoseconds)
                    guard !Task.isCancelled, self.isAttached, self.props.isActive,
                        abs(self.lastCachedWidth - targetWidth) <= 0.5,
                        abs(self.props.horizontalPadding - targetHorizontalPadding) <= 0.5,
                        abs(self.props.likeButtonTrailingPadding - targetLikeButtonTrailingPadding) <= 0.5,
                        !tableView.isDragging, !tableView.isDecelerating
                    else { return }
                    let frameBudgetStart = CACurrentMediaTime()
                    var measuredInChunk = 0
                    while measuredInChunk < VideoDetailCommentHeightSeedingPolicy.deferredChunkSize,
                        !self.pendingDeferredSeedItems.isEmpty
                    {
                        let item = self.pendingDeferredSeedItems.removeFirst()
                        if self.seededHeights[item] == nil { self.measureSeedHeight(for: item, width: targetWidth) }
                        measuredInChunk += 1
                        if CACurrentMediaTime() - frameBudgetStart
                            >= VideoDetailCommentHeightSeedingPolicy.deferredChunkFrameBudgetSeconds
                        {
                            break
                        }
                    }
                }
            }
        }
        private func reseedAroundCurrentViewportIfIdle() {
            guard let tableView,
                VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(
                    isActive: props.isActive, width: tableView.bounds.width),
                !tableView.isDragging, !tableView.isDecelerating,
                let items = dataSource?.snapshot().itemIdentifiers, !items.isEmpty
            else { return }
            seedMissingItems(items: items, width: tableView.bounds.width)
        }
        private func preheatViewportMedia(items: [Item]) {
            guard props.isActive, !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastPhase)
            else { return }
            let startIndex = max(0, tableView?.indexPathsForVisibleRows?.map(\.row).min() ?? 0)
            guard startIndex < items.count else {
                mediaPrefetcher.cancel()
                return
            }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            commentIDs.reserveCapacity(VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch)
            comments.reserveCapacity(VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch)
            for item in items[startIndex...] {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard case .comment(let id) = item, let displayItem = itemsByID[id] else { continue }
                commentIDs.append(id)
                comments.append(displayItem.comment)
            }
            if commentIDs.isEmpty { mediaPrefetcher.cancel() }
            else { scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments) }
        }
        private func scheduleMediaPrefetch(commentIDs: [Int], comments: [Comment]) {
            mediaPrefetcher.schedule(
                commentIDs: commentIDs, comments: comments, tableWidth: tableView?.bounds.width ?? lastCachedWidth,
                horizontalPadding: props.horizontalPadding, contentLeadingOffset: CommentRowMetrics.contentLeadingOffset,
                displayScale: currentDisplayScale())
        }
        func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
            guard props.isActive, !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastPhase),
                let dataSource
            else { return }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            commentIDs.reserveCapacity(min(indexPaths.count, VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch))
            comments.reserveCapacity(min(indexPaths.count, VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch))
            for indexPath in indexPaths {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard let item = dataSource.itemIdentifier(for: indexPath), case .comment(let id) = item,
                    let displayItem = itemsByID[id]
                else { continue }
                commentIDs.append(id)
                comments.append(displayItem.comment)
            }
            scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments)
            let width = tableView.bounds.width
            guard VideoDetailCommentHeightSeedingPolicy.shouldSeedOffscreen(isActive: props.isActive, width: width)
            else { return }
            let startTime = CACurrentMediaTime()
            var prewarmed = 0
            for id in commentIDs {
                guard prewarmed < VideoDetailCommentHeightSeedingPolicy.prefetchMaxPrewarmRows else { break }
                let item = Item.comment(id)
                guard seededHeights[item] == nil else { continue }
                measureSeedHeight(for: item, width: width)
                prewarmed += 1
                if CACurrentMediaTime() - startTime >= VideoDetailCommentHeightSeedingPolicy.prefetchFrameBudgetSeconds {
                    break
                }
            }
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingSwipeScrollOffset else { return }
            if containerView?.sheetChrome.coordinateInnerDidScroll(scrollView) == true { return }
            reportScrollOffset(in: scrollView)
            if scrollView.isDragging || scrollView.isDecelerating {
                triggerPaginationIfNearBottom(in: scrollView)
            }
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            containerView?.sheetChrome.handleInnerWillBeginDragging(scrollView)
            reportPhase(.tracking)
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                containerView?.sheetChrome.handleInnerDidEndScroll()
                reseedAroundCurrentViewportIfIdle()
            }
            reportPhase(decelerate ? .decelerating : .idle)
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            containerView?.sheetChrome.handleInnerDidEndScroll()
            reseedAroundCurrentViewportIfIdle()
            reportPhase(.idle)
        }
        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { reportPhase(.idle) }
    }
}

nonisolated struct VideoDetailCommentMeasuredLayoutCache<Value> {
    static var defaultMaxEntries: Int { 160 }
    let maxEntries: Int
    private var storage: [Int: Value] = [:]
    private var recencyOrder: [Int] = []

    init(maxEntries: Int = Self.defaultMaxEntries) {
        self.maxEntries = max(1, maxEntries)
    }

    var count: Int { storage.count }
    var isEmpty: Bool { storage.isEmpty }
    var keysInRecencyOrder: [Int] { recencyOrder }

    func peek(_ key: Int) -> Value? {
        storage[key]
    }

    mutating func value(forKey key: Int) -> Value? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    mutating func setValue(_ value: Value, forKey key: Int) {
        storage[key] = value
        touch(key)
        evictIfNeeded()
    }

    mutating func removeValue(forKey key: Int) {
        guard storage.removeValue(forKey: key) != nil else { return }
        if let index = recencyOrder.firstIndex(of: key) {
            recencyOrder.remove(at: index)
        }
    }

    mutating func removeAll() {
        storage.removeAll()
        recencyOrder.removeAll()
    }

    private mutating func touch(_ key: Int) {
        if recencyOrder.last == key { return }
        if let index = recencyOrder.firstIndex(of: key) {
            recencyOrder.remove(at: index)
        }
        recencyOrder.append(key)
    }

    private mutating func evictIfNeeded() {
        guard recencyOrder.count > maxEntries else { return }
        let overflow = recencyOrder.count - maxEntries
        for key in recencyOrder.prefix(overflow) {
            storage.removeValue(forKey: key)
        }
        recencyOrder.removeFirst(overflow)
    }
}

nonisolated enum VideoDetailCommentPaginationTriggerPolicy {
    static let mainListLeadRows = 5
    static let mainListMinimumCommentsForEarlyTrigger = 6
    static let threadListLeadRows = 4
    static let threadListMinimumRepliesForAutoTrigger = 6
    static let bottomProximityThreshold: CGFloat = 240
    static let staleLoadMoreTokenResetSeconds: CFTimeInterval = 0.6

    static func isNearBottom(
        contentOffsetY: CGFloat,
        contentHeight: CGFloat,
        boundsHeight: CGFloat,
        bottomInset: CGFloat,
        threshold: CGFloat = bottomProximityThreshold
    ) -> Bool {
        guard boundsHeight > 0, contentHeight > 0 else { return false }
        let visibleBottom = contentOffsetY + boundsHeight - bottomInset
        return visibleBottom >= contentHeight - threshold
    }

    static func shouldAllowLoadMoreRetryAfterStaleToken(elapsedSinceRequest: CFTimeInterval) -> Bool {
        elapsedSinceRequest >= staleLoadMoreTokenResetSeconds
    }

    static func shouldTriggerMainListEarlyLoadMore(
        rowIndex: Int,
        totalRowCount: Int,
        commentCount: Int,
        hasMoreComments: Bool,
        isLoadingMore: Bool,
        consecutiveFailures: Int,
        isActive: Bool
    ) -> Bool {
        guard isActive, hasMoreComments, !isLoadingMore, consecutiveFailures == 0,
            commentCount >= mainListMinimumCommentsForEarlyTrigger,
            totalRowCount > 0
        else { return false }
        let thresholdRow = max(0, totalRowCount - 1 - mainListLeadRows)
        return rowIndex >= thresholdRow
    }

    static func shouldTriggerThreadAutoLoadMore(
        rowIndex: Int,
        totalRowCount: Int,
        replyCount: Int,
        hasMore: Bool,
        isLoading: Bool,
        isFailed: Bool,
        isTreeLoadingAll: Bool
    ) -> Bool {
        guard hasMore, !isLoading, !isFailed, !isTreeLoadingAll,
            replyCount >= threadListMinimumRepliesForAutoTrigger,
            totalRowCount > 0
        else { return false }
        let thresholdRow = max(0, totalRowCount - 1 - threadListLeadRows)
        return rowIndex >= thresholdRow
    }

    static func shouldAutoExpandMainListFoldCard(
        hasMoreComments: Bool,
        foldCard: CommentFoldCard?,
        isLoadingMore: Bool,
        isLoadingFoldedComments: Bool,
        isLoadMoreFailed: Bool,
        lastRequestedOffset: String?,
        isActive: Bool
    ) -> Bool {
        guard isActive, !hasMoreComments, let foldCard, !foldCard.offset.isEmpty,
            !isLoadingMore, !isLoadingFoldedComments, !isLoadMoreFailed
        else { return false }
        return lastRequestedOffset != foldCard.offset
    }

    static func shouldAutoExpandThreadFoldCard(
        hasMoreReplies: Bool,
        foldCard: CommentFoldCard?,
        isLoading: Bool,
        isLoadingFoldedReplies: Bool,
        isFailed: Bool,
        isTreeLoadingAll: Bool,
        lastRequestedOffset: String?
    ) -> Bool {
        guard !hasMoreReplies, let foldCard, !foldCard.offset.isEmpty,
            !isLoading, !isLoadingFoldedReplies, !isFailed, !isTreeLoadingAll
        else { return false }
        return lastRequestedOffset != foldCard.offset
    }
}

nonisolated enum CommentListFooterDisplayState: Equatable, Sendable {
    case loadingMore
    case failedMore(String)
    case loadMore
    case loadingFolded
    case expandFolded(String)
    case noMore
    static func resolve(
        loadMoreState: LoadingState, hasMoreComments: Bool, foldCard: CommentFoldCard?, isLoadingFoldedComments: Bool
    ) -> Self {
        if loadMoreState.isLoading { return .loadingMore }
        if case .failed(let message) = loadMoreState { return .failedMore(message) }
        if hasMoreComments { return .loadMore }
        if let foldCard {
            return isLoadingFoldedComments ? .loadingFolded : .expandFolded(foldCard.bottomText)
        }
        return .noMore
    }
}

nonisolated enum VideoDetailCommentHeightSeedPlanner {
    static let defaultImmediateBudget = 24
    static let defaultViewportBuffer = 12
    static func partition<T: Hashable>(
        items: [T], alreadySeeded: Set<T>, visibleIndices: ClosedRange<Int>?,
        immediateBudget: Int = defaultImmediateBudget, viewportBuffer: Int = defaultViewportBuffer
    ) -> (immediate: [T], deferred: [T]) {
        let missingWithIndex: [(offset: Int, item: T)] = items.enumerated().compactMap { index, item in
            alreadySeeded.contains(item) ? nil : (index, item)
        }
        guard !missingWithIndex.isEmpty else { return ([], []) }
        let targetRange: ClosedRange<Int> = {
            if let visibleIndices, !items.isEmpty {
                let lower = max(visibleIndices.lowerBound - viewportBuffer, 0)
                let upper = min(visibleIndices.upperBound + viewportBuffer, items.count - 1)
                return lower <= upper ? lower...upper : 0...0
            }
            let upper = min(max(immediateBudget - 1, 0), max(items.count - 1, 0))
            return 0...upper
        }()
        var immediate: [T] = []
        var deferred: [T] = []
        immediate.reserveCapacity(min(missingWithIndex.count, immediateBudget))
        for entry in missingWithIndex {
            if targetRange.contains(entry.offset), immediate.count < immediateBudget {
                immediate.append(entry.item)
            } else {
                deferred.append(entry.item)
            }
        }
        return (immediate, deferred)
    }
}

nonisolated enum VideoDetailCommentHeightSeedingPolicy {
    static let maxDeferredSeedCount = 24
    static let deferredChunkSize = 4
    static let deferredChunkSleepNanoseconds: UInt64 = 16_000_000
    static let deferredChunkFrameBudgetSeconds: CFTimeInterval = 0.003
    static let prefetchMaxPrewarmRows = 2
    static let prefetchFrameBudgetSeconds: CFTimeInterval = 0.002
    static func shouldSeedOffscreen(isActive: Bool, width: CGFloat) -> Bool {
        isActive && width > 10
    }
    static func selectDeferredWindow<T: Hashable>(
        items: [T], alreadySeeded: Set<T>, visibleIndices: ClosedRange<Int>?,
        maxCount: Int = maxDeferredSeedCount
    ) -> [T] {
        guard !items.isEmpty, maxCount > 0 else { return [] }
        var result: [T] = []
        result.reserveCapacity(min(items.count, maxCount))
        let forwardStart: Int
        if let visibleIndices {
            forwardStart = min(max(visibleIndices.upperBound + 1, 0), items.count)
        } else {
            forwardStart = 0
        }
        if forwardStart < items.count {
            for index in forwardStart..<items.count {
                let item = items[index]
                if !alreadySeeded.contains(item) {
                    result.append(item)
                    if result.count >= maxCount { return result }
                }
            }
        }
        if let visibleIndices {
            let backwardStart = min(visibleIndices.lowerBound - 1, items.count - 1)
            if backwardStart >= 0 {
                for index in stride(from: backwardStart, through: 0, by: -1) {
                    let item = items[index]
                    if !alreadySeeded.contains(item) {
                        result.append(item)
                        if result.count >= maxCount { return result }
                    }
                }
            }
        }
        return result
    }
}

nonisolated enum VideoDetailCommentTablePrefetchPolicy {
    static let maxRowsPerBatch = 8
    static let maxAvatarsPerBatch = 10
    static let maxEmotesPerBatch = 12
    static let maxPicturesPerBatch = 4
    static let avatarTargetPixelSize = 96

    struct PictureRequest: Equatable, Sendable {
        let source: RemoteImageSource
        let targetPixelSize: Int
    }

    static func avatarRequest(for rawAvatarURL: String?) -> (primaryURL: URL?, fallbackURL: URL?, targetPixelSize: Int) {
        guard let normalized = rawAvatarURL?.normalizedBiliURL() else {
            return (nil, nil, avatarTargetPixelSize)
        }
        let fallbackURL = URL(string: normalized)
        let primaryURL = URL(string: normalized.biliAvatarThumbnailURL(size: avatarTargetPixelSize)) ?? fallbackURL
        return (primaryURL, fallbackURL, avatarTargetPixelSize)
    }

    @MainActor static func extractAlignedPictureRequests(
        from comments: [Comment], bodyWidth: CGFloat, displayScale: CGFloat
    ) -> [PictureRequest] {
        guard !comments.isEmpty, bodyWidth > 1 else { return [] }
        let scale = max(displayScale, 2)
        var seen = Set<String>()
        var requests: [PictureRequest] = []
        requests.reserveCapacity(maxPicturesPerBatch)

        func collect(from comment: Comment) {
            guard requests.count < maxPicturesPerBatch, let rawPictures = comment.content?.pictures,
                !rawPictures.isEmpty
            else { return }
            let visible = rawPictures.filter { $0.normalizedURL != nil }
            guard !visible.isEmpty else { return }
            let displayed = CompactDynamicImageDisplayItems.make(from: visible, limit: 9)
            let layout = CommentPictureLayout.make(
                items: displayed, bodyWidth: bodyWidth, singleWidth: min(132, bodyWidth))
            for (item, frame) in zip(displayed, layout.frames) {
                guard requests.count < maxPicturesPerBatch else { break }
                guard let normalized = item.image.normalizedURL, seen.insert(normalized).inserted else { continue }
                let size = frame.size
                let targetPx = String.biliThumbnailMaxPixelSide(fitting: size, scale: scale)
                let fallbackURL = URL(string: normalized)
                let primaryURL =
                    URL(string: normalized.biliCoverThumbnailURL(fitting: size, scale: scale)) ?? fallbackURL
                guard let url = primaryURL ?? fallbackURL else { continue }
                requests.append(
                    PictureRequest(
                        source: RemoteImageSource(url: url, fallbackURL: fallbackURL == url ? nil : fallbackURL),
                        targetPixelSize: targetPx))
            }
        }

        for comment in comments.prefix(maxRowsPerBatch) {
            collect(from: comment)
            for preview in (comment.replies ?? []).prefix(2) { collect(from: preview) }
        }
        return requests
    }
    struct MediaBatch: Equatable, Sendable {
        let avatarSources: [RemoteImageSource]
        let emoteURLs: [URL]
        let pictureSources: [RemoteImageSource]
        var isEmpty: Bool { avatarSources.isEmpty && emoteURLs.isEmpty && pictureSources.isEmpty }
    }
    static func extractMedia(from comments: [Comment]) -> MediaBatch {
        guard !comments.isEmpty else { return MediaBatch(avatarSources: [], emoteURLs: [], pictureSources: []) }
        var seenAvatars = Set<String>()
        var avatarSources: [RemoteImageSource] = []
        var seenEmotes = Set<String>()
        var emoteURLs: [URL] = []
        var seenPictures = Set<String>()
        var pictureSources: [RemoteImageSource] = []
        func collect(from comment: Comment) {
            if avatarSources.count < maxAvatarsPerBatch,
                let rawAvatar = comment.member?.avatar?.normalizedBiliURL(),
                seenAvatars.insert(rawAvatar).inserted,
                let thumb = URL(string: rawAvatar.biliAvatarThumbnailURL(size: 96))
            {
                avatarSources.append(RemoteImageSource(url: thumb, fallbackURL: URL(string: rawAvatar)))
            }
            if emoteURLs.count < maxEmotesPerBatch, let emotes = comment.content?.emotes {
                for key in emotes.keys.sorted() {
                    guard emoteURLs.count < maxEmotesPerBatch,
                        let rawURL = emotes[key]?.displayURL,
                        seenEmotes.insert(rawURL).inserted,
                        let url = URL(string: rawURL)
                    else { continue }
                    emoteURLs.append(url)
                }
            }
            if pictureSources.count < maxPicturesPerBatch, let pictures = comment.content?.pictures {
                for picture in pictures {
                    guard pictureSources.count < maxPicturesPerBatch else { break }
                    let rawPic = picture.url.normalizedBiliURL()
                    guard seenPictures.insert(rawPic).inserted,
                        let thumb = URL(string: rawPic.biliImageThumbnailURL(maxSide: 360))
                    else { continue }
                    pictureSources.append(RemoteImageSource(url: thumb, fallbackURL: URL(string: rawPic)))
                }
            }
        }
        for comment in comments.prefix(maxRowsPerBatch) {
            collect(from: comment)
            for preview in (comment.replies ?? []).prefix(2) { collect(from: preview) }
        }
        return MediaBatch(avatarSources: avatarSources, emoteURLs: emoteURLs, pictureSources: pictureSources)
    }
}

@MainActor
final class VideoDetailCommentMediaPrefetcher {
    struct Geometry {
        let tableWidth: CGFloat
        let horizontalPadding: CGFloat
        let contentLeadingOffset: CGFloat
        let displayScale: CGFloat

        func matches(_ other: Geometry) -> Bool {
            abs(tableWidth - other.tableWidth) <= 0.5
                && abs(horizontalPadding - other.horizontalPadding) <= 0.5
                && abs(contentLeadingOffset - other.contentLeadingOffset) <= 0.5
                && displayScale == other.displayScale
                && (tableWidth > 10) == (other.tableWidth > 10)
        }
    }

    struct Request {
        let commentIDs: [Int]
        let geometry: Geometry
    }

    private(set) var lastRequest: Request?
    private(set) var task: Task<Void, Never>?

    func needsGeometryUpdate(
        tableWidth: CGFloat, horizontalPadding: CGFloat, contentLeadingOffset: CGFloat, displayScale: CGFloat
    ) -> Bool {
        let geometry = Geometry(
            tableWidth: tableWidth, horizontalPadding: horizontalPadding, contentLeadingOffset: contentLeadingOffset,
            displayScale: max(displayScale, 2))
        return lastRequest.map { !$0.geometry.matches(geometry) } ?? false
    }

    func cancel() {
        task?.cancel()
        task = nil
        lastRequest = nil
    }

    func schedule(
        commentIDs: [Int], comments: [Comment], tableWidth: CGFloat, horizontalPadding: CGFloat,
        contentLeadingOffset: CGFloat, displayScale: CGFloat
    ) {
        guard !commentIDs.isEmpty else { return }
        let geometry = Geometry(
            tableWidth: tableWidth, horizontalPadding: horizontalPadding, contentLeadingOffset: contentLeadingOffset,
            displayScale: max(displayScale, 2))
        if let lastRequest, lastRequest.commentIDs == commentIDs, lastRequest.geometry.matches(geometry) { return }
        let batch = VideoDetailCommentTablePrefetchPolicy.extractMedia(from: comments)
        guard !batch.isEmpty else {
            cancel()
            return
        }
        let bodyWidth = max(tableWidth - horizontalPadding * 2 - contentLeadingOffset, 120)
        let alignedPictures: [VideoDetailCommentTablePrefetchPolicy.PictureRequest] =
            tableWidth > 10
            ? VideoDetailCommentTablePrefetchPolicy.extractAlignedPictureRequests(
                from: comments, bodyWidth: bodyWidth, displayScale: geometry.displayScale)
            : batch.pictureSources.map {
                VideoDetailCommentTablePrefetchPolicy.PictureRequest(source: $0, targetPixelSize: 360)
            }
        cancel()
        lastRequest = Request(commentIDs: commentIDs, geometry: geometry)
        task = Task(priority: .utility) {
            guard !Task.isCancelled else { return }
            async let avatarsTask: Void = {
                guard !batch.avatarSources.isEmpty else { return }
                await RemoteImageCache.shared.prefetch(
                    batch.avatarSources, scale: geometry.displayScale,
                    targetPixelSize: VideoDetailCommentTablePrefetchPolicy.avatarTargetPixelSize,
                    maximumConcurrentLoads: 3)
            }()
            async let emotesTask: Void = {
                guard !batch.emoteURLs.isEmpty else { return }
                await BiliEmoteImageStore.shared.prefetch(batch.emoteURLs, maximumConcurrentLoads: 3)
            }()
            async let picturesTask: Void = {
                guard !alignedPictures.isEmpty else { return }
                var grouped: [Int: [RemoteImageSource]] = [:]
                for request in alignedPictures {
                    grouped[request.targetPixelSize, default: []].append(request.source)
                }
                for (pixelSize, sources) in grouped {
                    guard !Task.isCancelled else { return }
                    await RemoteImageCache.shared.prefetch(
                        sources, scale: geometry.displayScale, targetPixelSize: pixelSize, maximumConcurrentLoads: 2)
                }
            }()
            _ = await (avatarsTask, emotesTask, picturesTask)
        }
    }
}
