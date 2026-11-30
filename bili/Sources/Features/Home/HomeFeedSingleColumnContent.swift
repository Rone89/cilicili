import SwiftUI

struct HomeFeedSingleColumnContent: View {
    let metrics: HomeFeedLayoutMetrics
    let cells: [HomeVideoCellModel]
    let lastSeenMarkerIndex: Int?
    let isLoadingMore: Bool
    let actions: HomeFeedContentActions

    private var loadMoreTriggerCellID: String? {
        cells.last?.id
    }

    private var visibleLastSeenMarkerIndex: Int? {
        guard let lastSeenMarkerIndex,
              lastSeenMarkerIndex > 0,
              lastSeenMarkerIndex < cells.count
        else { return nil }
        return lastSeenMarkerIndex
    }

    var body: some View {
        Group {
            if metrics.singleColumnColumns.count > 1 {
                if let markerIndex = visibleLastSeenMarkerIndex,
                   let splitOffset = cells.firstIndex(where: { $0.index == markerIndex }) {
                    let beforeCells = Array(cells.prefix(splitOffset))
                    let afterCells = Array(cells.dropFirst(splitOffset))
                    LazyVStack(spacing: metrics.singleColumnGridSpacing) {
                        if !beforeCells.isEmpty {
                            singleColumnGrid(cells: beforeCells, includesLoadingMore: false)
                        }

                        HomeFeedLastSeenMarkerCard(
                            metrics: metrics,
                            action: actions.onRefreshFromLastSeenMarker
                        )

                        if !afterCells.isEmpty || isLoadingMore {
                            singleColumnGrid(cells: afterCells, includesLoadingMore: isLoadingMore)
                        }
                    }
                } else {
                    singleColumnGrid(cells: cells, includesLoadingMore: isLoadingMore)
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(cells) { cell in
                        if visibleLastSeenMarkerIndex == cell.index {
                            HomeFeedLastSeenMarkerCard(
                                metrics: metrics,
                                action: actions.onRefreshFromLastSeenMarker
                            )
                            .padding(.vertical, metrics.mode == .borderedSingleColumn ? 6 : 8)
                        }

                        HomeFeedSingleColumnCard(
                            metrics: metrics,
                            cell: cell,
                            isFirstCell: cell.id == cells.first?.id,
                            loadMoreTriggerCellID: loadMoreTriggerCellID,
                            actions: actions
                        )
                        .equatable()
                    }

                    if isLoadingMore {
                        InlineLoadingStateView(title: "正在加载更多")
                            .padding(.vertical, 8)
                    }
                }
            }
        }
        .frame(maxWidth: metrics.maxContentWidth ?? .infinity)
        .padding(.horizontal, metrics.singleColumnHorizontalPadding)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 0)
        .padding(.bottom, 18)
    }

    private func singleColumnGrid(
        cells gridCells: [HomeVideoCellModel],
        includesLoadingMore: Bool
    ) -> some View {
        LazyVGrid(
            columns: metrics.singleColumnColumns,
            alignment: .leading,
            spacing: metrics.singleColumnGridSpacing
        ) {
            ForEach(gridCells) { cell in
                HomeFeedSingleColumnCard(
                    metrics: metrics,
                    cell: cell,
                    isFirstCell: cell.id == cells.first?.id,
                    loadMoreTriggerCellID: loadMoreTriggerCellID,
                    actions: actions
                )
                .equatable()
            }

            if includesLoadingMore {
                InlineLoadingStateView(title: "正在加载更多")
                    .padding(.vertical, 8)
                    .gridCellColumns(metrics.singleColumnColumns.count)
            }
        }
    }
}
