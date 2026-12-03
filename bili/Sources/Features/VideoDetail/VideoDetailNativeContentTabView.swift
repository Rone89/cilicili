import SwiftUI

struct VideoDetailNativeContentTabView<Content: View>: View {
    private let segmentedPickerHeight: CGFloat = 40
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoDetailHasOuterBottomBar) private var hasOuterBottomBar
    @Binding var selection: VideoDetailContentTab
    let layoutWidth: CGFloat
    let topInset: CGFloat
    var standardHorizontalInset: CGFloat = 20
    var bottomInset: CGFloat = 0
    var scrollAdjustment: VideoDetailScrollAdjustment?
    let mountsSecondaryContent: Bool
    var hidesBottomToolbar = false
    var managesBottomToolbar = true
    var placesTopInsetInScrollContent = false
    var interactiveMinimumPlayerHeight = VideoDetailShellLayout.collapsedToolbarHeight
    var contentRevision: Int = 0
    var swipeTabSwitchEnabled = LibraryStore.defaultVideoDetailSwipeTabSwitchEnabled
    var tabSwipeDriver: VideoDetailTabSwipeDriver? = nil
    var contentTapGuard: VideoDetailContentTapGuard? = nil
    var sheetDriver: VideoDetailContentSheetDriver? = nil
    var onOpenCommentComposer: (() -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var onSelectionWillChange: ((VideoDetailContentTab) -> Void)? = nil
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    var onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)? = nil
    var summary: AnyView? = nil
    /// 评论 tab 的 UIKit 页面构造器。提供后评论页由 `UITableView` 自己滚动，
    /// 不再包在外层滚动宿主里（否则列表会被当成静态内容一次性布局）。
    var commentsPage: ((VideoDetailCommentsPageContext) -> AnyView)? = nil
    let content: (VideoDetailContentTab, Bool) -> Content

    var body: some View {
        Group {
            if placesTopInsetInScrollContent {
                tabContent
            } else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: topInset).accessibilityHidden(true)
                    tabContent
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .modifier(VideoDetailBottomToolbarModifier(
            isEnabled: managesBottomToolbar && !hasOuterBottomBar,
            isHidden: hidesBottomToolbar,
            selection: toolbarSelection,
            onOpenDanmakuComposer: onOpenDanmakuComposer
        ))
        .nativeBottomScrollEdgeBlur(isEnabled: !hidesBottomToolbar)
        .nativeBottomScrollEdgeBlurVisibility(isHidden: hidesBottomToolbar)
        .tint(appTintColor)
        .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset)
    }

    @ViewBuilder
    private var tabContent: some View {
        let usesDirectUIKitSwipe = swipeTabSwitchEnabled && tabSwipeDriver != nil
        ZStack {
            ForEach(VideoDetailContentTab.allCases) { tab in
                let isSelected = selection == tab
                page(for: tab)
                    // When UIKit swipe driver is active, keep SwiftUI opacity at 1 so
                    // UIKit container `isHidden` & GPU `transform` own 100% of transitions
                    // with zero SwiftUI `body` redraws during 120Hz drags.
                    .opacity(usesDirectUIKitSwipe || isSelected ? 1 : 0)
                    .allowsHitTesting(usesDirectUIKitSwipe || isSelected)
                    .accessibilityHidden(!isSelected)
                    .zIndex(isSelected ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(usesDirectUIKitSwipe ? nil : .smooth(duration: 0.28), value: selection)
        .background(VideoDetailTheme.background)
    }

    private var toolbarSelection: Binding<VideoDetailContentTab> {
        Binding(
            get: { selection },
            set: { newSelection in
                guard newSelection != selection else { return }
                onSelectionWillChange?(newSelection)
                selection = newSelection
            }
        )
    }

    @ViewBuilder
    private func page(for tab: VideoDetailContentTab) -> some View {
        let mountsPageContent = mountsSecondaryContent
            || (tab == .comments && selection == .comments)
        let pageContent = {
            content(tab, mountsPageContent)
        }
        if placesTopInsetInScrollContent, tab == .comments, let commentsPage {
            if mountsPageContent {
                commentsPage(
                    VideoDetailCommentsPageContext(
                        tab: tab,
                        topInset: sheetDriver != nil ? 0 : topInset,
                        bottomInset: bottomInset + segmentedPickerHeight + 16,
                        minimumPlayerHeight: interactiveMinimumPlayerHeight,
                        standardHorizontalInset: standardHorizontalInset,
                        isActive: selection == tab,
                        tabSwipeDriver: tabSwipeDriver,
                        sheetDriver: sheetDriver,
                        showsBottomEdgeEffect: !hidesBottomToolbar,
                        scrollAdjustment: scrollAdjustment,
                        onScrollOffsetChange: onScrollOffsetChange,
                        onScrollPhaseChange: onScrollPhaseChange
                    )
                )
            } else {
                Color.clear.allowsHitTesting(false)
            }
        } else if placesTopInsetInScrollContent {
            VideoDetailInteractiveScrollingTabPage(
                tab: tab,
                scrollAdjustment: scrollAdjustment,
                onScrollOffsetChange: onScrollOffsetChange,
                onScrollPhaseChange: onScrollPhaseChange,
                summary: tab == .detail ? summary : nil,
                topInset: topInset,
                minimumPlayerHeight: interactiveMinimumPlayerHeight,
                bottomEdgeBlurEnabled: !hidesBottomToolbar,
                isActiveContent: selection == tab,
                tabSwipeDriver: tab == .detail ? tabSwipeDriver : nil,
                contentTapGuard: tab == .detail ? contentTapGuard : nil,
                sheetDriver: sheetDriver,
                contentRevision: contentRevision,
                contentMountsSecondaryContent: mountsPageContent,
                bottomInset: bottomInset + segmentedPickerHeight + 16,
                standardHorizontalInset: standardHorizontalInset,
                content: pageContent
            )
        } else {
            VideoDetailScrollingTabPage(
                tab: tab,
                scrollAdjustment: scrollAdjustment,
                onScrollOffsetChange: onScrollOffsetChange,
                onScrollPhaseChange: onScrollPhaseChange,
                summary: tab == .detail ? summary : nil,
                topInset: 0,
                minimumPlayerHeight: 0,
                bottomInset: bottomInset + segmentedPickerHeight + 16,
                standardHorizontalInset: standardHorizontalInset,
                content: { _ in pageContent() }
            )
        }
    }
}

@MainActor
private struct VideoDetailInteractiveScrollingTabPage<Content: View>: View {
    let tab: VideoDetailContentTab
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    let summary: AnyView?
    let topInset: CGFloat
    let minimumPlayerHeight: CGFloat
    let bottomEdgeBlurEnabled: Bool
    let isActiveContent: Bool
    let tabSwipeDriver: VideoDetailTabSwipeDriver?
    let contentTapGuard: VideoDetailContentTapGuard?
    let sheetDriver: VideoDetailContentSheetDriver?
    let contentRevision: Int
    let contentMountsSecondaryContent: Bool
    let bottomInset: CGFloat
    let standardHorizontalInset: CGFloat
    let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            VideoDetailInteractiveScrollHost(
                tab: tab,
                viewportHeight: proxy.size.height,
                scrollAdjustment: scrollAdjustment,
                onScrollOffsetChange: onScrollOffsetChange,
                onScrollPhaseChange: onScrollPhaseChange,
                summary: summary,
                topInset: sheetDriver != nil ? 0 : topInset,
                minimumPlayerHeight: minimumPlayerHeight,
                bottomEdgeBlurEnabled: bottomEdgeBlurEnabled,
                isActiveContent: isActiveContent,
                tabSwipeDriver: tabSwipeDriver,
                contentTapGuard: contentTapGuard,
                sheetDriver: sheetDriver,
                contentRevision: contentRevision,
                contentMountsSecondaryContent: contentMountsSecondaryContent,
                bottomInset: bottomInset,
                standardHorizontalInset: standardHorizontalInset,
                content: content
            )
        }
    }
}

