import Combine
import SwiftUI
import UIKit

extension HomeFeedLayout {
    var homeFeedBackground: Color {
        switch self {
        case .borderedSingleColumn, .borderedDoubleColumn: Color(.systemGroupedBackground)
        case .singleColumn, .doubleColumn: Color(.systemBackground)
        }
    }
}

struct HomeFeedViewportState: Equatable {
    private(set) var feedContainerWidth: CGFloat = 0
    private(set) var viewportHeight: CGFloat = 0
    var currentPullRefreshDistance: CGFloat = 0
    mutating func updateFeedContainerWidth(_ width: CGFloat) {
        let rounded = width.rounded(.down)
        if abs(rounded - feedContainerWidth) > 0.5 { feedContainerWidth = rounded }
    }
    mutating func updateViewportHeight(_ height: CGFloat) -> CGFloat? {
        let rounded = height.rounded(.down)
        guard rounded > 0, abs(rounded - viewportHeight) > 0.5 else { return nil }
        viewportHeight = rounded
        return rounded
    }
    func layoutMetrics(
        for mode: HomeFeedLayout, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        coverAspectRatio: VideoCoverAspectRatio = .defaultValue,
        padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> HomeFeedLayoutMetrics {
        HomeFeedLayoutMetrics(
            mode: mode, containerWidth: feedContainerWidth, viewportHeight: viewportHeight > 0 ? viewportHeight : 900,
            horizontalSizeClass: horizontalSizeClass, coverAspectRatio: coverAspectRatio,
            padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: userInterfaceIdiom)
    }
}

struct HomeFeedLayoutMetrics: Equatable {
    static func == (lhs: HomeFeedLayoutMetrics, rhs: HomeFeedLayoutMetrics) -> Bool {
        lhs.mode == rhs.mode && lhs.coverAspectRatio == rhs.coverAspectRatio
            && lhs.padGridColumnDensity == rhs.padGridColumnDensity
            && lhs.doubleColumns.count == rhs.doubleColumns.count
            && lhs.singleColumnColumns.count == rhs.singleColumnColumns.count
            && lhs.singleColumnGridSpacing == rhs.singleColumnGridSpacing && lhs.feedSpacing == rhs.feedSpacing
            && lhs.feedHorizontalPadding == rhs.feedHorizontalPadding
            && lhs.singleColumnHorizontalPadding == rhs.singleColumnHorizontalPadding
            && lhs.maxContentWidth == rhs.maxContentWidth
            && lhs.singleColumnFixedCoverSize == rhs.singleColumnFixedCoverSize
            && lhs.doubleColumnFixedCoverSize == rhs.doubleColumnFixedCoverSize
            && lhs.borderedSingleColumnCoverSize == rhs.borderedSingleColumnCoverSize
    }
    let mode: HomeFeedLayout
    let coverAspectRatio: VideoCoverAspectRatio
    let padGridColumnDensity: PadGridColumnDensity
    let doubleColumns, feedColumns, singleColumnColumns: [GridItem]
    let singleColumnGridSpacing, feedSpacing, feedHorizontalPadding, singleColumnHorizontalPadding: CGFloat
    let maxContentWidth: CGFloat?
    let singleColumnFixedCoverSize, doubleColumnFixedCoverSize, borderedSingleColumnCoverSize: CGSize?
    init(
        mode: HomeFeedLayout, containerWidth: CGFloat, viewportHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil, coverAspectRatio: VideoCoverAspectRatio = .defaultValue,
        padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) {
        self.mode = mode
        self.coverAspectRatio = coverAspectRatio
        self.padGridColumnDensity = padGridColumnDensity
        let effectiveInset = AdaptiveLayoutPolicy.horizontalInset(
            for: containerWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
            adaptiveEnabled: true)
        let doubleSpacing: CGFloat = mode == .borderedDoubleColumn ? 12 : 14
        let coverHeightRatio = coverAspectRatio.heightToWidthRatio
        let doubleCount = AdaptiveLayoutPolicy.feedGridColumnCount(
            containerWidth: containerWidth, containerHeight: viewportHeight, horizontalSizeClass: horizontalSizeClass,
            horizontalInset: effectiveInset, columnSpacing: doubleSpacing, adaptiveEnabled: true,
            padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: userInterfaceIdiom)
        doubleColumns = Array(repeating: GridItem(.flexible(), spacing: doubleSpacing), count: doubleCount)
        singleColumnHorizontalPadding = effectiveInset
        let tier = AdaptiveLayoutPolicy.widthTier(
            containerSize: CGSize(width: containerWidth, height: viewportHeight),
            horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true)
        let singleCount: Int =
            switch mode {
            case .borderedSingleColumn:
                AdaptiveLayoutPolicy.listCardColumnCount(
                    containerWidth: containerWidth, containerHeight: viewportHeight,
                    horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true,
                    userInterfaceIdiom: userInterfaceIdiom)
            case .singleColumn: (containerWidth >= 920 && tier >= .expanded) ? 2 : 1
            case .doubleColumn, .borderedDoubleColumn: 1
            }
        let singleSpacing: CGFloat = mode == .borderedSingleColumn ? 12 : 18
        singleColumnGridSpacing = singleSpacing
        singleColumnColumns = Array(repeating: GridItem(.flexible(), spacing: singleSpacing), count: singleCount)
        if tier != .compact {
            switch mode {
            case .doubleColumn, .borderedDoubleColumn: maxContentWidth = AdaptiveLayoutPolicy.multiColumnFeedMaxWidth
            case .borderedSingleColumn: maxContentWidth = AdaptiveLayoutPolicy.searchResultsMaxWidth
            case .singleColumn: maxContentWidth = singleCount > 1 ? 1120 : AdaptiveLayoutPolicy.singleColumnFeedMaxWidth
            }
        } else {
            maxContentWidth = nil
        }
        switch mode {
        case .singleColumn, .borderedSingleColumn:
            feedColumns = [GridItem(.flexible(minimum: 0), spacing: 0)]
            feedSpacing = 0
            feedHorizontalPadding = 0
        case .doubleColumn:
            feedColumns = doubleColumns
            feedSpacing = 22
            feedHorizontalPadding = effectiveInset
        case .borderedDoubleColumn:
            feedColumns = doubleColumns
            feedSpacing = 18
            feedHorizontalPadding = effectiveInset
        }
        let effectiveWidth = maxContentWidth.map { min(containerWidth, $0) } ?? containerWidth
        let singleWidth =
            singleCount > 1
            ? (effectiveWidth - singleColumnHorizontalPadding * 2 - singleSpacing * CGFloat(singleCount - 1))
                / CGFloat(singleCount) : effectiveWidth - singleColumnHorizontalPadding * 2
        singleColumnFixedCoverSize =
            singleWidth > 0 ? CGSize(width: singleWidth, height: singleWidth * coverHeightRatio) : nil
        borderedSingleColumnCoverSize = singleWidth > 0 ? coverAspectRatio.compactRowCoverSize : nil
        let doubleWidth =
            (effectiveWidth - feedHorizontalPadding * 2 - doubleSpacing * CGFloat(max(doubleCount - 1, 0)))
            / CGFloat(max(doubleCount, 1))
        doubleColumnFixedCoverSize =
            doubleWidth > 0 ? CGSize(width: doubleWidth, height: doubleWidth * coverHeightRatio) : nil
    }
}

@MainActor final class HomeNativeRefreshActionStore { var action: RefreshAction? }

@MainActor final class HomeFeedScrollActions: ObservableObject {
    @Published private(set) var topScrollRequestID = 0
    @Published private(set) var programmaticRefreshRequestID = 0
    private(set) var topScrollRequestIsAnimated = true
    func requestScrollToTop(animated: Bool = true) {
        topScrollRequestIsAnimated = animated
        topScrollRequestID &+= 1
    }
    func requestProgrammaticRefresh() { programmaticRefreshRequestID &+= 1 }
}

private enum HomeFeedScrollAnchor { static let top = "home-feed-top" }

enum HomeNativeRefreshLayout {
    static let revealDistance: CGFloat = 44
    static func targetOffsetY(restingTopOffsetY: CGFloat) -> CGFloat { restingTopOffsetY - revealDistance }
}

struct HomeTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    let isAtTop: Bool
    static func quantized(sum: CGFloat, insetsTop: CGFloat) -> Self {
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let isAtTop = sum <= 0.5
        let clampedSum: CGFloat
        if sum > FeedChromeTitleState.fadeDistance + 4 {
            clampedSum = FeedChromeTitleState.fadeDistance + 4
        } else {
            clampedSum = (sum * 2).rounded() / 2
        }
        return Self(sum: clampedSum, insetsTop: clampedInsets, isAtTop: isAtTop)
    }
}

