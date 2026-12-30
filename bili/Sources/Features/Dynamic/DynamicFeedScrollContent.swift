import SwiftUI

nonisolated enum DynamicFeedLayoutGeometry {
    nonisolated struct Metrics: Equatable, Sendable {
        let horizontalInset, contentWidth: CGFloat
        let columnCount: Int
        let columnSpacing, rowSpacing: CGFloat
    }
    static func resolve(
        containerSize: CGSize, horizontalSizeClass: UserInterfaceSizeClass?, layoutMode: DynamicFeedLayoutMode,
        padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Metrics {
        let usesMultiColumn = layoutMode.usesMultiColumnFeed
        let horizontalInset =
            usesMultiColumn
            ? AdaptiveLayoutPolicy.mediaGridHorizontalInset(
                for: containerSize.width, horizontalSizeClass: horizontalSizeClass, containerHeight: containerSize.height,
                adaptiveEnabled: true)
            : AdaptiveLayoutPolicy.horizontalInset(
                for: containerSize.width, horizontalSizeClass: horizontalSizeClass, containerHeight: containerSize.height,
                adaptiveEnabled: true)
        let columnSpacing = AdaptiveLayoutPolicy.mediaGridColumnSpacing(
            for: containerSize.width, horizontalSizeClass: horizontalSizeClass, containerHeight: containerSize.height,
            isBordered: true, adaptiveEnabled: true)
        let rowSpacing = AdaptiveLayoutPolicy.mediaGridRowSpacing(
            for: containerSize.width, horizontalSizeClass: horizontalSizeClass, containerHeight: containerSize.height,
            isBordered: true, adaptiveEnabled: true)
        let maxWidth =
            usesMultiColumn
            ? AdaptiveLayoutPolicy.multiColumnFeedMaxWidth : AdaptiveLayoutPolicy.readingColumnMaxWidth
        let contentWidth = AdaptiveLayoutPolicy.centeredContentWidth(
            containerWidth: containerSize.width, maxContentWidth: maxWidth, horizontalInset: horizontalInset)
        let columnCount = AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
            containerWidth: containerSize.width, containerHeight: containerSize.height,
            horizontalSizeClass: horizontalSizeClass, horizontalInset: horizontalInset, columnSpacing: columnSpacing,
            padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: userInterfaceIdiom)
        return Metrics(
            horizontalInset: horizontalInset, contentWidth: contentWidth, columnCount: columnCount,
            columnSpacing: columnSpacing, rowSpacing: rowSpacing)
    }
}

struct DynamicInitialFeedContent: View {
    let isLoggedIn: Bool
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var body: some View {
        Group {
            if isLoggedIn { DynamicFeedSkeletonScrollContent(layoutMode: layoutMode) } else { DynamicLoginEmptyState() }
        }.rootFloatingTabBarContentPadding()
            .contentStateCanvasStyle(layoutMode.usesMultiColumnFeed ? .grouped : .standard)
            .background(
                layoutMode.usesMultiColumnFeed ? Color(.systemGroupedBackground) : Color(.systemBackground))
    }
}

