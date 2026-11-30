import Foundation
import SwiftUI

extension HomeViewModel {
    func loadInitial() async {
        guard videos.isEmpty else { return }
        let requestedMode = mode
        requestRevision += 1
        let revision = requestRevision
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        pageCoordinator.resetCursor(for: requestedMode)
        setBackgroundColdStartRefreshing(true)
        isRefreshing = true
        state = .loading
        defer {
            if revision == requestRevision {
                setBackgroundColdStartRefreshing(false)
                isRefreshing = false
            }
        }

        await ResourceLoadingForegroundPriorityGate.shared.beginFirstScreenPriorityWindow(for: .home)
        guard revision == requestRevision, mode == requestedMode, !Task.isCancelled else { return }

        // Cold start always shows skeleton placeholders until fresh recommendations arrive
        // instead of flashing the previous session's disk snapshot.
        do {
            let refreshedVideos = try await pageCoordinator.fetchFreshPage(
                for: requestedMode,
                replacing: [],
                minimumFreshCount: nil,
                maximumFreshCount: nil
            )
            guard revision == requestRevision, mode == requestedMode, !Task.isCancelled else {
                return
            }

            let filteredFresh = filteredIncomingVideos(refreshedVideos, for: requestedMode)
            guard !filteredFresh.isEmpty else {
                state = .failed("暂无内容")
                return
            }

            clearColdStartPendingState()
            replaceVideos(
                filteredFresh,
                previousVideos: [],
                preservingExistingRecommendations: false
            )
            snapshotCoordinator.save(
                videos: videos,
                mode: requestedMode,
                lastSeenMarkerIndex: lastSeenMarkerIndex
            )
            state = .loaded
        } catch {
            guard revision == requestRevision, mode == requestedMode, !Task.isCancelled else {
                return
            }
            state = .failed(error.localizedDescription)
        }
    }

    func switchMode(
        _ newMode: HomeFeedMode,
        using nativeRefreshAction: RefreshAction? = nil
    ) async {
        guard mode != newMode else { return }
        requestRevision += 1
        let revision = requestRevision
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        let previousMode = mode
        if previousMode == .recommend, !videos.isEmpty {
            retainedRecommendVideos = videos
            retainedRecommendLastSeenMarkerIndex = lastSeenMarkerIndex
        }
        mode = newMode
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        if newMode == .recommend, !retainedRecommendVideos.isEmpty {
            updateFeed(retainedRecommendVideos)
            updateLastSeenMarkerIndex(retainedRecommendLastSeenMarkerIndex)
            state = .loaded
        } else {
            state = .loading
            await restoreCachedVideosIfAvailable()
        }

        guard revision == requestRevision, mode == newMode, !Task.isCancelled else { return }
        guard newMode.requiresRefreshAfterSwitch(
            from: previousMode,
            restoredContent: !videos.isEmpty
        ) else {
            modeSwitchRefreshPending = false
            isRefreshing = false
            isUserRefreshing = false
            return
        }

        guard !Task.isCancelled else { return }
        if let nativeRefreshAction {
            modeSwitchRefreshPending = true
            defer { modeSwitchRefreshPending = false }
            await nativeRefreshAction()
            return
        }

        await refresh(resetCursor: true)
    }

    func reloadForRecommendContextChange() async {
        hiddenRecommendationIDs.removeAll()
        retainedRecommendVideos.removeAll()
        retainedRecommendLastSeenMarkerIndex = nil
        guard mode == .recommend else { return }
        updateLastSeenMarkerIndex(nil)
        updateFeed([])
        requestRevision += 1
        let revision = requestRevision
        cancelRecommendMetadataHydrationTasks()
        clearColdStartPendingState()
        state = .loading
        guard revision == requestRevision, !Task.isCancelled else { return }
        await refresh(resetCursor: true)
    }
}
