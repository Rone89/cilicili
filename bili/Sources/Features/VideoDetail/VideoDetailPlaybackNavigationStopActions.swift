import Foundation
import UIKit

@MainActor
final class RelatedVideoSuspendedPlaybackRegistry {
    static let shared = RelatedVideoSuspendedPlaybackRegistry()

    private struct WeakEntry {
        let id: ObjectIdentifier
        weak var viewModel: VideoDetailViewModel?
    }

    /// 最多仅保留紧邻的 1 层相关视频挂起播放器，避免连续深层跳转（A→B→C→...）
    /// 在导航栈内堆叠多套存活 `AVPlayerItem` 与 `LocalHLSProxyServer`。
    private let maxSuspendedCount = 1
    private var entries: [WeakEntry] = []

    func registerSuspended(_ viewModel: VideoDetailViewModel) {
        let targetID = ObjectIdentifier(viewModel)
        entries.removeAll { $0.viewModel == nil || $0.id == targetID }
        entries.append(WeakEntry(id: targetID, viewModel: viewModel))
        while entries.count > maxSuspendedCount {
            let evicted = entries.removeFirst()
            evicted.viewModel?.evictSuspendedPlayerForDeepNavigationStack()
        }
    }

    func unregister(_ viewModel: VideoDetailViewModel) {
        let targetID = ObjectIdentifier(viewModel)
        entries.removeAll { $0.viewModel == nil || $0.id == targetID }
    }

    func reset() {
        entries.removeAll()
    }
}

extension VideoDetailViewModel {
    func markExitingVideoDetailRoute() {
        isExitingVideoDetailRoute = true
    }

    func clearExitingVideoDetailRoute() {
        isExitingVideoDetailRoute = false
        navigationState.hasCompletedNavigationExitTransition = false
    }

    @discardableResult
    func handoffToSystemMiniPlayerIfEligible(
        preferredFrameInWindow: CGRect? = nil,
        preferredWindow: UIWindow? = nil
    ) -> Bool {
        guard !isPlaybackInvalidatedForNavigation else { return false }
        guard !didTransferToSystemMiniPlayer else { return false }
        if !isExitingVideoDetailRoute, isRouteRemovedFromNavigationStack?() == true {
            isExitingVideoDetailRoute = true
        }
        guard isExitingVideoDetailRoute else { return false }
        guard !isAwaitingRelatedVideoReturnPlayback else { return false }
        guard libraryStore.autoPictureInPictureOnExitEnabled else { return false }
        guard playbackOptions != .performanceTest else { return false }
        guard playbackContentMode == .video else { return false }
        guard let playerViewModel = stablePlayerViewModel,
              SystemMiniPlayerCoordinator.shared.canStartMiniPlayer(for: playerViewModel)
        else { return false }

        let providedGeometry = (preferredFrameInWindow == nil || preferredWindow == nil)
            ? playerWindowFrameProvider?()
            : nil
        let resolvedFrameInWindow = preferredFrameInWindow ?? providedGeometry?.frame
        let resolvedWindow = preferredWindow ?? providedGeometry?.window

        // Capture the frozen frame while the detail controller still owns playback;
        // `beginMiniPlayer` detaches `AVPlayerViewController` and hands off to staging.
        let outgoingSnapshot = playerViewModel.makePlaybackTransitionSnapshot()

        let session = SystemMiniPlayerCoordinator.RetainedSession(
            video: detail,
            selectedCID: selectedCID,
            playVariants: playVariants,
            selectedPlayVariant: selectedPlayVariant,
            currentPlayURLData: currentPlayURLData,
            isDanmakuEnabled: isDanmakuEnabled,
            hasResolvedDetailMetadata: hasResolvedDetailMetadata,
            stablePlayerIdentity: stablePlayerIdentity,
            playerViewModel: playerViewModel,
            recordsPlaybackHistory: playbackOptions.recordsPlaybackHistory,
            api: api,
            libraryStore: libraryStore
        )
        guard SystemMiniPlayerCoordinator.shared.beginMiniPlayer(
            with: session,
            preferredFrameInWindow: resolvedFrameInWindow,
            preferredWindow: resolvedWindow
        ) else {
            return false
        }

        didTransferToSystemMiniPlayer = true
        isPlaybackInvalidatedForNavigation = true
        isPlaybackTerminatedForNavigation = true
        navigationState.isPlaybackStopPending = false

        // Freeze the last video frame on the outgoing detail page while it
        // slides away so transferring the live surface never flashes black.
        if let outgoingSnapshot {
            playbackTransitionState.snapshot = outgoingSnapshot
            playbackTransitionState.fallbackCoverURL = playbackTransitionCoverURL()
            playbackTransitionState.opacity = 1
        }

        stablePlayerViewModel = nil
        stablePlayerIdentity = nil
        stablePlayerErrorCancellable = nil
        stablePlayerFirstFrameCancellable = nil
        syncPlayerIdentityRenderStore()
        clearPlaybackTransitionPlayer()
        cancelPlaybackWorkForNavigation()
        resetPlaybackRecoveryStateForNavigation()
        return true
    }