struct DynamicFeedScreenContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let topUploaderStripViewModel: DynamicViewModel
    let isLoggedIn: Bool
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var selectedUP: VideoOwner?
    var onChooseUP: (() -> Void)?
    var onFilterByUP: ((VideoOwner) -> Void)? = nil
    var onClearSelectedUP: (() -> Void)? = nil
    var titleState: FeedChromeTitleState?
    var showsTopUploaderStrip = true
    var showsSelectedUPBanner = true
    var embeddedHeader: AnyView? = nil
    var body: some View {
        GeometryReader { proxy in
            let viewport = AdaptiveLayoutPolicy.viewport(for: proxy, kind: .grid)
            let viewportSize = viewport.safeSize
            let trailingChromeClearance = viewport.trailingChromeClearance
            let metrics = DynamicFeedLayoutGeometry.resolve(
                containerSize: viewportSize, horizontalSizeClass: horizontalSizeClass, layoutMode: layoutMode,
                padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
            DynamicFeedScrollContent(
                api: api, viewModel: viewModel, topUploaderStripViewModel: topUploaderStripViewModel,
                isLoggedIn: isLoggedIn, contentWidth: metrics.contentWidth, horizontalInset: metrics.horizontalInset,
                trailingChromeClearance: trailingChromeClearance, layoutMode: layoutMode,
                waterfallColumnCount: metrics.columnCount, gridColumnSpacing: metrics.columnSpacing,
                gridRowSpacing: metrics.rowSpacing, selectedUP: selectedUP, onChooseUP: onChooseUP,
                onFilterByUP: onFilterByUP, onClearSelectedUP: onClearSelectedUP,
                titleState: titleState, showsTopUploaderStrip: showsTopUploaderStrip,
                showsSelectedUPBanner: showsSelectedUPBanner, embeddedHeader: embeddedHeader)
        }.duoCoverFullWidthContainer()
            .contentStateCanvasStyle(layoutMode.usesMultiColumnFeed ? .grouped : .standard)
            .background(
                layoutMode.usesMultiColumnFeed ? Color(.systemGroupedBackground) : Color(.systemBackground))
    }
}

struct DynamicFeedScrollContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var refreshRequestID = 0
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    var topUploaderStripViewModel: DynamicViewModel?
    let isLoggedIn: Bool
    let contentWidth, horizontalInset: CGFloat
    var trailingChromeClearance: CGFloat = 0
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var waterfallColumnCount: Int = 2
    var gridColumnSpacing: CGFloat = AdaptiveLayoutPolicy.compactMediaGridColumnSpacing
    var gridRowSpacing: CGFloat = AdaptiveLayoutPolicy.compactBorderedMediaGridRowSpacing
    var selectedUP: VideoOwner?
    var onChooseUP: (() -> Void)?
    var onFilterByUP: ((VideoOwner) -> Void)? = nil
    var onClearSelectedUP: (() -> Void)? = nil
    var titleState: FeedChromeTitleState?
    var showsTopUploaderStrip = true
    var showsSelectedUPBanner = true
    var embeddedHeader: AnyView? = nil
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                DynamicFeedBodyContent(
                    api: api, viewModel: viewModel, topUploaderStripViewModel: topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: isLoggedIn, contentWidth: contentWidth, layoutMode: layoutMode,
                    waterfallColumnCount: waterfallColumnCount, gridColumnSpacing: gridColumnSpacing,
                    gridRowSpacing: gridRowSpacing, selectedUP: selectedUP, onChooseUP: onChooseUP,
                    onFilterByUP: onFilterByUP, onClearSelectedUP: onClearSelectedUP,
                    showsTopUploaderStrip: showsTopUploaderStrip,
                    showsSelectedUPBanner: showsSelectedUPBanner,
                    embeddedHeader: embeddedHeader
                ).adaptiveCenteredFeedContainer(
                    maxWidth: nil, fixedWidth: contentWidth, horizontalInset: horizontalInset,
                    trailingChromeClearance: trailingChromeClearance
                ).padding(.bottom, 18)
            }.background {
                NativeFeedRefreshControlTrigger(requestID: refreshRequestID, action: refreshFromNativePull).frame(
                    width: 0, height: 0)
            }
        }.modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular)).environment(
            \.dynamicArticleFeedContext, viewModel.feedKind == .article
        ).modifier(
            DynamicFeedScrollRestoration(
                viewModel: viewModel, canRefresh: isLoggedIn && !viewModel.isRefreshing,
                isRefreshing: viewModel.isRefreshing, titleState: titleState, refresh: { refreshRequestID &+= 1 })
        ).contentMargins(.top, 0, for: .scrollContent).scrollBounceBehavior(.always, axes: .vertical)
            .duoCoverFullWidthContainer().defersRemoteImageLoadsDuringFastScroll()
            .contentStateCanvasStyle(layoutMode == .list ? .standard : .grouped)
            .background(
                layoutMode == .list ? Color(.systemBackground) : Color(.systemGroupedBackground)
            ).nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).task(
                id: DynamicFeedLoadIdentity(model: ObjectIdentifier(viewModel), isLoggedIn: isLoggedIn)
            ) {
                if viewModel.feedKind != .all { topUploaderStripViewModel?.loadTopUploaderStripIfNeeded() }
                await viewModel.loadInitial()
            }.refreshable(action: refreshFromNativePull).nativePullRefreshSensitivity().overlay {
                DynamicFeedErrorOverlay(viewModel: viewModel, isLoggedIn: isLoggedIn)
            }.transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
    private func refreshFromNativePull() async {
        guard isLoggedIn, !viewModel.isRefreshing else { return }
        if viewModel.feedKind != .all { topUploaderStripViewModel?.refreshTopUploaderStrip() }
        await viewModel.refresh()
    }
}

