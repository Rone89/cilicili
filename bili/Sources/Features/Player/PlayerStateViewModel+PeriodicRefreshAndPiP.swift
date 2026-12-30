import AVFoundation
@preconcurrency import AVKit
import Foundation
import OSLog
import QuartzCore
import SwiftUI
import UIKit

nonisolated enum PlayerAppBackgroundResumePolicy {
    static func shouldAutoResumeOnAppReturn(
        isLiveStream: Bool,
        continuesPlaybackInBackground: Bool,
        allowsOutOfAppPictureInPicture: Bool,
        isPictureInPictureActive: Bool,
        wasActivelyPlaying: Bool,
        resumesPlaybackOnAppReturnEnabled: Bool
    ) -> Bool {
        guard !continuesPlaybackInBackground, !isPictureInPictureActive else { return false }
        if isLiveStream { return wasActivelyPlaying }
        guard resumesPlaybackOnAppReturnEnabled, !allowsOutOfAppPictureInPicture else { return false }
        return wasActivelyPlaying
    }
}

extension PlayerStateViewModel {
    var hasPendingAppBackgroundRecovery: Bool {
        isAwaitingAppBackgroundSurfaceRecovery || isPlaybackStoppedForAppBackground
            || shouldResumePlaybackAfterAppBackground || isPictureInPictureActive
            || engine.isVideoSurfaceSuspendedForBackgroundPlayback || engine.needsMediaRecovery
    }

    func recoverPlaybackAfterTransientInactive() {
        guard !isTerminated, ActivePlaybackCoordinator.shared.isActive(self) else { return }
        setAppInBackgroundForNowPlaying(false)
        if timeObserver == nil { startTimeObserver() }
        if engine.isVideoSurfaceSuspendedForBackgroundPlayback {
            engine.restoreVideoSurfaceAfterBackgroundPlayback()
            if surfaceView != nil { refreshSurfaceLayout() }
        } else if surfaceView != nil, !engine.isCurrentVideoSurfaceHealthyForDisplay {
            engine.recoverSurfaceForSeekResume()
            refreshSurfaceLayout()
        }
        guard errorMessage == nil else { return }
        if engine.needsMediaRecovery {
            rebuildMediaAfterPlaybackInterruption()
            return
        }
        guard engine.hasMedia else {
            if wantsAutoplay { prepareMediaAndPlay() }
            return
        }
        if wantsAutoplay, !isPlaying {
            startPreparedPlayback()
        }
    }

