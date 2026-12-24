import Combine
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
    let dynamicTypeSize: DynamicTypeSize
    let actionButtonStyle: VideoDetailActionButtonStyle
    let showsActionCounts: Bool
    let videoCoverAspectRatio: VideoCoverAspectRatio
    let standardHorizontalInset: CGFloat
    let markRelatedVideoNavigation: ((VideoItem) -> Void)?
    let openAppURL: ((URL) -> Void)?
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let shouldAllowVideoRouteTap: (() -> Bool)?
    let commentContentOwnerMID: Int?
}

@MainActor final class VideoDetailRelatedPreloadState {
    var preloadedVideoIDs = Set<String>()
    func reset() { preloadedVideoIDs.removeAll() }
}

extension View {
    fileprivate func applyingDetailCellEnvironment(_ env: VideoDetailDetailCellEnvironment) -> some View {
        self.environmentObject(env.dependencies)
            .environmentObject(env.libraryStore)
            .environmentObject(env.sessionStore)
            .environment(\.colorScheme, env.appContentColorScheme ?? env.colorScheme)
            .environment(\.appContentColorScheme, env.appContentColorScheme)
            .environment(\.appThemeTintColor, env.appThemeTintColor)
            .environment(\.dynamicTypeSize, env.dynamicTypeSize)
            .environment(\.videoDetailActionButtonStyle, env.actionButtonStyle)
            .environment(\.showsVideoDetailActionCounts, env.showsActionCounts)
            .environment(\.videoCoverAspectRatio, env.videoCoverAspectRatio)
            .environment(\.videoDetailStandardHorizontalInset, env.standardHorizontalInset)
            .environment(\.markRelatedVideoNavigation, env.markRelatedVideoNavigation)
            .environment(\.openAppURLAction, env.openAppURL)
            .environment(\.openVideoOwnerRouteAction, env.openVideoOwnerRoute)
            .environment(\.shouldAllowVideoRouteTap, env.shouldAllowVideoRouteTap)
            .environment(\.commentContentOwnerMID, env.commentContentOwnerMID)
    }
}

@MainActor struct VideoDetailDetailUIKitPage: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    @Environment(\.showsVideoDetailActionCounts) private var showsActionCounts
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.markRelatedVideoNavigation) private var markRelatedVideoNavigation
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.shouldAllowVideoRouteTap) private var shouldAllowVideoRouteTap
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let summaryContent: AnyView
    let context: VideoDetailDetailPageContext
    let retryRelated: () async -> Void
    var body: some View {
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: colorScheme, appContentColorScheme: appContentColorScheme, appThemeTintColor: appThemeTintColor,
            dynamicTypeSize: dynamicTypeSize, actionButtonStyle: actionButtonStyle, showsActionCounts: showsActionCounts,
            videoCoverAspectRatio: videoCoverAspectRatio, standardHorizontalInset: context.standardHorizontalInset,
            markRelatedVideoNavigation: markRelatedVideoNavigation, openAppURL: openAppURL,
            openVideoOwnerRoute: openVideoOwnerRoute, shouldAllowVideoRouteTap: shouldAllowVideoRouteTap,
            commentContentOwnerMID: viewModel.detail.owner?.mid)
        VideoDetailDetailCollectionViewHost(
            store: viewModel.relatedRenderStore, detailBVID: viewModel.detail.bvid,
            usesPGCPlaceholderPresentation: viewModel.detail.usesPGCPlaceholderPresentation,
            runtimeSettings: runtimeSettings, summaryContent: summaryContent, cellEnvironment: cellEnvironment,
            context: context, retryRelated: retryRelated)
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
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard isDecelerating else { return }
        let offset = contentOffset
        setContentOffset(CGPoint(x: offset.x, y: offset.y + 1), animated: false)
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

