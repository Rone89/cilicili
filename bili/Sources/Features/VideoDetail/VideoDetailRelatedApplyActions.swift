import UIKit

nonisolated enum VideoDetailRelatedSelectionPolicy {
    static func selectRecommendations(
        from videos: [VideoItem],
        currentBVID: String,
        watchedBVIDs: Set<String>,
        filterConfiguration: VideoRecommendationFilterConfiguration,
        limit: Int
    ) -> [VideoItem] {
        guard limit > 0 else { return [] }
        let normalizedCurrent = currentBVID.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let deduplicated = videos.filter { video in
            let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bvid.isEmpty, bvid != normalizedCurrent else { return false }
            return seen.insert(bvid).inserted
        }
        let ruleFiltered = VideoRecommendationFilter.filtered(
            deduplicated,
            configuration: filterConfiguration,
            context: .related
        )
        guard !watchedBVIDs.isEmpty else {
            return Array(ruleFiltered.prefix(limit))
        }
        var unwatched: [VideoItem] = []
        var watched: [VideoItem] = []
        unwatched.reserveCapacity(min(ruleFiltered.count, limit))
        for video in ruleFiltered {
            let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
            if watchedBVIDs.contains(bvid) {
                watched.append(video)
            } else {
                unwatched.append(video)
            }
        }
        if !unwatched.isEmpty {
            return Array(unwatched.prefix(limit))
        }
        return Array(watched.prefix(limit))
    }
}

extension VideoDetailViewModel {
    func filteredRelatedRecommendations(from videos: [VideoItem]) -> [VideoItem] {
        let watchedBVIDs: Set<String> = detail.isPGCEpisode
            ? []
            : libraryStore.watchedVideoBVIDs().union(autoPlayRelatedVisitedKeys)
        return VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: videos,
            currentBVID: detail.bvid,
            watchedBVIDs: watchedBVIDs,
            filterConfiguration: libraryStore.videoRecommendationFilterConfiguration,
            limit: Self.relatedRecommendationsLimit
        )
    }

    func applyLoadedRelatedVideos(_ videos: [VideoItem]) {
        let filtered = filteredRelatedRecommendations(from: videos)
        guard !filtered.isEmpty || related.isEmpty else { return }
        related = filtered
        lastRelatedLoadTimedOut = false
        relatedState = filtered.isEmpty ? .failed("暂无相关推荐") : .loaded
        if !filtered.isEmpty {
            prefetchRelatedArtwork(filtered)
            scheduleRelatedPlaybackPreloadIfAppropriate(for: filtered)
        }
    }

    @discardableResult
    func applyRelatedFallbackIfAvailable(reason: String, bvid: String) async -> Bool {
        let fallback = await VideoPreloadCenter.shared.fallbackRelatedVideos(
            excluding: bvid,
            limit: nil
        )
        guard !Task.isCancelled,
              !isPlaybackInvalidatedForNavigation,
              detail.bvid == bvid
        else { return false }
        let filteredFallback = filteredRelatedRecommendations(from: fallback)
        guard !filteredFallback.isEmpty else { return false }
        related = filteredFallback
        lastRelatedLoadTimedOut = reason.localizedCaseInsensitiveContains("超时")
        relatedState = .loaded
        prefetchRelatedArtwork(filteredFallback)
        scheduleRelatedPlaybackPreloadIfAppropriate(for: filteredFallback)
        return true
    }

    static func relatedArtworkPrefetchSpec(
        layoutWidth: CGFloat,
        displayScale: CGFloat,
        prefersConservativePlayback: Bool
    ) -> (coverSize: CGSize, maximumPixelLength: Int, targetPixelSize: Int) {
        let coverSize = VideoDetailRelatedListLayout(layoutWidth: layoutWidth).coverSize
        let maximumPixelLength = prefersConservativePlayback
            ? VideoDetailRelatedStyle.conservativeCoverMaximumPixelLength
            : VideoDetailRelatedStyle.standardCoverMaximumPixelLength
        let targetPixelSize = String.biliThumbnailMaxPixelSide(
            fitting: coverSize,
            scale: displayScale,
            maximumPixelLength: maximumPixelLength
        )
        return (coverSize, maximumPixelLength, targetPixelSize)
    }

    func prefetchRelatedArtwork(_ videos: [VideoItem]) {
        let bvid = detail.bvid
        let usesCompactArtwork = shouldUseCompactRelatedArtwork
        let prefetchLimit = usesCompactArtwork ? 2 : 3
        let activeScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let screenWidth = activeScene?.screen.bounds.width ?? 390
        let displayScale = activeScene?.screen.scale ?? 3
        let spec = Self.relatedArtworkPrefetchSpec(
            layoutWidth: screenWidth,
            displayScale: displayScale,
            prefersConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback
        )
        let sources = videos.prefix(prefetchLimit).compactMap { video -> RemoteImageSource? in
            let display = VideoCardDisplayModel(video: video)
            guard let url = display.coverThumbnailURL(
                fitting: spec.coverSize,
                scale: displayScale,
                maximumPixelLength: spec.maximumPixelLength
            ) else { return nil }
            return RemoteImageSource(url: url, fallbackURL: display.sourceCoverURL)
        }
        guard !sources.isEmpty else { return }
        cancelRelatedArtworkPrefetchTask(advancesGeneration: false)
        let prefetchGeneration = advanceRelatedArtworkPrefetchGeneration()
        relatedArtworkPrefetchTask = Task(priority: .background) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.clearRelatedArtworkPrefetchTaskIfCurrent(generation: prefetchGeneration)
                }
            }
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard let self,
                  !Task.isCancelled,
                  !self.isPlaybackInvalidatedForNavigation,
                  self.detail.bvid == bvid,
                  self.relatedArtworkPrefetchGeneration == prefetchGeneration
            else { return }
            await RemoteImageCache.shared.prefetch(
                sources,
                targetPixelSize: spec.targetPixelSize,
                maximumConcurrentLoads: usesCompactArtwork ? 1 : 2
            )
        }
    }
}