    func recoverPlaybackAfterAppResume() {
        guard !isTerminated else { return }
        setAppInBackgroundForNowPlaying(false)
        guard ActivePlaybackCoordinator.shared.isActive(self) else { return }
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        if timeObserver == nil { startTimeObserver() }
        if hasCurrentSurface(generation: baselineSurfaceGeneration) {
            engine.recoverSurface()
            refreshSurfaceLayout()
        }
        configurePictureInPictureIfNeeded()
        invalidatePictureInPicturePlaybackState()
        schedulePlaybackRecoveryWatchdog(reason: hasPresentedPlayback ? .stall : .firstFrame)
        guard errorMessage == nil else { return }
        if engine.needsMediaRecovery {
            rebuildMediaAfterPlaybackInterruption()
            return }
        guard engine.hasMedia else {
            if wantsAutoplay { prepareMediaAndPlay() }
            return }
        if wantsAutoplay { startPreparedPlayback() } else { refreshPlaybackState() }
    }
    @discardableResult func pauseForAppBackground(pausesActivePictureInPicture: Bool = false) -> Bool {
        recoveryTestRunnerStorage?.cancel(reason: "播放页面离开或播放器停止", pausePlayback: false)
        manualResumeRecoveryTiming = nil
        #if DEBUG
            debugManualPauseStartedAt = nil
        #endif
        guard !isTerminated else { return false }
        // 系统全屏展示会让内嵌播放器视图消失，SwiftUI 生命周期会把这误判为
        // 应用退后台并暂停/回收渲染表面（真机黑屏根因）；全屏期间不响应。
        guard !isNativeFullScreenPresented else { return false }
        guard ActivePlaybackCoordinator.shared.isActive(self) else { return false }
        isAppInBackgroundForNowPlaying = true
        syncPictureInPictureState()
        if isPictureInPictureActive, !pausesActivePictureInPicture {
            syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
            return false
        }
        if isExternalPlaybackActive {
            engine.setBackgroundPlaybackEnabled(true)
            let now = CACurrentMediaTime()
            if now - lastBackgroundPlaybackNowPlayingSyncAt > 0.2 {
                lastBackgroundPlaybackNowPlayingSyncAt = now
                syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
            }
            pauseTimeObserverForBackgroundAudioIfNeeded()
            return false
        }
        if continuesPlaybackInBackground {
            // Audio-only playback and opted-in recorded-video playback stay active.
            // Detach video presentation sinks immediately unless auto-inline PiP will
            // handle backgrounding, so AVPlayer keeps audio running without stalling.
            engine.setBackgroundPlaybackEnabled(true)
            if !allowsAutoInlineSystemPictureInPicture { engine.suspendVideoSurfaceForBackgroundPlayback() }
            if wantsAutoplay, errorMessage == nil, !isUserSeeking, engine.hasMedia, !playbackSnapshot().isPlaying {
                PlayerMetricsLog.logger.info("pauseForAppBackground resuming paused background player")
                engine.play()
                engine.setPlaybackRate(playbackRate.rawValue)
            }
            let now = CACurrentMediaTime()
            if now - lastBackgroundPlaybackNowPlayingSyncAt > 0.2 {
                lastBackgroundPlaybackNowPlayingSyncAt = now
                syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
            }
            pauseTimeObserverForBackgroundAudioIfNeeded()
            return false
        }
        #if DEBUG
            engine.debugRecoveryEvent("sessionEnded", fields: ["reason": "systemTransition"])
        #endif
        // Retain the paused-recovery path if recorded-video background audio is disabled,
        // unless the user explicitly opted into auto-resuming on app return when neither
        // background playback nor out-of-app PiP is enabled and playback was active on exit.
        if !isLiveStream {
            if shouldResumePlaybackAfterAppBackground {
                let snapshot = playbackSnapshot()
                if wantsAutoplay || isPlaying || snapshot.isPlaying {
                    pause(
                        retainingAppBackgroundResumeIntent: true, usesAppBackgroundPause: true,
                        preservesAppBackgroundSurfaceRecovery: true)
                }
                return true
            }
            if isPlaybackStoppedForAppBackground { return true }
            let snapshot = playbackSnapshot()
            let wasActivelyPlaying = wantsAutoplay || isPlaying || snapshot.isPlaying
            let allowsOutOfAppPictureInPicture = isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
            if PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: continuesPlaybackInBackground,
                allowsOutOfAppPictureInPicture: allowsOutOfAppPictureInPicture,
                isPictureInPictureActive: isPictureInPictureActive,
                wasActivelyPlaying: wasActivelyPlaying,
                resumesPlaybackOnAppReturnEnabled: resumesPlaybackOnAppReturnEnabled
            ) {
                let snapshotTime = snapshot.currentTime ?? currentTime
                let restoreTime = snapshotTime.isFinite ? max(snapshotTime, 0) : nil
                isPlaybackStoppedForAppBackground = false
                didPrepareStoppedAppBackgroundPlayback = false
                appBackgroundPlaybackRestoreTime = restoreTime
                beginAppBackgroundSurfaceRecovery(at: restoreTime)
                shouldResumePlaybackAfterAppBackground = true
                pause(
                    retainingAppBackgroundResumeIntent: true, usesAppBackgroundPause: true,
                    preservesAppBackgroundSurfaceRecovery: true)
                PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                        "appBackgroundStop mode=autoResumeOnReturn time=\(String(format: "%.2fs", restoreTime ?? currentTime)) appState=\(UIApplication.shared.applicationState.rawValue)"
                )
                return true
            }
            let shouldStop = wasActivelyPlaying || isPreparing || engine.hasMedia
            guard shouldStop else {
                appBackgroundPlaybackRestoreTime = nil
                cancelAppBackgroundSurfaceRecovery()
                return false
            }
            let snapshotTime = snapshot.currentTime ?? currentTime
            let restoreTime = snapshotTime.isFinite ? max(snapshotTime, 0) : nil
            isPlaybackStoppedForAppBackground = true
            didPrepareStoppedAppBackgroundPlayback = false
            appBackgroundPlaybackRestoreTime = restoreTime
            beginAppBackgroundSurfaceRecovery(at: restoreTime)
            pause(retainingAppBackgroundResumeIntent: false, usesAppBackgroundPause: true,
                preservesAppBackgroundSurfaceRecovery: true)
            PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title, message:
                    "appBackgroundStop mode=manual time=\(String(format: "%.2fs", restoreTime ?? currentTime)) appState=\(UIApplication.shared.applicationState.rawValue)"
            )
            return true
        }
        if shouldResumePlaybackAfterAppBackground {
            let snapshot = playbackSnapshot()
            if wantsAutoplay || isPlaying || snapshot.isPlaying { pause(retainingAppBackgroundResumeIntent: true) }
            return true
        }
        let snapshot = playbackSnapshot()
        let shouldResume = wantsAutoplay || isPlaying || snapshot.isPlaying
        guard shouldResume else {
            appBackgroundPlaybackRestoreTime = nil
            cancelAppBackgroundSurfaceRecovery()
            return false
        }
        let snapshotTime = snapshot.currentTime ?? currentTime
        let restoreTime = snapshotTime.isFinite ? max(snapshotTime, 0) : nil
        appBackgroundPlaybackRestoreTime = restoreTime
        beginAppBackgroundSurfaceRecovery(at: restoreTime)
        shouldResumePlaybackAfterAppBackground = true
        pause(retainingAppBackgroundResumeIntent: true)
        return true
    }
    func restoreVideoSurfaceForAppForegroundIfNeeded() {
        guard !isTerminated else { return }
        setAppInBackgroundForNowPlaying(false)
        guard continuesPlaybackInBackground else { return }
        engine.restoreVideoSurfaceAfterBackgroundPlayback()
        if surfaceView != nil { refreshSurfaceLayout() }
        resumeTimeObserverAfterBackgroundIfNeeded()
    }
    @discardableResult func prepareStoppedPlaybackAfterAppBackgroundIfNeeded() -> Bool {
        guard isPlaybackStoppedForAppBackground else { return false }
        guard !isTerminated, ActivePlaybackCoordinator.shared.isActive(self) else { return false }
        syncPictureInPictureState()
        guard !isPictureInPictureActive else { return false }
        guard !didPrepareStoppedAppBackgroundPlayback else { return true }
        didPrepareStoppedAppBackgroundPlayback = true
        if timeObserver == nil { startTimeObserver() }
        let restoreTime = max(
            appBackgroundPlaybackRestoreTime ?? engine.snapshot(durationHint: durationHint).currentTime ?? currentTime,
            0)
        if restoreTime > 0.25 { updatePlaybackTime(restoreTime, force: true, countsAsNaturalPlayback: false) }
        guard !engine.needsMediaRecovery, engine.hasMedia else {
            PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                    "stage=foregroundPausedMediaRebuild status=started target=\(String(format: "%.2fs", restoreTime))")
            rebuildMediaAfterPlaybackInterruption()
            return true
        }
        let didRefreshVideoOutput = engine.refreshVideoOutputForPlaybackRecovery()
        let restoredTime = engine.seek(toTime: restoreTime) ?? restoreTime
        let didWarmPausedPlayback = engine.warmPausedPlaybackForRecovery()
        refreshSurfaceLayout()
        // Keep the existing AVPlayerItem and its buffered ranges whenever the
        // engine can refresh or preroll it. Replacing the item here discards the
        // useful media that survived a short lock and moves all startup work to
        // the user's later play tap.
        if !didRefreshVideoOutput, !didWarmPausedPlayback {
            guard let rebuiltTime = engine.rebuildPlayerItemForPlaybackRecovery(at: restoreTime) else {
                PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                        "stage=foregroundPausedMediaRebuild status=started reason=warm-unavailable target=\(String(format: "%.2fs", restoreTime))"
                )
                rebuildMediaAfterPlaybackInterruption()
                return true
            }
            appBackgroundSurfaceRecoveryBaselineTime = rebuiltTime
            resetAppBackgroundSurfaceRecoverySamples()
            updatePlaybackTime(rebuiltTime, force: true, countsAsNaturalPlayback: false)
            _ = engine.warmPausedPlaybackForRecovery()
            refreshSurfaceLayout()
            PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                    "stage=foregroundPausedPlayerItem status=fallback bridge=reused target=\(String(format: "%.2fs", rebuiltTime))"
            )
            return true
        }
        appBackgroundSurfaceRecoveryBaselineTime = restoredTime
        resetAppBackgroundSurfaceRecoverySamples()
        updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
        PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                "stage=foregroundPausedWarm status=ready item=retained output=\(didRefreshVideoOutput ? "refreshed" : "unchanged") preroll=\(didWarmPausedPlayback ? "started" : "unavailable") target=\(String(format: "%.2fs", restoredTime))"
        )
        return true
    }
    @discardableResult func resumePlaybackAfterAppBackgroundIfNeeded() -> Bool {
        guard shouldResumePlaybackAfterAppBackground else { return false }
        shouldResumePlaybackAfterAppBackground = false
        if !isTerminated, ActivePlaybackCoordinator.shared.isActive(self) { syncPictureInPictureState() }
        guard !isTerminated, ActivePlaybackCoordinator.shared.isActive(self), !isPictureInPictureActive,
            errorMessage == nil else {
            cancelAppBackgroundSurfaceRecovery()
            return false
        }
        let restoreTime = max(
            appBackgroundPlaybackRestoreTime ?? engine.snapshot(durationHint: durationHint).currentTime ?? currentTime,
            0)
        appBackgroundPlaybackRestoreTime = nil
        if restoreTime > 0.25 { updatePlaybackTime(restoreTime, force: true, countsAsNaturalPlayback: false) }
        wantsAutoplay = true
        if timeObserver == nil { startTimeObserver() }
        if engine.needsMediaRecovery {
            rebuildMediaAfterPlaybackInterruption()
            return true
        }
        guard engine.hasMedia else {
            prepareMediaAndPlay()
            return true
        }
        // A long lock can suspend the decoder while the AVPlayerItem remains ready.
        // Rebind the layer and seek back to the current frame before resuming, which
        // makes AVPlayer request a fresh drawable without changing the media source.
        engine.recoverSurface()
        refreshSurfaceLayout()
        if restoreTime > 0.25, let restoredTime = engine.seek(toTime: restoreTime) {
            updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
        }
        startPreparedPlayback()
        scheduleAppBackgroundResumeRecovery(from: restoreTime)
        PlayerMetricsLog.record(.resumeDecision, metricsID: metricsID, title: title,
            message: "appBackgroundResume surface=rebound time=\(String(format: "%.2fs", restoreTime))")
        return true
    }
    func isAppBackgroundSurfaceRecoveryReadyForReveal() -> Bool {
        guard isAwaitingAppBackgroundSurfaceRecovery else { return isCurrentPlaybackSurfaceReadyForDisplay }
        guard !isTerminated, ActivePlaybackCoordinator.shared.isActive(self), engine.hasMedia, errorMessage == nil,
            surfaceView != nil, let renderedTime = engine.currentRenderedVideoTime(), renderedTime.isFinite else {
            resetAppBackgroundSurfaceRecoverySamples()
            return false
        }
        let baseline = appBackgroundSurfaceRecoveryBaselineTime ?? currentTime
        guard renderedTime >= max(baseline - 0.5, 0) else {
            resetAppBackgroundSurfaceRecoverySamples()
            return false
        }
        if let previousRenderedTime = appBackgroundSurfaceRecoveryLastRenderedTime,
            renderedTime > previousRenderedTime + 0.008 {
            appBackgroundSurfaceRecoveryStableSampleCount += 1
        } else if appBackgroundSurfaceRecoveryLastRenderedTime == nil {
            appBackgroundSurfaceRecoveryStableSampleCount = 1
        }
        appBackgroundSurfaceRecoveryLastRenderedTime = renderedTime
        return appBackgroundSurfaceRecoveryStableSampleCount >= 2
    }
    func isStoppedAppBackgroundSurfaceRecoveryReadyForReveal() -> Bool {
        guard isAwaitingAppBackgroundSurfaceRecovery else { return isCurrentPlaybackSurfaceReadyForDisplay }
        guard !isTerminated, ActivePlaybackCoordinator.shared.isActive(self), engine.hasMedia, errorMessage == nil,
            surfaceView != nil else { return false }
        if makeCurrentVisibleSurfaceTransitionSnapshot() != nil { return true }
        guard let renderedTime = engine.currentRenderedVideoTime(), renderedTime.isFinite else { return false }
        let baseline = appBackgroundSurfaceRecoveryBaselineTime ?? currentTime
        return renderedTime >= max(baseline - 0.5, 0)
    }
    func finishAppBackgroundSurfaceRecoveryReveal() {
        guard isAwaitingAppBackgroundSurfaceRecovery else { return }
        isAwaitingAppBackgroundSurfaceRecovery = false
        appBackgroundSurfaceRecoveryBaselineTime = nil
        resetAppBackgroundSurfaceRecoverySamples()
        guard !isTerminated, surfaceView != nil else { return }
        isCurrentPlaybackSurfaceReadyForDisplay = true
        isPlaybackSurfaceReady = true
        isPreparing = false
        isBuffering = false
        playbackPhase = wantsAutoplay ? .playing : (engine.hasMedia ? .paused : .idle)
        PlayerMetricsLog.record(
            .resumeDecision, metricsID: metricsID, title: title, message: "appBackgroundResume surface=visible")
    }
    func cancelAppBackgroundSurfaceRecovery() {
        isAwaitingAppBackgroundSurfaceRecovery = false
        appBackgroundSurfaceRecoveryBaselineTime = nil
        resetAppBackgroundSurfaceRecoverySamples()
    }
    private func beginAppBackgroundSurfaceRecovery(at baselineTime: TimeInterval?) {
        isAwaitingAppBackgroundSurfaceRecovery = hasPresentedPlayback
        appBackgroundSurfaceRecoveryBaselineTime = baselineTime
        resetAppBackgroundSurfaceRecoverySamples()
        if isAwaitingAppBackgroundSurfaceRecovery { isCurrentPlaybackSurfaceReadyForDisplay = false }
    }
    private func resetAppBackgroundSurfaceRecoverySamples() {
        appBackgroundSurfaceRecoveryLastRenderedTime = nil
        appBackgroundSurfaceRecoveryStableSampleCount = 0
    }
    func schedulePlaybackRecoveryWatchdog(reason: PlaybackRecoveryWatchdogReason) {
        guard !isTerminated, wantsAutoplay, engine.hasMedia, errorMessage == nil,
            ActivePlaybackCoordinator.shared.isActive(self) else { return }
        guard reason == .stall || !hasPresentedPlayback else { return }
        playbackRecoveryWatchdogTask?.cancel()
        let baselineTime = currentTime
        let baselineAttempt = recoveryAttemptCount
        let baselineMediaPreparationGeneration = mediaPreparationGeneration
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        let delay = reason.delay(for: streamSource.dynamicRange)
        playbackRecoveryWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, !self.isTerminated, self.wantsAutoplay, self.engine.hasMedia,
                self.errorMessage == nil, self.mediaPreparationGeneration == baselineMediaPreparationGeneration,
                self.hasCurrentSurface(generation: baselineSurfaceGeneration),
                ActivePlaybackCoordinator.shared.isActive(self) else { return }
            switch reason {
            case .firstFrame: guard !self.hasPresentedPlayback else { return }
            case .stall: guard self.isBuffering || self.playbackPhase == .recovering else { return }
                let snapshotTime = self.engine.snapshot(durationHint: self.durationHint).currentTime ?? self.currentTime
                guard abs(snapshotTime - baselineTime) < 0.25 else { return }
            }
            guard self.recoveryAttemptCount == baselineAttempt else { return }
            self.performPlaybackRecovery(
                reason: reason, baselineTime: baselineTime, surfaceGeneration: baselineSurfaceGeneration)
        }
    }
    private func awaitAppBackgroundRecoveryStep(
        delay: UInt64, recoveryGeneration: Int, mediaGeneration: Int, surfaceGeneration: Int) async -> Bool {
        try? await Task.sleep(nanoseconds: delay)
        guard !Task.isCancelled, canContinueAppBackgroundResumeRecovery(
                mediaPreparationGeneration: mediaGeneration, surfaceGeneration: surfaceGeneration) else {
            clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: recoveryGeneration)
            return false
        }
        return true
    }
    private func resumeEngineForRecovery(surfaceGeneration: Int) {
        guard canActivatePlayback(generation: surfaceGeneration) else { return }
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
    }
    private func isBackgroundRecoveryStillStalled(near targetTime: TimeInterval, recoveryGeneration: Int) -> Bool {
        if isAppBackgroundSurfaceRecoveryReadyForReveal() {
            clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: recoveryGeneration)
            return false
        }
        let playbackTime = engine.snapshot(durationHint: durationHint).currentTime ?? currentTime
        guard isAwaitingAppBackgroundSurfaceRecovery || abs(playbackTime - targetTime) < 0.25 else {
            clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: recoveryGeneration)
            return false
        }
        return true
    }
    private func scheduleAppBackgroundResumeRecovery(from baselineTime: TimeInterval) {
        cancelAppBackgroundResumeRecovery()
        let recoveryGen = appBackgroundResumeRecoveryGeneration
        let mediaGen = mediaPreparationGeneration
        let surfaceGen = surfaceAttachmentGeneration
        appBackgroundResumeRecoveryTask = Task { @MainActor [weak self] in
            guard let self, await self.awaitAppBackgroundRecoveryStep(
                    delay: self.appBackgroundResumeRecoveryDelayNanoseconds, recoveryGeneration: recoveryGen,
                    mediaGeneration: mediaGen, surfaceGeneration: surfaceGen),
                self.isBackgroundRecoveryStillStalled(near: baselineTime, recoveryGeneration: recoveryGen)
            else { return }
            let didRefresh = self.engine.refreshVideoOutputForPlaybackRecovery()
            self.resetAppBackgroundSurfaceRecoverySamples()
            self.refreshSurfaceLayout()
            if baselineTime > 0.25, let restoredTime = self.engine.seek(toTime: baselineTime) {
                self.updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
            }
            self.resumeEngineForRecovery(surfaceGeneration: surfaceGen)
            PlayerMetricsLog.record(.playbackRecovery, metricsID: self.metricsID, title: self.title, message:
                    "stage=videoOutputRefresh status=\(didRefresh ? "applied" : "unavailable") reason=app-background-resume baseline=\(String(format: "%.2fs", baselineTime))"
            )
            guard await self.awaitAppBackgroundRecoveryStep(
                    delay: self.appBackgroundVideoOutputRecoveryGraceDelayNanoseconds, recoveryGeneration: recoveryGen,
                    mediaGeneration: mediaGen, surfaceGeneration: surfaceGen),
                self.isBackgroundRecoveryStillStalled(near: baselineTime, recoveryGeneration: recoveryGen)
            else { return }
            guard let restoredTime = self.engine.rebuildPlayerItemForPlaybackRecovery(at: baselineTime) else {
                self.startFullAppBackgroundMediaRebuild(
                    reason: "player-item-unavailable", baselineTime: baselineTime, recoveryGeneration: recoveryGen)
                return }
            self.appBackgroundSurfaceRecoveryBaselineTime = restoredTime
            self.resetAppBackgroundSurfaceRecoverySamples()
            self.updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
            self.refreshSurfaceLayout()
            self.resumeEngineForRecovery(surfaceGeneration: surfaceGen)
            PlayerMetricsLog.record(.playbackRecovery, metricsID: self.metricsID, title: self.title, message:
                    "stage=playerItemRebuild status=applied bridge=reused target=\(String(format: "%.2fs", restoredTime))"
            )
            guard await self.awaitAppBackgroundRecoveryStep(
                    delay: self.appBackgroundPlayerItemRecoveryGraceDelayNanoseconds, recoveryGeneration: recoveryGen,
                    mediaGeneration: mediaGen, surfaceGeneration: surfaceGen),
                self.isBackgroundRecoveryStillStalled(near: restoredTime, recoveryGeneration: recoveryGen)
            else { return }
            self.startFullAppBackgroundMediaRebuild(
                reason: "player-item-no-frame", baselineTime: restoredTime, recoveryGeneration: recoveryGen)
        }
    }
    func scheduleStoppedAppBackgroundResumeRecovery(from baselineTime: TimeInterval) {
        cancelAppBackgroundResumeRecovery()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        let recoveryGen = appBackgroundResumeRecoveryGeneration
        let mediaGen = mediaPreparationGeneration
        let surfaceGen = surfaceAttachmentGeneration
        let isHDR = streamSource.dynamicRange.isHDR
        let refreshDelay = isHDR ? 1_400_000_000 : stoppedAppBackgroundRefreshDelayNanoseconds
        let itemDelay = isHDR ? 1_800_000_000 : stoppedAppBackgroundPlayerItemDelayNanoseconds
        let mediaDelay = isHDR ? 2_400_000_000 : stoppedAppBackgroundMediaRebuildDelayNanoseconds
        appBackgroundResumeRecoveryTask = Task { @MainActor [weak self] in
            guard let self, await self.awaitAppBackgroundRecoveryStep(
                    delay: refreshDelay, recoveryGeneration: recoveryGen, mediaGeneration: mediaGen,
                    surfaceGeneration: surfaceGen),
                !self.finishStoppedBackgroundResumeIfAdvanced(from: baselineTime, generation: recoveryGen)
            else { return }
            let didRefresh = self.engine.refreshVideoOutputForPlaybackRecovery()
            self.refreshSurfaceLayout()
            if baselineTime > 0.25, let restoredTime = self.engine.seek(toTime: baselineTime) {
                self.updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
            }
            self.resumeEngineForRecovery(surfaceGeneration: surfaceGen)
            PlayerMetricsLog.record(.playbackRecovery, metricsID: self.metricsID, title: self.title, message:
                    "stage=manualResumeVideoOutput status=\(didRefresh ? "applied" : "unavailable") baseline=\(String(format: "%.2fs", baselineTime))"
            )
            guard await self.awaitAppBackgroundRecoveryStep(
                    delay: itemDelay, recoveryGeneration: recoveryGen, mediaGeneration: mediaGen,
                    surfaceGeneration: surfaceGen),
                !self.finishStoppedBackgroundResumeIfAdvanced(from: baselineTime, generation: recoveryGen)
            else { return }
            guard let restoredTime = self.engine.rebuildPlayerItemForPlaybackRecovery(at: baselineTime) else {
                self.startFullAppBackgroundMediaRebuild(
                    reason: "manual-resume-player-item-unavailable", baselineTime: baselineTime,
                    recoveryGeneration: recoveryGen)
                return }
            self.updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
            self.refreshSurfaceLayout()
            self.resumeEngineForRecovery(surfaceGeneration: surfaceGen)
            PlayerMetricsLog.record(.playbackRecovery, metricsID: self.metricsID, title: self.title, message:
                    "stage=manualResumePlayerItem status=applied bridge=reused target=\(String(format: "%.2fs", restoredTime))"
            )
            guard await self.awaitAppBackgroundRecoveryStep(
                    delay: mediaDelay, recoveryGeneration: recoveryGen, mediaGeneration: mediaGen,
                    surfaceGeneration: surfaceGen),
                !self.finishStoppedBackgroundResumeIfAdvanced(from: restoredTime, generation: recoveryGen)
            else { return }
            self.startFullAppBackgroundMediaRebuild(
                reason: "manual-resume-player-item-no-frame", baselineTime: restoredTime,
                recoveryGeneration: recoveryGen)
        }
    }
    private func finishStoppedBackgroundResumeIfAdvanced(from baselineTime: TimeInterval, generation: Int) -> Bool {
        guard hasPlaybackAdvancedAfterStoppedBackgroundResume(from: baselineTime) else { return false }
        finishAppBackgroundSurfaceRecoveryReveal()
        clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: generation)
        return true
    }
    private func hasPlaybackAdvancedAfterStoppedBackgroundResume(from baselineTime: TimeInterval) -> Bool {
        if let renderedTime = engine.currentRenderedVideoTime(), renderedTime.isFinite,
            renderedTime > baselineTime + 0.008
        { return true }
        let playbackTime = engine.snapshot(durationHint: durationHint).currentTime ?? currentTime
        return playbackTime.isFinite && playbackTime > baselineTime + 0.2
    }
    private func startFullAppBackgroundMediaRebuild(reason: String, baselineTime: TimeInterval, recoveryGeneration: Int)
    {
        clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: recoveryGeneration)
        PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                "stage=mediaRebuild status=started reason=app-background-\(reason) baseline=\(String(format: "%.2fs", baselineTime))"
        )
        rebuildMediaAfterPlaybackInterruption()
    }
    func cancelAppBackgroundResumeRecovery() {
        appBackgroundResumeRecoveryGeneration &+= 1
        appBackgroundResumeRecoveryTask?.cancel()
        appBackgroundResumeRecoveryTask = nil
    }
    private func clearAppBackgroundResumeRecoveryTaskIfCurrent(generation: Int) {
        guard generation == appBackgroundResumeRecoveryGeneration else { return }
        appBackgroundResumeRecoveryTask = nil
    }
    private func canContinueAppBackgroundResumeRecovery(mediaPreparationGeneration: Int, surfaceGeneration: Int) -> Bool
    {
        !isTerminated && wantsAutoplay && engine.hasMedia && errorMessage == nil && !isUserSeeking
            && self.mediaPreparationGeneration == mediaPreparationGeneration
            && canActivatePlayback(generation: surfaceGeneration)
    }
    private func performPlaybackRecovery(
        reason: PlaybackRecoveryWatchdogReason, baselineTime: TimeInterval, surfaceGeneration: Int) {
        guard canActivatePlayback(generation: surfaceGeneration) else {
            playbackRecoveryWatchdogTask = nil
            return }
        guard recoveryAttemptCount < maximumPlaybackRecoveryAttempts else {
            playbackRecoveryWatchdogTask = nil
            failPlaybackRecovery(reason: reason)
            return }
        diagnosticsStore.incrementRecoveryAttemptCount()
        playbackPhase = .recovering
        isPreparing = false
        isBuffering = true
        PlayerMetricsLog.logger.info(
            "playbackRecovery id=\(self.metricsID, privacy: .public) reason=\(reason.logTitle, privacy: .public) attempt=\(self.recoveryAttemptCount, privacy: .public) baseline=\(baselineTime, format: .fixed(precision: 2), privacy: .public)"
        )
        PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                "stage=surfaceRecover status=started reason=\(reason.logTitle) attempt=\(recoveryAttemptCount) baseline=\(String(format: "%.2fs", baselineTime))"
        )
        if reason == .stall, hasPresentedPlayback, !isLiveStream, recoveryAttemptCount >= 2,
            let restoredTime = engine.rebuildPlayerItemForPlaybackRecovery(at: baselineTime)
        {
            updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
            refreshSurfaceLayout()
            configurePictureInPictureIfNeeded()
            engine.play()
            engine.setPlaybackRate(playbackRate.rawValue)
            PlayerMetricsLog.record(.playbackRecovery, metricsID: metricsID, title: title, message:
                    "stage=stallPlayerItemRebuild status=applied bridge=reused attempt=\(recoveryAttemptCount) target=\(String(format: "%.2fs", restoredTime))"
            )
            schedulePlaybackRecoveryWatchdog(reason: reason)
            return
        }
        engine.recoverSurface()
        refreshSurfaceLayout()
        configurePictureInPictureIfNeeded()
        engine.play()
        engine.setPlaybackRate(playbackRate.rawValue)
        schedulePlaybackRecoveryWatchdog(reason: reason)
    }
    private func failPlaybackRecovery(reason: PlaybackRecoveryWatchdogReason) {
        let message = reason == .firstFrame ? "播放首帧长时间无响应" : "播放长时间无进展"
        let engineReason = engine.lastFailureReason
        let failureReason: HLSBridgeFailureReason
        if let engineReason, engineReason.category != .cancelled, engineReason.layer != .local {
            failureReason = engineReason
        } else {
            failureReason = HLSBridgeFailureReason(
                layer: .local, category: .terminalStall, statusCode: nil,
                urlHost: streamSource.videoURL?.host?.lowercased(), rangeDescription: nil, underlyingDescription: message)
        }
        PlayerMetricsLog.logger.error(
            "playbackRecoveryFailed id=\(self.metricsID, privacy: .public) reason=\(reason.logTitle, privacy: .public) attempts=\(self.recoveryAttemptCount, privacy: .public)"
        )
        recordPlaybackFailure(message: message, reason: failureReason)
        cancelDeferredBufferingIndicator()
        isPreparing = false
        isBuffering = false
        isPlaying = false
        playbackPhase = .failed(message)
        PlayerMetricsLog.record(.failed, metricsID: metricsID, title: title, message: message)
        onPlaybackFailureWithReason?(message, failureReason)
        onPlaybackFailure?(message)
        wantsAutoplay = false
    }
    private func acceptFirstFramePresentationFallback(currentTime playbackTime: TimeInterval?, source: String) -> Bool {
        guard !isTerminated, !hasPresentedPlayback, !isPlaybackSurfaceReady, engine.hasMedia, errorMessage == nil,
            surfaceView != nil, ActivePlaybackCoordinator.shared.isActive(self) else { return false }
        guard let image = firstUsablePlaybackSnapshotImage(
                currentSurfaceSnapshotImage(), surfaceView?.makePlaybackTransitionSnapshotImage()) else { return false }
        rememberUsablePlaybackSnapshotImage(image)
        let resolvedTime = max(playbackTime ?? currentTime, 0)
        if resolvedTime > 0 {
            _ = updatePlaybackTime(resolvedTime, force: currentTime <= 0, countsAsNaturalPlayback: false)
        }
        markPlaybackSurfaceReady()
        recordFirstFrameIfNeeded(currentTime: resolvedTime, source: source)
        return true
    }
    private func scheduleDeferredBufferingIndicator() {
        guard deferredBufferingIndicatorTask == nil else { return }
        let baselineTime = currentTime
        let baselineAttempt = recoveryAttemptCount
        let baselineMediaPreparationGeneration = mediaPreparationGeneration
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        deferredBufferingIndicatorTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.deferredBufferingIndicatorDelayNanoseconds)
            guard !Task.isCancelled, !self.isTerminated, self.hasPresentedPlayback, self.wantsAutoplay,
                self.engine.hasMedia, self.recoveryAttemptCount == baselineAttempt,
                self.mediaPreparationGeneration == baselineMediaPreparationGeneration,
                self.hasCurrentSurface(generation: baselineSurfaceGeneration) else {
                self.deferredBufferingIndicatorTask = nil
                return }
            let snapshot = self.engine.snapshot(durationHint: self.durationHint)
            if let snapshotTime = snapshot.currentTime, snapshotTime > baselineTime + 0.18 {
                _ = self.updatePlaybackTime(snapshotTime)
                self.playbackPhase = snapshot.isPlaying ? .playing : self.playbackPhase
                self.deferredBufferingIndicatorTask = nil
                return }
            if !self.isBuffering {
                self.diagnosticsStore.incrementBufferingCount()
                self.diagnosticsStore.setLastBufferingElapsedMilliseconds(self.elapsedMilliseconds())
                self.notifyBufferingPressureIfNeeded()
            }
            self.isPreparing = false
            self.isBuffering = true
            self.playbackPhase = .buffering
            PlayerMetricsLog.record(
                .buffering, metricsID: self.metricsID, title: self.title, message: self.elapsedMessage())
            self.schedulePlaybackRecoveryWatchdog(reason: .stall)
            self.deferredBufferingIndicatorTask = nil
        }
    }
    func cancelDeferredBufferingIndicator() {
        deferredBufferingIndicatorTask?.cancel()
        deferredBufferingIndicatorTask = nil
    }
    var shouldPauseTimeObserverForBackgroundAudio: Bool {
        isAppInBackgroundForNowPlaying && !isPictureInPictureActive
    }
    func pauseTimeObserverForBackgroundAudioIfNeeded() {
        guard shouldPauseTimeObserverForBackgroundAudio else { return }
        timeObserver?.invalidate()
        timeObserver = nil
    }
    private func resumeTimeObserverAfterBackgroundIfNeeded() {
        guard !isTerminated, !shouldPauseTimeObserverForBackgroundAudio else { return }
        if timeObserver == nil {
            rescheduleTimeObserverIfNeeded(force: true)
        }
        refreshPlaybackState()
    }
    private func startTimeObserver() {
        timeObserver?.invalidate()
        guard !shouldPauseTimeObserverForBackgroundAudio else {
            timeObserver = nil
            return
        }
        let timer = Timer(timeInterval: playbackStateRefreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isTerminated else { return }
                if self.shouldPauseTimeObserverForBackgroundAudio {
                    self.timeObserver?.invalidate()
                    self.timeObserver = nil
                    return
                }
                let baselineSurfaceGeneration = self.surfaceAttachmentGeneration
                guard self.hasCurrentSurface(generation: baselineSurfaceGeneration) else { return }
                self.refreshPlaybackState()
            }
        }
        timer.tolerance = PlayerPlaybackPollingPolicy.timerTolerance(for: playbackStateRefreshInterval)
        RunLoop.main.add(timer, forMode: .common)
        timeObserver = timer
    }
    func rescheduleTimeObserverIfNeeded(force: Bool = false) {
        if shouldPauseTimeObserverForBackgroundAudio {
            pauseTimeObserverForBackgroundAudioIfNeeded()
            return
        }
        let desiredInterval = desiredPlaybackStateRefreshInterval()
        guard force || timeObserver == nil || abs(desiredInterval - playbackStateRefreshInterval) > 0.05 else { return }
        playbackStateRefreshInterval = desiredInterval
        startTimeObserver()
    }
    private func desiredPlaybackStateRefreshInterval() -> TimeInterval {
        let env = PlaybackEnvironment.current
        let isTransitional = isPreparing || isBuffering || playbackPhase == .waitingForFirstFrame
            || playbackPhase == .recovering || playbackPhase == .seeking
        return PlayerPlaybackPollingPolicy.refreshInterval(
            isUserSeeking: isUserSeeking,
            isTransitional: isTransitional,
            hasActiveSponsorBlock: sponsorBlockEnabled && !sponsorBlockSegments.isEmpty && wantsAutoplay && engine.hasMedia,
            isActivelyPlaying: wantsAutoplay || isPlaying,
            playbackRate: playbackRate.rawValue,
            isPowerConstrained: env.isLowPowerModeEnabled || env.isThermallyConstrained)
    }
    func refreshPlaybackState() {
        guard !isTerminated else { return }
        guard ActivePlaybackCoordinator.shared.isActive(self) || !wantsAutoplay else { return }
        let baselineSurfaceGeneration = surfaceAttachmentGeneration
        syncEngineDiagnosticsForPeriodicRefresh()
        if let playbackErrorMessage = engine.playbackErrorMessage {
            if errorMessage != playbackErrorMessage { errorMessage = playbackErrorMessage }
            if isPreparing { isPreparing = false }
            if isPlaying { isPlaying = false }
            if wantsAutoplay { wantsAutoplay = false }
            let failedPhase: PlayerPlaybackPhase = .failed(playbackErrorMessage)
            if playbackPhase != failedPhase { playbackPhase = failedPhase }
            invalidatePictureInPicturePlaybackState()
            syncRemotePlaybackControls()
            return }
        let snapshot = engine.snapshot(durationHint: durationHint)
        if snapshot.isPlaying { recordManualResumeTransportPlaying(at: CACurrentMediaTime()) }
        updateSeekBufferProgressIfNeeded(snapshot)
        var acceptedSnapshotTime: TimeInterval?
        if let snapshotTime = snapshot.currentTime, updatePlaybackTime(snapshotTime) {
            acceptedSnapshotTime = currentTime
            if isPreparing { isPreparing = false }
            if isBuffering, hasPresentedPlayback, snapshot.isPlaying, !isAwaitingAppBackgroundSurfaceRecovery {
                isBuffering = false
            }
        }
        if let snapshotDuration = snapshot.duration { updateDuration(snapshotDuration) }
        if !hasPresentedPlayback, snapshot.isPlaying, hasCurrentSurface(generation: baselineSurfaceGeneration),
            acceptFirstFramePresentationFallback(currentTime: snapshot.currentTime, source: "snapshot")
        { acceptedSnapshotTime = snapshot.currentTime ?? currentTime }
        if wantsAutoplay, engine.hasMedia, !snapshot.isPlaying, errorMessage == nil,
            hasCurrentSurface(generation: baselineSurfaceGeneration) {
            engine.play()
            engine.setPlaybackRate(playbackRate.rawValue)
            if !hasPresentedPlayback, !isBuffering { isBuffering = true }
        }
        let shouldDisplayPlaying = snapshot.isPlaying || (wantsAutoplay && engine.hasMedia && errorMessage == nil)
        if isPlaying != shouldDisplayPlaying { isPlaying = shouldDisplayPlaying }
        if !clearUserSeekOverlayAfterPlaybackStartsIfNeeded(snapshot: snapshot) {
            if isPlaying { isPlaying = false }
            if isPreparing { isPreparing = false }
            if !isBuffering { isBuffering = true }
            if playbackPhase != .seeking { playbackPhase = .seeking }
            rescheduleTimeObserverIfNeeded(force: true)
            return }
        updatePhaseFromSnapshot(snapshot)
        if isSeekable != snapshot.isSeekable { isSeekable = snapshot.isSeekable }
        syncPictureInPictureState()
        if let snapshotTime = acceptedSnapshotTime { skipSponsorBlockSegmentIfNeeded(at: snapshotTime) }
        rescheduleTimeObserverIfNeeded()
    }
    private func updatePhaseFromSnapshot(_ snapshot: PlayerPlaybackSnapshot) {
        let nextPhase: PlayerPlaybackPhase
        if let errorMessage {
            nextPhase = .failed(errorMessage)
        } else if isAwaitingAppBackgroundSurfaceRecovery {
            if !isBuffering { isBuffering = true }
            nextPhase = .buffering
        } else if isPreparing {
            nextPhase = .preparing
        } else if playbackPhase == .recovering {
            if hasPresentedPlayback, snapshot.isPlaying { nextPhase = .playing } else { nextPhase = .recovering }
        } else if isBuffering {
            nextPhase = hasPresentedPlayback ? .buffering : .waitingForFirstFrame
        } else if snapshot.isPlaying {
            nextPhase = hasPresentedPlayback ? .playing : .waitingForFirstFrame
        } else if engine.hasMedia {
            nextPhase = wantsAutoplay ? .ready : .paused
        } else { nextPhase = .idle }
        if playbackPhase != nextPhase { playbackPhase = nextPhase }
    }
    @discardableResult func updatePlaybackTime(
        _ time: TimeInterval, force: Bool = false, countsAsNaturalPlayback: Bool = true) -> Bool {
        let normalizedTime = max(time, 0)
        guard force || !shouldIgnoreStalePlaybackTimeAfterForcedSeek(normalizedTime) else { return false }
        guard force || !shouldIgnoreStartupPlaybackTimeOutlier(normalizedTime) else { return false }
        if countsAsNaturalPlayback, normalizedTime > 0 {
            cancelDeferredBufferingIndicator()
            if hasPresentedPlayback, !isAwaitingAppBackgroundSurfaceRecovery {
                if isBuffering { isBuffering = false }
                if loadingProgress != 1 { loadingProgressStore.setLoadingProgress(1) }
            }
            recordStartupResumeRecoveryIfNeeded(currentTime: normalizedTime, source: "playbackTime")
            recordSeekRecoveryIfNeeded(currentTime: normalizedTime, source: "playbackTime")
        }
        if force || (currentTime <= 0 && normalizedTime > 0) || abs(currentTime - normalizedTime) >= 0.2 {
            currentTime = normalizedTime
            playbackClock.update(time: normalizedTime, duration: displayDuration, force: force)
            syncRemotePlaybackControls(forceNowPlayingTimeUpdate: force)
        } else if force {
            playbackClock.update(time: normalizedTime, duration: displayDuration, force: true)
            syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
        }
        if force {
            installForcedPlaybackTimeGuard(for: normalizedTime)
        } else { clearForcedPlaybackTimeGuardIfSatisfied(by: normalizedTime) }
        return true
    }
    func handleEngineFirstFrame(_ time: TimeInterval) {
        guard !isTerminated else { return }
        syncEnginePresentationSize()
        guard surfaceView != nil else {
            pendingEngineFirstFrameTime = max(time, 0)
            return }
        acceptEngineFirstFrame(time, source: "engine")
    }
    private func consumePendingEngineFirstFrameIfPossible() {
        guard let pendingEngineFirstFrameTime, !isTerminated, surfaceView != nil, engine.hasMedia, errorMessage == nil
        else { return }
        self.pendingEngineFirstFrameTime = nil
        acceptEngineFirstFrame(pendingEngineFirstFrameTime, source: "engine-deferred")
    }
    func schedulePendingEngineFirstFrameConsumptionIfNeeded(generation: Int) {
        guard pendingEngineFirstFrameTime != nil else { return }
        if !isTerminated, hasCurrentSurface(generation: generation), engine.hasMedia, errorMessage == nil {
            consumePendingEngineFirstFrameIfPossible()
            return
        }
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !self.isTerminated, self.hasCurrentSurface(generation: generation) else { return }
            self.consumePendingEngineFirstFrameIfPossible()
        }
    }
    func schedulePlaybackActivationAfterSurfaceAttachIfNeeded(generation: Int) {
        guard wantsAutoplay else { return }
        if engine.hasMedia, hasCurrentSurface(generation: generation),
            errorMessage == nil, ActivePlaybackCoordinator.shared.isActive(self)
        {
            if !hasPresentedPlayback {
                let didApplyPendingResume = applyPendingStartupResumeIfPossible()
                if !didApplyPendingResume {
                    if startupResumePolicy == .immediate { applyImmediateResumeTimeIfNeeded() }
                    startPreparedPlayback()
                }
            } else {
                startPreparedPlayback()
            }
            return
        }
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !self.isTerminated, self.hasCurrentSurface(generation: generation), self.wantsAutoplay,
                self.errorMessage == nil, ActivePlaybackCoordinator.shared.isActive(self) else { return }
            if self.engine.hasMedia { self.startPreparedPlayback() } else { self.prepareMediaAndPlay() }
        }
    }
    private func acceptEngineFirstFrame(_ time: TimeInterval, source: String) {
        syncEngineDiagnostics(force: true)
        if isUserSeeking, wantsAutoplay {
            guard clearUserSeekOverlayAfterPlaybackStartsIfNeeded(snapshot: engine.snapshot(durationHint: durationHint))
            else {
                isPlaying = false
                isPreparing = false
                isBuffering = true
                playbackPhase = .seeking
                loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.22))
                rescheduleTimeObserverIfNeeded(force: true)
                return }
        }
        markPlaybackSurfaceReady()
        recordFirstFrameIfNeeded(currentTime: time, source: source)
        recordStartupResumeRecoveryIfNeeded(currentTime: time, source: source)
        recordSeekRecoveryIfNeeded(currentTime: time, source: source)
        if time > 0 { _ = updatePlaybackTime(time, force: currentTime <= 0, countsAsNaturalPlayback: false) }
    }
    private func recordFirstFrameIfNeeded(currentTime: TimeInterval, source: String) {
        guard !didRecordFirstFrameEvent else { return }
        didRecordFirstFrameEvent = true
        let normalizedTime = max(currentTime, 0)
        PlayerMetricsLog.signpostEvent(
            "PlayerFirstFrame", message: "source=\(source) current=\(String(format: "%.2f", normalizedTime))")
        PlayerMetricsLog.logger.info(
            "firstFrame id=\(self.metricsID, privacy: .public) source=\(source, privacy: .public) elapsedMs=\(PlayerMetricsLog.elapsedMilliseconds(since: self.metricsStartTime), format: .fixed(precision: 1), privacy: .public) current=\(normalizedTime, format: .fixed(precision: 2), privacy: .public)"
        )
        #if DEBUG
            PlayerMetricsLog.recordStartupTraceEvent(metricsID: metricsID, event: "firstFrame",
                fields: ["source": source, "currentTime": String(format: "%.2f", normalizedTime)])
        #endif
        PlayerMetricsLog.record(.firstFrame, metricsID: metricsID, title: title,
            message: "\(elapsedMessage()) source=\(source) time=\(String(format: "%.2f", normalizedTime))s")
        diagnosticsStore.setFirstFrameElapsedMilliseconds(elapsedMilliseconds())
    }
    private func markPlaybackSurfaceReady() {
        let shouldNotifyFirstFrame = !hasPresentedPlayback
        let wasAwaitingAppBackgroundSurfaceRecovery = isAwaitingAppBackgroundSurfaceRecovery
        cancelDeferredBufferingIndicator()
        playbackRecoveryWatchdogTask?.cancel()
        playbackRecoveryWatchdogTask = nil
        diagnosticsStore.setRecoveryAttemptCount(0)
        isPlaybackSurfaceReady = true
        isCurrentPlaybackSurfaceReadyForDisplay = surfaceView != nil
        surfaceReadinessConfirmationTask?.cancel()
        surfaceReadinessConfirmationTask = nil
        hasPresentedPlayback = true
        completeSeamlessPlaybackHandoffIfNeeded()
        engine.setTemporaryAudioSuppressed(false)
        if shouldNotifyFirstFrame {
            if startupMediaWarmupTask == nil { startStartupMediaWarmup(for: streamSourceForPreparation()) }
            onFirstFramePresented?()
        }
        loadingProgressStore.setLoadingProgress(1)
        isPreparing = false
        if wasAwaitingAppBackgroundSurfaceRecovery {
            isCurrentPlaybackSurfaceReadyForDisplay = false
            isBuffering = true
            playbackPhase = .buffering
            return }
        isBuffering = false
        playbackPhase = .playing
    }
    private func updateDuration(_ newDuration: TimeInterval) {
        guard newDuration > 0 else { return }
        if let duration, abs(duration - newDuration) < 0.5 { return }
        duration = newDuration
        playbackClock.update(time: currentTime, duration: displayDuration, force: true)
        syncRemotePlaybackControls()
    }
    func recordPlaybackFailure(message: String, reason: HLSBridgeFailureReason?) {
        errorMessage = message
        diagnosticsStore.setLastFailureReason(reason)
    }
    func syncRemotePlaybackControls(forceNowPlayingTimeUpdate: Bool = false) {
        guard shouldPublishNowPlayingMetadata else {
            hasPublishedNowPlayingInCurrentBackgroundSession = false
            PlayerRemoteControlSession.shared.clearIfCurrent(self)
            return
        }
        if isAppInBackgroundForNowPlaying {
            hasPublishedNowPlayingInCurrentBackgroundSession = true
        }
        PlayerRemoteControlSession.shared.activate(for: self, forceNowPlayingTimeUpdate: forceNowPlayingTimeUpdate)
    }
    func handleEnginePlaybackState(_ state: PlayerEnginePlaybackState) {
        guard !isTerminated else { return }
        let wasPlaybackEnded = playbackPhase == .ended
        syncEngineDiagnostics()
        switch state {
        case .idle: cancelDeferredBufferingIndicator()
            isBuffering = false
            playbackPhase = .idle
        case .preparing: cancelDeferredBufferingIndicator()
            errorMessage = nil
            diagnosticsStore.setLastFailureReason(nil)
            isPreparing = true
            isBuffering = false
            if !hasPresentedPlayback {
                isPlaybackSurfaceReady = false
                isCurrentPlaybackSurfaceReadyForDisplay = false
            }
            loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.18))
            playbackPhase = .preparing
        case .ready: cancelDeferredBufferingIndicator()
            isPreparing = false
            isBuffering = false
            loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.86))
            errorMessage = nil
            diagnosticsStore.setLastFailureReason(nil)
            playbackPhase = hasPresentedPlayback ? .ready : .waitingForFirstFrame
            if wantsAutoplay { schedulePlaybackRecoveryWatchdog(reason: .firstFrame) }
        case .buffering: guard !isSurfaceMigrating else {
                isPreparing = false
                isBuffering = false
                isPlaying = true
                playbackPhase = .playing
                return }
            isPreparing = false
            loadingProgressStore.setLoadingProgress(max(loadingProgress, isUserSeeking && hasPresentedPlayback ? 0.22 : 0.72))
            if hasPresentedPlayback {
                if isBuffering {
                    playbackPhase = .buffering
                    schedulePlaybackRecoveryWatchdog(reason: .stall)
                } else {
                    playbackPhase = .playing
                    scheduleDeferredBufferingIndicator()
                }
            } else {
                if !isBuffering {
                    diagnosticsStore.incrementBufferingCount()
                    diagnosticsStore.setLastBufferingElapsedMilliseconds(elapsedMilliseconds())
                    notifyBufferingPressureIfNeeded()
                }
                isBuffering = true
                playbackPhase = .waitingForFirstFrame
                PlayerMetricsLog.record(.buffering, metricsID: metricsID, title: title, message: elapsedMessage())
                schedulePlaybackRecoveryWatchdog(reason: .firstFrame)
            }
        case .playing: recordManualResumeTransportPlaying(at: CACurrentMediaTime())
            if isUserSeeking {
                if wantsAutoplay {
                    guard clearUserSeekOverlayAfterPlaybackStartsIfNeeded(
                            snapshot: engine.snapshot(durationHint: durationHint)) else {
                        isPlaying = false
                        isPreparing = false
                        isBuffering = true
                        playbackPhase = .seeking
                        loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.22))
                        rescheduleTimeObserverIfNeeded(force: true)
                        return }
                } else {
                    wantsAutoplay = false
                    isPlaying = false
                    isPreparing = false
                    isBuffering = true
                    playbackPhase = .seeking
                    loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.22))
                    engine.pauseForUserScrub()
                    engine.setTemporaryAudioSuppressed(true)
                    rescheduleTimeObserverIfNeeded(force: true)
                    return }
            }
            cancelDeferredBufferingIndicator()
            isPlaying = true
            errorMessage = nil
            diagnosticsStore.setLastFailureReason(nil)
            isPreparing = false
            if hasPresentedPlayback, !isAwaitingAppBackgroundSurfaceRecovery {
                markPlaybackSurfaceReady()
            } else if hasPresentedPlayback {
                isBuffering = true
                playbackPhase = .buffering
            } else {
                isBuffering = true
                loadingProgressStore.setLoadingProgress(max(loadingProgress, 0.86))
                playbackPhase = .waitingForFirstFrame
                schedulePlaybackRecoveryWatchdog(reason: .firstFrame)
            }
        case .paused: guard !isSurfaceMigrating else {
                isPreparing = false
                isBuffering = false
                isPlaying = wantsAutoplay
                playbackPhase = wantsAutoplay ? .playing : .paused
                return }
            cancelDeferredBufferingIndicator()
            isPlaying = false
            isBuffering = isUserSeeking
            playbackPhase = isUserSeeking ? .seeking : .paused
        case .ended: cancelDeferredBufferingIndicator()
            isPreparing = false
            isBuffering = false
            isPlaying = false
            wantsAutoplay = false
            playbackPhase = .ended
        case .failed(let message): cancelDeferredBufferingIndicator()
            isPreparing = false
            isBuffering = false
            isPlaying = false
            recordPlaybackFailure(message: message ?? PlayerEngineError.unsupportedMedia.localizedDescription,
                reason: engine.lastFailureReason)
            playbackPhase = .failed(errorMessage)
            PlayerMetricsLog.record(.failed, metricsID: metricsID, title: title, message: errorMessage)
            onPlaybackFailureWithReason?(errorMessage, lastFailureReason)
            onPlaybackFailure?(errorMessage)
            wantsAutoplay = false
        }
        syncRemotePlaybackControls()
        rescheduleTimeObserverIfNeeded()
        if case .ended = state, !wasPlaybackEnded {
            Task { @MainActor [weak self] in
                guard let self, !self.isTerminated, self.playbackPhase == .ended else { return }
                self.onPlaybackEnded?()
            }
        }
    }
    private func notifyBufferingPressureIfNeeded() {
        guard bufferingCount >= 2, bufferingCount != lastBufferingPressureNotificationCount else { return }
        lastBufferingPressureNotificationCount = bufferingCount
        onBufferingPressure?(bufferingCount)
    }
    func handleEnginePlaybackIntentChange(_ wantsPlayback: Bool) {
        guard !isTerminated, !isUserSeeking else { return }
        if !wantsPlayback, isSurfaceMigrating {
            wantsAutoplay = true
            if engine.hasMedia { engine.play() }
            return }
        wantsAutoplay = wantsPlayback
        if !wantsPlayback {
            cancelDeferredBufferingIndicator()
            cancelSeekRecoveryTracking()
            isPlaying = false
            isBuffering = false
            if playbackPhase != .idle, playbackPhase != .ended { playbackPhase = .paused }
            invalidatePictureInPicturePlaybackState()
            syncRemotePlaybackControls()
        }
    }
    func handleEngineLoadingProgress(_ progress: Double) {
        let normalizedProgress = min(max(progress, 0), 0.98)
        guard !isTerminated else { return }
        updateSeekBufferProgressIfNeeded(engine.snapshot(durationHint: durationHint))
        guard isPreparing || isBuffering || isUserSeeking || playbackPhase == .seeking || playbackPhase == .buffering
                || playbackPhase == .recovering || !isPlaybackSurfaceReady else { return }
        guard normalizedProgress > loadingProgress + 0.01 else { return }
        loadingProgressStore.setLoadingProgress(normalizedProgress)
    }
    private func updateSeekBufferProgressIfNeeded(_ snapshot: PlayerPlaybackSnapshot) {
        guard let pending = pendingSeekRecoveryMetric, let targetTime = pending.targetTime, targetTime.isFinite,
            isUserSeeking || playbackPhase == .seeking || playbackPhase == .buffering || isBuffering else { return }
        let coverage = snapshot.bufferedCoverageProgress(around: targetTime)
        let seekProgress = min(max(0.22 + coverage * 0.76, 0.22), 0.98)
        if seekProgress > loadingProgress + 0.005 { loadingProgressStore.setLoadingProgress(seekProgress) }
        guard coverage >= 0.92, lastSeekBufferReadyMetricID != pending.id else { return }
        lastSeekBufferReadyMetricID = pending.id
        PlayerMetricsLog.record(.seek, metricsID: metricsID, title: title, message:
                "bufferReady reason=\(pending.reason) target=\(String(format: "%.2fs", targetTime)) coverage=\(String(format: "%.0f%%", coverage * 100))"
        )
    }
    func elapsedMessage() -> String { "\(elapsedMilliseconds())ms" }
    func elapsedMilliseconds() -> Int {
        Int(PlayerMetricsLog.elapsedMilliseconds(since: metricsStartTime).rounded())
    }
    func syncEngineDiagnostics(force: Bool = false) {
        syncEnginePresentationSize()
        if force { lastPeriodicEngineDiagnosticsSyncTime = CACurrentMediaTime() }
        let diagnostics = engine.diagnostics
        guard force || diagnostics != engineDiagnostics else { return }
        diagnosticsStore.setEngineDiagnostics(diagnostics)
    }
    private func syncEnginePresentationSize() {
        let nextSize = engine.presentationSize
        guard nextSize != videoPresentationSize else { return }
        videoPresentationSize = nextSize
    }
    private func syncEngineDiagnosticsForPeriodicRefresh() {
        if isPreparing || isBuffering || isUserSeeking || playbackPhase == .waitingForFirstFrame
            || playbackPhase == .recovering || playbackPhase == .seeking {
            syncEngineDiagnostics()
            return }
        let now = CACurrentMediaTime()
        let minimumInterval: TimeInterval = (wantsAutoplay || isPlaying) ? 2.5 : 4.0
        guard now - lastPeriodicEngineDiagnosticsSyncTime >= minimumInterval else { return }
        lastPeriodicEngineDiagnosticsSyncTime = now
        syncEngineDiagnostics()
    }
    func setSponsorBlockSegments(_ segments: [SponsorBlockSegment], isEnabled: Bool,
        preservesSkippedIDs: Bool = false,
        onSegmentSkipped: (@Sendable (SponsorBlockSkipEvent) async -> Void)? = nil) {
        sponsorBlockSegments = segments.filter(\.isSkippable).sorted { $0.startTime < $1.startTime }
        sponsorBlockEnabled = isEnabled
        self.onSponsorBlockSegmentSkipped = onSegmentSkipped
        if !preservesSkippedIDs {
            skippedSponsorBlockIDs.removeAll()
            sponsorBlockReportedIDs.removeAll()
            dismissRecentSponsorBlockSkipNotice()
        }
        sponsorBlockSearchIndex = 0
        if !isEnabled || (activeSponsorBlockSegment.map { active in
            !sponsorBlockSegments.contains(where: { $0.id == active.id })
        } ?? false) {
            activeSponsorBlockSegment = nil
        }
        if !isEnabled { dismissRecentSponsorBlockSkipNotice() }
        rescheduleTimeObserverIfNeeded()
    }
    func setSponsorBlockEnabled(_ isEnabled: Bool) {
        sponsorBlockEnabled = isEnabled
        if !isEnabled {
            if activeSponsorBlockSegment != nil { activeSponsorBlockSegment = nil }
            dismissRecentSponsorBlockSkipNotice()
        }
        rescheduleTimeObserverIfNeeded()
    }
    func dismissRecentSponsorBlockSkipNotice() {
        sponsorBlockNoticeDismissTask?.cancel()
        sponsorBlockNoticeDismissTask = nil
        if recentSponsorBlockSkipNotice != nil { recentSponsorBlockSkipNotice = nil }
    }
    func undoRecentSponsorBlockSkip() {
        guard !isTerminated, let notice = recentSponsorBlockSkipNotice else { return }
        dismissRecentSponsorBlockSkipNotice()
        skippedSponsorBlockIDs.insert(notice.segmentID)
        let targetTime = max(notice.fromTime, 0)
        if let restoredTime = engine.seek(toTime: targetTime) {
            updatePlaybackTime(restoredTime, force: true, countsAsNaturalPlayback: false)
        } else {
            updatePlaybackTime(targetTime, force: true, countsAsNaturalPlayback: false)
        }
        Haptics.light()
        AccessibilityNotification.Announcement("已撤回跳过").post()
        invalidatePictureInPicturePlaybackState()
    }
    private func presentSponsorBlockSkipNotice(segment: SponsorBlockSegment, fromTime: TimeInterval, toTime: TimeInterval) {
        sponsorBlockNoticeDismissTask?.cancel()
        let notice = SponsorBlockSkipNotice(
            segmentID: segment.id, categoryTitle: segment.title, fromTime: fromTime, toTime: toTime)
        recentSponsorBlockSkipNotice = notice
        AccessibilityNotification.Announcement(notice.accessibilityAnnouncement).post()
        let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        let duration = PlayerSponsorBlockSkipFeedbackPolicy.autoDismissDuration(
            isAssistiveTechnologyActive: isAssistive)
        let noticeID = notice.id
        sponsorBlockNoticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled, self.recentSponsorBlockSkipNotice?.id == noticeID else { return }
            self.recentSponsorBlockSkipNotice = nil
            self.sponsorBlockNoticeDismissTask = nil
        }
    }
    private func skipSponsorBlockSegmentIfNeeded(at time: TimeInterval) {
        guard sponsorBlockEnabled, engine.hasMedia, wantsAutoplay, canActivatePlayback(), !sponsorBlockSegments.isEmpty
        else {
            if activeSponsorBlockSegment != nil { activeSponsorBlockSegment = nil }
            return }
        guard let segment = sponsorBlockSegment(at: time) else {
            if activeSponsorBlockSegment != nil { activeSponsorBlockSegment = nil }
            return }
        if activeSponsorBlockSegment != segment { activeSponsorBlockSegment = segment }
        guard !skippedSponsorBlockIDs.contains(segment.id) else { return }
        guard let skippedTo = engine.seek(toTime: segment.endTime) else { return }
        skippedSponsorBlockIDs.insert(segment.id)
        updatePlaybackTime(skippedTo, force: true, countsAsNaturalPlayback: false)
        PlayerMetricsLog.logger.info(
            "sponsorBlockSkipped id=\(self.metricsID, privacy: .public) category=\(segment.category, privacy: .public) from=\(time, format: .fixed(precision: 2), privacy: .public) to=\(skippedTo, format: .fixed(precision: 2), privacy: .public)"
        )
        if wantsAutoplay {
            guard canActivatePlayback() else { return }
            engine.play()
            engine.setPlaybackRate(playbackRate.rawValue)
        }
        invalidatePictureInPicturePlaybackState()
        presentSponsorBlockSkipNotice(segment: segment, fromTime: time, toTime: skippedTo)
        reportSponsorBlockSkip(segment, from: time)
    }
    private func sponsorBlockSegment(at time: TimeInterval) -> SponsorBlockSegment? {
        if sponsorBlockSearchIndex >= sponsorBlockSegments.count {
            sponsorBlockSearchIndex = max(sponsorBlockSegments.count - 1, 0)
        }
        while sponsorBlockSearchIndex > 0,
            time < max(sponsorBlockSegments[sponsorBlockSearchIndex].startTime - sponsorBlockPrerollTolerance, 0)
        { sponsorBlockSearchIndex -= 1 }
        while sponsorBlockSearchIndex < sponsorBlockSegments.count {
            let segment = sponsorBlockSegments[sponsorBlockSearchIndex]
            let startBoundary = max(segment.startTime - sponsorBlockPrerollTolerance, 0)
            let endBoundary = max(segment.endTime - sponsorBlockTailTolerance, startBoundary)
            if time < startBoundary { return nil }
            if time < endBoundary { return segment }
            sponsorBlockSearchIndex += 1
        }
        return nil
    }
    private func reportSponsorBlockSkip(_ segment: SponsorBlockSegment, from time: TimeInterval) {
        guard !sponsorBlockReportedIDs.contains(segment.id), let onSponsorBlockSegmentSkipped else { return }
        sponsorBlockReportedIDs.insert(segment.id)
        let event = SponsorBlockSkipEvent(segment: segment, fromTime: time, skippedAt: Date())
        let taskID = UUID()
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await onSponsorBlockSegmentSkipped(event)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, !self.isTerminated else { return }
                self.sponsorBlockSkipReportTasks[taskID] = nil
            }
        }
        sponsorBlockSkipReportTasks[taskID] = task
    }
    func togglePictureInPicture() {
        guard isPictureInPictureEnabled else {
            stopPictureInPictureIfNeeded()
            return }
        configurePictureInPictureIfNeeded()
        if pictureInPictureController == nil, engine.supportsPictureInPicture {
            engine.togglePictureInPicture()
            isPictureInPictureActive = engine.isPictureInPictureActive
            return }
        guard let pictureInPictureController else { return }
        if pictureInPictureController.isPictureInPictureActive {
            cancelPictureInPictureStartRetryTask()
            pictureInPictureController.stopPictureInPicture()
        } else {
            if pictureInPictureController.isPictureInPicturePossible {
                pictureInPictureController.startPictureInPicture()
            } else {
                cancelPictureInPictureStartRetryTask()
                let retryGeneration = advancePictureInPictureStartRetryGeneration()
                let controller = pictureInPictureController
                pictureInPictureStartRetryTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard let self, !Task.isCancelled, !self.isTerminated,
                        self.pictureInPictureStartRetryGeneration == retryGeneration,
                        self.pictureInPictureController === controller, ActivePlaybackCoordinator.shared.isActive(self)
                    else { return }
                    if controller.isPictureInPicturePossible { controller.startPictureInPicture() }
                    self.clearPictureInPictureStartRetryTaskIfCurrent(retryGeneration)
                }
            }
        }
    }
    var isEligibleForExitPictureInPicture: Bool {
        guard !isTerminated, playbackContentMode == .video else { return false }
        return isPlaying || (wantsAutoplay && (hasPresentedPlayback || isBuffering))
    }
    func setAutomaticPictureInPictureFromInlineAllowed(_ allowed: Bool) {
        guard allowsAutomaticPictureInPictureFromInline != allowed else { return }
        allowsAutomaticPictureInPictureFromInline = allowed
        let effectiveAutoInline = isPictureInPictureEnabled && allowed
        pictureInPictureController?.canStartPictureInPictureAutomaticallyFromInline = effectiveAutoInline
        engine.setAutomaticPictureInPictureFromInlineAllowed(allowed)
        surfaceView?.setAutomaticPictureInPictureFromInlineAllowed(allowed)
        applyPictureInPicturePreferenceToNativePlaybackController()
        syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
    }
    func startPictureInPictureForMiniPlayer(
        maxWaitNanoseconds: UInt64 = 1_500_000_000, onFailure: @escaping @MainActor () -> Void) {
        cancelMiniPlayerPictureInPictureStartTracking()
        guard !isTerminated, playbackContentMode == .video else {
            onFailure()
            return }
        if !isPictureInPictureEnabled { setPictureInPictureEnabled(true) } else { configurePictureInPictureIfNeeded() }
        if pictureInPictureController == nil, engine.supportsPictureInPicture {
            if !engine.isPictureInPictureActive { engine.togglePictureInPicture() }
            syncPictureInPictureState()
            if !isPictureInPictureActive { onFailure() }
            return }
        guard let controller = pictureInPictureController else {
            onFailure()
            return }
        if controller.isPictureInPictureActive {
            syncPictureInPictureState()
            return }
        pictureInPictureMiniPlayerFailureHandler = onFailure
        isTrackingMiniPlayerPictureInPictureStart = true
        didReceiveMiniPlayerPictureInPictureWillStart = false
        miniPlayerPictureInPictureIssueCount = 0
        let initialLayerReady = engine.pictureInPictureContentSource()?.playerLayer?.isReadyForDisplay == true
        let initialHasWindow = surfaceView?.window != nil
        let initialBounds = "\(surfaceView?.bounds ?? .zero)"
        PlayerMetricsLog.diagnostic(
            "pipMiniStart begin possible=\(controller.isPictureInPicturePossible) active=\(controller.isPictureInPictureActive) selfActive=\(isPictureInPictureActive) layerReady=\(initialLayerReady) hasWindow=\(initialHasWindow) bounds=\(initialBounds)"
        )
        let retryGeneration = advancePictureInPictureStartRetryGeneration()
        let attemptIssueStart: @MainActor (String) -> Void = { [weak self, weak controller] reason in
            guard let self, !self.isTerminated, self.pictureInPictureStartRetryGeneration == retryGeneration,
                let activeController = self.pictureInPictureController ?? controller,
                !self.didReceiveMiniPlayerPictureInPictureWillStart, !activeController.isPictureInPictureActive,
                !self.isPictureInPictureActive, activeController.isPictureInPicturePossible else { return }
            self.miniPlayerPictureInPictureIssueCount += 1
            let layerReady = self.engine.pictureInPictureContentSource()?.playerLayer?.isReadyForDisplay == true
            let hasWindow = self.surfaceView?.window != nil
            PlayerMetricsLog.diagnostic(
                "pipMiniStart issue=\(reason) attempt=\(self.miniPlayerPictureInPictureIssueCount) layerReady=\(layerReady) possible=\(activeController.isPictureInPicturePossible) hasWindow=\(hasWindow)"
            )
            activeController.startPictureInPicture()
        }
        pictureInPictureMiniPlayerStartTimeoutTask = Task { @MainActor [weak self, weak controller] in
            @MainActor func cancelIfStarted(_ player: PlayerStateViewModel) -> Bool {
                guard player.didReceiveMiniPlayerPictureInPictureWillStart
                        || player.pictureInPictureController?.isPictureInPictureActive == true
                        || controller?.isPictureInPictureActive == true || player.isPictureInPictureActive
                else { return false }
                player.cancelMiniPlayerPictureInPictureStartTracking()
                return true
            }
            let settleStartUptime = CACurrentMediaTime()
            try? await Task.sleep(nanoseconds: 20_000_000)
            for _ in 0..<12 {
                guard let self, !Task.isCancelled, !self.isTerminated,
                    self.pictureInPictureStartRetryGeneration == retryGeneration else { return }
                if cancelIfStarted(self) { return }
                let activeController = self.pictureInPictureController ?? controller
                let layerReady = self.engine.pictureInPictureContentSource()?.playerLayer?.isReadyForDisplay == true
                if activeController?.isPictureInPicturePossible == true, layerReady { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            guard let self, !Task.isCancelled, !self.isTerminated,
                self.pictureInPictureStartRetryGeneration == retryGeneration, !cancelIfStarted(self) else { return }
            if let activeController = self.pictureInPictureController ?? controller {
                if activeController.isPictureInPicturePossible {
                    attemptIssueStart("afterCommit")
                } else {
                    let expectedID = ObjectIdentifier(activeController)
                    self.pictureInPicturePossibleObservation = activeController.observe(
                        \.isPictureInPicturePossible, options: [.initial, .new]
                    ) { [weak self] observedController, change in
                        let observedID = ObjectIdentifier(observedController)
                        let isPossible = change.newValue ?? observedController.isPictureInPicturePossible
                        Task { @MainActor [weak self] in
                            guard let self, !self.isTerminated,
                                self.pictureInPictureStartRetryGeneration == retryGeneration,
                                observedID == expectedID,
                                self.pictureInPictureController.map({ ObjectIdentifier($0) == expectedID }) ?? true,
                                isPossible || self.pictureInPictureController?.isPictureInPicturePossible == true
                            else { return }
                            self.pictureInPicturePossibleObservation?.invalidate()
                            self.pictureInPicturePossibleObservation = nil
                            if self.miniPlayerPictureInPictureIssueCount == 0 { attemptIssueStart("kvo") }
                        }
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, !self.isTerminated, self.pictureInPictureStartRetryGeneration == retryGeneration,
                !cancelIfStarted(self) else { return }
            if self.miniPlayerPictureInPictureIssueCount < 2 {
                self.configurePictureInPictureIfNeeded()
                attemptIssueStart("retry")
            }
            let elapsedNanoseconds = UInt64(max(0, CACurrentMediaTime() - settleStartUptime) * 1_000_000_000)
            let remainingNanoseconds =
                maxWaitNanoseconds > elapsedNanoseconds ? maxWaitNanoseconds - elapsedNanoseconds : 200_000_000
            try? await Task.sleep(nanoseconds: remainingNanoseconds)
            guard !Task.isCancelled, !self.isTerminated, self.pictureInPictureStartRetryGeneration == retryGeneration,
                !cancelIfStarted(self) else { return }
            let finalLayerReady = self.engine.pictureInPictureContentSource()?.playerLayer?.isReadyForDisplay == true
            let finalPossible = (self.pictureInPictureController ?? controller)?.isPictureInPicturePossible ?? false
            let finalActive = (self.pictureInPictureController ?? controller)?.isPictureInPictureActive ?? false
            PlayerMetricsLog.diagnostic(
                "pipMiniStart timeout possible=\(finalPossible) active=\(finalActive) selfActive=\(self.isPictureInPictureActive) issueCount=\(self.miniPlayerPictureInPictureIssueCount) layerReady=\(finalLayerReady) hasWindow=\(self.surfaceView?.window != nil)"
            )
            let failure = self.pictureInPictureMiniPlayerFailureHandler
            self.cancelMiniPlayerPictureInPictureStartTracking()
            failure?()
        }
    }
    func schedulePictureInPictureEnabled(_ enabled: Bool, from surface: VideoSurfaceContainerView) {
        // Even a request matching the current value supersedes an earlier queued change.
        pictureInPicturePreferenceGeneration &+= 1
        let generation = pictureInPicturePreferenceGeneration
        guard isPictureInPictureEnabled != (enabled && playbackContentMode == .video) else { return }
        DispatchQueue.main.async { [weak self, weak surface] in
            guard let self, self.pictureInPicturePreferenceGeneration == generation,
                let surface, self.surfaceView === surface, surface.isBound(to: self) else { return }
            self.setPictureInPictureEnabled(enabled)
        }
    }
    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        pictureInPicturePreferenceGeneration &+= 1
        let effectiveIsEnabled = isEnabled && playbackContentMode == .video
        guard isPictureInPictureEnabled != effectiveIsEnabled else { return }
        isPictureInPictureEnabled = effectiveIsEnabled
        engine.setPictureInPictureEnabled(effectiveIsEnabled)
        pictureInPictureController?.canStartPictureInPictureAutomaticallyFromInline =
            effectiveIsEnabled && allowsAutomaticPictureInPictureFromInline
        surfaceView?.setPictureInPictureEnabled(effectiveIsEnabled)
        applyPictureInPicturePreferenceToNativePlaybackController()
        if !effectiveIsEnabled {
            let wasCustomPictureInPictureActive = pictureInPictureController?.isPictureInPictureActive == true
            stopPictureInPictureIfNeeded()
            if !wasCustomPictureInPictureActive { releasePictureInPictureControllerIfDisabled() }
        } else { configurePictureInPictureIfNeeded() }
        invalidatePictureInPicturePlaybackState()
        syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
    }
    func stopPictureInPictureIfNeeded() {
        cancelPictureInPictureStartRetryTask()
        if pictureInPictureController?.isPictureInPictureActive == true {
            pictureInPictureController?.stopPictureInPicture()
        }
        engine.stopPictureInPictureIfNeeded()
        syncPictureInPictureState()
    }
    var isAppInBackground: Bool { UIApplication.shared.applicationState == .background }
    private func pauseForBackgroundPictureInPictureDismissal() {
        pictureInPictureInlineRecoveryTask?.cancel()
        pictureInPictureInlineRecoveryTask = nil
        pause()
    }
    private func handlePictureInPictureWillStop() {
        shouldPausePlaybackAfterPictureInPictureStops = isAppInBackground
        if shouldPausePlaybackAfterPictureInPictureStops { pauseForBackgroundPictureInPictureDismissal() }
    }
    private func handlePictureInPictureDidStop(isNativeController: Bool) {
        if isNativeController { isNativePictureInPictureActive = false }
        let shouldPause = shouldPausePlaybackAfterPictureInPictureStops || isAppInBackground
        shouldPausePlaybackAfterPictureInPictureStops = false
        syncPictureInPictureState()
        releasePictureInPictureControllerIfDisabled()
        cancelMiniPlayerPictureInPictureStartTracking()
        onPictureInPictureDidStop?()
        guard !isTerminated else { return }
        guard !shouldPause else {
            pauseForBackgroundPictureInPictureDismissal()
            return }
        if !isNativeController, !isPictureInPictureActive, let view = surfaceView, engine.usesNativePlaybackControls,
            prefersNativePlaybackControls, nativePlaybackController == nil
        { attachSurface(view, prefersNativePlaybackControls: true, preservesReadinessDuringSurfaceHandoff: true) }
        schedulePictureInPictureInlineRecovery()
    }
    private func restoreUserInterfaceAfterPictureInPictureStopIfNeeded() async -> Bool {
        if shouldPausePlaybackAfterPictureInPictureStops || isAppInBackground {
            shouldPausePlaybackAfterPictureInPictureStops = true
            pauseForBackgroundPictureInPictureDismissal()
            return false
        }
        return await restoreUserInterfaceForPictureInPictureStop?() ?? true
    }
    func restoreInlinePlaybackFromPictureInPictureIfNeeded() async -> Bool {
        syncPictureInPictureState()
        guard isPictureInPictureActive else { return false }
        // This path is driven by the already-visible player when the app becomes active.
        // Route restoration is only needed for the system PiP restore delegate.
        stopPictureInPictureIfNeeded()
        schedulePictureInPictureInlineRecovery()
        return true
    }
    private func schedulePictureInPictureInlineRecovery(delayNanoseconds: UInt64 = 180_000_000) {
        pictureInPictureInlineRecoveryTask?.cancel()
        pictureInPictureInlineRecoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard let self, !Task.isCancelled, !self.isTerminated else { return }
            self.pictureInPictureInlineRecoveryTask = nil
            self.recoverInlinePlaybackAfterPictureInPictureStop()
        }
    }
    private func recoverInlinePlaybackAfterPictureInPictureStop() {
        guard !isTerminated else { return }
        syncPictureInPictureState()
        guard ActivePlaybackCoordinator.shared.isActive(self) else { return }
        if timeObserver == nil { startTimeObserver() }
        if surfaceView != nil {
            engine.recoverSurface()
            refreshSurfaceLayout()
            stabilizeSurfaceLayoutAfterGeometryChange()
        }
        configurePictureInPictureIfNeeded()
        guard engine.hasMedia else {
            if wantsAutoplay { prepareMediaAndPlay() }
            return }
        if wantsAutoplay {
            engine.play()
            engine.setPlaybackRate(playbackRate.rawValue)
        }
        let snapshot = engine.snapshot(durationHint: durationHint)
        if let snapshotTime = snapshot.currentTime {
            _ = updatePlaybackTime(snapshotTime, countsAsNaturalPlayback: false)
        }
        if let snapshotDuration = snapshot.duration { updateDuration(snapshotDuration) }
        if hasPresentedPlayback, surfaceView != nil {
            isPlaybackSurfaceReady = true
            isCurrentPlaybackSurfaceReadyForDisplay = true
        }
        if isPreparing { isPreparing = false }
        if isBuffering, hasPresentedPlayback, snapshot.isPlaying, !isAwaitingAppBackgroundSurfaceRecovery {
            isBuffering = false
        }
        refreshPlaybackState()
        rescheduleTimeObserverIfNeeded(force: true)
    }
    @discardableResult private func advancePictureInPictureStartRetryGeneration() -> Int {
        pictureInPictureStartRetryGeneration &+= 1
        return pictureInPictureStartRetryGeneration
    }
    func cancelPictureInPictureStartRetryTask() {
        pictureInPictureStartRetryTask?.cancel()
        pictureInPictureStartRetryTask = nil
        cancelMiniPlayerPictureInPictureStartTracking()
        advancePictureInPictureStartRetryGeneration()
    }
    private func cancelMiniPlayerPictureInPictureStartTracking() {
        pictureInPicturePossibleObservation?.invalidate()
        pictureInPicturePossibleObservation = nil
        pictureInPictureMiniPlayerStartTimeoutTask?.cancel()
        pictureInPictureMiniPlayerStartTimeoutTask = nil
        pictureInPictureMiniPlayerFailureHandler = nil
        isTrackingMiniPlayerPictureInPictureStart = false
        didReceiveMiniPlayerPictureInPictureWillStart = false
        miniPlayerPictureInPictureIssueCount = 0
    }
    private func clearPictureInPictureStartRetryTaskIfCurrent(_ generation: Int) {
        guard pictureInPictureStartRetryGeneration == generation else { return }
        pictureInPictureStartRetryTask = nil
    }
    func configurePictureInPictureIfNeeded() {
        guard isPictureInPictureEnabled, !engine.supportsPictureInPicture,
            AVPictureInPictureController.isPictureInPictureSupported(),
            let contentSource = engine.pictureInPictureContentSource() else { return }
        let layerID = contentSource.playerLayer.map { ObjectIdentifier($0) }
        if didConfigurePictureInPicture, let existing = pictureInPictureController,
            configuredPictureInPictureLayerID == layerID {
            existing.canStartPictureInPictureAutomaticallyFromInline =
                isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
            return }
        if let existing = pictureInPictureController {
            guard !existing.isPictureInPictureActive else { return }
            releasePictureInPictureController()
        }
        let controller = AVPictureInPictureController(contentSource: contentSource)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline =
            isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
        pictureInPictureController = controller
        configuredPictureInPictureLayerID = layerID
        didConfigurePictureInPicture = true
    }
    private func releasePictureInPictureControllerIfDisabled() {
        guard !isPictureInPictureEnabled else { return }
        releasePictureInPictureController()
    }
    func releasePictureInPictureController() {
        guard let controller = pictureInPictureController, !controller.isPictureInPictureActive else { return }
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.delegate = nil
        pictureInPictureController = nil
        configuredPictureInPictureLayerID = nil
        didConfigurePictureInPicture = false
    }
    func applyPictureInPicturePreferenceToNativePlaybackController() {
        guard let nativePlaybackController else { return }
        let effectivePictureInPictureEnabled = (nativePlaybackController as? NativeFullScreenPlayerViewController)?
            .nativeAllowsPictureInPicturePlaybackOverride ?? isPictureInPictureEnabled
        let isSupportedAndEnabled =
            effectivePictureInPictureEnabled && AVPictureInPictureController.isPictureInPictureSupported()
        nativePlaybackController.allowsPictureInPicturePlayback = isSupportedAndEnabled
        nativePlaybackController.canStartPictureInPictureAutomaticallyFromInline =
            isSupportedAndEnabled && isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
    }
    func invalidatePictureInPicturePlaybackState() {
        pictureInPictureController?.invalidatePlaybackState()
        engine.invalidatePictureInPicturePlaybackState()
        syncPictureInPictureState()
    }
    func syncPictureInPictureState() {
        let nextActive = isNativePictureInPictureActive || pictureInPictureController?.isPictureInPictureActive == true
            || engine.isPictureInPictureActive
        if isPictureInPictureActive != nextActive {
            isPictureInPictureActive = nextActive
            if nextActive && timeObserver == nil && !isTerminated {
                rescheduleTimeObserverIfNeeded(force: true)
            }
            if !isTerminated {
                syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true)
            }
        }
    }
    #if DEBUG
        var hasConfiguredPictureInPictureControllerForTesting: Bool { pictureInPictureController != nil }
    #endif
}

nonisolated private final class PictureInPictureRestoreCompletion: @unchecked Sendable {
    private let handler: (Bool) -> Void
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func callAsFunction(_ didRestore: Bool) { handler(didRestore) }
}

extension PlayerStateViewModel: AVPictureInPictureControllerDelegate {
    private nonisolated func dispatchIfCurrentPiPController(
        _ controller: AVPictureInPictureController, _ action: @escaping @MainActor (PlayerStateViewModel) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, !self.isTerminated, self.pictureInPictureController === controller else { return }
            action(self)
        }
    }
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self, !self.isTerminated, self.pictureInPictureController === pictureInPictureController,
                self.isPictureInPictureEnabled else {
                pictureInPictureController.stopPictureInPicture()
                return }
            PlayerMetricsLog.diagnostic("pipDelegate willStart id=\(self.metricsID)")
            self.didReceiveMiniPlayerPictureInPictureWillStart = true
            let didChange = !self.isPictureInPictureActive
            self.isPictureInPictureActive = true
            if didChange { self.syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true) }
            self.cancelMiniPlayerPictureInPictureStartTracking()
        }
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        dispatchIfCurrentPiPController(pictureInPictureController) { player in
            player.didReceiveMiniPlayerPictureInPictureWillStart = true
            let didChange = !player.isPictureInPictureActive
            player.isPictureInPictureActive = true
            if didChange { player.syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true) }
            player.cancelMiniPlayerPictureInPictureStartTracking()
            player.onPictureInPictureDidStart?()
        }
    }
    nonisolated func pictureInPictureControllerWillStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        dispatchIfCurrentPiPController(pictureInPictureController) { $0.handlePictureInPictureWillStop() }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        dispatchIfCurrentPiPController(pictureInPictureController) { player in
            PlayerMetricsLog.diagnostic("pipDelegate didStop id=\(player.metricsID)")
            player.handlePictureInPictureDidStop(isNativeController: false)
        }
    }
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        let completion = PictureInPictureRestoreCompletion(completionHandler)
        Task { @MainActor [weak self] in
            guard let self, !self.isTerminated, self.pictureInPictureController === pictureInPictureController else {
                completion(false)
                return }
            completion(await self.restoreUserInterfaceAfterPictureInPictureStopIfNeeded())
        }
    }
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error
    ) {
        dispatchIfCurrentPiPController(pictureInPictureController) { player in
            let nsError = error as NSError
            let layerReady = player.engine.pictureInPictureContentSource()?.playerLayer?.isReadyForDisplay == true
            PlayerMetricsLog.diagnostic(
                "pipDelegate failedToStart id=\(player.metricsID) domain=\(nsError.domain) code=\(nsError.code) desc=\(nsError.localizedDescription) issueCount=\(player.miniPlayerPictureInPictureIssueCount) tracking=\(player.isTrackingMiniPlayerPictureInPictureStart) layerReady=\(layerReady) hasWindow=\(player.surfaceView?.window != nil)"
            )
            let didChange = player.isPictureInPictureActive
            player.isPictureInPictureActive = false
            if didChange { player.syncRemotePlaybackControls(forceNowPlayingTimeUpdate: true) }
            if player.isTrackingMiniPlayerPictureInPictureStart && player.miniPlayerPictureInPictureIssueCount < 2 {
                return }
            player.releasePictureInPictureControllerIfDisabled()
            player.errorMessage = "画中画启动失败：\(error.localizedDescription)"
            let failureHandler = player.pictureInPictureMiniPlayerFailureHandler
            player.cancelMiniPlayerPictureInPictureStartTracking()
            failureHandler?()
            player.onPictureInPictureFailedToStart?()
        }
    }
}

