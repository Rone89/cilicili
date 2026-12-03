import Foundation

struct StablePlayerStartupPreparation {
    let previousPlayer, playbackHandoffSource: PlayerStateViewModel?
    let resumeCandidate: PlaybackResumeCandidate
    let resumeTime: TimeInterval
    let shouldAutoplay: Bool
    let playbackRate: BiliPlaybackRate
}
