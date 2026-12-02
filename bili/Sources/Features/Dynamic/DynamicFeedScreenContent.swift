import SwiftUI

nonisolated enum DynamicFeedLayoutGeometry {
    nonisolated struct Metrics: Equatable, Sendable {
        let horizontalInset: CGFloat
        let contentWidth: CGFloat
        let columnCount: Int
    }

    static func resolve(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        layoutMode: DynamicFeedLayoutMode
    ) -> Metrics {
        let horizontalInset = AdaptiveLayoutPolicy.horizontalInset(
            for: containerSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: containerSize.height,
            adaptiveEnabled: true
        )
        let contentWidth: CGFloat = {
            if layoutMode.usesMultiColumnFeed {
                return AdaptiveLayoutPolicy.centeredContentWidth(
                    containerWidth: containerSize.width,
                    maxContentWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                    horizontalInset: horizontalInset
                )
            }
            return AdaptiveLayoutPolicy.centeredContentWidth(
                containerWidth: containerSize.width,
                maxContentWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth,
                horizontalInset: horizontalInset
            )
        }()
        let columnCount = AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
            containerWidth: containerSize.width,
            containerHeight: containerSize.height,
            horizontalSizeClass: horizontalSizeClass,
            horizontalInset: horizontalInset,
            columnSpacing: 12
        )
        return Metrics(
            horizontalInset: horizontalInset,
            contentWidth: contentWidth,
            columnCount: columnCount
        )
    }
}

struct DynamicInitialFeedContent: View {
    let isLoggedIn: Bool
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode

    var body: some View {
        Group {
            if isLoggedIn {
                DynamicFeedSkeletonScrollContent(layoutMode: layoutMode)
            } else {
                DynamicLoginEmptyState()
            }
        }
        .rootFloatingTabBarContentPadding()
        .background(Color(.systemBackground))
    }
}

struct DynamicFeedScreenContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let api: BiliAPIClient
    @ObservedObject var viewModel: DynamicViewModel
    let topUploaderStripViewModel: DynamicViewModel
    let isLoggedIn: Bool
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var selectedUP: VideoOwner? = nil
    var onChooseUP: (() -> Void)? = nil
    var titleState: FeedChromeTitleState? = nil

    var body: some View {
        GeometryReader { proxy in
            let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
            let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
            let metrics = DynamicFeedLayoutGeometry.resolve(
                containerSize: safeSize,
                horizontalSizeClass: horizontalSizeClass,
                layoutMode: layoutMode
            )

            DynamicFeedScrollContent(
                api: api,
                viewModel: viewModel,
                topUploaderStripViewModel: topUploaderStripViewModel,
                isLoggedIn: isLoggedIn,
                contentWidth: metrics.contentWidth,
                horizontalInset: metrics.horizontalInset,
                trailingChromeClearance: trailingChromeClearance,
                layoutMode: layoutMode,
                waterfallColumnCount: metrics.columnCount,
                selectedUP: selectedUP, onChooseUP: onChooseUP,
                titleState: titleState
            )
        }
        .background(Color(.systemBackground))
    }
}
