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
            && lhs.doubleColumnSpacing == rhs.doubleColumnSpacing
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
    let doubleColumnSpacing, singleColumnGridSpacing, feedSpacing, feedHorizontalPadding, singleColumnHorizontalPadding:
        CGFloat
    let maxContentWidth: CGFloat?
    let singleColumnFixedCoverSize, doubleColumnFixedCoverSize, borderedSingleColumnCoverSize: CGSize?
    /// Horizontal outer margin aligned with the active feed mode (12pt on compact media grids, 16pt on single-column/standard).
    var effectivePageHorizontalPadding: CGFloat {
        mode.isDoubleColumn ? feedHorizontalPadding : singleColumnHorizontalPadding
    }
    init(
        mode: HomeFeedLayout, containerWidth: CGFloat, viewportHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil, coverAspectRatio: VideoCoverAspectRatio = .defaultValue,
        padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified,
        usesCompactMediaGridInset: Bool = true
    ) {
        self.mode = mode
        self.coverAspectRatio = coverAspectRatio
        self.padGridColumnDensity = padGridColumnDensity
        let standardInset = AdaptiveLayoutPolicy.horizontalInset(
            for: containerWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
            adaptiveEnabled: true)
        let gridInset =
            usesCompactMediaGridInset
            ? AdaptiveLayoutPolicy.mediaGridHorizontalInset(
                for: containerWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
                adaptiveEnabled: true)
            : standardInset
        let isBorderedDouble = mode == .borderedDoubleColumn
        let doubleSpacing = AdaptiveLayoutPolicy.mediaGridColumnSpacing(
            for: containerWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
            isBordered: isBorderedDouble, adaptiveEnabled: true)
        let doubleRowSpacing = AdaptiveLayoutPolicy.mediaGridRowSpacing(
            for: containerWidth, horizontalSizeClass: horizontalSizeClass, containerHeight: viewportHeight,
            isBordered: isBorderedDouble, adaptiveEnabled: true)
        doubleColumnSpacing = doubleSpacing
        let coverHeightRatio = coverAspectRatio.heightToWidthRatio
        let doubleCount = AdaptiveLayoutPolicy.feedGridColumnCount(
            containerWidth: containerWidth, containerHeight: viewportHeight, horizontalSizeClass: horizontalSizeClass,
            horizontalInset: gridInset, columnSpacing: doubleSpacing, adaptiveEnabled: true,
            padGridColumnDensity: padGridColumnDensity, userInterfaceIdiom: userInterfaceIdiom)
        doubleColumns = Array(repeating: GridItem(.flexible(), spacing: doubleSpacing), count: doubleCount)
        singleColumnHorizontalPadding = standardInset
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
        case .doubleColumn, .borderedDoubleColumn:
            feedColumns = doubleColumns
            feedSpacing = doubleRowSpacing
            feedHorizontalPadding = gridInset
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