private struct DynamicFeedBodyContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    let topUploaderStripViewModel: DynamicViewModel
    let isLoggedIn: Bool
    let contentWidth: CGFloat
    let layoutMode: DynamicFeedLayoutMode
    let waterfallColumnCount: Int
    var gridColumnSpacing: CGFloat = AdaptiveLayoutPolicy.compactMediaGridColumnSpacing
    var gridRowSpacing: CGFloat = AdaptiveLayoutPolicy.compactBorderedMediaGridRowSpacing
    var selectedUP: VideoOwner?
    var onChooseUP: (() -> Void)?
    var onFilterByUP: ((VideoOwner) -> Void)? = nil
    var onClearSelectedUP: (() -> Void)? = nil
    var showsTopUploaderStrip = true
    var showsSelectedUPBanner = true
    var embeddedHeader: AnyView? = nil
    var body: some View {
        // Multi-column layouts (waterfall / uniformGrid) host their own internal LazyVStack / LazyVGrid;
        // wrapping them inside an outer LazyVStack degrades viewport virtualization. Keep a single LazyVStack
        // only for the flat classic list mode.
        if layoutMode.usesMultiColumnFeed {
            VStack(spacing: 0) {
                feedSections
            }
        } else {
            LazyVStack(spacing: 0) {
                feedSections
            }
        }
    }
    @ViewBuilder private var feedSections: some View {
        if let embeddedHeader {
            embeddedHeader
        }
        if showsTopUploaderStrip {
            DynamicFollowedLiveStripSection(
                viewModel: topUploaderStripViewModel, isLoggedIn: isLoggedIn, onFilterByUP: onFilterByUP)
        }
        if showsSelectedUPBanner, let selectedUP, let onChooseUP {
            let isAX = dynamicTypeSize.isAccessibilitySize
            let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            Group {
                if isAX {
                    VStack(alignment: .leading, spacing: 8) {
                        selectedUPLabel(selectedUP)
                        selectedUPActionControls(onChooseUP: onChooseUP)
                    }
                } else {
                    HStack(spacing: 8) {
                        selectedUPLabel(selectedUP)
                        Spacer(minLength: 8)
                        selectedUPActionControls(onChooseUP: onChooseUP)
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, isAX ? 10 : 4).frame(minHeight: 44).background(
                Color(.secondarySystemFill), in: cardShape
            ).overlay {
                cardShape.strokeBorder(
                    Color(.separator).opacity(colorSchemeContrast == .increased ? 0.5 : 0.20),
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5)
            }.padding(.bottom, 10)
        }
        if !isLoggedIn {
            DynamicLoginEmptyState().frame(maxWidth: .infinity).padding(.top, 110)
        } else if viewModel.items.isEmpty && viewModel.state != .loaded {
            DynamicFeedSkeletonContent(
                layoutMode: layoutMode, contentWidth: contentWidth, columnCount: waterfallColumnCount,
                columnSpacing: gridColumnSpacing, rowSpacing: gridRowSpacing)
        } else if viewModel.items.isEmpty {
            DynamicFeedEmptyState(isVideoFeed: viewModel.feedKind == .video, feedKind: viewModel.feedKind).frame(
                maxWidth: .infinity
            ).padding(.top, 110)
            if viewModel.hasMoreItems { DynamicFeedFooter(viewModel: viewModel) }
        } else {
            switch layoutMode {
            case .waterfall:
                DynamicWaterfallFeedView(
                    api: api, viewModel: viewModel, cells: viewModel.cells, contentWidth: contentWidth,
                    columnCount: waterfallColumnCount, columnSpacing: gridColumnSpacing,
                    rowSpacing: gridRowSpacing)
            case .uniformGrid:
                DynamicUniformGridFeedView(
                    api: api, viewModel: viewModel, cells: viewModel.cells, contentWidth: contentWidth,
                    columnCount: waterfallColumnCount, columnSpacing: gridColumnSpacing,
                    rowSpacing: gridRowSpacing)
            case .list:
                DynamicFeedItemsList(
                    api: api, viewModel: viewModel, cells: viewModel.cells, contentWidth: contentWidth)
            }
            DynamicFeedFooter(viewModel: viewModel).padding(.top, 6)
        }
    }
    private func selectedUPLabel(_ owner: VideoOwner) -> some View {
        HStack(spacing: 5) {
            Text("正在查看：").foregroundStyle(.secondary)
            Text(owner.name).fontWeight(.semibold).foregroundStyle(softBadgeTextColor)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        }.font(.subheadline)
    }
    private func selectedUPActionControls(onChooseUP: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Button {
                Haptics.light()
                onChooseUP()
            } label: {
                HStack(spacing: 4) {
                    Text("更换")
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }.font(.footnote.weight(.semibold)).foregroundStyle(.primary).padding(.horizontal, 10)
                    .frame(minHeight: 36).background(Color(.secondarySystemGroupedBackground), in: Capsule())
                    .padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).frame(minHeight: 44).accessibilityLabel("更换 UP 主")
                .accessibilityIdentifier("dynamic.up.change")
            if let onClearSelectedUP {
                Button {
                    Haptics.light()
                    onClearSelectedUP()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                        Text("全部")
                    }.font(.footnote.weight(.semibold)).foregroundStyle(softBadgeTextColor).padding(.horizontal, 10)
                        .frame(minHeight: 36).background(appTintColor.opacity(0.12), in: Capsule())
                        .padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).frame(minHeight: 44).accessibilityLabel("返回全部动态")
                    .accessibilityIdentifier("dynamic.up.clearFilter")
            }
        }
    }
}

