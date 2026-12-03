import Foundation

struct PlaybackResumeCandidate {
    let time: TimeInterval
    let sourceTitle, reason: String
    let cid: Int?
}