/// Transparent UIKit root container holding a native nested sheet (`outerScrollView` + `sheetView`
/// + `grabberView` + `slideView`). Vertical sheet cover/reveal is owned by `sheetChrome`'s outer
/// `UIScrollView`, while horizontal tab transitions remain strictly on `slideView`.
@MainActor
private final class VideoDetailInteractiveScrollContainerView: UIView {
    let sheetChrome = VideoDetailNestedSheetChrome()
    let slideView = UIView()
    let scrollView: VideoDetailEdgeEffectScrollView
    let touchTravelObserver: VideoDetailTouchTravelObserverGestureRecognizer

    init(
        scrollView: VideoDetailEdgeEffectScrollView,
        contentTapGuard: VideoDetailContentTapGuard?
    ) {
        self.scrollView = scrollView
        self.touchTravelObserver = VideoDetailTouchTravelObserverGestureRecognizer(
            tapGuard: contentTapGuard
        )
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        slideView.backgroundColor = UIColor(VideoDetailTheme.background)
        slideView.addGestureRecognizer(touchTravelObserver)
        sheetChrome.install(in: self, wrapping: slideView, innerScrollView: scrollView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        slideView.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: slideView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sheetChrome.layoutDidChange(bounds: bounds)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !slideView.isHidden, slideView.isUserInteractionEnabled else { return nil }
        return super.hitTest(point, with: event)
    }
}

@MainActor
private struct VideoDetailInteractiveScrollHost<Content: View>: UIViewRepresentable {
    let tab: VideoDetailContentTab
    let viewportHeight: CGFloat
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    let summary: AnyView?
    let topInset: CGFloat
    let minimumPlayerHeight: CGFloat
    let bottomEdgeBlurEnabled: Bool
    let isActiveContent: Bool
    let tabSwipeDriver: VideoDetailTabSwipeDriver?
    let contentTapGuard: VideoDetailContentTapGuard?
    let sheetDriver: VideoDetailContentSheetDriver?
    let contentRevision: Int
    let contentMountsSecondaryContent: Bool
    let bottomInset: CGFloat
    let standardHorizontalInset: CGFloat
    let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> VideoDetailInteractiveScrollContainerView {
        let scrollView = VideoDetailEdgeEffectScrollView()
        scrollView.accessibilityElementsHidden = !isActiveContent
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = context.coordinator

        let hostingController = UIHostingController(rootView: scrollContent)
        hostingController.sizingOptions = .intrinsicContentSize
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        hostingController.view.isHidden = !isActiveContent
        hostingController.view.accessibilityElementsHidden = !isActiveContent
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hostingController.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        let container = VideoDetailInteractiveScrollContainerView(
            scrollView: scrollView,
            contentTapGuard: contentTapGuard
        )
        container.sheetChrome.setActiveTab(isActiveContent)
        container.sheetChrome.configureBottomEdgeEffect(
            enabled: bottomEdgeBlurEnabled,
            isActiveContent: isActiveContent
        )
        container.sheetChrome.attach(to: sheetDriver)

        let coordinator = context.coordinator
        coordinator.hostingController = hostingController
        coordinator.sheetChrome = container.sheetChrome
        coordinator.tabSwipeDriver = tabSwipeDriver
        if let tabSwipeDriver {
            tabSwipeDriver.registerDetailViews(
                slideView: container.slideView,
                scrollView: scrollView,
                hostingView: hostingController.view,
                isActive: isActiveContent,
                alignScrollOffset: { [weak coordinator, weak scrollView] offset in
                    guard let coordinator, let scrollView else { return }
                    coordinator.alignVirtualScrollOffsetForSwipe(offset, in: scrollView)
                }
            )
        } else {
            container.slideView.isHidden = !isActiveContent
            container.slideView.isUserInteractionEnabled = isActiveContent
        }
        coordinator.update(
            scrollView: scrollView,
            tab: tab,
            scrollAdjustment: scrollAdjustment,
            onScrollOffsetChange: onScrollOffsetChange,
            onScrollPhaseChange: onScrollPhaseChange,
            bottomInset: bottomInset,
            contentConfiguration: contentConfiguration
        )
        return container
    }