    func stopPlaybackForNavigation() {
        guard !isPlaybackInvalidatedForNavigation else { return }
        if handoffToSystemMiniPlayerIfEligible() {
            return
        }
        let resumeTime = currentPlaybackResumeTime()
        capturePlaybackStateForNavigation(resumeTime: resumeTime)
        flushPlaybackProgressForNavigation(resumeTime: resumeTime)
        isPlaybackTerminatedForNavigation = true
        isPlaybackInvalidatedForNavigation = true

        // A related-video push keeps this detail page alive underneath the new
        // route. Suspend the existing engine, but retain at most one immediate
        // parent player so popping back 1 level resumes instantaneously without
        // stacking multiple live AVPlayerItem / LocalHLSProxyServer instances.
        if isAwaitingRelatedVideoReturnPlayback {
            stablePlayerViewModel?.stopPictureInPictureIfNeeded()
            stablePlayerViewModel?.pauseForNavigation()
            RelatedVideoSuspendedPlaybackRegistry.shared.registerSuspended(self)
            return
        }

        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        stablePlayerViewModel?.pauseForNavigation()
        navigationState.isPlaybackStopPending = true
        if navigationState.hasCompletedNavigationExitTransition {
            finishPlaybackStopAfterNavigationTransition()
        }
    }

    private func capturePlaybackStateForNavigation(resumeTime: TimeInterval) {
        let suspendedState = stablePlayerViewModel?.pendingNavigationResumeState()
        let bestResumeTime = max(resumeTime, suspendedState?.resumeTime ?? 0)
        pendingNavigationResumeTime = bestResumeTime > 0.25 ? bestResumeTime : nil
        shouldResumePlaybackAfterCancelledNavigation = suspendedState?.shouldResumePlayback
            ?? currentPlaybackIntent()
        videoListenPlaybackSessionStore.removeState(for: detail)
        pendingVideoListenPlaybackSessionState = nil
        hasPendingNavigationInterruption = true
    }

    private func flushPlaybackProgressForNavigation(resumeTime: TimeInterval) {
        guard playbackOptions.recordsPlaybackHistory else { return }
        Self.flushPlaybackHistoryProgress(
            video: detail,
            cid: selectedCID ?? detail.cid,
            resumeTime: resumeTime,
            libraryStore: libraryStore,
            api: api
        )
    }

