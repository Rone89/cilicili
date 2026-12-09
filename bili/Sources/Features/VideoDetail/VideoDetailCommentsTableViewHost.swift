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
        let container = VideoDetailCommentsTableContainerView(tableView: tableView)
        context.coordinator.attach(to: tableView, in: container, scrollAdjustment: self.context.scrollAdjustment)
        return container
    }
    func updateUIView(_ view: VideoDetailCommentsTableContainerView, context: Context) {
        context.coordinator.update(
            props: coordinatorProps, container: view, scrollAdjustment: self.context.scrollAdjustment)
    }
    static func dismantleUIView(_ view: VideoDetailCommentsTableContainerView, coordinator: Coordinator) {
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
            tabSwipeDriver: context.tabSwipeDriver, sheetDriver: context.sheetDriver,
            showsBottomEdgeEffect: context.showsBottomEdgeEffect, onScrollOffsetChange: context.onScrollOffsetChange,
            onScrollPhaseChange: context.onScrollPhaseChange)
    }
}

@MainActor final class VideoDetailCommentsTableContainerView: UIView {
    let sheetChrome = VideoDetailNestedSheetChrome()
    let slideView = UIView()
    let tableView: VideoDetailCommentsTableView
    init(tableView: VideoDetailCommentsTableView) {
        self.tableView = tableView
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        slideView.backgroundColor = UIColor(VideoDetailTheme.background)
        sheetChrome.install(in: self, wrapping: slideView, innerScrollView: tableView)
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
        sheetChrome.layoutDidChange(bounds: bounds)
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !slideView.isHidden, slideView.isUserInteractionEnabled else { return nil }
        return super.hitTest(point, with: event)
    }
}

