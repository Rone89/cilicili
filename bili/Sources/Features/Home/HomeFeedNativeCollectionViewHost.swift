import Combine
import SwiftUI
import UIKit

// MARK: - Home Feed Native Collection View Host

struct HomeFeedNativeCollectionViewHost: UIViewControllerRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.prefersSoftTopScrollEdgeEffect) private var prefersSoftTopScrollEdgeEffect
    @Environment(\.bottomScrollEdgeBlurEnabled) private var bottomScrollEdgeBlurEnabled
    @Environment(\.usesBottomFloatingTabBar) private var usesBottomFloatingTabBar
    @Environment(\.showsVideoCoverStats) private var showsVideoCoverStats
    @Environment(\.showsVideoCoverDurationBadges) private var showsVideoCoverDurationBadges
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.feedChromeTitleState) private var chromeTitleState
    @Environment(\.nativePullRefreshSensitivity) private var nativePullRefreshSensitivity

    let viewModel: HomeViewModel
    @ObservedObject var scrollActions: HomeFeedScrollActions
    let layout: HomeFeedLayout
    let coverAspectRatio: VideoCoverAspectRatio
    let padGridColumnDensity: PadGridColumnDensity
    let actions: HomeFeedContentActions
    var onScrollOffsetChange: ((CGFloat) -> Void)? = nil

    func makeUIViewController(context: Context) -> HomeFeedNativeCollectionViewController {
        HomeFeedNativeCollectionViewController(props: makeProps())
    }

    func updateUIViewController(_ controller: HomeFeedNativeCollectionViewController, context: Context) {
        controller.update(props: makeProps())
    }

    private func makeProps() -> HomeFeedNativeCollectionViewController.Props {
        let style = HomeFeedNativeStyleSnapshot.cached(
            contentSizeCategory: dynamicTypeSize.uiContentSizeCategory,
            displayScale: displayScale,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            increasedContrast: colorSchemeContrast == .increased,
            showsVideoCoverStats: showsVideoCoverStats,
            showsVideoCoverDurationBadges: showsVideoCoverDurationBadges,
            appTintColor: UIColor(appTintColor),
            appTintFillColor: UIColor(appTintFillColor),
            softBadgeTextColor: UIColor(softBadgeTextColor)
        )
        return HomeFeedNativeCollectionViewController.Props(
            viewModel: viewModel,
            scrollActions: scrollActions,
            layout: layout,
            coverAspectRatio: coverAspectRatio,
            padGridColumnDensity: padGridColumnDensity,
            horizontalSizeClass: horizontalSizeClass,
            prefersSoftTopScrollEdgeEffect: prefersSoftTopScrollEdgeEffect,
            bottomScrollEdgeBlurEnabled: bottomScrollEdgeBlurEnabled,
            usesBottomFloatingTabBar: usesBottomFloatingTabBar,
            nativePullRefreshSensitivity: nativePullRefreshSensitivity,
            rootTabScrollRequest: rootTabScrollRequest,
            chromeTitleState: chromeTitleState,
            style: style,
            actions: actions,
            topScrollRequestID: scrollActions.topScrollRequestID,
            topScrollRequestIsAnimated: scrollActions.topScrollRequestIsAnimated,
            programmaticRefreshRequestID: scrollActions.programmaticRefreshRequestID,
            onScrollOffsetChange: onScrollOffsetChange
        )
    }
}

// MARK: - Home Feed Native Collection View Controller

