import Foundation

extension VideoDetailViewModel {
    @discardableResult
    func applyCachedRelatedVideosIfAvailable(bvid: String) async -> Bool {
        guard let cached = await VideoPreloadCenter.shared.cachedRelatedVideos(
            for: bvid,
            limit: nil
        ) else {
            return false
        }
        guard !Task.isCancelled,
              !isPlaybackInvalidatedForNavigation,
              detail.bvid == bvid
        else { return false }

        let filtered = filteredRelatedRecommendations(from: cached)
        guard !filtered.isEmpty else { return false }

        related = filtered
        relatedState = .loaded
        relatedElapsedMilliseconds = 0
        lastRelatedLoadTimedOut = false
        prefetchRelatedArtwork(filtered)
        scheduleRelatedPlaybackPreloadIfAppropriate(for: filtered)

        guard filtered.count < Self.minimumExpandedRelatedCount else {
            await refreshRelatedInBackgroundIfNeeded()
            return true
        }

        relatedState = .loading
        return false
    }
}
