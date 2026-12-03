import SwiftUI

struct DynamicFeedSkeletonScrollContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode

    var body: some View {
        GeometryReader { proxy in
            let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
            let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
            let metrics = DynamicFeedLayoutGeometry.resolve(
                containerSize: safeSize,
                horizontalSizeClass: horizontalSizeClass,
                layoutMode: layoutMode
            )

            ScrollView {
                DynamicFeedSkeletonContent(
                    layoutMode: layoutMode,
                    contentWidth: metrics.contentWidth,
                    columnCount: metrics.columnCount
                )
                .adaptiveCenteredFeedContainer(
                    maxWidth: nil,
                    fixedWidth: metrics.contentWidth,
                    horizontalInset: metrics.horizontalInset,
                    trailingChromeClearance: trailingChromeClearance
                )
            }
            .nativeTopScrollEdgeEffect()
        }
    }
}

struct DynamicFeedSkeletonContent: View {
    let layoutMode: DynamicFeedLayoutMode
    let contentWidth: CGFloat
    let columnCount: Int

    var body: some View {
        switch layoutMode {
        case .list:
            DynamicFeedSkeletonList()
        case .uniformGrid:
            DynamicUniformGridSkeletonView(
                contentWidth: contentWidth,
                columnCount: columnCount
            )
        case .waterfall:
            DynamicWaterfallSkeletonView(
                contentWidth: contentWidth,
                columnCount: columnCount
            )
        }
    }
}

private struct DynamicUniformGridSkeletonView: View {
    let contentWidth: CGFloat
    let columnCount: Int

    private let columnSpacing = DynamicGridCardMetrics.columnSpacing

    private var safeColumnCount: Int {
        max(1, columnCount)
    }

    private var cardWidth: CGFloat {
        let totalSpacing = columnSpacing * CGFloat(max(safeColumnCount - 1, 0))
        return max(floor((contentWidth - totalSpacing) / CGFloat(safeColumnCount)), 120)
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(cardWidth), spacing: columnSpacing, alignment: .top),
            count: safeColumnCount
        )
    }

    var body: some View {
        SkeletonLoadingContainer {
            LazyVGrid(columns: gridColumns, alignment: .center, spacing: DynamicGridCardMetrics.rowSpacing) {
                ForEach(0..<(safeColumnCount * 3), id: \.self) { _ in
                    DynamicGridSkeletonCard(
                        cardWidth: cardWidth,
                        mediaHeight: DynamicGridCardMetrics.mediaHeight(forCardWidth: cardWidth)
                    )
                }
            }
            .padding(.top, 8)
        }
        .allowsHitTesting(false)
        .accessibilityIdentifier("dynamic.skeleton.uniformGrid")
    }
}

private struct DynamicWaterfallSkeletonView: View {
    let contentWidth: CGFloat
    let columnCount: Int

    private let columnSpacing = DynamicGridCardMetrics.columnSpacing
    private let rowSpacing = DynamicGridCardMetrics.rowSpacing
    private static let aspectPatterns: [[CGFloat]] = [
        [0.85, 1.35, 1.05],
        [1.30, 0.90, 1.20],
        [1.05, 1.40, 0.88],
        [1.20, 0.95, 1.30],
    ]

    private var safeColumnCount: Int {
        max(1, columnCount)
    }

    private var cardWidth: CGFloat {
        let totalSpacing = columnSpacing * CGFloat(max(safeColumnCount - 1, 0))
        return max(floor((contentWidth - totalSpacing) / CGFloat(safeColumnCount)), 120)
    }

    var body: some View {
        SkeletonLoadingContainer {
            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(0..<safeColumnCount, id: \.self) { columnIndex in
                    let ratios = Self.aspectPatterns[columnIndex % Self.aspectPatterns.count]
                    LazyVStack(spacing: rowSpacing) {
                        ForEach(0..<ratios.count, id: \.self) { rowIndex in
                            DynamicGridSkeletonCard(
                                cardWidth: cardWidth,
                                mediaHeight: (cardWidth / ratios[rowIndex]).rounded()
                            )
                        }
                    }
                    .frame(width: cardWidth)
                }
            }
            .frame(width: contentWidth, alignment: .top)
            .padding(.top, 8)
        }
        .allowsHitTesting(false)
        .accessibilityIdentifier("dynamic.skeleton.waterfall")
    }
}

struct DynamicFeedSkeletonList: View {
    var body: some View {
        SkeletonLoadingContainer {
            LazyVStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    DynamicFeedSkeletonCard()

                    if index != 2 {
                        Divider()
                            .padding(.leading, 46)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct DynamicFeedErrorOverlay: View {
    @ObservedObject var viewModel: DynamicViewModel
    let isLoggedIn: Bool

    var body: some View {
        Group {
            if isLoggedIn,
               case .failed(let message) = viewModel.state,
               viewModel.items.isEmpty {
                ErrorStateView(title: "动态加载失败", message: message) {
                    Task { await viewModel.refresh() }
                }
                .background(.background.opacity(0.96))
            }
        }
    }
}

struct DynamicLoginEmptyState: View {
    var body: some View {
        EmptyStateView(
            title: "暂无动态",
            systemImage: "sparkles",
            message: "登录后会显示你关注 UP 的动态。"
        )
    }
}

struct DynamicFeedEmptyState: View {
    var isVideoFeed = false
    var feedKind: DynamicFeedKind = .all

    private var title: String {
        switch feedKind {
        case .pgc: "暂无番剧动态"
        case .article: "暂无专栏动态"
        case .up: "该 UP 暂无动态"
        default: isVideoFeed ? "暂无投稿视频" : "暂无动态"
        }
    }

    private var message: String {
        switch feedKind {
        case .pgc: "关注的番剧更新会显示在这里。"
        case .article: "关注用户的专栏会显示在这里。"
        case .up: "可更换 UP 主或下拉刷新。"
        default: isVideoFeed ? "关注用户的投稿视频会显示在这里。" : "登录后会显示你关注 UP 的动态。"
        }
    }

    var body: some View {
        EmptyStateView(
            title: title,
            systemImage: "sparkles",
            message: message
        )
    }
}