    func updateUIView(_ container: VideoDetailInteractiveScrollContainerView, context: Context) {
        let scrollView = container.scrollView
        let coordinator = context.coordinator
        container.touchTravelObserver.tapGuard = contentTapGuard
        container.sheetChrome.setActiveTab(isActiveContent)
        container.sheetChrome.attach(to: sheetDriver)
        coordinator.sheetChrome = container.sheetChrome
        if coordinator.tabSwipeDriver !== tabSwipeDriver {
            coordinator.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
            coordinator.tabSwipeDriver = tabSwipeDriver
        }
        let isSwipeTransitionActive = tabSwipeDriver?.isTransitionActive == true
        if let tabSwipeDriver {
            tabSwipeDriver.registerDetailViews(
                slideView: container.slideView,
                scrollView: scrollView,
                hostingView: coordinator.hostingController?.view,
                isActive: isActiveContent,
                alignScrollOffset: { [weak coordinator, weak scrollView] offset in
                    guard let coordinator, let scrollView else { return }
                    coordinator.alignVirtualScrollOffsetForSwipe(offset, in: scrollView)
                }
            )
        } else {
            container.slideView.transform = .identity
            container.slideView.isHidden = !isActiveContent
            container.slideView.isUserInteractionEnabled = isActiveContent
            scrollView.accessibilityElementsHidden = !isActiveContent
            coordinator.hostingController?.view.isHidden = !isActiveContent
            coordinator.hostingController?.view.accessibilityElementsHidden = !isActiveContent
        }
        if !isSwipeTransitionActive {
            container.sheetChrome.configureBottomEdgeEffect(
                enabled: bottomEdgeBlurEnabled,
                isActiveContent: isActiveContent
            )
        }
        let contentChanged = coordinator.contentConfiguration != contentConfiguration
        if contentChanged {
            coordinator.hostingController?.rootView = scrollContent
            coordinator.contentConfiguration = contentConfiguration
        }
        coordinator.update(
            scrollView: scrollView,
            tab: tab,
            scrollAdjustment: scrollAdjustment,
            onScrollOffsetChange: onScrollOffsetChange,
            onScrollPhaseChange: onScrollPhaseChange,
            bottomInset: bottomInset,
            contentConfiguration: contentConfiguration
        )
    }