@MainActor final class HomeFeedNativeCollectionViewController: UIViewController,
    UICollectionViewDelegateFlowLayout,
    UICollectionViewDataSourcePrefetching
{
    struct Props {
        let viewModel: HomeViewModel
        let scrollActions: HomeFeedScrollActions
        let layout: HomeFeedLayout
        let coverAspectRatio: VideoCoverAspectRatio
        let padGridColumnDensity: PadGridColumnDensity
        let horizontalSizeClass: UserInterfaceSizeClass?
        let prefersSoftTopScrollEdgeEffect: Bool
        let bottomScrollEdgeBlurEnabled: Bool
        let usesBottomFloatingTabBar: Bool
        var nativePullRefreshSensitivity: NativePullRefreshSensitivity = .defaultValue
        let rootTabScrollRequest: RootTabScrollRequest?
        let chromeTitleState: FeedChromeTitleState?
        let style: HomeFeedNativeStyleSnapshot
        let actions: HomeFeedContentActions
        let topScrollRequestID: Int
        let topScrollRequestIsAnimated: Bool
        let programmaticRefreshRequestID: Int
        var onScrollOffsetChange: ((CGFloat) -> Void)? = nil
    }

    nonisolated enum Item: Hashable, Sendable {
        case video(String)
        case lastSeenMarker
        case skeleton(Int)
        case loadingFooter
        case retryFooter
        case emptyState
        case failedState
    }

    private struct LayoutGeometryKey: Equatable {
        let width: CGFloat
        let height: CGFloat
        let mode: HomeFeedLayout
        let coverAspectRatio: VideoCoverAspectRatio
        let padGridColumnDensity: PadGridColumnDensity
        let isRegularWidth: Bool
        let contentSizeCategory: UIContentSizeCategory
    }

    private struct SnapshotSignature: Equatable {
        let mode: HomeFeedMode
        let layout: HomeFeedLayout
        let emptyState: HomeFeedEmptyStatePresentation
        let lastSeenMarkerIndex: Int?
        let isLoadingMore: Bool
        let loadMoreErrorMessage: String?
        let skeletonCount: Int
        let videoCount: Int
        let firstVideoID: String?
        let lastVideoID: String?
    }

    private(set) var collectionView: UICollectionView!
    private let flowLayout = UICollectionViewFlowLayout()
    private let refreshControl = UIRefreshControl()
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    private var props: Props
    private var currentMetrics: HomeFeedLayoutMetrics
    private var currentCoverProfile: HomeFeedCoverPrefetchProfile
    private var lastGeometryKey: LayoutGeometryKey?
    private var lastSnapshotSignature: SnapshotSignature?
    private var lastAppliedFeedMutationRevision: Int = -1
    private var lastAppliedVideoIDs: [String] = []
    private var cellLookup: [String: HomeVideoCellModel] = [:]
    private var lastAppliedCellSignatures: [String: HomeVideoCellSignature] = [:]
    private var lastReportedPrefetchProfileIdentity: String?
    private var accessibilityCancellables: Set<AnyCancellable> = []

    private var lastTopScrollRequestID: Int
    private var lastProgrammaticRefreshRequestID: Int
    private var lastRootTabScrollRequest: RootTabScrollRequest?
    private var lastTitleScrollSample: HomeTitleScrollSample?
    private var lastReportedRawScrollOffset: CGFloat?
    private var isAtTop = true
    private var lastScrollY: CGFloat = 0
    private var lastScrollTime: CFTimeInterval = 0
    private var isFastScrollSuppressed = false
    private var fastScrollResumeTask: Task<Void, Never>?
    private let suppressionScopeID = UUID()

    private var refreshTask: Task<Void, Never>?
    private var pullRefreshTriggerState = NativePullRefreshTriggerState()
    private var prefetchTask: Task<Void, Never>?
    private var lastLoadMoreCursorKey: String?
    private var selectedVideoIDDuringHighlight: String?
    private var pendingHighlightPrewarmTask: Task<Void, Never>?
    private var triggeredHighlightPrewarmBVID: String?
    private static let highlightPrewarmDebounceNanoseconds: UInt64 = 45_000_000

    private var viewModelCancellables: Set<AnyCancellable> = []

    // Testing hooks
    private(set) var diffableApplyCountForTesting = 0
    private(set) var lastPrefetchedVideoIDsForTesting: [String] = []

    init(props: Props) {
        self.props = props
        self.lastTopScrollRequestID = props.topScrollRequestID
        self.lastProgrammaticRefreshRequestID = props.programmaticRefreshRequestID
        self.lastRootTabScrollRequest = props.rootTabScrollRequest
        let initialWidth = UIScreen.main.bounds.width
        let initialHeight = UIScreen.main.bounds.height
        let metrics = HomeFeedLayoutMetrics(
            mode: props.layout,
            containerWidth: initialWidth,
            viewportHeight: initialHeight,
            horizontalSizeClass: props.horizontalSizeClass,
            coverAspectRatio: props.coverAspectRatio,
            padGridColumnDensity: props.padGridColumnDensity,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
        )
        self.currentMetrics = metrics
        self.currentCoverProfile = HomeFeedCoverPrefetchProfile.make(
            layout: props.layout, metrics: metrics, displayScale: props.style.displayScale)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        refreshTask?.cancel()
        prefetchTask?.cancel()
        fastScrollResumeTask?.cancel()
        pendingHighlightPrewarmTask?.cancel()
        let scopeID = suppressionScopeID
        Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        flowLayout.scrollDirection = .vertical
        flowLayout.estimatedItemSize = .zero

        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: flowLayout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.alwaysBounceVertical = true
        collectionView.scrollsToTop = true
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = true
        collectionView.delaysContentTouches = false
        collectionView.accessibilityIdentifier = "home.feed.collection"
        collectionView.delegate = self
        collectionView.prefetchDataSource = self

        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.register(
            HomeFeedDoubleColumnNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedDoubleColumnNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedSingleColumnNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedSingleColumnNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedBorderedSingleColumnNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedBorderedSingleColumnNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedLastSeenMarkerNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedLastSeenMarkerNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedSkeletonNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedSkeletonNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedFooterNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedFooterNativeCell.reuseIdentifier)
        collectionView.register(
            HomeFeedEmptyStateNativeCell.self,
            forCellWithReuseIdentifier: HomeFeedEmptyStateNativeCell.reuseIdentifier)

        view.addSubview(collectionView)
        setContentScrollView(collectionView, for: .all)

        dataSource = UICollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            return self.dequeueAndConfigureCell(in: collectionView, at: indexPath, for: item)
        }

        applyContainerAppearanceAndEdgeEffects()
        updateContentInsets()
        observeAccessibilityChanges()
        bindViewModel()
        recomputeGeometryIfNeeded(force: true)
        applySnapshotIfNeeded(forceReload: true)
    }

    private func observeAccessibilityChanges() {
        guard accessibilityCancellables.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            UIAccessibility.voiceOverStatusDidChangeNotification,
            UIAccessibility.switchControlStatusDidChangeNotification,
        ]
        for name in names {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, self.isViewLoaded else { return }
                    self.reconfigureVisibleCells()
                }
                .store(in: &accessibilityCancellables)
        }
    }

    private static var needsCustomCellAccessibilityActions: Bool {
        UIAccessibility.isVoiceOverRunning
            || UIAccessibility.isSwitchControlRunning
            || UIAccessibility.isAssistiveTouchRunning
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        recomputeGeometryIfNeeded(force: false)
        updateContentInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateContentInsets()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        setFastScrollSuppressed(false, immediate: true)
    }

    func update(props newProps: Props) {
        let oldProps = self.props
        let viewModelChanged = oldProps.viewModel !== newProps.viewModel
        let styleChanged = oldProps.style != newProps.style
        let layoutModeChanged = oldProps.layout != newProps.layout
        let coverRatioChanged = oldProps.coverAspectRatio != newProps.coverAspectRatio
        let densityChanged = oldProps.padGridColumnDensity != newProps.padGridColumnDensity
        let edgeEffectChanged =
            oldProps.prefersSoftTopScrollEdgeEffect != newProps.prefersSoftTopScrollEdgeEffect
            || oldProps.bottomScrollEdgeBlurEnabled != newProps.bottomScrollEdgeBlurEnabled
            || oldProps.usesBottomFloatingTabBar != newProps.usesBottomFloatingTabBar
            || oldProps.horizontalSizeClass != newProps.horizontalSizeClass

        self.props = newProps
        if oldProps.nativePullRefreshSensitivity != newProps.nativePullRefreshSensitivity {
            pullRefreshTriggerState.reset()
        }

        guard isViewLoaded else { return }

        if viewModelChanged {
            lastAppliedFeedMutationRevision = -1
            bindViewModel()
        }

        if layoutModeChanged || edgeEffectChanged {
            applyContainerAppearanceAndEdgeEffects()
            updateContentInsets()
        }

        let geometryChanged = recomputeGeometryIfNeeded(
            force: layoutModeChanged || coverRatioChanged || densityChanged || styleChanged)

        if layoutModeChanged || viewModelChanged {
            flowLayout.invalidateLayout()
            applySnapshotIfNeeded(forceReload: true)
        } else {
            if geometryChanged || styleChanged {
                flowLayout.invalidateLayout()
                reconfigureVisibleCells()
            }
            applySnapshotIfNeeded(forceReload: false)
        }

        // Handle top-scroll requests
        if newProps.topScrollRequestID != lastTopScrollRequestID {
            lastTopScrollRequestID = newProps.topScrollRequestID
            scrollToTop(animated: newProps.topScrollRequestIsAnimated && !newProps.style.reduceMotion)
        }

        // Handle programmatic refresh requests
        if newProps.programmaticRefreshRequestID != lastProgrammaticRefreshRequestID {
            lastProgrammaticRefreshRequestID = newProps.programmaticRefreshRequestID
            triggerProgrammaticRefresh()
        }

        // Handle root tab re-tap scroll / refresh request
        if newProps.rootTabScrollRequest != lastRootTabScrollRequest {
            lastRootTabScrollRequest = newProps.rootTabScrollRequest
            if newProps.rootTabScrollRequest != nil {
                if isAtTop {
                    if !newProps.viewModel.isRefreshing, !newProps.viewModel.isUserRefreshing {
                        newProps.scrollActions.requestProgrammaticRefresh()
                    }
                } else {
                    newProps.scrollActions.requestScrollToTop()
                }
            }
        }
    }

    // MARK: - ViewModel Binding

    private func bindViewModel() {
        viewModelCancellables.removeAll()
        let vm = props.viewModel
        Publishers.CombineLatest4(
            vm.$videos,
            vm.$lastSeenMarkerIndex,
            vm.$state,
            vm.$loadMoreErrorMessage
        )
        .combineLatest(Publishers.CombineLatest3(vm.$mode, vm.$isRefreshing, vm.$isUserRefreshing))
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self, self.isViewLoaded else { return }
            self.applySnapshotIfNeeded(forceReload: false)
        }
        .store(in: &viewModelCancellables)
    }

    // MARK: - Appearance, Edge Effects & Insets

    private func applyContainerAppearanceAndEdgeEffects() {
        let bgColor: UIColor =
            switch props.layout {
            case .borderedSingleColumn, .borderedDoubleColumn: .systemGroupedBackground
            case .singleColumn, .doubleColumn: .systemBackground
            }
        view.backgroundColor = bgColor
        collectionView.backgroundColor = bgColor

        collectionView.topEdgeEffect.style = props.prefersSoftTopScrollEdgeEffect ? .soft : .automatic
        collectionView.topEdgeEffect.isHidden = false

        let usesSoftBottom = BottomScrollEdgeBlurPolicy.usesSoftBottomEdgeEffect(
            settingEnabled: props.bottomScrollEdgeBlurEnabled, isPageEnabled: true)
        let hidesBottom = BottomScrollEdgeBlurPolicy.isBottomEdgeEffectHidden(
            settingEnabled: props.bottomScrollEdgeBlurEnabled, isPageEnabled: true)
        collectionView.bottomEdgeEffect.style = usesSoftBottom ? .soft : .automatic
        collectionView.bottomEdgeEffect.isHidden = hidesBottom
    }

    private func updateContentInsets() {
        let isRegular = props.horizontalSizeClass == .regular
        let safeBottom = view.safeAreaInsets.bottom
        let targetBottom: CGFloat =
            (isRegular && !props.usesBottomFloatingTabBar)
            ? 20
            : max(18, RootFloatingTabBarMetrics.contentBottomPadding - safeBottom + 18)
        let targetInset = UIEdgeInsets(top: 0, left: 0, bottom: targetBottom, right: 0)
        if abs(collectionView.contentInset.top - targetInset.top) > 0.5
            || abs(collectionView.contentInset.bottom - targetInset.bottom) > 0.5
        {
            collectionView.contentInset = targetInset
        }
    }

    // MARK: - Geometry & Layout Metrics

    @discardableResult
    private func recomputeGeometryIfNeeded(force: Bool) -> Bool {
        let boundsWidth = floor(collectionView.bounds.width)
        let boundsHeight = floor(collectionView.bounds.height)
        guard boundsWidth > 1 else { return false }

        let key = LayoutGeometryKey(
            width: boundsWidth,
            height: max(boundsHeight, 400),
            mode: props.layout,
            coverAspectRatio: props.coverAspectRatio,
            padGridColumnDensity: props.padGridColumnDensity,
            isRegularWidth: props.horizontalSizeClass == .regular,
            contentSizeCategory: props.style.contentSizeCategory
        )
        guard force || key != lastGeometryKey else { return false }
        lastGeometryKey = key

        let metrics = HomeFeedLayoutMetrics(
            mode: props.layout,
            containerWidth: boundsWidth,
            viewportHeight: max(boundsHeight, 400),
            horizontalSizeClass: props.horizontalSizeClass,
            coverAspectRatio: props.coverAspectRatio,
            padGridColumnDensity: props.padGridColumnDensity,
            userInterfaceIdiom: traitCollection.userInterfaceIdiom
        )
        currentMetrics = metrics
        let nextProfile = HomeFeedCoverPrefetchProfile.make(
            layout: props.layout, metrics: metrics, displayScale: props.style.displayScale)
        currentCoverProfile = nextProfile
        if lastReportedPrefetchProfileIdentity != nextProfile.cacheIdentity {
            lastReportedPrefetchProfileIdentity = nextProfile.cacheIdentity
            props.viewModel.updateImagePrefetchProfile(nextProfile)
        }
        flowLayout.invalidateLayout()
        return true
    }

    private func resolvedEffectiveContentWidth() -> CGFloat {
        let boundsWidth = max(collectionView.bounds.width, 1)
        if let maxWidth = currentMetrics.maxContentWidth {
            return min(boundsWidth, maxWidth)
        }
        return boundsWidth
    }

    private func resolvedHorizontalSideInset() -> CGFloat {
        let boundsWidth = max(collectionView.bounds.width, 1)
        let effectiveWidth = resolvedEffectiveContentWidth()
        let innerPad =
            currentMetrics.mode.isDoubleColumn
            ? currentMetrics.feedHorizontalPadding
            : currentMetrics.singleColumnHorizontalPadding
        return floor(max((boundsWidth - effectiveWidth) * 0.5, 0) + innerPad)
    }

    private func resolvedColumnCount() -> Int {
        if currentMetrics.mode.isDoubleColumn {
            return max(currentMetrics.doubleColumns.count, 1)
        }
        return max(currentMetrics.singleColumnColumns.count, 1)
    }

    private func resolvedInteritemSpacing() -> CGFloat {
        switch currentMetrics.mode {
        case .doubleColumn, .borderedDoubleColumn: return currentMetrics.doubleColumnSpacing
        case .singleColumn, .borderedSingleColumn: return currentMetrics.singleColumnGridSpacing
        }
    }

    private func resolvedLineSpacing() -> CGFloat {
        switch currentMetrics.mode {
        case .doubleColumn: return currentMetrics.feedSpacing
        case .borderedDoubleColumn: return currentMetrics.feedSpacing
        case .singleColumn: return resolvedColumnCount() > 1 ? currentMetrics.singleColumnGridSpacing : 0
        case .borderedSingleColumn: return 12
        }
    }

    private func resolvedFullRowContentWidth() -> CGFloat {
        let boundsWidth = max(collectionView.bounds.width, 1)
        let sideInset = resolvedHorizontalSideInset()
        return max(floor(boundsWidth - sideInset * 2), 1)
    }

    private func resolvedCardItemWidth() -> CGFloat {
        let fullWidth = resolvedFullRowContentWidth()
        let cols = resolvedColumnCount()
        guard cols > 1 else { return fullWidth }
        let spacing = resolvedInteritemSpacing()
        let raw = (fullWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols)
        let scale = props.style.displayScale
        // Floor to device pixel grid so FlowLayout never wraps a 2-column row into 1 column due to sub-pixel overflow.
        return max(floor(raw * scale) / scale, 1)
    }

    private func skeletonItemCount() -> Int {
        let cols = resolvedColumnCount()
        let viewportH = max(collectionView.bounds.height, 800)
        let itemWidth = resolvedCardItemWidth()
        let rowH = HomeFeedNativeLayoutCalculator.skeletonCardHeight(
            metrics: currentMetrics, itemWidth: itemWidth, style: props.style)
        let lineSpacing = resolvedLineSpacing()
        let rows = Int(ceil((viewportH + lineSpacing) / max(rowH + lineSpacing, 1))) + 1
        return max(rows, 3) * cols
    }

    // MARK: - Snapshot Application

    func applySnapshotIfNeeded(forceReload: Bool) {
        let vm = props.viewModel
        let cells = vm.videoCells
        let emptyState = HomeFeedEmptyStatePresentation.resolve(videoCount: cells.count, state: vm.state)
        let isLoadingMore = vm.state.isLoading && !vm.isRefreshing && !vm.isUserRefreshing && !cells.isEmpty
        let loadMoreError = isLoadingMore ? nil : vm.loadMoreErrorMessage
        let visibleMarkerIndex: Int? = {
            guard let idx = vm.lastSeenMarkerIndex, idx > 0, idx < cells.count else { return nil }
            return idx
        }()
        let skelCount = (emptyState == .content && cells.isEmpty) ? skeletonItemCount() : 0

        let signature = SnapshotSignature(
            mode: vm.mode,
            layout: currentMetrics.mode,
            emptyState: emptyState,
            lastSeenMarkerIndex: visibleMarkerIndex,
            isLoadingMore: isLoadingMore,
            loadMoreErrorMessage: loadMoreError,
            skeletonCount: skelCount,
            videoCount: cells.count,
            firstVideoID: cells.first?.id,
            lastVideoID: cells.last?.id
        )

        // Fast O(1) short-circuit when neither feed data nor structural signature has changed.
        if !forceReload, signature == lastSnapshotSignature,
            vm.feedMutationRevision == lastAppliedFeedMutationRevision
        {
            return
        }

        // Update cell lookup and detect in-place content mutations (e.g., hydrated metadata)
        // reusing precomputed cell.signature instead of re-hashing every VideoItem.
        var nextLookup = [String: HomeVideoCellModel](minimumCapacity: cells.count)
        var nextSignatures = [String: HomeVideoCellSignature](minimumCapacity: cells.count)
        var modifiedVideoIDs: [String] = []
        var nextVideoIDs = [String]()
        nextVideoIDs.reserveCapacity(cells.count)

        for cell in cells {
            nextLookup[cell.id] = cell
            nextVideoIDs.append(cell.id)
            let sig = cell.signature
            nextSignatures[cell.id] = sig
            if let oldSig = lastAppliedCellSignatures[cell.id], oldSig != sig {
                modifiedVideoIDs.append(cell.id)
            }
        }

        let sameOrderAndStructure =
            !forceReload
            && signature == lastSnapshotSignature
            && nextVideoIDs == lastAppliedVideoIDs

        cellLookup = nextLookup
        lastAppliedCellSignatures = nextSignatures
        lastAppliedFeedMutationRevision = vm.feedMutationRevision

        if sameOrderAndStructure {
            if !modifiedVideoIDs.isEmpty {
                var snapshot = dataSource.snapshot()
                let existing = Set(snapshot.itemIdentifiers)
                let toReconfigure = modifiedVideoIDs.map(Item.video).filter { existing.contains($0) }
                if !toReconfigure.isEmpty {
                    snapshot.reconfigureItems(toReconfigure)
                    dataSource.apply(snapshot, animatingDifferences: false)
                    diffableApplyCountForTesting += 1
                }
            }
            return
        }

        let previousEmptyState = lastSnapshotSignature?.emptyState
        let previousLayout = lastSnapshotSignature?.layout
        let previousVideoIDs = lastAppliedVideoIDs
        let previousMode = lastSnapshotSignature?.mode

        lastSnapshotSignature = signature
        lastAppliedVideoIDs = nextVideoIDs
        lastLoadMoreCursorKey = nil

        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])

        switch emptyState {
        case .empty:
            snapshot.appendItems([.emptyState], toSection: 0)
        case .failed:
            snapshot.appendItems([.failedState], toSection: 0)
        case .content:
            if cells.isEmpty {
                snapshot.appendItems((0..<skelCount).map(Item.skeleton), toSection: 0)
            } else {
                var items = [Item]()
                items.reserveCapacity(cells.count + 2)
                for cell in cells {
                    if visibleMarkerIndex == cell.index {
                        items.append(.lastSeenMarker)
                    }
                    items.append(.video(cell.id))
                }
                if isLoadingMore {
                    items.append(.loadingFooter)
                } else if loadMoreError != nil {
                    items.append(.retryFooter)
                }
                snapshot.appendItems(items, toSection: 0)
            }
        }

        let isPureSmallRemoval =
            !forceReload
            && previousMode == vm.mode
            && previousLayout == currentMetrics.mode
            && previousEmptyState == .content
            && emptyState == .content
            && !previousVideoIDs.isEmpty
            && nextVideoIDs.count < previousVideoIDs.count
            && (previousVideoIDs.count - nextVideoIDs.count) <= 6

        let shouldReloadData =
            forceReload
            || previousLayout != currentMetrics.mode
            || previousMode != vm.mode
            || previousEmptyState != emptyState
            || previousVideoIDs.isEmpty
            || nextVideoIDs.isEmpty

        if shouldReloadData {
            dataSource.applySnapshotUsingReloadData(snapshot)
        } else if isPureSmallRemoval && !props.style.reduceMotion {
            dataSource.apply(snapshot, animatingDifferences: true)
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        diffableApplyCountForTesting += 1
    }

    private func reconfigureVisibleCells() {
        var snapshot = dataSource.snapshot()
        let visibleItems = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
        guard !visibleItems.isEmpty else { return }
        snapshot.reconfigureItems(visibleItems)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Cell Dequeue & Configuration

    private func dequeueAndConfigureCell(
        in collectionView: UICollectionView,
        at indexPath: IndexPath,
        for item: Item
    ) -> UICollectionViewCell {
        switch item {
        case .video(let id):
            guard let cellModel = cellLookup[id] else {
                return collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedSkeletonNativeCell.reuseIdentifier, for: indexPath)
            }
            let a11yActions: [UIAccessibilityCustomAction] =
                Self.needsCustomCellAccessibilityActions
                ? HomeFeedNativeContextMenuBuilder.makeAccessibilityActions(
                    for: cellModel.video,
                    cardMenuActions: props.actions.cardMenuActions,
                    recommendationFeedback: props.actions.recommendationFeedback)
                : []
            switch currentMetrics.mode {
            case .doubleColumn, .borderedDoubleColumn:
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: HomeFeedDoubleColumnNativeCell.reuseIdentifier, for: indexPath)
                    as! HomeFeedDoubleColumnNativeCell
                cell.configure(
                    cell: cellModel,
                    metrics: currentMetrics,
                    coverProfile: currentCoverProfile,
                    style: props.style,
                    accessibilityActions: a11yActions)
                return cell
            case .singleColumn:
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: HomeFeedSingleColumnNativeCell.reuseIdentifier, for: indexPath)
                    as! HomeFeedSingleColumnNativeCell
                let isFirst = cellModel.id == lastAppliedVideoIDs.first
                cell.configure(
                    cell: cellModel,
                    isFirstCell: isFirst,
                    isMultiColumn: resolvedColumnCount() > 1,
                    cardWidth: resolvedCardItemWidth(),
                    metrics: currentMetrics,
                    coverProfile: currentCoverProfile,
                    style: props.style,
                    accessibilityActions: a11yActions)
                return cell
            case .borderedSingleColumn:
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: HomeFeedBorderedSingleColumnNativeCell.reuseIdentifier, for: indexPath)
                    as! HomeFeedBorderedSingleColumnNativeCell
                cell.configure(
                    cell: cellModel,
                    metrics: currentMetrics,
                    coverProfile: currentCoverProfile,
                    style: props.style,
                    accessibilityActions: a11yActions)
                return cell
            }

        case .lastSeenMarker:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedLastSeenMarkerNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedLastSeenMarkerNativeCell
            cell.configure(metrics: currentMetrics, style: props.style)
            return cell

        case .skeleton:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedSkeletonNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedSkeletonNativeCell
            cell.configure(metrics: currentMetrics, reduceMotion: props.style.reduceMotion)
            return cell

        case .loadingFooter:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedFooterNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedFooterNativeCell
            cell.configure(mode: .loadingMore, style: props.style) {}
            return cell

        case .retryFooter:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedFooterNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedFooterNativeCell
            let msg = props.viewModel.loadMoreErrorMessage ?? "加载失败"
            cell.configure(mode: .retry(msg), style: props.style) { [weak self] in
                guard let self else { return }
                Task { await self.props.actions.onRetryLoadMore() }
            }
            return cell

        case .emptyState:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedEmptyStateNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedEmptyStateNativeCell
            cell.configure(state: .empty, style: props.style) { [weak self] in
                guard let self else { return }
                Task { await self.props.viewModel.refresh() }
            }
            return cell

        case .failedState:
            let cell =
                collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeFeedEmptyStateNativeCell.reuseIdentifier, for: indexPath)
                as! HomeFeedEmptyStateNativeCell
            let message: String = {
                if case .failed(let msg) = props.viewModel.state { return msg }
                return "加载失败"
            }()
            cell.configure(state: .failed(message), style: props.style) { [weak self] in
                guard let self else { return }
                Task { await self.props.viewModel.refresh() }
            }
            return cell
        }
    }

    // MARK: - UICollectionViewDelegateFlowLayout

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        let side = resolvedHorizontalSideInset()
        let topInset: CGFloat = currentMetrics.mode == .borderedSingleColumn ? 12 : 6
        return UIEdgeInsets(top: topInset, left: side, bottom: 0, right: side)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat {
        resolvedInteritemSpacing()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat {
        resolvedLineSpacing()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard let item = dataSource.itemIdentifier(for: indexPath) else {
            return CGSize(width: resolvedFullRowContentWidth(), height: 44)
        }
        let fullWidth = resolvedFullRowContentWidth()
        let itemWidth = resolvedCardItemWidth()

        switch item {
        case .video(let id):
            guard let cellModel = cellLookup[id] else {
                return CGSize(
                    width: itemWidth,
                    height: HomeFeedNativeLayoutCalculator.skeletonCardHeight(
                        metrics: currentMetrics, itemWidth: itemWidth, style: props.style))
            }
            switch currentMetrics.mode {
            case .doubleColumn:
                let h = HomeFeedNativeLayoutCalculator.doubleColumnCardHeight(
                    coverWidth: itemWidth,
                    aspectRatio: currentMetrics.coverAspectRatio.ratio,
                    isBordered: false,
                    style: props.style)
                return CGSize(width: itemWidth, height: h)
            case .borderedDoubleColumn:
                let h = HomeFeedNativeLayoutCalculator.doubleColumnCardHeight(
                    coverWidth: itemWidth,
                    aspectRatio: currentMetrics.coverAspectRatio.ratio,
                    isBordered: true,
                    style: props.style)
                return CGSize(width: itemWidth, height: h)
            case .singleColumn:
                let isFirst = cellModel.id == lastAppliedVideoIDs.first
                let h = HomeFeedNativeLayoutCalculator.singleColumnCardHeight(
                    cellID: cellModel.id,
                    title: cellModel.display.title,
                    cardWidth: itemWidth,
                    aspectRatio: currentMetrics.coverAspectRatio.ratio,
                    isFirstCell: isFirst,
                    isMultiColumn: resolvedColumnCount() > 1,
                    style: props.style)
                return CGSize(width: itemWidth, height: h)
            case .borderedSingleColumn:
                let coverSize =
                    currentMetrics.borderedSingleColumnCoverSize ?? currentMetrics.coverAspectRatio.compactRowCoverSize
                let h = HomeFeedNativeLayoutCalculator.borderedSingleColumnCardHeight(
                    coverSize: coverSize, style: props.style)
                return CGSize(width: itemWidth, height: h)
            }

        case .lastSeenMarker:
            let width = currentMetrics.mode.isDoubleColumn ? itemWidth : fullWidth
            let h = HomeFeedNativeLayoutCalculator.lastSeenMarkerHeight(
                metrics: currentMetrics, itemWidth: width, style: props.style)
            return CGSize(width: width, height: h)

        case .skeleton:
            let h = HomeFeedNativeLayoutCalculator.skeletonCardHeight(
                metrics: currentMetrics, itemWidth: itemWidth, style: props.style)
            return CGSize(width: itemWidth, height: h)

        case .loadingFooter:
            return CGSize(width: fullWidth, height: 48)

        case .retryFooter:
            return CGSize(width: fullWidth, height: 64)

        case .emptyState, .failedState:
            let availableH = max(
                collectionView.bounds.height - collectionView.adjustedContentInset.top
                    - collectionView.adjustedContentInset.bottom, 320)
            return CGSize(width: fullWidth, height: availableH)
        }
    }

    // MARK: - Selection, Press Preload & Context Menu

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        switch item {
        case .video, .lastSeenMarker: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .video(let id):
            if let cellModel = cellLookup[id] {
                selectedVideoIDDuringHighlight = nil
                pendingHighlightPrewarmTask?.cancel()
                triggeredHighlightPrewarmBVID = nil
                let video = cellModel.video
                pendingHighlightPrewarmTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: Self.highlightPrewarmDebounceNanoseconds)
                    guard let self, !Task.isCancelled else { return }
                    guard !self.collectionView.isDragging, !self.collectionView.isDecelerating else { return }
                    self.pendingHighlightPrewarmTask = nil
                    self.triggeredHighlightPrewarmBVID = video.bvid
                    self.props.actions.onVideoPress(video)
                }
            }
            if let cell = collectionView.cellForItem(at: indexPath) as? HomeFeedPressHighlightableCell {
                cell.setPressedVisual(true, reduceMotion: props.style.reduceMotion)
            }
        case .lastSeenMarker:
            if let cell = collectionView.cellForItem(at: indexPath) as? HomeFeedLastSeenMarkerNativeCell {
                cell.setPressedVisual(true, reduceMotion: props.style.reduceMotion)
            }
        default:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .video(let id):
            if let cell = collectionView.cellForItem(at: indexPath) as? HomeFeedPressHighlightableCell {
                cell.setPressedVisual(false, reduceMotion: props.style.reduceMotion)
            }
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            if selectedVideoIDDuringHighlight != id, let cellModel = cellLookup[id],
                triggeredHighlightPrewarmBVID == cellModel.video.bvid
            {
                triggeredHighlightPrewarmBVID = nil
                VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: cellModel.video.bvid)
            }
        case .lastSeenMarker:
            if let cell = collectionView.cellForItem(at: indexPath) as? HomeFeedLastSeenMarkerNativeCell {
                cell.setPressedVisual(false, reduceMotion: props.style.reduceMotion)
            }
        default:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .video(let id):
            guard let cellModel = cellLookup[id] else { return }
            selectedVideoIDDuringHighlight = id
            pendingHighlightPrewarmTask?.cancel()
            pendingHighlightPrewarmTask = nil
            if triggeredHighlightPrewarmBVID != cellModel.video.bvid {
                triggeredHighlightPrewarmBVID = cellModel.video.bvid
                props.actions.onVideoPress(cellModel.video)
            }
            (props.actions.onVideoSelect ?? props.actions.onVideoTap)(cellModel.video)
        case .lastSeenMarker:
            Haptics.light()
            Task { await self.props.actions.onRefreshFromLastSeenMarker() }
        default:
            break
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
            case .video(let id) = dataSource.itemIdentifier(for: indexPath),
            let cellModel = cellLookup[id],
            let menu = HomeFeedNativeContextMenuBuilder.makeMenu(
                for: cellModel.video,
                cardMenuActions: props.actions.cardMenuActions,
                recommendationFeedback: props.actions.recommendationFeedback)
        else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { _ in menu }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    private func targetedPreview(for indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? HomeFeedPressHighlightableCell else {
            return nil
        }
        let previewView = cell.contextMenuPreviewView
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(
            roundedRect: previewView.bounds, cornerRadius: cell.previewCornerRadius)
        return UITargetedPreview(view: previewView, parameters: parameters)
    }

    // MARK: - Visibility, Exposure & Predictive Pagination

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if let skeletonCell = cell as? HomeFeedSkeletonNativeCell {
            skeletonCell.updatePulseAnimation()
            return
        }
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .video(let id):
            guard let cellModel = cellLookup[id] else { return }
            props.actions.onCardAppear(cellModel.video, cellModel.index)
            triggerPaginationIfNeeded(for: cellModel)
        case .retryFooter:
            AccessibilityNotification.Announcement("更多内容加载失败，可点按底部按钮重试").post()
        default:
            break
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard case .video(let id) = dataSource.itemIdentifier(for: indexPath),
            let cellModel = cellLookup[id]
        else { return }
        props.actions.onCardDisappear(cellModel.video)
    }

    private func triggerPaginationIfNeeded(for cellModel: HomeVideoCellModel) {
        let total = lastAppliedVideoIDs.count
        guard HomeViewModel.paginationPrefetchWindow.contains(index: cellModel.index, count: total) else { return }
        let cursorKey = "\(props.viewModel.mode.rawValue):\(total):\(lastAppliedVideoIDs.last ?? "")"
        guard lastLoadMoreCursorKey != cursorKey else { return }
        lastLoadMoreCursorKey = cursorKey
        let video = cellModel.video
        Task { [weak self] in
            guard let self else { return }
            await self.props.actions.onLoadMore(video)
        }
    }

    // MARK: - UICollectionViewDataSourcePrefetching

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard !indexPaths.isEmpty else { return }
        var sources = [RemoteImageSource]()
        var seen = Set<String>()
        var prefetchedIDs = [String]()
        var highestModel: HomeVideoCellModel?

        let profile = currentCoverProfile
        let scale = profile.resolvedDisplayScale
        let targetPixelSize = profile.targetPixelSize

        for indexPath in indexPaths {
            guard case .video(let id) = dataSource.itemIdentifier(for: indexPath),
                let cellModel = cellLookup[id]
            else { continue }
            prefetchedIDs.append(id)
            if highestModel == nil || cellModel.index > highestModel!.index {
                highestModel = cellModel
            }
            if let rawSource = cellModel.video.pic?.normalizedBiliURL(),
                let source = profile.source(for: rawSource),
                seen.insert(source.url.absoluteString).inserted
            {
                sources.append(source)
            }
        }

        if let highestModel {
            triggerPaginationIfNeeded(for: highestModel)
        }

        lastPrefetchedVideoIDsForTesting = prefetchedIDs
        guard !sources.isEmpty else { return }
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let concurrency = HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: isConservative)
        prefetchTask?.cancel()
        prefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, scale: scale, targetPixelSize: targetPixelSize, maximumConcurrentLoads: concurrency)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    // MARK: - Scroll Tracking, Chrome Title Sync & Fast-Scroll Gate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let insetsTop = scrollView.adjustedContentInset.top
        let sum = scrollView.contentOffset.y + insetsTop
        if pullRefreshTriggerState.evaluateDrag(
            pullDistance: -sum,
            isDragging: scrollView.isDragging,
            isRefreshing: refreshControl.isRefreshing || refreshTask != nil,
            sensitivity: props.nativePullRefreshSensitivity
        ) == .armed {
            Haptics.light()
        }
        if let onScrollOffsetChange = props.onScrollOffsetChange,
            lastReportedRawScrollOffset.map({ abs($0 - sum) > 0.5 }) ?? true
        {
            lastReportedRawScrollOffset = sum
            onScrollOffsetChange(sum)
        }
        let sample = HomeTitleScrollSample.quantized(sum: sum, insetsTop: insetsTop)
        if sample != lastTitleScrollSample {
            lastTitleScrollSample = sample
            isAtTop = sample.isAtTop
            if sample.sum > 24 {
                props.viewModel.markColdStartScrollInteractionIfNeeded()
            }
            props.chromeTitleState?.update(
                scrollSum: sample.sum,
                insetsTop: sample.insetsTop,
                isRefreshing: props.viewModel.isRefreshing || props.viewModel.isUserRefreshing)
        }

        let now = CACurrentMediaTime()
        if scrollView.isDecelerating && !scrollView.isDragging {
            let dt = now - lastScrollTime
            if dt > 0.008 && dt < 0.25 {
                let velocity = abs(scrollView.contentOffset.y - lastScrollY) / CGFloat(dt)
                if velocity > 1600 {
                    setFastScrollSuppressed(true, immediate: true)
                } else if velocity < 520, isFastScrollSuppressed {
                    setFastScrollSuppressed(false, immediate: false)
                }
            }
        }
        lastScrollY = scrollView.contentOffset.y
        lastScrollTime = now
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pendingHighlightPrewarmTask?.cancel()
        pendingHighlightPrewarmTask = nil
        if let activeBVID = triggeredHighlightPrewarmBVID {
            triggeredHighlightPrewarmBVID = nil
            VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(
                forBVID: activeBVID, graceNanoseconds: 0)
        }
        lastScrollY = scrollView.contentOffset.y
        lastScrollTime = CACurrentMediaTime()
        if isFastScrollSuppressed {
            setFastScrollSuppressed(false, immediate: true)
        }
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let pullDistance = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        if pullRefreshTriggerState.consumeReleaseTrigger(
            pullDistance: pullDistance,
            isRefreshing: refreshControl.isRefreshing || refreshTask != nil,
            sensitivity: props.nativePullRefreshSensitivity
        ) {
            // Run before UIKit creates its deceleration spring: `beginRefreshing()` synchronously adds
            // +60pt to `adjustedContentInset.top` without shifting `contentOffset.y`, and handing UIKit
            // the new `-adjustedContentInset.top` target lets a single native spring settle smoothly.
            refreshControl.beginRefreshing()
            targetContentOffset.pointee.y = -scrollView.adjustedContentInset.top
            handlePullToRefresh()
        }
        // velocity is in pt/ms -> 1.8 pt/ms == 1800 pt/s
        if abs(velocity.y) >= 1.8 {
            setFastScrollSuppressed(true, immediate: true)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        setFastScrollSuppressed(false, immediate: false)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        pullRefreshTriggerState.reset()
        if !decelerate {
            setFastScrollSuppressed(false, immediate: true)
        }
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        isAtTop = true
        props.chromeTitleState?.reset()
        setFastScrollSuppressed(false, immediate: true)
    }

    private func setFastScrollSuppressed(_ suppressed: Bool, immediate: Bool) {
        fastScrollResumeTask?.cancel()
        fastScrollResumeTask = nil
        if suppressed {
            guard !isFastScrollSuppressed else { return }
            isFastScrollSuppressed = true
            let scopeID = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(true, for: scopeID) }
            return
        }
        guard isFastScrollSuppressed else { return }
        if immediate {
            isFastScrollSuppressed = false
            let scopeID = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID) }
            return
        }
        let scopeID = suppressionScopeID
        fastScrollResumeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: FastScrollImageLoadSuppression.resumeDelayNanoseconds) } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.isFastScrollSuppressed = false
            await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scopeID)
        }
    }

    // MARK: - Refresh & Scroll Actions

    @objc private func handlePullToRefresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task { @MainActor [weak self] in
            defer {
                self?.refreshTask = nil
                self?.refreshControl.endRefreshing()
            }
            guard let self else { return }
            await self.props.viewModel.refreshFromUserPull()
        }
    }

    private func triggerProgrammaticRefresh() {
        guard refreshTask == nil, !refreshControl.isRefreshing else { return }
        refreshTask = Task { @MainActor [weak self] in
            defer {
                self?.refreshTask = nil
                self?.refreshControl.endRefreshing()
            }
            guard let self, self.isViewLoaded else { return }
            let restingTopOffsetY = -self.collectionView.adjustedContentInset.top
            self.refreshControl.beginRefreshing()
            self.collectionView.layoutIfNeeded()
            let targetOffset = CGPoint(
                x: self.collectionView.contentOffset.x,
                y: HomeNativeRefreshLayout.targetOffsetY(restingTopOffsetY: restingTopOffsetY))
            self.collectionView.setContentOffset(targetOffset, animated: !self.props.style.reduceMotion)
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            await self.props.viewModel.refreshFromUserPull()
        }
    }

    private func scrollToTop(animated: Bool) {
        props.chromeTitleState?.reset()
        let topY = -collectionView.adjustedContentInset.top
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: topY), animated: animated)
    }
}
