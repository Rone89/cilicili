import SwiftUI

/// Button style affects appearance only; both styles distribute all 5 action columns evenly across `contentWidth`.
struct VideoDetailActionStripLayout {
    let contentWidth: CGFloat

    private var evenSpacing: CGFloat {
        max(contentWidth - columnWidth * 5, 0) / 4
    }

    var avatarActionSpacing: CGFloat { evenSpacing }
    var actionSpacing: CGFloat { evenSpacing }
    var contentGroupWidth: CGFloat {
        columnWidth * 5 + avatarActionSpacing + actionSpacing * 3
    }
    var rowHeight: CGFloat { VideoDetailActionStrip.Metrics.rowHeight }
    var actionLabelSide: CGFloat { VideoDetailActionStrip.Metrics.actionLabelSide }
    var avatarImageSide: CGFloat { VideoDetailActionStrip.Metrics.avatarImageSide }
    var columnWidth: CGFloat { min(rowHeight, max(contentWidth / 5, 1)) }
    var avatarColumnWidth: CGFloat { columnWidth }
}
