import Foundation

extension VideoDetailViewModel {
    func markRelatedVideoNavigation() {
        isAwaitingRelatedVideoReturnPlayback = true
    }

    func resumePlaybackAfterCoveredNavigationIfNeeded() async {
        guard isPlaybackInvalidatedForNavigation || isPlaybackTerminatedForNavigation else { return }
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        navigationState.isPlaybackStopPending = false
        navigationState.hasCompletedNavigationExitTransition = false
        isPlaybackInvalidatedForNavigation = false
        isPlaybackTerminatedForNavigation = false

        if let player = stablePlayerViewModel {
            isAwaitingRelatedVideoReturnPlayback = false
            player.setRelatedVideoReturnPlaybackPrompt(false)
            _ = player.restoreAudioAfterCancelledNavigation()
            clearPendingNavigationResumeState()
            return
        }

        isAwaitingRelatedVideoReturnPlayback = false
        await load()
    }

    private func clearPendingNavigationResumeState() {
        shouldResumePlaybackAfterCancelledNavigation = false
        pendingNavigationResumeTime = nil
        hasPendingNavigationInterruption = false
    }
}