@MainActor final class VideoDetailHostingCollectionViewCell<Root: View>: UICollectionViewCell {
    private var hostingController: UIHostingController<Root>?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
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
        let controller = UIHostingController(rootView: rootView)
        controller.sizingOptions = targetOptions
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false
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

private typealias VideoDetailAnyCollectionCell = VideoDetailHostingCollectionViewCell<AnyView>
private typealias VideoDetailRelatedItemCollectionCell = VideoDetailHostingCollectionViewCell<
    VideoDetailRelatedItemCellView
>

private struct VideoDetailRelatedItemCellView: View {
    let item: VideoDetailRelatedDisplayItem
    let coverSize: CGSize
    let showsDivider: Bool
    let dividerLeadingPadding: CGFloat
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let preloadState: VideoDetailRelatedPreloadState
    let cellEnvironment: VideoDetailDetailCellEnvironment
    var body: some View {
        VStack(spacing: 0) {
            VideoRouteLink(item.video, onOpen: { cellEnvironment.markRelatedVideoNavigation?(item.video) }) {
                VideoDetailRelatedRow(item: item, coverSize: coverSize).equatable()
            }
            .buttonStyle(.plain)
            .modifier(VideoDetailRelatedRowContextMenu(video: item.video))
            .task(id: item.id) {
                let binding = Binding<Set<String>>(
                    get: { preloadState.preloadedVideoIDs },
                    set: { preloadState.preloadedVideoIDs = $0 })
                await VideoDetailRelatedPreloadActions(
                    preloadedVideoIDs: binding, api: cellEnvironment.dependencies.api,
                    runtimeSettings: runtimeSettings
                ).beginPreloadIfNeeded(item.video)
            }
            if showsDivider {
                Divider().padding(.leading, dividerLeadingPadding)
            }
        }
        .applyingDetailCellEnvironment(cellEnvironment)
    }
}

@MainActor struct VideoDetailDetailCollectionViewHost: UIViewRepresentable {
    let store: VideoDetailRelatedRenderStore
    let detailBVID: String
    let usesPGCPlaceholderPresentation: Bool
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let summaryContent: AnyView
    let cellEnvironment: VideoDetailDetailCellEnvironment
    let context: VideoDetailDetailPageContext
    let retryRelated: () async -> Void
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
            runtimeSettings: runtimeSettings, summaryContent: summaryContent, cellEnvironment: cellEnvironment,
            context: context, retryRelated: retryRelated)
    }
}

@MainActor extension VideoDetailDetailCollectionViewHost {
    nonisolated enum Section: Int, Hashable, Sendable {
        case summary = 0
        case relatedHeader = 1
        case relatedContent = 2
    }

    nonisolated enum Item: Hashable, Sendable {
        case summary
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
            let summaryContent: AnyView
            let cellEnvironment: VideoDetailDetailCellEnvironment
            let context: VideoDetailDetailPageContext
            let retryRelated: () async -> Void
        }

        private static let summaryCellReuseID = "detail.summary.cell"
        private static let headerCellReuseID = "detail.related.header.cell"
        private static let relatedRowCellReuseID = "detail.related.row.cell"
        private static let placeholderCellReuseID = "detail.related.placeholder.cell"
        private static let stateCellReuseID = "detail.related.state.cell"