    static func dismantleUIView(_ container: VideoDetailInteractiveScrollContainerView, coordinator: Coordinator) {
        container.touchTravelObserver.tapGuard = nil
        container.slideView.removeGestureRecognizer(container.touchTravelObserver)
        container.sheetChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
        container.sheetChrome.detach()
        coordinator.sheetChrome = nil
        coordinator.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
        coordinator.tabSwipeDriver = nil
        container.scrollView.delegate = nil
        coordinator.hostingController?.view.removeFromSuperview()
        coordinator.hostingController = nil
    }

    private var scrollContent: AnyView {
        let usesNestedSheet = sheetDriver != nil
        return AnyView(
            VStack(spacing: 0) {
                if topInset > 0.5 {
                    Color.clear
                        .frame(height: topInset)
                        .accessibilityHidden(true)
                }
                LazyVStack(spacing: 12) {
                    summary
                    content()
                }
                .padding(.top, 12)
            }
            .frame(
                minHeight: usesNestedSheet
                    ? max(
                        viewportHeight
                            - (sheetDriver?.configuration.topSafeArea ?? 0)
                            - (sheetDriver?.configuration.restingTopY ?? 0),
                        0
                    )
                    : VideoDetailShellLayout.scrollContentMinimumHeight(
                        viewportHeight: viewportHeight,
                        expandedPlayerHeight: topInset,
                        minimumPlayerHeight: minimumPlayerHeight
                    ),
                alignment: .top
            )
            .environment(
                \.videoDetailCommentsEmptyStateMinimumHeight,
                max(viewportHeight - bottomInset, 0)
            )
            .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset)
        )
    }

    private var contentConfiguration: ContentConfiguration {
        ContentConfiguration(
            viewportHeight: viewportHeight,
            topInset: topInset,
            minimumPlayerHeight: minimumPlayerHeight,
            contentRevision: contentRevision,
            contentMountsSecondaryContent: contentMountsSecondaryContent
        )
    }