private struct DynamicFollowedLiveStripSection: View {
    @ObservedObject var viewModel: DynamicViewModel
    let isLoggedIn: Bool
    var onFilterByUP: ((VideoOwner) -> Void)? = nil
    var body: some View {
        FollowedLiveStrip(
            items: viewModel.topUploaderStripItems,
            isLoading: isLoggedIn && viewModel.isTopUploaderStripLoading,
            onFilterByUP: onFilterByUP)
    }
}

private struct DynamicFeedLoadIdentity: Hashable {
    let model: ObjectIdentifier
    let isLoggedIn: Bool
}

struct DynamicAdaptiveBottomPadding: ViewModifier {
    @Environment(\.usesBottomFloatingTabBar) private var usesBottomFloatingTabBar
    let isRegularWidth: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if isRegularWidth && !usesBottomFloatingTabBar {
            content.safeAreaPadding(.bottom, 20)
        } else {
            content.rootFloatingTabBarContentPadding()
        }
    }
}

// MARK: - Scroll Restoration

struct DynamicFeedScrollRestoration: ViewModifier {
    let viewModel: DynamicViewModel
    let canRefresh: Bool
    var isRefreshing = false
    var titleState: FeedChromeTitleState?
    let refresh: () -> Void
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    @State private var samples = DynamicFeedScrollState()
    func body(content: Content) -> some View {
        content.scrollPosition($position).onScrollGeometryChange(for: DynamicFeedTitleScrollSample.self) { geometry in
            let rawSum = geometry.contentOffset.y + geometry.contentInsets.top
            return DynamicFeedTitleScrollSample.quantized(
                sum: rawSum, insetsTop: geometry.contentInsets.top, tracksTitle: titleState != nil)
        } action: { _, sample in
            if sample.isAtTop {
                samples.update(0, for: viewModel)
            } else if samples.isAtTop(of: viewModel) {
                samples.update(max(1, sample.sum), for: viewModel)
            }
            titleState?.update(scrollSum: sample.sum, insetsTop: sample.insetsTop, isRefreshing: isRefreshing)
        }.onScrollPhaseChange { _, phase, context in
            if phase == .idle || phase == .decelerating {
                let offset = max(0, context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                samples.update(offset, for: viewModel)
            }
        }.onChange(of: ObjectIdentifier(viewModel)) { _, _ in restorePosition() }.onAppear {
            restorePosition()
            viewModel.resumeVisibleDetailPrewarmIfNeeded()
        }
            .onDisappear {
                samples.save()
                viewModel.pauseVisibleDetailPrewarm()
            }.onChange(of: rootTabScrollRequest) { _, request in
                guard request != nil else { return }
                if samples.isAtTop(of: viewModel) {
                    if canRefresh { refresh() }
                } else {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) { position.scrollTo(edge: .top) }
                }
            }
    }
    private func restorePosition() {
        let offset = samples.activate(viewModel)
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { position.scrollTo(y: offset) }
    }
}

