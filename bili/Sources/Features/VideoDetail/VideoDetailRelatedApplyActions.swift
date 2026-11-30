import UIKit

extension VideoDetailViewModel {
    func applyLoadedRelatedVideos(_ videos: [VideoItem]) {
        let filtered = Array(VideoRecommendationFilter.filtered(
            videos.filter { $0.bvid != detail.bvid },
            configuration: libraryStore.videoRecommendationFilterConfiguration,
            context: .related
        )
            .prefix(Self.relatedRecommendationsLimit))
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
            limit: Self.relatedRecommendationsLimit
        )
        guard !Task.isCancelled,
              !isPlaybackInvalidatedForNavigation,
              detail.bvid == bvid
        else { return false }
        let filteredFallback = Array(VideoRecommendationFilter.filtered(
            fallback,
            configuration: libraryStore.videoRecommendationFilterConfiguration,
            context: .related
        )
            .prefix(Self.relatedRecommendationsLimit))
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