@MainActor final class VideoDetailCommentsTableView: UITableView {
    var onLayout: (() -> Void)?
    private var lastLayoutBoundsSize: CGSize = .zero
    override init(frame: CGRect, style: UITableView.Style) { super.init(frame: frame, style: style) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutBoundsSize {
            lastLayoutBoundsSize = bounds.size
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
        guard isDecelerating else { return }
        let offset = contentOffset
        setContentOffset(CGPoint(x: offset.x, y: offset.y + 1), animated: false)
    }
}

extension View {
    fileprivate func applyingCommentsCellEnvironment(_ env: VideoDetailCommentsCellEnvironment, ownerMID: Int?)
        -> some View
    {
        self.fixedSize(horizontal: false, vertical: true).environmentObject(env.dependencies).environmentObject(
            env.libraryStore
        ).environment(\.appThemeTintColor, env.appTintColor).environment(
            \.commentBodyCollapseLineLimit, env.commentBodyCollapseLineLimit
        ).environment(\.commentInlineReplyExpandThreshold, env.commentInlineReplyExpandThreshold).environment(
            \.commentLikeTarget, env.commentLikeTarget
        ).environment(\.commentTimestampJumpContext, env.commentTimestampJumpContext).environment(
            \.commentModerationContext, env.commentModerationContext
        ).environment(\.commentActionCoordinator, env.commentActionCoordinator).environment(\.commentEmoteTapHandler) {
            env.commentActionCoordinator?.presentEmotePreview($0)
        }.environment(\.openAppURLAction, env.openAppURL).environment(\.commentContentOwnerMID, ownerMID)
    }
}

@MainActor private func makeClearHostingController<Root: View>(
    rootView: Root, sizingOptions: UIHostingControllerSizingOptions = []
) -> UIHostingController<Root> {
    let controller = UIHostingController(rootView: rootView)
    controller.sizingOptions = sizingOptions
    controller.safeAreaRegions = []
    controller.view.backgroundColor = .clear
    return controller
}

@MainActor final class VideoDetailHostingTableViewCell<Root: View>: UITableViewCell {
    private var hostingController: UIHostingController<Root>?
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(rootView: Root, tracksIntrinsicContentSize: Bool = false) {
        let targetOptions: UIHostingControllerSizingOptions = tracksIntrinsicContentSize ? [.intrinsicContentSize] : []
        if let hostingController {
            if hostingController.sizingOptions != targetOptions {
                hostingController.sizingOptions = targetOptions
            }
            hostingController.rootView = rootView
            if tracksIntrinsicContentSize {
                hostingController.view.invalidateIntrinsicContentSize()
            }
            hostingController.view.setNeedsLayout()
            return
        }
        let controller = makeClearHostingController(rootView: rootView, sizingOptions: targetOptions)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        controller.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        contentView.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        hostingController = controller
    }
}

typealias VideoDetailCommentContentCell = VideoDetailHostingTableViewCell<AnyView>
private typealias VideoDetailCommentRowCell = VideoDetailHostingTableViewCell<VideoDetailCommentRowHostView>

private struct VideoDetailCommentRowHostView: View {
    let displayItem: VideoDetailCommentDisplayItem
    let style: CommentSectionStyle
    let horizontalPadding: CGFloat
    let likeButtonTrailingPadding: CGFloat
    let ownerMID: Int?
    let cellEnvironment: VideoDetailCommentsCellEnvironment
    let showReplies: () -> Void
    let showReplyInThread: (Comment) -> Void
    let replyToComment: ((Comment) -> Void)?
    let onExpandText: (() -> Void)?
    let fixedWidth: CGFloat?
    let isOffscreenMeasurement: Bool
    var body: some View {
        VStack(spacing: 0) {
            CommentRow(
                item: displayItem, style: style, likeButtonTrailingPadding: likeButtonTrailingPadding,
                showReplies: showReplies, showReplyInThread: showReplyInThread,
                replyToComment: replyToComment, onExpandText: onExpandText
            ).equatable().padding(.horizontal, horizontalPadding)
            Divider().padding(.leading, horizontalPadding + CommentRowMetrics.contentLeadingOffset).padding(
                .trailing, horizontalPadding)
        }.frame(width: fixedWidth, alignment: .topLeading).applyingCommentsCellEnvironment(
            cellEnvironment, ownerMID: ownerMID
        ).environment(\.isOffscreenCommentHeightMeasurement, isOffscreenMeasurement)
    }
}

@MainActor extension VideoDetailCommentsTableViewHost {
    final class Coordinator: NSObject, UITableViewDelegate {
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
        private static let listTopPadding: CGFloat = 20
        private static let cellReuseIdentifier = "comments.cell"
        private static let unavailableCellReuseIdentifier = "comments.unavailable.cell"
        private static let commentCellReuseIdentifier = "comments.row.cell"
        private static let defaultEstimatedRowHeight: CGFloat = 96
        static let logsHeightDebug = ProcessInfo.processInfo.arguments.contains("--ui-test-comment-pagination")
        private var props: Props
        private weak var containerView: VideoDetailCommentsTableContainerView?
        private weak var tableView: VideoDetailCommentsTableView?
        private var dataSource: UITableViewDiffableDataSource<Int, Item>?
        private var storeCancellable, translationCancellable: AnyCancellable?
        private var deferredSeedTask: Task<Void, Never>?
        private var pendingDeferredSeedItems: [Item] = []
        private var pendingDeferredSeedWidth: CGFloat = 0
        private var isAttached = false
        private var refreshScheduled = false
        private var layoutAdjustmentScheduled = false
        private var itemsByID: [Int: VideoDetailCommentDisplayItem] = [:]
        private var expandedCommentIDs: Set<Int> = []
        private var lastHeaderSignature: HeaderSignature?
        private var lastFooterSignature: FooterSignature?
        private var lastSelectedSort: CommentSort?
        private var appliedTopInset: CGFloat = 0
        private var lastAdjustmentToken: Int?
        private var pendingScrollAdjustment: VideoDetailScrollAdjustment?
        private var pendingVirtualOffset: CGFloat?
        private var isApplyingSwipeScrollOffset = false
        private var lastReportedVirtualOffset: CGFloat?
        private var lastPhase: ScrollPhase = .idle
        private var requestedLoadMoreToken: Int?
        private var previousLoadMoreState: LoadingState = .idle
        private var consecutiveLoadMoreFailures = 0
        private var cachedRowHeights: [Item: CGFloat] = [:]
        private var seededHeights: [Item: CGFloat] = [:]
        private var lastCachedWidth: CGFloat = 0
        private var lastEmptyStateMinimumHeight: CGFloat = 0
        private lazy var sizingHostController = makeClearHostingController(rootView: AnyView(EmptyView()))
        private var sizingCommentHostController: UIHostingController<VideoDetailCommentRowHostView>?
        private var suppressionScopeID = UUID()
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
            view.onLayout = { [weak self] in self?.scheduleLayoutAdjustment() }
            view.register(VideoDetailCommentContentCell.self, forCellReuseIdentifier: Self.cellReuseIdentifier)
            view.register(
                VideoDetailCommentContentCell.self, forCellReuseIdentifier: Self.unavailableCellReuseIdentifier)
            view.register(VideoDetailCommentRowCell.self, forCellReuseIdentifier: Self.commentCellReuseIdentifier)
            let dataSource = UITableViewDiffableDataSource<Int, Item>(tableView: view) {
                [weak self] tableView, indexPath, item in
                guard let self else { return nil }
                if case .comment(let id) = item, let displayItem = self.itemsByID[id] {
                    let cell = tableView.dequeueReusableCell(
                        withIdentifier: Self.commentCellReuseIdentifier, for: indexPath)
                    if let rowCell = cell as? VideoDetailCommentRowCell {
                        rowCell.configure(
                            rootView: self.makeCommentRowHostView(
                                displayItem: displayItem, id: id, fixedWidth: nil, isOffscreenMeasurement: false))
                    }
                    return cell
                }
                let reuseIdentifier =
                    item.isUnavailableState ? Self.unavailableCellReuseIdentifier : Self.cellReuseIdentifier
                let cell = tableView.dequeueReusableCell(withIdentifier: reuseIdentifier, for: indexPath)
                if let contentCell = cell as? VideoDetailCommentContentCell {
                    contentCell.configure(
                        rootView: AnyView(self.injectedCellEnvironment(self.cellContent(for: item))),
                        tracksIntrinsicContentSize: true)
                }
                return cell
            }
            self.dataSource = dataSource
            appliedTopInset = props.sheetDriver != nil ? 0 : max(props.topInset, 0)
            view.contentInset = UIEdgeInsets(top: appliedTopInset, left: 0, bottom: max(props.bottomInset, 0), right: 0)
            view.verticalScrollIndicatorInsets.top = appliedTopInset
            view.contentOffset = CGPoint(x: 0, y: -appliedTopInset)
            container.sheetChrome.setActiveTab(props.isActive)
            container.sheetChrome.configureBottomEdgeEffect(
                enabled: props.showsBottomEdgeEffect, isActiveContent: props.isActive)
            container.sheetChrome.attach(to: props.sheetDriver)
            syncTabSwipeRegistration(tableView: view, container: container, resetTransform: false)
            subscribeToStore()
            refreshSnapshot(reloadData: true)
            lastSelectedSort = props.store.selectedSort
            pendingVirtualOffset = 0
            if let scrollAdjustment, scrollAdjustment.tab == props.tab { pendingScrollAdjustment = scrollAdjustment }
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
            deferredSeedTask?.cancel()
            deferredSeedTask = nil
            tableView?.onLayout = nil
            tableView?.delegate = nil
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
                || self.props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds
                    != props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds
            let showsInlineHeaderChanged = self.props.showsInlineHeader != props.showsInlineHeader
            let activeChanged = self.props.isActive != props.isActive
            let previousDriver = self.props.tabSwipeDriver
            let previousGrabberPadding = self.props.sheetDriver?.configuration.isCompactStacked == true
            let storeChanged = props.store !== self.props.store
            self.props = props
            let currentGrabberPadding = props.sheetDriver?.configuration.isCompactStacked == true
            container.sheetChrome.setActiveTab(props.isActive)
            container.sheetChrome.attach(to: props.sheetDriver)
            let headerPaddingChanged = previousGrabberPadding != currentGrabberPadding
            if previousDriver !== props.tabSwipeDriver {
                previousDriver?.unregisterCommentsViews(slideView: container.slideView)
            }
            syncTabSwipeRegistration(tableView: tableView, container: container, resetTransform: true)
            if props.tabSwipeDriver?.isTransitionActive != true {
                container.sheetChrome.configureBottomEdgeEffect(
                    enabled: props.showsBottomEdgeEffect, isActiveContent: props.isActive)
            }
            if storeChanged {
                expandedCommentIDs.removeAll()
                if Self.logsHeightDebug { NSLog("CILICILI-HEIGHT clearAll storeChanged") }
                deferredSeedTask?.cancel()
                deferredSeedTask = nil
                cachedRowHeights.removeAll()
                seededHeights.removeAll()
                subscribeToStore()
                lastSelectedSort = props.store.selectedSort
                lastHeaderSignature = nil
                lastFooterSignature = nil
                refreshSnapshot(reloadData: true)
            } else if showsInlineHeaderChanged {
                cachedRowHeights[.header] = nil
                seededHeights[.header] = nil
                lastHeaderSignature = nil
                refreshSnapshot(reloadData: true)
            }
            if layoutChanged || headerPaddingChanged {
                if collapseLineLimitChanged || paddingChanged {
                    deferredSeedTask?.cancel()
                    deferredSeedTask = nil
                    pendingDeferredSeedItems = []
                    pendingDeferredSeedWidth = 0
                    cachedRowHeights.removeAll()
                    seededHeights.removeAll()
                    if let tableView, tableView.bounds.width > 10 {
                        let items = makeItems(store: props.store, itemsByID: itemsByID)
                        seedMissingItems(items: items, width: tableView.bounds.width)
                    }
                } else if headerPaddingChanged {
                    cachedRowHeights[.header] = nil
                    seededHeights[.header] = nil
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
            if activeChanged, props.tabSwipeDriver == nil { updateAccessibility() }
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
            storeCancellable = props.store.$snapshot.sink { [weak self] snapshot in
                Task { @MainActor in
                    self?.trackLoadMoreStateTransition(snapshot.loadMoreState)
                    self?.scheduleSnapshotRefresh()
                }
            }
            translationCancellable = CommentTranslationStore.shared.translationToggledPublisher.sink {
                [weak self] rpid in self?.invalidateAndReloadCommentHeight(rpid)
            }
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
            } else if state == .loaded, previous.isLoading {
                consecutiveLoadMoreFailures = 0
            }
            requestedLoadMoreToken = nil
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
        private func refreshSnapshot(reloadData: Bool = false) {
            guard let dataSource else { return }
            let store = props.store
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
            let beforeCount = cachedRowHeights.count
            cachedRowHeights = cachedRowHeights.filter { item, _ in
                if case .comment = item { return true }
                return false
            }
            seededHeights = seededHeights.filter { item, _ in
                if case .comment = item { return true }
                return false
            }
            if Self.logsHeightDebug, cachedRowHeights.count != beforeCount {
                NSLog("CILICILI-HEIGHT evictedStructural %d -> %d", beforeCount, cachedRowHeights.count)
            }
            lastEmptyStateMinimumHeight = emptyStateMinimumHeight
            if let tableView, tableView.bounds.width > 10 {
                seedMissingItems(items: items, width: tableView.bounds.width)
            }
            var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
            snapshot.appendSections([SectionID.main])
            snapshot.appendItems(items)
            let sortChanged = lastSelectedSort != nil && lastSelectedSort != store.selectedSort
            if sortChanged {
                pendingVirtualOffset = max(0, (tableView?.contentOffset.y ?? 0) + (tableView?.contentInset.top ?? 0))
            }
            if reloadData || sortChanged {
                dataSource.applySnapshotUsingReloadData(snapshot)
                if sortChanged {
                    lastHeaderSignature = HeaderSignature(
                        replyCountText: props.store.replyCountText, selectedSort: props.store.selectedSort,
                        inputDisable: props.store.inputDisable, inputDisableText: props.store.inputDisableText)
                    lastFooterSignature = FooterSignature(
                        loadMoreState: props.store.loadMoreState, hasMoreComments: props.store.hasMoreComments,
                        foldCard: props.store.foldCard, isLoadingFoldedComments: props.store.isLoadingFoldedComments)
                }
            } else {
                dataSource.apply(snapshot, animatingDifferences: false)
                reconfigureChangedItems(
                    items: items, previousItemsByID: previousItemsByID, newItemsByID: newItemsByID,
                    dataSource: dataSource)
            }
            if sortChanged { scheduleLayoutAdjustment() }
            lastSelectedSort = store.selectedSort
        }
        private func reconfigureChangedItems(
            items: [Item], previousItemsByID: [Int: VideoDetailCommentDisplayItem],
            newItemsByID: [Int: VideoDetailCommentDisplayItem], dataSource: UITableViewDiffableDataSource<Int, Item>
        ) {
            var reconfiguredItems: [Item] = []
            if !previousItemsByID.isEmpty {
                reconfiguredItems = items.filter { item in
                    guard case .comment(let id) = item, let previous = previousItemsByID[id],
                        let current = newItemsByID[id]
                    else { return false }
                    return previous != current
                }
            }
            let headerSignature = HeaderSignature(
                replyCountText: props.store.replyCountText, selectedSort: props.store.selectedSort,
                inputDisable: props.store.inputDisable, inputDisableText: props.store.inputDisableText)
            if props.showsInlineHeader, lastHeaderSignature != nil, lastHeaderSignature != headerSignature,
                items.contains(.header)
            {
                reconfiguredItems.append(.header)
            }
            lastHeaderSignature = headerSignature
            let footerSignature = FooterSignature(
                loadMoreState: props.store.loadMoreState, hasMoreComments: props.store.hasMoreComments,
                foldCard: props.store.foldCard, isLoadingFoldedComments: props.store.isLoadingFoldedComments)
            if lastFooterSignature != nil, lastFooterSignature != footerSignature, items.contains(.footer) {
                reconfiguredItems.append(.footer)
            }
            lastFooterSignature = footerSignature
            guard !reconfiguredItems.isEmpty else { return }
            var reconfigureSnapshot = dataSource.snapshot()
            let existingItems = Set(reconfigureSnapshot.itemIdentifiers)
            let targets = reconfiguredItems.filter { existingItems.contains($0) }
            guard !targets.isEmpty else { return }
            var needsHeightInvalidation = false
            if let tableView, tableView.bounds.width > 10 {
                for target in targets {
                    switch target {
                    case .comment, .header, .footer:
                        cachedRowHeights[target] = nil
                        seededHeights[target] = nil
                        measureSeedHeight(for: target, width: tableView.bounds.width)
                        if target == .header || target == .footer { needsHeightInvalidation = true }
                    default: break
                    }
                }
            }
            reconfigureSnapshot.reconfigureItems(targets)
            dataSource.apply(reconfigureSnapshot, animatingDifferences: false)
            if needsHeightInvalidation, let tableView {
                UIView.performWithoutAnimation {
                    tableView.beginUpdates()
                    tableView.endUpdates()
                }
            }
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
        @ViewBuilder private func cellContent(for item: Item) -> some View {
            let props = props
            switch item {
            case .header:
                CommentHeaderBar(
                    selectedSort: props.store.selectedSort,
                    replyCountText: props.store.replyCountText,
                    isInputDisabled: props.store.inputDisable,
                    disabledPlaceholder: props.store.inputDisableText,
                    onOpenCommentComposer: props.actions.openCommentComposer,
                    selectSort: props.actions.selectCommentSortAction
                ).padding(.horizontal, props.horizontalPadding).padding(.top, Self.listTopPadding).padding(.bottom, 10)
            case .loading:
                CommentsSkeletonContent(
                    horizontalPadding: props.horizontalPadding,
                    likeButtonTrailingPadding: props.likeButtonTrailingPadding
                )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("正在加载评论")
                    .accessibilityIdentifier("comments.loading")
            case .error(let message):
                CommentUnavailableStateView(kind: .failed(message: message, retry: props.actions.retryCommentsAction))
                    .padding(.horizontal, props.horizontalPadding).frame(
                        minHeight: emptyStateMinimumHeight, alignment: .center)
            case .reloadPrompt:
                CommentUnavailableStateView(kind: .reloadPrompt(retry: props.actions.retryCommentsAction)).padding(
                    .horizontal, props.horizontalPadding
                ).frame(minHeight: emptyStateMinimumHeight, alignment: .center)
            case .empty:
                CommentUnavailableStateView(
                    kind: .empty(openCommentComposer: props.store.inputDisable ? nil : props.actions.openCommentComposer)
                )
                    .padding(.horizontal, props.horizontalPadding).frame(
                        minHeight: emptyStateMinimumHeight, alignment: .center
                    ).accessibilityIdentifier("comments.empty")
            case .spacer: Color.clear.frame(height: 1)
            case .comment: Color.clear.frame(height: 1)
            case .footer:
                CommentsTableFooterContent(
                    loadMoreState: props.store.loadMoreState, hasMoreComments: props.store.hasMoreComments,
                    foldCard: props.store.foldCard, isLoadingFoldedComments: props.store.isLoadingFoldedComments,
                    horizontalPadding: props.horizontalPadding, loadMore: props.actions.loadMoreCommentsAction,
                    loadFoldedComments: props.actions.loadFoldedCommentsAction)
            }
        }
        private func expandCommentText(_ id: Int) {
            guard expandedCommentIDs.insert(id).inserted else { return }
            invalidateAndReloadCommentHeight(id)
        }
        private func invalidateAndReloadCommentHeight(_ id: Int) {
            let item = Item.comment(id)
            guard let dataSource, let tableView, dataSource.indexPath(for: item) != nil else { return }
            cachedRowHeights[item] = nil
            seededHeights[item] = nil
            measureSeedHeight(for: item, width: tableView.bounds.width)
            var snapshot = dataSource.snapshot()
            snapshot.reloadItems([item])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        private func injectedCellEnvironment(_ content: some View) -> some View {
            content.applyingCommentsCellEnvironment(props.cellEnvironment, ownerMID: props.ownerMID)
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
            setVirtualOffset(offset)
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
            let items = makeItems(store: props.store, itemsByID: itemsByID)
            seedMissingItems(items: items, width: width)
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
            guard props.sheetDriver == nil, let tableView else { return }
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
            props.onScrollPhaseChange?(props.tab, phase)
            let isSuppressed = FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(isSuppressed, for: scope) }
        }
        private func requestLoadMorePage() {
            let store = props.store
            guard !store.loadMoreState.isLoading else { return }
            let token = store.comments.count
            guard requestedLoadMoreToken != token else { return }
            requestedLoadMoreToken = token
            if Self.logsHeightDebug { NSLog("CILICILI-HEIGHT loadMoreRequest count=%d", token) }
            props.actions.loadMoreCommentsAction()
        }
        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return UITableView.automaticDimension }
            if let cachedHeight = cachedRowHeights[item] { return cachedHeight }
            return seededHeights[item] ?? UITableView.automaticDimension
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
            if case .footer = item { requestLoadMorePage() }
            guard case .comment = item else { return }
            let height = cell.frame.height
            guard height > 1 else { return }
            if let seed = seededHeights[item], abs(height - seed) > max(80, seed * 0.6) {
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
        private func makeCommentRowHostView(
            displayItem: VideoDetailCommentDisplayItem, id: Int, fixedWidth: CGFloat?, isOffscreenMeasurement: Bool
        ) -> VideoDetailCommentRowHostView {
            let actions = props.actions
            return VideoDetailCommentRowHostView(
                displayItem: displayItem, style: props.style, horizontalPadding: props.horizontalPadding,
                likeButtonTrailingPadding: props.likeButtonTrailingPadding,
                ownerMID: props.ownerMID, cellEnvironment: props.cellEnvironment,
                showReplies: { actions.showReplies(displayItem.comment) },
                showReplyInThread: { targetReply in actions.showReply(displayItem.comment, targetReply: targetReply) },
                replyToComment: actions.replyToComment,
                onExpandText: expandedCommentIDs.contains(id) ? nil : { [weak self] in self?.expandCommentText(id) },
                fixedWidth: fixedWidth, isOffscreenMeasurement: isOffscreenMeasurement)
        }
        private func measureSeedHeight(for item: Item, width: CGFloat) {
            guard width > 10 else { return }
            if case .comment(let id) = item, let displayItem = itemsByID[id] {
                let hostView = makeCommentRowHostView(
                    displayItem: displayItem, id: id, fixedWidth: width, isOffscreenMeasurement: true)
                let controller: UIHostingController<VideoDetailCommentRowHostView>
                if let existing = sizingCommentHostController {
                    existing.rootView = hostView
                    controller = existing
                } else {
                    let created = makeClearHostingController(rootView: hostView)
                    sizingCommentHostController = created
                    controller = created
                }
                let fittingSize = controller.sizeThatFits(in: CGSize(width: width, height: 0))
                seededHeights[item] = max(fittingSize.height.rounded(.up), 1)
                return
            }
            sizingHostController.rootView = AnyView(
                injectedCellEnvironment(cellContent(for: item)).environment(\.isOffscreenCommentHeightMeasurement, true)
                    .frame(width: width, alignment: .topLeading))
            let fittingSize = sizingHostController.sizeThatFits(in: CGSize(width: width, height: 0))
            seededHeights[item] = max(fittingSize.height.rounded(.up), 1)
        }
        private func seedMissingItems(items: [Item], width: CGFloat) {
            guard width > 10 else { return }
            deferredSeedTask?.cancel()
            deferredSeedTask = nil
            pendingDeferredSeedItems = []
            pendingDeferredSeedWidth = 0
            let visibleRows = tableView?.indexPathsForVisibleRows?.map(\.row) ?? []
            let visibleRange: ClosedRange<Int>? = {
                guard let minRow = visibleRows.min(), let maxRow = visibleRows.max() else { return nil }
                return minRow...maxRow
            }()
            let partition = VideoDetailCommentHeightSeedPlanner.partition(
                items: items, alreadySeeded: Set(seededHeights.keys), visibleIndices: visibleRange, immediateBudget: 8,
                viewportBuffer: 4)
            for item in partition.immediate { measureSeedHeight(for: item, width: width) }
            guard !partition.deferred.isEmpty else { return }
            pendingDeferredSeedItems = partition.deferred
            pendingDeferredSeedWidth = width
            scheduleDeferredSeedingIfIdle()
        }
        private func scheduleDeferredSeedingIfIdle() {
            guard deferredSeedTask == nil, !pendingDeferredSeedItems.isEmpty, let tableView, !tableView.isDragging,
                !tableView.isDecelerating
            else { return }
            let targetWidth = pendingDeferredSeedWidth
            let targetHorizontalPadding = props.horizontalPadding
            let targetLikeButtonTrailingPadding = props.likeButtonTrailingPadding
            deferredSeedTask = Task { @MainActor [weak self] in
                defer { self?.deferredSeedTask = nil }
                while let self, !Task.isCancelled, self.isAttached, !self.pendingDeferredSeedItems.isEmpty,
                    abs(self.lastCachedWidth - targetWidth) <= 0.5,
                    abs(self.props.horizontalPadding - targetHorizontalPadding) <= 0.5,
                    abs(self.props.likeButtonTrailingPadding - targetLikeButtonTrailingPadding) <= 0.5,
                    let tableView = self.tableView,
                    !tableView.isDragging, !tableView.isDecelerating
                {
                    await Task.yield()
                    guard !Task.isCancelled, self.isAttached, abs(self.lastCachedWidth - targetWidth) <= 0.5,
                        abs(self.props.horizontalPadding - targetHorizontalPadding) <= 0.5,
                        abs(self.props.likeButtonTrailingPadding - targetLikeButtonTrailingPadding) <= 0.5,
                        !tableView.isDragging, !tableView.isDecelerating
                    else { return }
                    let frameBudgetStart = CACurrentMediaTime()
                    var measuredInChunk = 0
                    while measuredInChunk < 4, !self.pendingDeferredSeedItems.isEmpty {
                        let item = self.pendingDeferredSeedItems.removeFirst()
                        if self.seededHeights[item] == nil { self.measureSeedHeight(for: item, width: targetWidth) }
                        measuredInChunk += 1
                        if CACurrentMediaTime() - frameBudgetStart >= 0.003 { break }
                    }
                }
            }
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingSwipeScrollOffset else { return }
            if containerView?.sheetChrome.coordinateInnerDidScroll(scrollView) == true { return }
            reportScrollOffset(in: scrollView)
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            containerView?.sheetChrome.handleInnerWillBeginDragging(scrollView)
            reportPhase(.tracking)
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                containerView?.sheetChrome.handleInnerDidEndScroll()
                scheduleDeferredSeedingIfIdle()
            }
            reportPhase(decelerate ? .decelerating : .idle)
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            containerView?.sheetChrome.handleInnerDidEndScroll()
            scheduleDeferredSeedingIfIdle()
            reportPhase(.idle)
        }
        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { reportPhase(.idle) }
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

private struct CommentsTableFooterContent: View {
    let loadMoreState: LoadingState
    let hasMoreComments: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedComments: Bool
    let horizontalPadding: CGFloat
    let loadMore: () -> Void
    let loadFoldedComments: () -> Void
    var body: some View {
        let displayState = CommentListFooterDisplayState.resolve(
            loadMoreState: loadMoreState, hasMoreComments: hasMoreComments, foldCard: foldCard,
            isLoadingFoldedComments: isLoadingFoldedComments)
        VStack(spacing: 4) {
            switch displayState {
            case .loadingMore:
                InlineLoadingStateView(title: "正在加载评论")
            case .failedMore(let message):
                Button(action: loadMore) {
                    Label("评论加载失败，轻点重试", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(message)
            case .loadMore:
                Text("继续下滑加载更多评论").font(.caption).foregroundStyle(CommentPalette.tertiaryMeta).frame(
                    maxWidth: .infinity, minHeight: 44
                ).padding(.vertical, 12).contentShape(Rectangle()).onTapGesture(perform: loadMore)
                    .accessibilityIdentifier("comments.loadMore")
            case .loadingFolded:
                InlineLoadingStateView(title: "正在展开折叠评论").padding(.vertical, 10)
            case .expandFolded(let title):
                Button(action: loadFoldedComments) {
                    Label(title, systemImage: "chevron.down").font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                    .accessibilityIdentifier("comments.expandFolded")
            case .noMore:
                Text("没有更多评论了").font(.caption).foregroundStyle(CommentPalette.tertiaryMeta).frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }.padding(.horizontal, horizontalPadding).padding(.top, 8)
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