extension PlayerStateViewModel: AVPlayerViewControllerDelegate {
    private nonisolated func dispatchIfCurrentNativeController(
        _ controller: AVPlayerViewController, _ action: @escaping @MainActor (PlayerStateViewModel) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, !self.isTerminated, self.nativePlaybackController === controller else { return }
            action(self)
        }
    }
    func setNativeFullScreenPresented(_ presented: Bool, in scene: UIWindowScene?) {
        guard !isTerminated else { return }
        isNativeFullScreenPresented = presented
    }
    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
        willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        MainActor.assumeIsolated {
            let fullscreenController = coordinator.viewController(forKey: .to) ?? playerViewController
            fullscreenController.overrideUserInterfaceStyle = .dark
            fullscreenController.viewIfLoaded?.overrideUserInterfaceStyle = .dark
            if !self.isTerminated, self.nativePlaybackController === playerViewController {
                let scene = fullscreenController.viewIfLoaded?.window?.windowScene
                    ?? playerViewController.viewIfLoaded?.window?.windowScene
                let lease = NativeFullscreenOrientationLease.shared
                lease.onRelease = { [weak self] in
                    guard let self, !self.isTerminated, NativePlaybackControlsExperiment.stored() else { return }
                    AppOrientationLock.update(to: .allButUpsideDown, in: scene)
                }
                print(
                    "[NativeFullscreen] AVKit willBegin scene=\(scene != nil) controllerPlayer=\(playerViewController.player != nil)"
                )
                self.setNativeFullScreenPresented(true, in: scene)
                if lease.phase == nil {
                    lease.beginEntry(target: NativeFullscreenOrientationLease.fullscreenTargetOrientation(
                            presentationSize: playerViewController.player?.currentItem?.presentationSize ?? .zero,
                            currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
                            deviceOrientation: UIDevice.current.orientation),
                        entry: scene?.effectiveGeometry.interfaceOrientation ?? .portrait, scene: scene,
                        orientationController: fullscreenController)
                }
            }
            coordinator.animate(alongsideTransition: { _ in
                MainActor.assumeIsolated {
                    fullscreenController.overrideUserInterfaceStyle = .dark
                    fullscreenController.viewIfLoaded?.overrideUserInterfaceStyle = .dark
                }
            }) { context in
                MainActor.assumeIsolated {
                    guard !context.isCancelled else {
                        self.dispatchIfCurrentNativeController(playerViewController) { player in
                            NativeFullscreenOrientationLease.shared.cancel()
                            player.isNativeFullScreenPresented = false
                        }
                        return
                    }
                    NativeFullscreenOrientationLease.shared.beginFullscreenRotation()
                }
            }
        }
    }
    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
        willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        MainActor.assumeIsolated {
            dispatchIfCurrentNativeController(playerViewController) { player in
                print("[NativeFullscreen] AVKit willEnd")
                NativeFullscreenOrientationLease.shared.beginRestore()
                player.isNativeFullScreenPresented = false
            }
            coordinator.animate(alongsideTransition: nil) { context in
                MainActor.assumeIsolated {
                    guard !context.isCancelled else { return }
                    self.dispatchIfCurrentNativeController(playerViewController) { _ in
                        NativeFullscreenOrientationLease.shared.finishRestoreIfNeeded()
                    }
                }
            }
        }
    }
    nonisolated func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        dispatchIfCurrentNativeController(playerViewController) { player in
            player.isNativePictureInPictureActive = true
            player.syncPictureInPictureState()
        }
    }
    nonisolated func playerViewControllerDidStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        dispatchIfCurrentNativeController(playerViewController) { player in
            player.isNativePictureInPictureActive = true
            player.syncPictureInPictureState()
        }
    }
    nonisolated func playerViewControllerWillStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        dispatchIfCurrentNativeController(playerViewController) { $0.handlePictureInPictureWillStop() }
    }
    nonisolated func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        dispatchIfCurrentNativeController(playerViewController) {
            $0.handlePictureInPictureDidStop(isNativeController: true)
        }
    }
    nonisolated func playerViewController(_ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        let completion = PictureInPictureRestoreCompletion(completionHandler)
        Task { @MainActor [weak self] in
            guard let self, !self.isTerminated, self.nativePlaybackController === playerViewController else {
                completion(false)
                return }
            completion(await self.restoreUserInterfaceAfterPictureInPictureStopIfNeeded())
        }
    }
    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError error: Error) {
        dispatchIfCurrentNativeController(playerViewController) { player in
            player.isNativePictureInPictureActive = false
            player.syncPictureInPictureState()
            player.errorMessage = "画中画启动失败：\(error.localizedDescription)"
        }
    }
}