@MainActor final class DynamicFeedScrollState {
    private weak var model: DynamicViewModel?
    private var current: CGFloat = 0
    func isAtTop(of source: DynamicViewModel) -> Bool { model === source && current <= 0.5 }
    func activate(_ next: DynamicViewModel) -> CGFloat {
        if model !== next {
            save()
            model = next
            current = next.savedScrollOffset
        }
        return current
    }
    func update(_ offset: CGFloat, for source: DynamicViewModel) { if model === source { current = max(0, offset) } }
    func save() { model?.savedScrollOffset = current }
}

struct DynamicTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    static func quantized(sum: CGFloat, insetsTop: CGFloat) -> Self {
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let quantizedSum: CGFloat
        if sum <= FeedChromeTitleState.fadeDistance + 4 {
            quantizedSum = (sum * 2).rounded() / 2
        } else {
            quantizedSum = (sum / 8).rounded() * 8
        }
        return Self(sum: quantizedSum, insetsTop: clampedInsets)
    }
}

struct DynamicFeedTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    let isAtTop: Bool
    static func quantized(sum: CGFloat, insetsTop: CGFloat, tracksTitle: Bool = true) -> Self {
        let isAtTop = sum <= 0.5
        guard tracksTitle else {
            return Self(sum: isAtTop ? 0 : 1, insetsTop: 0, isAtTop: isAtTop)
        }
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let saturation = FeedChromeTitleState.fadeDistance + 4
        let clampedSum: CGFloat = sum > saturation ? saturation : (sum * 2).rounded() / 2
        return Self(sum: clampedSum, insetsTop: clampedInsets, isAtTop: isAtTop)
    }
}

// MARK: - List, Pagination & Skeletons

struct DynamicFeedItemsList: View {
    let api: BiliAPIClient
    let viewModel: DynamicViewModel
    let cells: [DynamicFeedCellModel]
    let contentWidth: CGFloat
    var body: some View {
        let lastID = cells.last?.id
        let triggerID = DynamicFeedPaginationSentinel.triggerID(in: cells)
        ForEach(cells) { cell in
            VStack(spacing: 0) {
                DynamicFeedCard(item: cell.item, display: cell.display, api: api, contentWidth: contentWidth).frame(
                    maxWidth: .infinity
                ).padding(.vertical, 16)
                    .onAppear { viewModel.recordVisibleVideoCard(cell.item) }
                    .onDisappear { viewModel.recordVideoCardDisappearance(cell.item) }
                    .dynamicLoadMoreTask(if: cell.id == triggerID || cell.id == lastID, id: cell.id)
                { await viewModel.loadMoreIfNeeded(current: cell.item) }
                if cell.id != lastID { Divider().padding(.leading, 66) }
            }
        }
    }
}