    fileprivate struct ContentConfiguration: Equatable {
        let viewportHeight: CGFloat
        let topInset: CGFloat
        let minimumPlayerHeight: CGFloat
        let contentRevision: Int
        let contentMountsSecondaryContent: Bool
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var hostingController: UIHostingController<AnyView>?
        weak var tabSwipeDriver: VideoDetailTabSwipeDriver?
        weak var sheetChrome: VideoDetailNestedSheetChrome?
        fileprivate var contentConfiguration: ContentConfiguration?
        private var tab: VideoDetailContentTab?
        private var onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
        private var onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
        private var appliedScrollAdjustmentToken: Int?
        private var isApplyingScrollAdjustment = false
        private var virtualScrollOffset: CGFloat = 0
        private var lastReportedVirtualScrollOffset: CGFloat?
        private var pendingReportedScroll: (tab: VideoDetailContentTab, offset: CGFloat)?
        private var isReportScheduled = false
        private var hasUserScrolled = false
        private var isUpdatingView = false

        fileprivate func update(
            scrollView: UIScrollView,
            tab: VideoDetailContentTab,
            scrollAdjustment: VideoDetailScrollAdjustment?,
            onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?,
            onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?,
            bottomInset: CGFloat,
            contentConfiguration: ContentConfiguration
        ) {
            isUpdatingView = true
            defer { isUpdatingView = false }
            let tabChanged = self.tab != tab
            self.tab = tab
            self.onScrollOffsetChange = onScrollOffsetChange
            self.onScrollPhaseChange = onScrollPhaseChange
            self.contentConfiguration = contentConfiguration
            if tabChanged {
                lastReportedVirtualScrollOffset = nil
                pendingReportedScroll = nil
            }
            let resolvedBottomInset = max(bottomInset, 0)
            if scrollView.contentInset.bottom != resolvedBottomInset {
                scrollView.contentInset.bottom = resolvedBottomInset
                scrollView.verticalScrollIndicatorInsets.bottom = resolvedBottomInset
            }

            if !scrollView.isTracking && !scrollView.isDecelerating {
                applyVirtualScrollOffset(virtualScrollOffset, to: scrollView)
            }

            guard let scrollAdjustment,
                  scrollAdjustment.tab == tab,
                  appliedScrollAdjustmentToken != scrollAdjustment.token
            else { return }
            appliedScrollAdjustmentToken = scrollAdjustment.token
            applyVirtualScrollOffset(scrollAdjustment.offset, to: scrollView)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard let tab else { return }
            hasUserScrolled = true
            sheetChrome?.handleInnerWillBeginDragging(scrollView)
            onScrollPhaseChange?(tab, .tracking)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingScrollAdjustment, let tab else { return }
            if sheetChrome?.isSyncingInnerScroll == true {
                return
            }

            guard hasUserScrolled else {
                applyVirtualScrollOffset(0, to: scrollView)
                return
            }

            if sheetChrome?.coordinateInnerDidScroll(scrollView) == true {
                virtualScrollOffset = max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
                return
            }

            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY,
                scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height
            )
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            virtualScrollOffset = max(0, clampedOffsetY - minY)

            reportScrollOffset(
                tab: tab,
                offset: virtualScrollOffset,
                immediately: !isUpdatingView && (scrollView.isDragging || scrollView.isDecelerating)
            )
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard let tab else { return }
            if !decelerate {
                sheetChrome?.handleInnerDidEndScroll()
            }
            onScrollPhaseChange?(tab, decelerate ? .decelerating : .idle)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard let tab else { return }
            sheetChrome?.handleInnerDidEndScroll()
            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY,
                scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height
            )
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            applyVirtualScrollOffset(max(0, clampedOffsetY - minY), to: scrollView)
            if hasUserScrolled {
                reportScrollOffset(tab: tab, offset: virtualScrollOffset, immediately: true)
            }
            onScrollPhaseChange?(tab, .idle)
        }

        func alignVirtualScrollOffsetForSwipe(_ offset: CGFloat, in scrollView: UIScrollView) {
            applyVirtualScrollOffset(offset, to: scrollView)
        }

        private func applyVirtualScrollOffset(
            _ offset: CGFloat,
            to scrollView: UIScrollView
        ) {
            let normalizedOffset = max(offset, 0)
            virtualScrollOffset = normalizedOffset
            let contentOffset = normalizedOffset - scrollView.contentInset.top

            guard abs(scrollView.contentOffset.y - contentOffset) > 0.5 else { return }
            isApplyingScrollAdjustment = true
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: contentOffset),
                animated: false
            )
            isApplyingScrollAdjustment = false
        }

        private func reportScrollOffset(
            tab: VideoDetailContentTab,
            offset: CGFloat,
            immediately: Bool = false
        ) {
            guard lastReportedVirtualScrollOffset.map({ abs($0 - offset) > 0.5 }) ?? true else {
                return
            }
            lastReportedVirtualScrollOffset = offset
            if immediately {
                pendingReportedScroll = nil
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    onScrollOffsetChange?(tab, offset)
                }
                return
            }
            pendingReportedScroll = (tab, offset)
            guard !isReportScheduled else { return }
            isReportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isReportScheduled = false
                guard let report = self.pendingReportedScroll
                else { return }
                self.pendingReportedScroll = nil
                guard self.tab == report.tab else { return }
                self.onScrollOffsetChange?(report.tab, report.offset)
            }
        }
    }
}