        private var props: Props
        private weak var containerView: VideoDetailDetailCollectionContainerView?
        private weak var collectionView: VideoDetailDetailCollectionView?
        private var dataSource: UICollectionViewDiffableDataSource<Section, Item>?
        private var storeCancellable: AnyCancellable?
        private var prefetchTask: Task<Void, Never>?
        private let preloadState = VideoDetailRelatedPreloadState()
        private var itemsByID: [String: VideoDetailRelatedDisplayItem] = [:]
        private var orderedRelatedIDs: [String] = []
        private var isAttached = false
        private var refreshScheduled = false
        private var lastRenderedShowsGridItems = false
        private var lastRenderedColumnCount = 1
        private var lastRenderedHorizontalPadding: CGFloat = 0
        private var lastRenderedTopContentPadding: CGFloat = 0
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
            view.selfSizingInvalidation = .enabledIncludingConstraints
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
                        let item = NSCollectionLayoutItem(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(320)))
                        let group = NSCollectionLayoutGroup.vertical(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(320)),
                            subitems: [item])
                        let section = NSCollectionLayoutSection(group: group)
                        section.contentInsets = NSDirectionalEdgeInsets(
                            top: self.props.context.topContentPadding, leading: 0, bottom: 0, trailing: 0)
                        return section
                    case .relatedHeader:
                        let item = NSCollectionLayoutItem(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(44)))
                        let group = NSCollectionLayoutGroup.vertical(
                            layoutSize: NSCollectionLayoutSize(
                                widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(44)),
                            subitems: [item])
                        let section = NSCollectionLayoutSection(group: group)
                        section.contentInsets = NSDirectionalEdgeInsets(
                            top: VideoDetailRelatedStyle.sectionTopPadding, leading: relatedLayout.horizontalPadding,
                            bottom: VideoDetailRelatedStyle.sectionSpacing, trailing: relatedLayout.horizontalPadding)
                        return section
                    case .relatedContent:
                        let useGrid = relatedLayout.columnCount > 1 && self.lastRenderedShowsGridItems
                        if useGrid {
                            let itemWidth = 1.0 / CGFloat(relatedLayout.columnCount)
                            let item = NSCollectionLayoutItem(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(itemWidth), heightDimension: .estimated(116)))
                            let group = NSCollectionLayoutGroup.horizontal(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(116)),
                                repeatingSubitem: item, count: relatedLayout.columnCount)
                            group.interItemSpacing = .fixed(VideoDetailRelatedStyle.gridColumnSpacing)
                            let section = NSCollectionLayoutSection(group: group)
                            section.interGroupSpacing = VideoDetailRelatedStyle.gridRowSpacing
                            section.contentInsets = NSDirectionalEdgeInsets(
                                top: 0, leading: relatedLayout.horizontalPadding,
                                bottom: VideoDetailRelatedStyle.sectionBottomPadding,
                                trailing: relatedLayout.horizontalPadding)
                            return section
                        } else {
                            let item = NSCollectionLayoutItem(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(112)))
                            let group = NSCollectionLayoutGroup.vertical(
                                layoutSize: NSCollectionLayoutSize(
                                    widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(112)),
                                subitems: [item])
                            let section = NSCollectionLayoutSection(group: group)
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
            view.register(VideoDetailAnyCollectionCell.self, forCellWithReuseIdentifier: Self.summaryCellReuseID)
            view.register(VideoDetailAnyCollectionCell.self, forCellWithReuseIdentifier: Self.headerCellReuseID)
            view.register(
                VideoDetailRelatedItemCollectionCell.self, forCellWithReuseIdentifier: Self.relatedRowCellReuseID)
            view.register(VideoDetailAnyCollectionCell.self, forCellWithReuseIdentifier: Self.placeholderCellReuseID)
            view.register(VideoDetailAnyCollectionCell.self, forCellWithReuseIdentifier: Self.stateCellReuseID)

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
            prefetchTask?.cancel()
            prefetchTask = nil
            collectionView?.onLayout = nil
            collectionView?.delegate = nil
            collectionView?.prefetchDataSource = nil
            containerView = nil
            collectionView = nil
            dataSource = nil
            isAttached = false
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

            if previousProps.detailBVID != props.detailBVID {
                preloadState.reset()
            }
            if previousProps.store !== props.store {
                subscribeToStore()
            }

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
                || previousProps.cellEnvironment.actionButtonStyle != props.cellEnvironment.actionButtonStyle
                || previousProps.cellEnvironment.showsActionCounts != props.cellEnvironment.showsActionCounts
            let structureChanged =
                previousProps.usesPGCPlaceholderPresentation != props.usesPGCPlaceholderPresentation
                || previousProps.context.mountsSecondaryContent != props.context.mountsSecondaryContent
                || previousProps.detailBVID != props.detailBVID
                || previousProps.store !== props.store
            let summaryRevisionChanged = previousProps.context.contentRevision != props.context.contentRevision

            if layoutMetricsChanged || structureChanged {
                refreshSnapshot(reloadAll: true)
            } else if summaryRevisionChanged {
                reconfigureSummaryCellIfVisible()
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
        }

        private func scheduleSnapshotRefresh() {
            guard !refreshScheduled else { return }
            refreshScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshScheduled = false
                self.refreshSnapshot(reloadAll: false)
            }
        }

        private func handleCollectionViewLayout() {
            guard let collectionView else { return }
            let layout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            if layout.columnCount != lastRenderedColumnCount
                || abs(layout.horizontalPadding - lastRenderedHorizontalPadding) > 0.5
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

        private func reconfigureSummaryCellIfVisible() {
            guard let collectionView, let dataSource else { return }
            if let indexPath = dataSource.indexPath(for: .summary),
                let cell = collectionView.cellForItem(at: indexPath) as? VideoDetailAnyCollectionCell
            {
                cell.configure(
                    rootView: AnyView(props.summaryContent.applyingDetailCellEnvironment(props.cellEnvironment)),
                    tracksIntrinsicContentSize: true)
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

            let relatedLayout = currentRelatedLayout(forWidth: collectionView.bounds.width)
            let layoutConfigChanged =
                showsGridItems != lastRenderedShowsGridItems
                || relatedLayout.columnCount != lastRenderedColumnCount
                || abs(relatedLayout.horizontalPadding - lastRenderedHorizontalPadding) > 0.5
                || abs(props.context.topContentPadding - lastRenderedTopContentPadding) > 0.5
            lastRenderedShowsGridItems = showsGridItems
            lastRenderedColumnCount = relatedLayout.columnCount
            lastRenderedHorizontalPadding = relatedLayout.horizontalPadding
            lastRenderedTopContentPadding = props.context.topContentPadding

            var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
            snapshot.appendSections([.summary])
            snapshot.appendItems([.summary], toSection: .summary)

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
            case .summary:
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.summaryCellReuseID, for: indexPath)
                    as! VideoDetailAnyCollectionCell
                cell.configure(
                    rootView: AnyView(props.summaryContent.applyingDetailCellEnvironment(props.cellEnvironment)),
                    tracksIntrinsicContentSize: true)
                return cell
            case .relatedHeader:
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.headerCellReuseID, for: indexPath)
                    as! VideoDetailAnyCollectionCell
                let snapshot = props.store.snapshot
                let showsLoading =
                    !props.context.mountsSecondaryContent
                    || (snapshot.relatedItems.isEmpty && (snapshot.state == .idle || snapshot.state.isLoading))
                cell.configure(
                    rootView: AnyView(
                        VideoDetailRelatedHeader(isLoading: showsLoading)
                            .applyingDetailCellEnvironment(props.cellEnvironment)),
                    tracksIntrinsicContentSize: false)
                return cell
            case .relatedVideo(let id):
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: Self.relatedRowCellReuseID, for: indexPath)
                    as! VideoDetailRelatedItemCollectionCell
                if let displayItem = itemsByID[id] {
                    let isLastItem = orderedRelatedIDs.last == id
                    let showsDivider = relatedLayout.columnCount == 1 && !isLastItem
                    cell.configure(
                        rootView: VideoDetailRelatedItemCellView(
                            item: displayItem, coverSize: relatedLayout.coverSize, showsDivider: showsDivider,
                            dividerLeadingPadding: relatedLayout.dividerLeadingPadding,
                            runtimeSettings: props.runtimeSettings, preloadState: preloadState,
                            cellEnvironment: props.cellEnvironment),
                        tracksIntrinsicContentSize: false)
                }
                return cell
            case .placeholder(let index):
                let cell =
                    collectionView.dequeueReusableCell(
                        withReuseIdentifier: Self.placeholderCellReuseID, for: indexPath)
                    as! VideoDetailAnyCollectionCell
                let showsDivider = relatedLayout.columnCount == 1 && index < VideoDetailRelatedStyle.placeholderCount - 1
                let placeholderView = VStack(spacing: 0) {
                    VideoCompactListPlaceholderRow(
                        coverSize: relatedLayout.coverSize, fill: Color(.tertiarySystemFill).opacity(0.64),
                        cornerRadius: VideoDetailRelatedStyle.coverCornerRadius,
                        titleMinHeight: VideoDetailRelatedStyle.rowTitleMinHeight, authorStyle: .plain,
                        metadataStyle: .related
                    ).padding(.vertical, VideoDetailRelatedStyle.rowVerticalPadding)
                    if showsDivider {
                        Divider().padding(.leading, relatedLayout.dividerLeadingPadding)
                    }
                }
                .allowsHitTesting(false)
                .applyingDetailCellEnvironment(props.cellEnvironment)
                cell.configure(rootView: AnyView(placeholderView), tracksIntrinsicContentSize: false)
                return cell
            case .failed(let message):
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.stateCellReuseID, for: indexPath)
                    as! VideoDetailAnyCollectionCell
                let timedOut = props.store.lastLoadTimedOut
                let retry = props.retryRelated
                let failedView = VStack(spacing: VideoDetailRelatedStyle.retrySpacing) {
                    Label("相关推荐加载失败", systemImage: "rectangle.stack.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(timedOut ? "相关推荐加载超时，可以稍后重试。" : message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await retry() }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(props.cellEnvironment.appThemeTintColor)
                    .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, VideoDetailRelatedStyle.retryVerticalPadding)
                .applyingDetailCellEnvironment(props.cellEnvironment)
                cell.configure(rootView: AnyView(failedView), tracksIntrinsicContentSize: false)
                return cell
            case .empty:
                let cell =
                    collectionView.dequeueReusableCell(withReuseIdentifier: Self.stateCellReuseID, for: indexPath)
                    as! VideoDetailAnyCollectionCell
                let retry = props.retryRelated
                let emptyView = VStack(spacing: VideoDetailRelatedStyle.retrySpacing) {
                    Label("暂无相关推荐", systemImage: "rectangle.stack")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("当前暂无可展示的相关视频")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await retry() }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(props.cellEnvironment.appThemeTintColor)
                    .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, VideoDetailRelatedStyle.retryVerticalPadding)
                .applyingDetailCellEnvironment(props.cellEnvironment)
                cell.configure(rootView: AnyView(emptyView), tracksIntrinsicContentSize: false)
                return cell
            }
        }

        // MARK: - Prefetching

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            guard let dataSource, !PlaybackEnvironment.current.shouldPreferConservativePlayback else { return }
            let videos: [VideoItem] = indexPaths.compactMap { indexPath in
                guard case .relatedVideo(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
                return itemsByID[id]?.video
            }
            guard !videos.isEmpty else { return }
            let width = max(collectionView.bounds.width, props.context.layoutWidth, 1)
            let displayScale = collectionView.traitCollection.displayScale > 0
                ? collectionView.traitCollection.displayScale : 3
            let spec = VideoDetailViewModel.relatedArtworkPrefetchSpec(
                layoutWidth: width, displayScale: displayScale,
                prefersConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback,
                coverAspectRatio: props.cellEnvironment.videoCoverAspectRatio)
            let sources: [RemoteImageSource] = videos.compactMap { video in
                let display = VideoCardDisplayModel(video: video)
                guard let url = display.coverThumbnailURL(
                    fitting: spec.coverSize, scale: displayScale, maximumPixelLength: spec.maximumPixelLength)
                else { return nil }
                return RemoteImageSource(url: url, fallbackURL: display.sourceCoverURL)
            }
            guard !sources.isEmpty else { return }
            prefetchTask?.cancel()
            prefetchTask = Task(priority: .utility) {
                await RemoteImageCache.shared.prefetch(
                    sources, targetPixelSize: spec.targetPixelSize, maximumConcurrentLoads: 3)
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

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            hasUserScrolled = true
            if props.context.usesSheetChrome {
                containerView?.sheetChrome.handleInnerWillBeginDragging(scrollView)
            }
            props.context.onScrollPhaseChange?(props.context.tab, .tracking)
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
            guard props.context.usesSheetChrome else { return }
            if !decelerate { containerView?.sheetChrome.handleInnerDidEndScroll() }
            props.context.onScrollPhaseChange?(props.context.tab, decelerate ? .decelerating : .idle)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard props.context.usesSheetChrome else { return }
            containerView?.sheetChrome.handleInnerDidEndScroll()
            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            applyVirtualScrollOffset(max(0, clampedOffsetY - minY), to: scrollView)
            if hasUserScrolled { reportScrollOffset(tab: props.context.tab, offset: virtualScrollOffset, immediately: true) }
            props.context.onScrollPhaseChange?(props.context.tab, .idle)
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
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { props.context.onScrollOffsetChange?(tab, offset) }
                return
            }
            pendingReportedScroll = (tab, offset)
            guard !isReportScheduled else { return }
            isReportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isReportScheduled = false
                guard let pending = self.pendingReportedScroll else { return }
                self.pendingReportedScroll = nil
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { self.props.context.onScrollOffsetChange?(pending.tab, pending.offset) }
            }
        }
    }
}
