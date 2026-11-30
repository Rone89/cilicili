import SwiftUI

struct HomeFeedSingleColumnCard: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let cell: HomeVideoCellModel
    let isFirstCell: Bool
    let loadMoreTriggerCellID: String?
    let actions: HomeFeedContentActions

    static func == (lhs: HomeFeedSingleColumnCard, rhs: HomeFeedSingleColumnCard) -> Bool {
        lhs.metrics == rhs.metrics
            && lhs.cell == rhs.cell
            && lhs.isFirstCell == rhs.isFirstCell
            && (lhs.cell.id == lhs.loadMoreTriggerCellID) == (rhs.cell.id == rhs.loadMoreTriggerCellID)
            && lhs.actions.recommendationFeedback?.isBusy == rhs.actions.recommendationFeedback?.isBusy
    }

    var body: some View {
        HomeFeedVideoCardButton(
            metrics: metrics,
            video: cell.video,
            display: cell.display,
            actions: actions
        )
        .padding(.top, metrics.mode == .borderedSingleColumn ? 6 : (isFirstCell ? 0 : 9))
        .padding(.bottom, metrics.mode == .borderedSingleColumn ? 6 : 14)
        .homeFeedCardLifecycle(
            cell: cell,
            loadMoreTriggerCellID: loadMoreTriggerCellID,
            actions: actions
        )
    }
}
