import AVFoundation
import AVKit
import CoreImage
import Foundation
import OSLog
import QuartzCore
import SwiftUI
import UIKit
import os

extension AVPlayerHLSBridgeEngine {
    func attachSurface(_ surface: UIView) {
        pendingSurfaceDetachTask?.cancel()
        pendingSurfaceDetachTask = nil
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        videoSurfaceSuspendedAt = nil
        surfaceView = surface
        PlaybackDiagnosticsExperiment.onDisplayPolicyChange = { [weak self] in self?.refreshDisplayDynamicRangePolicy()
        }
        PlaybackHitchMonitor.shared.setNetworkSnapshotProvider { [weak self] in
            self?.hlsBridge?.remoteDownloadSnapshot() ?? (0, 0, 0)
        }
        if let playerViewController {
            configureNativePlaybackController(playerViewController)
            removePlayerLayer()
        } else {
            let layer = ensurePlayerLayer(in: surface)
            layer.player = player
        }
        refreshSurfaceLayout()
    }
    func detachSurface(_ surface: UIView) {
        guard surfaceView === surface else { return }
        pendingSurfaceDetachTask?.cancel()
        let detachedSurface = surface
        pendingSurfaceDetachTask = Task { @MainActor [weak self, weak detachedSurface] in
            await Task.yield()
            guard let self, let detachedSurface, !Task.isCancelled,
                self.surfaceView == nil || self.surfaceView === detachedSurface else { return }
            self.removePlayerLayer()
            self.pendingSurfaceDetachTask = nil
        }
        surfaceView = nil
    }
    func refreshSurfaceLayout() {
        guard !isStopped else { return }
        AVPlayerLayoutCoordinator.shared.apply(playerLayer: playerLayer, in: surfaceView, gravity: videoGravity)
    }
    func recoverSurface() { recoverSurface(forcingControllerRebind: true) }
    func recoverSurfaceForSeekResume() { recoverSurface(forcingControllerRebind: false) }
    func recoverSurface(forcingControllerRebind: Bool) {
        guard !isStopped else { return }
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        videoSurfaceSuspendedAt = nil
        #if DEBUG
            debugRecoveryEvent("recoverSurfaceStart", fields: [:])
            debugAudioPhase = "recoverSurface"
            defer {
                debugAudioPhase = "other"
                debugRecoveryEvent("recoverSurfaceComplete", fields: [:])
            }
        #endif
        configureAudioSession()
        if let playerViewController {
            let needsControllerRebind = forcingControllerRebind || playerViewController.player !== player
                || !playerViewController.isReadyForDisplay
            if needsControllerRebind {
                // AVPlayerViewController owns the active video layer for normal video
                // playback. Reassigning its player forces a fresh drawable after a
                // long screen lock, where the item can remain ready but its layer is
                // no longer rendering frames. Disable implicit CA actions so the
                // player layer cannot visually slide into place on foreground return.
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                UIView.performWithoutAnimation {
                    if playerViewController.player != nil { playerViewController.player = nil }
                    playerViewController.player = player
                    configureNativePlaybackController(playerViewController)
                    playerViewController.view.setNeedsLayout()
                    playerViewController.view.layoutIfNeeded()
                    playerViewController.view.setNeedsDisplay()
                    playerViewController.view.layer.setNeedsDisplay()
                }
                CATransaction.commit()
            }
            return }
        guard let surfaceView else { return }
        let layer = ensurePlayerLayer(in: surfaceView)
        if layer.player != nil { layer.player = nil }
        layer.player = player
        layer.isHidden = false
        layer.opacity = 1
        refreshSurfaceLayout()
        layer.setNeedsLayout()
        layer.setNeedsDisplay()
    }
    func cancelFrameSeedTasks() {
        asyncFirstFrameSeedTask?.cancel()
        asyncFirstFrameSeedTask = nil
        recoveryFrameCacheTask?.cancel()
        recoveryFrameCacheTask = nil
        idleVideoOutputDetachTask?.cancel()
        idleVideoOutputDetachTask = nil
        didAttemptInitialRecoveryFrameSeed = false
    }
    func resetSeekProtectionAndWatchdogs() {
        seekWarmups.cancelAll()
        seekProtectionReleaseTask?.cancel()
        seekProtectionReleaseTask = nil
        seekProtectionTargetTime = nil
        seekProtectionAppliedAt = nil
        automaticallyWaitsBeforeSeekProtection = nil
        lastSeekFinishedAt = nil
        isSeekProtectionActive = false
        cancelFirstFrameWatchdog()
        cancelTerminalStallWatchdog()
    }
    @discardableResult func refreshVideoOutputForPlaybackRecovery() -> Bool {
        guard source?.playbackContentMode != .audioOnly, !isStopped, let item = playerItem, player.currentItem === item
        else {
            recoverSurface()
            return false
        }
        cancelFrameSeedTasks()
        if let videoOutput { item.remove(videoOutput) }
        videoOutput = nil
        attachVideoOutput(to: item)
        recoverSurface()
        ensurePeriodicTimeObserver()
        scheduleIdleVideoOutputDetach(afterNanoseconds: 1_800_000_000, reason: "backgroundRecoverySettled")
        return true
    }
    @discardableResult func rebuildPlayerItemForPlaybackRecovery(at time: TimeInterval) -> TimeInterval? {
        guard !isStopped, let source, let bridge = hlsBridge, !isDirectLiveHLS,
            let oldItem = playerItem, player.currentItem === oldItem else { return nil }
        let startedAt = CACurrentMediaTime()
        let targetTime = time.isFinite ? max(time, 0) : 0
        let recoveryGeneration = playbackGeneration &+ 1
        var playlistComponents = URLComponents(url: bridge.masterPlaylistURL, resolvingAgainstBaseURL: false)
        var queryItems = playlistComponents?.queryItems ?? []
        queryItems.removeAll { $0.name == "recovery" }
        queryItems.append(URLQueryItem(name: "recovery", value: String(recoveryGeneration)))
        playlistComponents?.queryItems = queryItems
        let recoveryPlaylistURL = playlistComponents?.url ?? bridge.masterPlaylistURL
        let asset = AVURLAsset(url: recoveryPlaylistURL)
        let item = AVPlayerItem(asset: asset)
        Self.applyDolbyVisionMetadataPolicy(to: item, source: source)
        playbackGeneration = recoveryGeneration
        silencePlayerImmediately()
        player.cancelPendingPrerolls()
        oldItem.cancelPendingSeeks()
        if let videoOutput { oldItem.remove(videoOutput) }
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        resetSeekProtectionAndWatchdogs()
        isPerformingSeek = false
        seekGeneration &+= 1
        videoOutput = nil
        didReportFirstFrame = false
        isStartupFastStartActive = true
        lastRecordedAccessLogStallCount = 0
        lastPlaybackFailureReason = nil
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        playerItem = item
        currentItemCreatedAt = CACurrentMediaTime()
        didLogCurrentItemReady = false
        retainedAssets = [asset]
        configureStartupBuffering(for: item, source: source)
        attachVideoOutput(to: item)
        player.replaceCurrentItem(with: item)
        oldItem.asset.cancelLoading()
        player.automaticallyWaitsToMinimizeStalling = NativePlaybackControlsExperiment.stored()
        ensurePeriodicTimeObserver()
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: recoveryGeneration)
        onLoadingProgressChange?(0.72)
        publishPlaybackState(.buffering)
        let restoredTime = seek(toTime: targetTime) ?? targetTime
        recoverSurface()
        if item.status == .readyToPlay { handleCurrentItemReadyToPlay(item) }
        recordPrepareStage(source: source, stage: "recovery-item", startedAt: startedAt,
            extra: "bridge=reused target=\(String(format: "%.2fs", restoredTime))")
        return restoredTime
    }
    @discardableResult func switchToExternalDirectStream(url: URL, headers: [String: String]) -> Bool {
        guard !isStopped else { return false }
        let rawSeconds = player.currentTime().seconds
        let resumeTarget = rawSeconds.isFinite ? max(rawSeconds - mediaTimeOffset, 0) : 0
        let shouldPlay = wantsPlayback || player.rate > 0 || (viewModel?.wantsAutoplay == true)
        let options: [String: Any]? = headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        playbackGeneration &+= 1
        let generation = playbackGeneration
        let oldItem = playerItem
        itemReadinessTimeoutTask?.cancel()
        itemReadinessTimeoutTask = nil
        cancelFrameSeedTasks()
        resetSeekProtectionAndWatchdogs()
        removeCurrentItemObservers()
        removePeriodicTimeObserver()
        if let videoOutput, let oldItem { oldItem.remove(videoOutput) }
        oldItem?.cancelPendingSeeks()
        oldItem?.asset.cancelLoading()
        videoOutput = nil
        hlsBridge?.stop()
        hlsBridge = nil
        liveHLSProxy?.stop()
        liveHLSProxy = nil
        mediaTimeOffset = 0
        didReportFirstFrame = false
        lastPlaybackFailureReason = nil
        isStartupFastStartActive = false
        isDirectLiveHLS = (source?.isLiveStream == true) && (url.isLikelyHLSManifest || source?.isLiveHLS == true)
        didSeekDirectLiveHLS = false
        pendingExternalDirectStreamResumeTime = (resumeTarget > 1 && source?.isLiveStream != true) ? resumeTarget : nil
        playerItem = item
        currentItemCreatedAt = CACurrentMediaTime()
        didLogCurrentItemReady = false
        retainedAssets = [asset]
        isTemporaryAudioSuppressed = false
        wantsPlayback = shouldPlay
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        applyTargetAudioState()
        player.replaceCurrentItem(with: item)
        ensurePeriodicTimeObserver()
        observeCurrentItem(item)
        scheduleItemReadinessTimeout(for: item, generation: generation)
        publishPlaybackState(.buffering)
        if item.status == .readyToPlay {
            handleCurrentItemReadyToPlay(item)
        } else if shouldPlay {
            beginPlayback()
        }
        return true
    }
    @discardableResult func warmPausedPlaybackForRecovery() -> Bool {
        guard !isStopped, !wantsPlayback, let item = playerItem, player.currentItem === item else { return false }
        shouldPrerollPausedRecoveryAfterSeek = true
        if !isPerformingSeek { startPausedRecoveryPrerollIfNeeded() }
        deactivateAudioSessionIfPossible()
        return true
    }
    func setViewModel(_ viewModel: PlayerStateViewModel?) { self.viewModel = viewModel }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard videoGravity != gravity else { return }
        videoGravity = gravity
        playerViewController?.videoGravity = gravity
        playerLayer?.videoGravity = gravity
    }
    func setContentOverlay(_ overlay: AnyView?) {
        contentOverlay = overlay
        installContentOverlayIfPossible()
    }
    func attachNativePlaybackController(_ controller: AVPlayerViewController) {
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        videoSurfaceSuspendedAt = nil
        if playerViewController !== controller { releaseNativePlaybackController() }
        playerViewController = controller
        configureNativePlaybackController(controller)
        installContentOverlayIfPossible()
        removePlayerLayer()
    }
    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        isPictureInPictureEnabled = isEnabled
        if let playerViewController { configureNativePlaybackController(playerViewController) }
    }
    func setAutomaticPictureInPictureFromInlineAllowed(_ isAllowed: Bool) {
        guard allowsAutomaticPictureInPictureFromInline != isAllowed else { return }
        allowsAutomaticPictureInPictureFromInline = isAllowed
        if let playerViewController { configureNativePlaybackController(playerViewController) }
    }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        // Configure before the app leaves the foreground. Skipping our own pause
        // alone leaves AVPlayer's automatic background policy free to stop video.
        // Changing this policy preserves the current item, buffer and play rate.
        player.audiovisualBackgroundPlaybackPolicy = isEnabled ? .continuesIfPossible : .automatic
    }
    func suspendVideoSurfaceForBackgroundPlayback() {
        // Disconnect visual sinks before AVKit/WindowServer tears down foreground
        // video surfaces so AVPlayer continues audio-only playback without stalling.
        let shouldContinuePlayback = wantsPlayback && !isStopped && player.currentItem != nil
        isVideoSurfaceSuspendedForBackgroundPlayback = true
        videoSurfaceSuspendedAt = CACurrentMediaTime()
        if let playerViewController, playerViewController.player != nil { playerViewController.player = nil }
        if let playerLayer, playerLayer.player != nil { playerLayer.player = nil }
        if shouldContinuePlayback, player.rate == 0 || player.timeControlStatus == .paused {
            PlayerMetricsLog.logger.info("avPlayerBackgroundSurfaceSuspend resuming paused player")
            beginPlayback()
        }
    }
    func restoreVideoSurfaceAfterBackgroundPlayback() {
        guard isVideoSurfaceSuspendedForBackgroundPlayback else { return }
        isVideoSurfaceSuspendedForBackgroundPlayback = false
        videoSurfaceSuspendedAt = nil
        if let playerViewController {
            if playerViewController.player !== player { playerViewController.player = player }
            configureNativePlaybackController(playerViewController)
            playerViewController.view.setNeedsLayout()
            playerViewController.view.setNeedsDisplay()
            playerViewController.view.layer.setNeedsDisplay()
        } else if let surfaceView {
            let layer = ensurePlayerLayer(in: surfaceView)
            if layer.player !== player { layer.player = player }
            refreshSurfaceLayout()
        }
    }
    func detachNativePlaybackController(_ controller: AVPlayerViewController) {
        guard playerViewController === controller else { return }
        releaseNativePlaybackController()
    }
    /// Portrait paging reuses one AVKit controller. The previous model's deferred stop can run
    /// after the next engine has already attached its player to that same controller.
    func releaseNativePlaybackController() {
        let controller = playerViewController
        controllerReadyForDisplayObserver = nil
        playerViewController = nil
        removeContentOverlayHostingController()
        if let controller, controller.player === player { controller.player = nil }
    }
    func configureNativePlaybackController(_ controller: AVPlayerViewController) {
        if controller.player !== player { controller.player = player }
        applyDisplayDynamicRangePolicy(to: controller)
        if controller.videoGravity != videoGravity { controller.videoGravity = videoGravity }
        let effectivePictureInPictureEnabled =
            (controller as? NativeFullScreenPlayerViewController)?.nativeAllowsPictureInPicturePlaybackOverride
            ?? isPictureInPictureEnabled
        let isPictureInPictureAllowed =
            effectivePictureInPictureEnabled && AVPictureInPictureController.isPictureInPictureSupported()
        controller.allowsPictureInPicturePlayback = isPictureInPictureAllowed
        controller.canStartPictureInPictureAutomaticallyFromInline =
            isPictureInPictureAllowed && isPictureInPictureEnabled && allowsAutomaticPictureInPictureFromInline
        controller.requiresLinearPlayback = false
        controller.updatesNowPlayingInfoCenter = false
        controller.view.backgroundColor = .black
        observeControllerReadyForDisplay(controller)
        if controller.isReadyForDisplay { reportFirstFrameIfPossible() }
    }
    func installContentOverlayIfPossible() {
        guard let overlay = contentOverlay, let playerViewController,
            let containerView = playerViewController.contentOverlayView else {
            if contentOverlay == nil { removeContentOverlayHostingController() }
            return }
        if contentOverlayContainerView !== containerView { removeContentOverlayHostingController() }
        containerView.backgroundColor = .clear
        containerView.isOpaque = false
        containerView.isUserInteractionEnabled = true
        if let contentOverlayHostingController {
            contentOverlayHostingController.rootView = overlay
            contentOverlayHostingController.view.isUserInteractionEnabled = false
        } else {
            let hostingController = UIHostingController(rootView: overlay)
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            hostingController.view.backgroundColor = .clear
            hostingController.view.isOpaque = false
            hostingController.view.isUserInteractionEnabled = false
            containerView.addSubview(hostingController.view)
            NSLayoutConstraint.activate([
                hostingController.view.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                hostingController.view.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                hostingController.view.topAnchor.constraint(equalTo: containerView.topAnchor),
                hostingController.view.bottomAnchor.constraint(equalTo: containerView.bottomAnchor), ])
            contentOverlayHostingController = hostingController
            contentOverlayContainerView = containerView
        }
    }
    func removeContentOverlayHostingController() {
        guard let contentOverlayHostingController else {
            contentOverlayContainerView = nil
            return }
        if contentOverlayHostingController.parent != nil { contentOverlayHostingController.willMove(toParent: nil) }
        contentOverlayHostingController.view.removeFromSuperview()
        if contentOverlayHostingController.parent != nil { contentOverlayHostingController.removeFromParent() }
        self.contentOverlayHostingController = nil
        contentOverlayContainerView = nil
    }
    func removePlayerLayer() {
        playerLayer?.player = nil
        playerLayer?.removeFromSuperlayer()
        layerReadyForDisplayObserver = nil
        playerLayer = nil
    }
    func ensurePlayerLayer(in surface: UIView) -> AVPlayerLayer {
        if let playerLayer {
            if playerLayer.superlayer !== surface.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                playerLayer.removeFromSuperlayer()
                surface.layer.insertSublayer(playerLayer, at: 0)
                CATransaction.commit()
            }
            if playerLayer.player == nil { playerLayer.player = player }
            if layerReadyForDisplayObserver == nil { observeLayerReadyForDisplay(playerLayer) }
            applyDisplayDynamicRangePolicy(to: playerLayer)
            AVPlayerLayoutCoordinator.shared.apply(playerLayer: playerLayer, in: surface, gravity: videoGravity)
            return playerLayer
        }
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = videoGravity
        layer.backgroundColor = UIColor.black.cgColor
        applyDisplayDynamicRangePolicy(to: layer)
        AVPlayerLayoutCoordinator.shared.apply(playerLayer: layer, in: surface, gravity: videoGravity)
        layer.needsDisplayOnBoundsChange = false
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer.insertSublayer(layer, at: 0)
        CATransaction.commit()
        playerLayer = layer
        observeLayerReadyForDisplay(layer)
        if layer.isReadyForDisplay { reportFirstFrameIfPossible() }
        return layer
    }
    func refreshDisplayDynamicRangePolicy() {
        if let playerViewController { applyDisplayDynamicRangePolicy(to: playerViewController) }
        if let playerLayer { applyDisplayDynamicRangePolicy(to: playerLayer) }
    }
    func applyDisplayDynamicRangePolicy(to controller: AVPlayerViewController) {
        let isHDR = source?.dynamicRange.isHDR == true
        let preferredRange: AVDisplayDynamicRange = isHDR ? .high : .standard
        if controller.preferredDisplayDynamicRange != preferredRange {
            controller.preferredDisplayDynamicRange = preferredRange
        }
        let toneMapMode: CALayer.ToneMapMode = isHDR ? .never : .automatic
        if controller.view.layer.toneMapMode != toneMapMode { controller.view.layer.toneMapMode = toneMapMode }
        logDisplayDynamicRangePolicyIfNeeded(target: "controller", isHDR: isHDR)
    }
    func applyDisplayDynamicRangePolicy(to layer: AVPlayerLayer) {
        let isHDR = source?.dynamicRange.isHDR == true
        let preferredRange: CALayer.DynamicRange =
            isHDR ? (PlaybackDiagnosticsExperiment.constrainedHighHDR ? .constrainedHigh : .high) : .standard
        if layer.preferredDynamicRange != preferredRange { layer.preferredDynamicRange = preferredRange }
        let toneMapMode: CALayer.ToneMapMode = isHDR ? .never : .automatic
        if layer.toneMapMode != toneMapMode { layer.toneMapMode = toneMapMode }
        logDisplayDynamicRangePolicyIfNeeded(target: "layer", isHDR: isHDR)
    }
    func logDisplayDynamicRangePolicyIfNeeded(target: String, isHDR: Bool) {
        let summary =
            "target=\(target) hdr=\(isHDR) preferred=\(isHDR ? "high" : "standard") toneMap=\(isHDR ? "never" : "automatic")"
        guard lastDisplayDynamicRangePolicySummary != summary else { return }
        lastDisplayDynamicRangePolicySummary = summary
        PlayerMetricsLog.logger.info("avPlayerDisplayDynamicRangePolicy \(summary, privacy: .public)")
        guard let metricsID = source?.metricsID, !metricsID.isEmpty else { return }
        Task { @MainActor [summary] in
            PlayerMetricsLog.record(.manifestStage, metricsID: metricsID, message: "displayPolicy \(summary)")
        }
    }
}

nonisolated extension URL {
    fileprivate var isLikelyHLSManifest: Bool {
        pathExtension.localizedCaseInsensitiveCompare("m3u8") == .orderedSame
            || absoluteString.range(of: ".m3u8", options: .caseInsensitive) != nil
    }
}
