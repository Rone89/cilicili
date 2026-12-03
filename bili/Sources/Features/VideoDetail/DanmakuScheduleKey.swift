import Foundation

struct DanmakuScheduleKey: Equatable {
    let cid, segmentIndex: Int
    let includesPreviousSegment: Bool
}