    static func flushPlaybackHistoryProgress(
        video: VideoItem,
        cid: Int?,
        resumeTime: TimeInterval,
        libraryStore: LibraryStore,
        api: BiliAPIClient
    ) {
        guard !libraryStore.incognitoModeEnabled else { return }
        guard resumeTime.isFinite,
              resumeTime >= TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds)
        else { return }
        let duration = video.duration.map(TimeInterval.init)
        libraryStore.recordPlaybackProgress(
            video: video,
            cid: cid,
            progress: resumeTime,
            duration: duration
        )
        Task {
            try? await api.reportVideoHistory(
                aid: video.aid,
                cid: cid,
                progress: resumeTime,
                duration: duration,
                bvid: video.bvid
            )
        }
    }

    func finishPlaybackStopAfterNavigationTransition() {
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        guard navigationState.isPlaybackStopPending else {
            guard !isAwaitingRelatedVideoReturnPlayback, !didTransferToSystemMiniPlayer else { return }
            navigationState.hasCompletedNavigationExitTransition = true
            if isExitingVideoDetailRoute {
                if !isPlaybackInvalidatedForNavigation {
                    stopPlaybackForNavigation()
                } else if stablePlayerViewModel != nil {
                    stopStablePlaybackForNavigation()
                }
            }
            return
        }
        navigationState.isPlaybackStopPending = false
        navigationState.hasCompletedNavigationExitTransition = false
        cancelPlaybackWorkForNavigation()
        resetPlaybackLoadingStateForNavigation()
        stopStablePlaybackForNavigation()
        resetPlaybackRecoveryStateForNavigation()
    }

    /// 连续深层相关视频压栈（depth >= 2）时释放旧层的 `AVPlayerItem` 与 `LocalHLSProxyServer`，
    /// 保留轻量进度快照与已解析变体，用户返回该层时仍可无缝热恢复。
    func evictSuspendedPlayerForDeepNavigationStack() {
        guard isAwaitingRelatedVideoReturnPlayback, !didTransferToSystemMiniPlayer else { return }
        if pendingNavigationResumeTime == nil {
            let resumeTime = currentPlaybackResumeTime()
            if resumeTime > 0.25 {
                pendingNavigationResumeTime = resumeTime
            }
        }
        stopStablePlaybackForNavigation()
    }

    /// 视图销毁 / Holder 释放时的确定性收尾：只要未移交系统画中画，必须彻底停掉播放器与本地代理。
    func stopPlaybackForDeallocation() {
        RelatedVideoSuspendedPlaybackRegistry.shared.unregister(self)
        guard !didTransferToSystemMiniPlayer else { return }
        isAwaitingRelatedVideoReturnPlayback = false
        if !isPlaybackInvalidatedForNavigation {
            stopPlaybackForNavigation()
        }
        navigationState.isPlaybackStopPending = true
        finishPlaybackStopAfterNavigationTransition()
    }

    private func cancelPlaybackWorkForNavigation() {
        cancelVideoListenQueueTasks(resetSession: false)
        cancelSupplementalWork()
        Self.cancelMediaWarmupsPreservingCache()
        cancelRelatedLoad()
        cancelCommentsLoadingTask()
        clearCommentThreadLoads()
        resetDanmakuLoad(clearItems: true)
        detailLoadingTask?.cancel()
        detailLoadingTask = nil
        detailLoadingToken = nil
        cancelSponsorBlockTask()
        sponsorBlockSegments = []
        sponsorBlockIdentity = nil
        renderStoreSyncTask?.cancel()
        renderStoreSyncTask = nil
        pendingRenderStoreSyncs = []
        renderStoreSyncGeneration += 1
    }

    private func resetPlaybackLoadingStateForNavigation() {
        currentPlayURLData = nil
        clearVideoListenAudioVariants()
        selectedPlayVariant = nil
        if state.isLoading {
            state = .idle
        }
        finishPlaybackStartupWaiters(with: nil)
        playURLState = .idle
    }

    private func stopStablePlaybackForNavigation() {
        stablePlayerViewModel?.stop()
        stablePlayerViewModel = nil
        clearPlaybackTransitionPlayer()
        stablePlayerIdentity = nil
        stablePlayerErrorCancellable = nil
        stablePlayerFirstFrameCancellable = nil
        syncPlayerIdentityRenderStore()
    }

    private func resetPlaybackRecoveryStateForNavigation() {
        pendingVideoListenPlaybackIntent = nil
        cancelVideoListenSleepTimer()
        playbackFallbackMessage = nil
        clearManualPlayVariantSelection()
        failedPlayVariantIDs.removeAll()
        playbackRecoveryAttemptCount = 0
        playbackRecoveryCoordinator.reset()
        lastBufferingCDNRefreshCount = 0
        cancelPlaybackRecoveryReloadTask()
        cancelBufferingCDNRefreshTask()
        lastUserSeekAt = nil
        resumeDiagnostics = .none
    }
}