private struct VideoDetailScrollingTabPage<Content: View>: View {
    let tab: VideoDetailContentTab
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    let summary: AnyView?
    let topInset: CGFloat
    let minimumPlayerHeight: CGFloat
    let bottomInset: CGFloat
    let standardHorizontalInset: CGFloat
    @ViewBuilder let content: (VideoDetailContentTab) -> Content
    @State private var position = ScrollPosition()

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                scrollStack
                .padding(.top, 12)
                .frame(
                    minHeight: minimumScrollableContentHeight(viewportHeight: proxy.size.height),
                    alignment: .top
                )
            }
            .environment(
                \.videoDetailCommentsEmptyStateMinimumHeight,
                topInset > 0 ? max(proxy.size.height - bottomInset, 0) : 0
            )
            .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset)
            .scrollPosition($position)
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
            .scrollIndicators(.hidden)
            .nativeTopScrollEdgeEffect()
            .onScrollGeometryChange(for: CGFloat.self) {
                max(0, $0.contentOffset.y + $0.contentInsets.top)
            } action: { _, offset in
                onScrollOffsetChange?(tab, offset)
            }
            .onScrollPhaseChange { _, phase in
                onScrollPhaseChange?(tab, phase)
            }
            .onChange(of: scrollAdjustment) { _, adjustment in
                guard let adjustment, adjustment.tab == tab else { return }
                position.scrollTo(y: adjustment.offset)
            }
        }
    }

    private func minimumScrollableContentHeight(viewportHeight: CGFloat) -> CGFloat {
        VideoDetailShellLayout.scrollContentMinimumHeight(
            viewportHeight: viewportHeight,
            expandedPlayerHeight: topInset,
            minimumPlayerHeight: minimumPlayerHeight
        )
    }

    @ViewBuilder
    private var scrollStack: some View {
        if topInset > 0, minimumPlayerHeight > 0 {
            LazyVStack(spacing: 12) {
                Color.clear
                    .frame(height: topInset)
                    .accessibilityHidden(true)
                summary
                content(tab)
            }
        } else {
            LazyVStack(spacing: 12) {
                summary
                content(tab)
            }
        }
    }
}