enum DynamicFeedPaginationSentinel {
    static func triggerID(in cells: [DynamicFeedCellModel], window: Int = 4) -> String? {
        guard !cells.isEmpty else { return nil }
        return cells[max(0, cells.count - max(1, window))].id
    }
}

struct DynamicFeedFooter: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject var viewModel: DynamicViewModel
    var body: some View {
        if viewModel.state.isLoading {
            InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 10).allowsHitTesting(false)
        } else if case .failed(let message) = viewModel.state {
            Button {
                Haptics.light()
                Task { await viewModel.loadMore() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange).accessibilityHidden(true)
                    Text("更多动态加载失败，点按重试").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .lineLimit(2).multilineTextAlignment(.center)
                    Image(systemName: "arrow.clockwise").font(.caption.weight(.bold)).foregroundStyle(appTintColor)
                        .accessibilityHidden(true)
                }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule()).overlay {
                        Capsule().strokeBorder(
                            Color(.separator).opacity(colorSchemeContrast == .increased ? 0.5 : 0.22),
                            lineWidth: colorSchemeContrast == .increased ? 1 : 0.5)
                    }.contentShape(Capsule())
            }.buttonStyle(.plain).padding(.top, 10).accessibilityLabel("更多动态加载失败，点按重试")
                .accessibilityHint(message).accessibilityIdentifier("dynamic.feed.loadMoreRetry")
                .onAppear { AccessibilityNotification.Announcement("更多动态加载失败，可点按重试").post() }
        } else if viewModel.hasMoreItems {
            Button {
                Haptics.light()
                Task { await viewModel.loadMore() }
            } label: {
                Label("加载更多", systemImage: "chevron.down").font(.subheadline.weight(.semibold)).frame(
                    maxWidth: .infinity, minHeight: 36
                ).foregroundStyle(.primary)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor).frame(minHeight: 44).padding(
                .top, 10)
        } else {
            Text("没有更多动态了").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }
}

struct DynamicFeedSkeletonScrollContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var body: some View {
        GeometryReader { proxy in
            let viewport = AdaptiveLayoutPolicy.viewport(for: proxy, kind: .grid)
            let viewportSize = viewport.safeSize
            let trailingChromeClearance = viewport.trailingChromeClearance
            let metrics = DynamicFeedLayoutGeometry.resolve(
                containerSize: viewportSize, horizontalSizeClass: horizontalSizeClass, layoutMode: layoutMode,
                padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
            ScrollView {
                DynamicFeedSkeletonContent(
                    layoutMode: layoutMode, contentWidth: metrics.contentWidth, columnCount: metrics.columnCount,
                    columnSpacing: metrics.columnSpacing, rowSpacing: metrics.rowSpacing
                ).adaptiveCenteredFeedContainer(
                    maxWidth: nil, fixedWidth: metrics.contentWidth, horizontalInset: metrics.horizontalInset,
                    trailingChromeClearance: trailingChromeClearance)
            }.contentMargins(.top, 0, for: .scrollContent).nativeTopScrollEdgeEffect().duoCoverFullWidthContainer()
        }
    }
}

struct DynamicFeedSkeletonContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    private static let aspectPatterns: [[CGFloat?]] = [
        [0.85, nil, 1.05], [nil, 0.90, 1.20], [1.05, nil, 0.88], [1.20, 0.95, nil],
    ]
    let layoutMode: DynamicFeedLayoutMode
    let contentWidth: CGFloat
    let columnCount: Int
    var columnSpacing: CGFloat = DynamicGridCardMetrics.columnSpacing
    var rowSpacing: CGFloat = DynamicGridCardMetrics.rowSpacing
    private var safeColumns: Int { dynamicTypeSize.isAccessibilitySize ? 1 : max(1, columnCount) }
    private var cardWidth: CGFloat {
        let totalSpacing = columnSpacing * CGFloat(max(safeColumns - 1, 0))
        return max(floor((contentWidth - totalSpacing) / CGFloat(safeColumns)), 120)
    }
    var body: some View {
        switch layoutMode {
        case .list: DynamicFeedSkeletonList()
        case .uniformGrid:
            let columns = Array(
                repeating: GridItem(.fixed(cardWidth), spacing: columnSpacing, alignment: .top),
                count: safeColumns)
            SkeletonLoadingContainer {
                LazyVGrid(columns: columns, alignment: .center, spacing: rowSpacing) {
                    ForEach(0..<(safeColumns * 3), id: \.self) { _ in
                        DynamicGridSkeletonCard(
                            cardWidth: cardWidth,
                            mediaHeight: DynamicGridCardMetrics.mediaHeight(
                                forCardWidth: cardWidth, videoAspectRatio: videoCoverAspectRatio.ratio))
                    }
                }.padding(.top, 8)
            }.allowsHitTesting(false).accessibilityIdentifier("dynamic.skeleton.uniformGrid")
        case .waterfall:
            SkeletonLoadingContainer {
                HStack(alignment: .top, spacing: columnSpacing) {
                    ForEach(0..<safeColumns, id: \.self) { columnIndex in
                        let ratios = Self.aspectPatterns[columnIndex % Self.aspectPatterns.count]
                        LazyVStack(spacing: rowSpacing) {
                            ForEach(0..<ratios.count, id: \.self) { rowIndex in
                                let resolvedRatio = ratios[rowIndex] ?? videoCoverAspectRatio.ratio
                                DynamicGridSkeletonCard(
                                    cardWidth: cardWidth, mediaHeight: (cardWidth / resolvedRatio).rounded())
                            }
                        }.frame(width: cardWidth)
                    }
                }.frame(width: contentWidth, alignment: .top).padding(.top, 8)
            }.allowsHitTesting(false).accessibilityIdentifier("dynamic.skeleton.waterfall")
        }
    }
}

struct DynamicFeedSkeletonList: View {
    var body: some View {
        SkeletonLoadingContainer {
            LazyVStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    DynamicFeedSkeletonCard()
                    if index != 2 { Divider().padding(.leading, 66) }
                }
            }
        }.allowsHitTesting(false)
    }
}

struct DynamicFeedErrorOverlay: View {
    @ObservedObject var viewModel: DynamicViewModel
    let isLoggedIn: Bool
    var body: some View {
        if isLoggedIn, case .failed(let message) = viewModel.state, viewModel.items.isEmpty {
            ErrorStateView(
                title: "动态加载失败", message: message,
                horizontalMargin: AdaptiveLayoutPolicy.compactHorizontalInset
            ) { Task { await viewModel.refresh() } }.background(.background.opacity(0.96))
        }
    }
}

struct DynamicLoginEmptyState: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    var body: some View {
        ContentUnavailableView {
            Label("登录后查看动态", systemImage: "sparkles")
        } description: {
            Text("登录账号后，你关注的 UP 主新动态会显示在这里。")
        } actions: {
            NavigationLink(value: MineOverlayRoute.accountManagement) {
                Label("立即登录", systemImage: "person.crop.circle").padding(.horizontal, 12).frame(minHeight: 36)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor).frame(minHeight: 44)
        }.frame(maxWidth: .infinity).padding(.top, 72)
    }
}

struct DynamicFeedEmptyState: View {
    var isVideoFeed = false
    var feedKind: DynamicFeedKind = .all
    var body: some View {
        let (title, message): (String, String) =
            switch feedKind {
            case .pgc: ("暂无番剧动态", "关注的番剧更新会显示在这里。")
            case .article: ("暂无专栏动态", "关注用户的专栏会显示在这里。")
            case .up: ("该 UP 暂无动态", "可更换 UP 主或下拉刷新。")
            default: isVideoFeed ? ("暂无投稿视频", "关注用户的投稿视频会显示在这里。") : ("暂无动态", "关注 UP 主的新动态会显示在这里，下拉可刷新。")
            }
        EmptyStateView(title: title, systemImage: "sparkles", message: message)
    }
}
