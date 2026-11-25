import Foundation

extension HomeViewModel {
    private static let paginationPrefetchWindow = 6

    func loadMoreIfNeeded(current video: VideoItem?) async {
        guard let video,
              !state.isLoading,
              !isRefreshing,
              let index = videos.lastIndex(where: { $0.id == video.id }),
              index >= max(0, videos.count - Self.paginationPrefetchWindow)
        else { return }
        let revision = requestRevision
        state = .loading
        pageCoordinator.advanceCursor(for: mode)
        do {
            let moreVideos = try await pageCoordinator.fetchCurrentPage(
                for: mode,
                existingIDs: Set(videos.map(\.id))
            )
            guard revision == requestRevision else { return }
            appendUnique(moreVideos)
            state = .loaded
        } catch {
            guard revision == requestRevision else { return }
            pageCoordinator.rollbackCursor(for: mode)
            state = videos.isEmpty ? .failed(error.localizedDescription) : .loaded
        }
    }
}