/// Declared by the navigation page for the UIKit shell, rather than its child host.
struct VideoDetailBottomToolbarModifier: ViewModifier {
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.navigationHistoryBackAction) private var navigationHistoryBackAction
    @Environment(\.appThemeTintColor) private var appTintColor
    @State private var usesVerticalRightRail = false
    var isEnabled = true
    let isHidden: Bool
    var isPausedCollapsedToolbarVisible = false
    @Binding var selection: VideoDetailContentTab
    let onOpenDanmakuComposer: (() -> Void)?
    var collapsedToolbarTitleStore: VideoDetailDescriptionRenderStore? = nil
    var collapsedToolbarFallbackTitle: String = ""
    var onResumeFromCollapsedToolbar: (() -> Void)? = nil
    var onExpandFromCollapsedToolbar: (() -> Void)? = nil

    private func resolveUsesVerticalRightRail(proxy: GeometryProxy) -> Bool {
        if AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
            containerSize: proxy.size,
            safeAreaInsets: proxy.safeAreaInsets
        ) {
            return true
        }
        return AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
            for: UIApplication.shared.playbackDetailForegroundKeyWindow
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onGeometryChange(for: Bool.self) { proxy in
                    resolveUsesVerticalRightRail(proxy: proxy)
                } action: { nextValue in
                    usesVerticalRightRail = nextValue
                }
                .toolbar {
                    if isPausedCollapsedToolbarVisible, !isHidden {
                        if let onResumeFromCollapsedToolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button(action: onResumeFromCollapsedToolbar) {
                                    Image(systemName: "play.fill")
                                }
                                .foregroundStyle(appTintColor)
                                .tint(appTintColor)
                                .accessibilityLabel("继续播放")
                                .accessibilityIdentifier("video.detail.collapsedBar.resume")
                            }
                        }
                        ToolbarItem(placement: .principal) {
                            VideoDetailCollapsedToolbarTitleView(
                                store: collapsedToolbarTitleStore,
                                fallbackTitle: collapsedToolbarFallbackTitle
                            )
                        }
                        .sharedBackgroundVisibility(.hidden)
                        if let onExpandFromCollapsedToolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(action: onExpandFromCollapsedToolbar) {
                                    Image(systemName: "chevron.down")
                                }
                                .foregroundStyle(.primary)
                                .tint(.primary)
                                .accessibilityLabel("展开视频")
                                .accessibilityIdentifier("video.detail.collapsedBar.expand")
                            }
                        }
                    }
                    if !isHidden {
                        if let navigationHistory {
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailHistoryBackMenu(history: navigationHistory)
                            }
                        } else if let navigationHistoryBackAction {
                            ToolbarItem(placement: .bottomBar) {
                                Button(action: navigationHistoryBackAction) {
                                    Image(systemName: "chevron.backward")
                                        .frame(width: 38, height: 38)
                                        .contentShape(Circle())
                                }
                                .tint(.primary)
                                .foregroundStyle(.primary)
                                .accessibilityLabel("返回")
                                .accessibilityIdentifier("video.detail.history-back")
                            }
                        }
                        if usesVerticalRightRail {
                            ToolbarSpacer(.flexible, placement: .bottomBar)
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailVerticalToolbarTabButton(
                                    tab: .detail,
                                    isSelected: selection == .detail
                                ) {
                                    selection = .detail
                                }
                            }
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailVerticalToolbarTabButton(
                                    tab: .comments,
                                    isSelected: selection == .comments
                                ) {
                                    selection = .comments
                                }
                            }
                            if let onOpenDanmakuComposer {
                                ToolbarSpacer(.fixed, placement: .bottomBar)
                                ToolbarItem(placement: .bottomBar) {
                                    VideoDetailToolbarDanmakuAction(onOpenDanmaku: onOpenDanmakuComposer)
                                }
                                .sharedBackgroundVisibility(.automatic)
                            }
                        } else if let onOpenDanmakuComposer {
                            ToolbarSpacer(.flexible, placement: .bottomBar)
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailToolbarSegmentedPickerView(
                                    selection: $selection
                                )
                                    .frame(width: VideoDetailToolbarSegmentedPickerView.toolbarWidth)
                            }
                            .sharedBackgroundVisibility(.hidden)
                            ToolbarSpacer(.flexible, placement: .bottomBar)
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailToolbarDanmakuAction(onOpenDanmaku: onOpenDanmakuComposer)
                            }
                            .sharedBackgroundVisibility(.automatic)
                        } else {
                            ToolbarItemGroup(placement: .bottomBar) {
                                Spacer(minLength: 0)
                                VideoDetailToolbarSegmentedPickerView(
                                    selection: $selection
                                )
                                    .frame(width: VideoDetailToolbarSegmentedPickerView.toolbarWidth)
                                Spacer(minLength: 0)
                            }
                            .sharedBackgroundVisibility(.hidden)
                        }
                    }
                }
                .toolbarBackground(.automatic, for: .bottomBar)
                .toolbarVisibility(isHidden ? .hidden : .automatic, for: .bottomBar)
        } else {
            content
        }
    }
}

private struct VideoDetailCollapsedToolbarTitleView: View {
    let store: VideoDetailDescriptionRenderStore?
    let fallbackTitle: String

    var body: some View {
        if let store {
            VideoDetailCollapsedToolbarObservedTitleView(
                store: store,
                fallbackTitle: fallbackTitle
            )
        } else {
            titleText(fallbackTitle)
        }
    }

    @ViewBuilder
    fileprivate static func renderedTitle(_ text: String) -> some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Text(trimmed.isEmpty ? "视频详情" : trimmed)
            .font(.headline)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityIdentifier("video.detail.collapsedBar.title")
    }

    private func titleText(_ text: String) -> some View {
        Self.renderedTitle(text)
    }
}

private struct VideoDetailCollapsedToolbarObservedTitleView: View {
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    let fallbackTitle: String

    var body: some View {
        let resolved = store.titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        VideoDetailCollapsedToolbarTitleView.renderedTitle(
            resolved.isEmpty ? fallbackTitle : resolved
        )
    }
}

private struct VideoDetailHasOuterBottomBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var videoDetailHasOuterBottomBar: Bool {
        get { self[VideoDetailHasOuterBottomBarKey.self] }
        set { self[VideoDetailHasOuterBottomBarKey.self] = newValue }
    }
}
