import SwiftUI

struct HomeFeedDoubleColumnCard: View, Equatable {
    let metrics: HomeFeedLayoutMetrics
    let cell: HomeVideoCellModel
    let loadMoreTriggerCellID: String?
    let actions: HomeFeedContentActions

    static func == (lhs: HomeFeedDoubleColumnCard, rhs: HomeFeedDoubleColumnCard) -> Bool {
        lhs.metrics == rhs.metrics
            && lhs.cell == rhs.cell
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
        .homeFeedCardLifecycle(
            cell: cell,
            loadMoreTriggerCellID: loadMoreTriggerCellID,
            actions: actions
        )
    }
}
