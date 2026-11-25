import Foundation

extension VideoDetailViewModel {
    func scheduleRelatedLoadIfNeeded() {
        scheduleRelatedLoadAfterPlaybackStartIfNeeded()
    }

    func scheduleRelatedLoadAfterPlaybackStartIfNeeded() {
        // Arm danmaku independently behind its own first-frame gate so it starts in
        // parallel right after first frame instead of waiting for related videos (and
        // also runs on PGC episodes where related videos are skipped).
        scheduleDanmakuLoadIfNeeded()
        guard !detail.isPGCEpisode else { return }
        guard related.isEmpty, !relatedState.isLoading, relatedLoadingTask == nil else { return }
        let loadGeneration = advanceRelatedLoadingGeneration()
        relatedLoadingTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.clearRelatedLoadingTaskIfCurrent(generation: loadGeneration)
            }
            if self.libraryStore.videoDetailAutoplayEnabled {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true),
                      !Task.isCancelled,
                      !self.isPlaybackInvalidatedForNavigation,
                      self.relatedLoadingGeneration == loadGeneration
                else { return }
                if case .firstFrame = release, self.playbackAdaptationProfile.shouldThrottleBackgroundPreload {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard !Task.isCancelled,
                          !self.isPlaybackInvalidatedForNavigation,
                          self.relatedLoadingGeneration == loadGeneration
                    else { return }
                }
            }
            guard !Task.isCancelled,
                  !self.isPlaybackInvalidatedForNavigation,
                  self.relatedLoadingGeneration == loadGeneration
            else { return }
            await self.loadRelated()
            guard !Task.isCancelled,
                  !self.isPlaybackInvalidatedForNavigation,
                  self.relatedLoadingGeneration == loadGeneration
            else { return }
            if self.danmakuItems.isEmpty,
               self.danmakuStartupLoadTask == nil,
               self.danmakuSegmentTasks.isEmpty {
                self.scheduleDanmakuLoadIfNeeded()
            }
        }
    }
}