nonisolated private struct HomeFeedViewportGeometry: Equatable, Sendable {
    let safeWidth, viewportHeight, trailingChromeClearance: CGFloat
}

nonisolated enum HomeFeedEmptyStatePresentation: Equatable {
    case content
    case empty
    case failed(String)
    static func resolve(videoCount: Int, state: LoadingState) -> Self {
        guard videoCount == 0 else { return .content }
        switch state {
        case .idle, .loading: return .content
        case .failed(let message): return .failed(message)
        case .loaded: return .empty
        }
    }
}

struct HomeFeedScrollView<FeedContent: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.rootTabScrollRequest) private var rootTabScrollRequest
    @Environment(\.feedChromeTitleState) private var chromeTitleState
    @State private var isAtTop = false
    @State private var trailingChromeClearance: CGFloat = 0
    @ObservedObject var viewModel: HomeViewModel
    @Binding var viewportState: HomeFeedViewportState
    @ObservedObject var scrollActions: HomeFeedScrollActions
    let nativeRefreshActionStore: HomeNativeRefreshActionStore
    let layout: HomeFeedLayout
    @ViewBuilder let feedContent: () -> FeedContent
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        if viewModel.mode == .recommend { feedStateContent } else { feedStateContent }
                    }.clipped().padding(.bottom, 18)
                }.padding(.top, 6).padding(.trailing, trailingChromeClearance).id(HomeFeedScrollAnchor.top).background {
                    NativeFeedRefreshControlTrigger(
                        requestID: scrollActions.programmaticRefreshRequestID, action: viewModel.refreshFromUserPull
                    ).frame(width: 0, height: 0)
                }.background { HomeNativeRefreshActionReader(store: nativeRefreshActionStore) }.background {
                    HomeScrollsToTopBehavior(isEnabled: true).frame(width: 0, height: 0)
                }
            }.modifier(HomeFeedBottomSafeAreaPadding(isRegularWidth: horizontalSizeClass == .regular)).contentMargins(
                .top, 0, for: .scrollContent
            ).onGeometryChange(for: HomeFeedViewportGeometry.self) { proxy in
                let viewportSize = AdaptiveLayoutPolicy.gridViewportSize(for: proxy)
                return HomeFeedViewportGeometry(
                    safeWidth: viewportSize.width, viewportHeight: viewportSize.height,
                    trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy))
            } action: { geometry in
                var next = viewportState
                next.updateFeedContainerWidth(geometry.safeWidth)
                _ = next.updateViewportHeight(geometry.viewportHeight)
                if next != viewportState { viewportState = next }
                if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                    trailingChromeClearance = geometry.trailingChromeClearance
                }
            }.refreshable(action: viewModel.refreshFromUserPull).onScrollGeometryChange(for: HomeTitleScrollSample.self)
            { geometry in
                let sum = geometry.contentOffset.y + geometry.contentInsets.top
                return HomeTitleScrollSample.quantized(sum: sum, insetsTop: geometry.contentInsets.top)
            } action: { _, sample in
                if isAtTop != sample.isAtTop { isAtTop = sample.isAtTop }
                if sample.sum > 24 { viewModel.markColdStartScrollInteractionIfNeeded() }
                chromeTitleState?.update(
                    scrollSum: sample.sum, insetsTop: sample.insetsTop,
                    isRefreshing: viewModel.isRefreshing || viewModel.isUserRefreshing)
            }.onChange(of: rootTabScrollRequest) { _, request in
                guard request != nil else { return }
                if isAtTop {
                    if !viewModel.isRefreshing, !viewModel.isUserRefreshing {
                        scrollActions.requestProgrammaticRefresh()
                    }
                } else {
                    scrollActions.requestScrollToTop()
                }
            }.scrollBounceBehavior(.always, axes: .vertical).duoCoverFullWidthContainer().defersRemoteImageLoadsDuringFastScroll().background(
                layout.homeFeedBackground
            ).nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).animation(
                reduceMotion ? nil : .smooth(duration: 0.24), value: layout
            ).overlay {
                if case .failed(let message) = emptyStatePresentation {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button {
                            Haptics.light()
                            Task { await viewModel.refresh() }
                        } label: {
                            Label("重新加载", systemImage: "arrow.clockwise").padding(.horizontal, 12).frame(minHeight: 36)
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
                            .frame(minHeight: 44)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 24)
                }
            }.onChange(of: scrollActions.topScrollRequestID) { _, _ in
                chromeTitleState?.reset()
                if reduceMotion || !scrollActions.topScrollRequestIsAnimated {
                    proxy.scrollTo(HomeFeedScrollAnchor.top, anchor: .top)
                } else {
                    withAnimation(.smooth(duration: 0.34)) { proxy.scrollTo(HomeFeedScrollAnchor.top, anchor: .top) }
                }
            }.transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
        }
    }
    private var emptyStatePresentation: HomeFeedEmptyStatePresentation {
        HomeFeedEmptyStatePresentation.resolve(videoCount: viewModel.videos.count, state: viewModel.state)
    }
    @ViewBuilder private var feedStateContent: some View {
        VStack(spacing: 6) {
            switch emptyStatePresentation {
            case .content:
                feedContent()
            case .empty:
                ContentUnavailableView {
                    Label("暂无内容", systemImage: "play.rectangle")
                } description: {
                    Text("下拉刷新或切换频道再试。")
                } actions: {
                    Button {
                        Haptics.light()
                        Task { await viewModel.refresh() }
                    } label: {
                        Label("重新加载", systemImage: "arrow.clockwise").padding(.horizontal, 12).frame(minHeight: 36)
                    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
                        .frame(minHeight: 44)
                }.frame(maxWidth: .infinity).padding(.top, 96)
            case .failed:
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
    }
}

private struct HomeScrollsToTopBehavior: UIViewRepresentable {
    let isEnabled: Bool
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async { [weak view] in view?.enclosingScrollView?.scrollsToTop = isEnabled }
    }
    static func dismantleUIView(_ view: UIView, coordinator: ()) { view.enclosingScrollView?.scrollsToTop = true }
}

private struct HomeNativeRefreshActionReader: View {
    @Environment(\.refresh) private var refreshAction
    let store: HomeNativeRefreshActionStore
    var body: some View {
        Color.clear.frame(width: 0, height: 0).task { store.action = refreshAction }.onDisappear { store.action = nil }
    }
}

struct NativeFeedRefreshControlTrigger: UIViewRepresentable {
    let requestID: Int
    let action: @MainActor () async -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(requestID: requestID, sourceView: view, action: action)
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.cancel() }
    @MainActor final class Coordinator {
        private var lastRequestID = 0
        private var refreshTask: Task<Void, Never>?
        func update(requestID: Int, sourceView: UIView, action: @escaping @MainActor () async -> Void) {
            guard requestID != lastRequestID else { return }
            lastRequestID = requestID
            guard requestID > 0, refreshTask == nil else { return }
            refreshTask = Task { @MainActor [weak self, weak sourceView] in
                defer { self?.refreshTask = nil }
                guard let sourceView, let scrollView = await self?.findScrollView(from: sourceView),
                    let refreshControl = scrollView.refreshControl, !refreshControl.isRefreshing
                else { return }
                let restingTopOffsetY = -scrollView.adjustedContentInset.top
                refreshControl.beginRefreshing()
                scrollView.layoutIfNeeded()
                let targetOffset = CGPoint(
                    x: scrollView.contentOffset.x,
                    y: HomeNativeRefreshLayout.targetOffsetY(restingTopOffsetY: restingTopOffsetY))
                scrollView.setContentOffset(targetOffset, animated: true)
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else {
                    refreshControl.endRefreshing()
                    return
                }
                await action()
                refreshControl.endRefreshing()
            }
        }
        func cancel() {
            refreshTask?.cancel()
            refreshTask = nil
        }
        private func findScrollView(from sourceView: UIView) async -> UIScrollView? {
            for _ in 0..<8 {
                if let scrollView = sourceView.enclosingScrollView { return scrollView }
                try? await Task.sleep(for: .milliseconds(40))
            }
            return nil
        }
    }
}

private struct HomeFeedBottomSafeAreaPadding: ViewModifier {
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

extension UIView {
    fileprivate var enclosingScrollView: UIScrollView? {
        var current = superview
        while let view = current {
            if let scrollView = view as? UIScrollView { return scrollView }
            current = view.superview
        }
        return nil
    }
}
