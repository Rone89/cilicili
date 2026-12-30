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
    func recoveryBufferSnapshot() -> PlayerPlaybackSnapshot? {
        guard let item = player.currentItem else { return nil }
        let time = displayTime(fromPlayerTime: player.currentTime().seconds)
        let duration = resolvedDuration(durationHint: nil)
        return PlayerPlaybackSnapshot(
            currentTime: time.isFinite && time >= 0 ? time : nil, duration: duration > 0 ? duration : nil,
            isPlaying: player.rate > 0, isSeekable: item.status == .readyToPlay,
            bufferedRanges: bufferedRanges(for: item), bufferObservationAvailable: true)
    }
    func snapshot(durationHint: TimeInterval?) -> PlayerPlaybackSnapshot {
        let currentSeconds = displayTime(fromPlayerTime: player.currentTime().seconds)
        let durationSeconds = resolvedDuration(durationHint: durationHint)
        let item = player.currentItem
        if item != nil, hlsBridge != nil {
            syncProxyPlaybackTransferState()
        }
        let status = item?.status
        let isActivelySeeking = isPerformingSeek || viewModel?.isUserSeeking == true
        return PlayerPlaybackSnapshot(
            currentTime: currentSeconds.isFinite && currentSeconds >= 0 ? currentSeconds : nil,
            renderedVideoTime: shouldReportRenderedVideoTimeForSeekRecovery ? sampledRenderedVideoTime(
                    cachesFrameImage: !isActivelySeeking && playerViewController == nil, prefersAsyncFrameCache: true)
                : nil, requiresRenderedVideoTimeForRecovery: shouldReportRenderedVideoTimeForSeekRecovery,
            duration: durationSeconds > 0 ? durationSeconds : durationHint, isPlaying: player.rate > 0,
            isSeekable: status == .readyToPlay || (durationHint ?? 0) > 0,
            bufferedRanges: item.map(bufferedRanges(for:)) ?? [], bufferObservationAvailable: item != nil)
    }
    func currentVideoFrameImage() -> UIImage? {
        guard let videoOutput, player.currentItem === playerItem else { return lastVideoFrameImage }
        let hostTime = CACurrentMediaTime()
        let hostItemTime = videoOutput.itemTime(forHostTime: hostTime)
        var displayTime = CMTime.invalid
        #if DEBUG
            let copyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let copiedPixelBuffer = videoOutput.copyPixelBuffer(forItemTime: hostItemTime, itemTimeForDisplay: &displayTime)
        #if DEBUG
            debugRecordRecoveryWork("frameImageCopy", startedAt: copyStartedAt)
        #endif
        if let pixelBuffer = copiedPixelBuffer {
            #if DEBUG
                debugObserveRecoveryVideoSample(
                    displayTime.isValid ? self.displayTime(fromPlayerTime: displayTime.seconds) : nil,
                    origin: .frameImage)
            #endif
            return cacheVideoFrameImage(from: pixelBuffer)
        }
        let currentItemTime = player.currentTime()
        #if DEBUG
            let fallbackCopyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let fallbackPixelBuffer = videoOutput.copyPixelBuffer(forItemTime: currentItemTime, itemTimeForDisplay: nil)
        #if DEBUG
            debugRecordRecoveryWork("frameImageCopy", startedAt: fallbackCopyStartedAt)
        #endif
        guard let pixelBuffer = fallbackPixelBuffer else { return lastVideoFrameImage }
        return cacheVideoFrameImage(from: pixelBuffer)
    }
    func currentRenderedVideoTime() -> TimeInterval? { sampledRenderedVideoTime(cachesFrameImage: false) }
    func sampledRenderedVideoTime(cachesFrameImage: Bool, prefersAsyncFrameCache: Bool = false) -> TimeInterval?
    {
        guard let videoOutput, player.currentItem === playerItem else { return nil }
        let hostItemTime = videoOutput.itemTime(forHostTime: CACurrentMediaTime())
        var itemDisplayTime = CMTime.invalid
        #if DEBUG
            let copyStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let copiedPixelBuffer = videoOutput.copyPixelBuffer(
            forItemTime: hostItemTime, itemTimeForDisplay: &itemDisplayTime)
        #if DEBUG
            debugRecordRecoveryWork(cachesFrameImage ? "snapshotCopy" : "renderedTimeCopy", startedAt: copyStartedAt)
        #endif
        guard let pixelBuffer = copiedPixelBuffer else {
            #if DEBUG
                debugObserveRecoveryVideoSample(nil, origin: cachesFrameImage ? .snapshot : .renderedTime)
            #endif
            return nil
        }
        #if DEBUG
            debugObserveRecoveryVideoSample(
                itemDisplayTime.isValid ? displayTime(fromPlayerTime: itemDisplayTime.seconds) : nil,
                origin: cachesFrameImage ? .snapshot : .renderedTime)
        #endif
        if cachesFrameImage {
            if prefersAsyncFrameCache {
                let fastBlackCheck = Self.pixelBufferLooksLikeBlackFrame(pixelBuffer)
                if fastBlackCheck == false {
                    seedRecoveryFrameImageAsynchronously(from: pixelBuffer, requiresBlackFrameCheck: false)
                } else if fastBlackCheck == nil {
                    seedRecoveryFrameImageAsynchronously(from: pixelBuffer, requiresBlackFrameCheck: true)
                }
            } else { _ = cacheVideoFrameImage(from: pixelBuffer) }
        }
        let playerTime =
            itemDisplayTime.isValid && itemDisplayTime.seconds.isFinite ? itemDisplayTime.seconds : hostItemTime.seconds
        let renderedTime = displayTime(fromPlayerTime: playerTime)
        guard renderedTime.isFinite, renderedTime >= 0 else { return nil }
        return renderedTime
    }
    func currentSurfaceSnapshotImage() -> UIImage? {
        #if DEBUG
            let startedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
            defer { debugRecordRecoveryWork("surfaceSnapshot", startedAt: startedAt) }
        #endif
        return surfaceView?.biliRenderedSnapshotImage()
    }
    func attachVideoOutput(to item: AVPlayerItem) {
        guard source?.playbackContentMode != .audioOnly else {
            videoOutput = nil
            return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        output.suppressesPlayerRendering = false
        item.add(output)
        videoOutput = output
    }
    func ensureVideoOutputAttached(to item: AVPlayerItem) {
        guard source?.playbackContentMode != .audioOnly else { return }
        if let existing = videoOutput, item.outputs.contains(where: { $0 === existing }) { return }
        attachVideoOutput(to: item)
    }
    /// Keeping `AVPlayerItemVideoOutput` attached for the lifetime of its `AVPlayerItem` avoids forcing
    /// AVFoundation / FigVideoQueue to rebuild the active display pipeline (which causes a 2–6 frame black flash
    /// ~16–50ms after first frame presentation on iOS 26/27). Cleanup still occurs on item replacement / stop.
    nonisolated static let shouldDetachVideoOutputDuringActivePlayback = false
    func detachVideoOutputIfIdle(reason: String) {
        guard Self.shouldDetachVideoOutputDuringActivePlayback else { return }
        guard didReportFirstFrame, !shouldReportRenderedVideoTimeForSeekRecovery,
            recoveryFrameCacheTask == nil, asyncFirstFrameSeedTask == nil,
            lastVideoFrameImage != nil || didAttemptInitialRecoveryFrameSeed
        else { return }
        #if DEBUG
            if debugRecoveryTraceID != nil { return }
        #endif
        guard let output = videoOutput else { return }
        playerItem?.remove(output)
        if let currentItem = player.currentItem, currentItem !== playerItem {
            currentItem.remove(output)
        }
        videoOutput = nil
        PlayerMetricsLog.logger.info("avPlayerVideoOutput detached reason=\(reason, privacy: .public)")
    }
    func scheduleIdleVideoOutputDetach(afterNanoseconds delay: UInt64, reason: String) {
        idleVideoOutputDetachTask?.cancel()
        let generation = playbackGeneration
        idleVideoOutputDetachTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation) else { return }
            self.idleVideoOutputDetachTask = nil
            self.detachVideoOutputIfIdle(reason: reason)
        }
    }
    nonisolated static func makeRecoveryImage(from pixelBuffer: CVPixelBuffer, maxDimension: CGFloat = 720) -> UIImage?
    {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let longestSide = max(width, height)
        if CGFloat(longestSide) > maxDimension, maxDimension > 0 {
            let scale = maxDimension / CGFloat(longestSide)
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let rect = ciImage.extent.integral
        guard !rect.isEmpty, let cgImage = sharedVideoFrameContext.createCGImage(ciImage, from: rect) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
    nonisolated static func pixelBufferLooksLikeBlackFrame(_ pixelBuffer: CVPixelBuffer) -> Bool? {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let gridSize = 8
        func evaluateGrid(width: Int, height: Int, lumaAt: (Int, Int) -> Int) -> Bool {
            var lumaSum = 0
            var brightPixelCount = 0
            for row in 0..<gridSize {
                let clampedY = min((row * height) / gridSize + max(height / (gridSize * 2), 0), height - 1)
                for col in 0..<gridSize {
                    let clampedX = min((col * width) / gridSize + max(width / (gridSize * 2), 0), width - 1)
                    let luma = lumaAt(clampedX, clampedY)
                    lumaSum += luma
                    if luma > 18 { brightPixelCount += 1 }
                }
            }
            return Double(lumaSum) / Double(gridSize * gridSize) < 10 && brightPixelCount <= 1
        }
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        switch pixelFormat {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0, bytesPerRow >= width else { return nil }
            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            let isVideoRange = pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            return evaluateGrid(width: width, height: height) { x, y in
                let rawY = Int(ptr[y * bytesPerRow + x])
                return isVideoRange ? max(0, (rawY - 16) * 255 / 219) : rawY
            }
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            guard let baseAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
            let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            guard width > 0, height > 0, bytesPerRow >= width * 2 else { return nil }
            let isVideoRange = pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            return evaluateGrid(width: width, height: height) { x, y in
                let rawY8 = Int(baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt16.self)[x] >> 8)
                return isVideoRange ? max(0, (rawY8 - 16) * 255 / 219) : rawY8
            }
        case kCVPixelFormatType_32BGRA:
            guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            guard width > 0, height > 0, bytesPerRow >= width * 4 else { return nil }
            let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
            return evaluateGrid(width: width, height: height) { x, y in
                let offset = y * bytesPerRow + x * 4
                return (Int(ptr[offset + 2]) * 299 + Int(ptr[offset + 1]) * 587 + Int(ptr[offset]) * 114) / 1000
            }
        default: return nil
        }
    }
    func makeImage(from pixelBuffer: CVPixelBuffer) -> UIImage? {
        #if DEBUG
            let startedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
            defer { debugRecordRecoveryWork("frameImageConvert", startedAt: startedAt) }
        #endif
        return Self.makeRecoveryImage(from: pixelBuffer)
    }
    func cacheVideoFrameImage(from pixelBuffer: CVPixelBuffer) -> UIImage? {
        let fastBlackCheck = Self.pixelBufferLooksLikeBlackFrame(pixelBuffer)
        guard let image = makeImage(from: pixelBuffer) else { return lastVideoFrameImage }
        // Do not replace a usable recovery frame with a transient black decoder
        // output. The old image is only used while a locked screen is recovering.
        #if DEBUG
            let checkStartedAt = debugRecoveryTraceID.map { _ in CACurrentMediaTime() }
        #endif
        let looksLikeBlackFrame = fastBlackCheck ?? image.biliLooksLikeBlackFrame
        #if DEBUG
            debugRecordRecoveryWork("blackFrameCheck", startedAt: checkStartedAt)
        #endif
        if !looksLikeBlackFrame { lastVideoFrameImage = image }
        return image
    }
    @discardableResult
    func seedRecoveryFrameImageAsynchronouslyFromCurrentVideoOutput() -> Bool {
        guard let videoOutput, player.currentItem === playerItem else { return false }
        let hostItemTime = videoOutput.itemTime(forHostTime: CACurrentMediaTime())
        var pixelBuffer = videoOutput.copyPixelBuffer(forItemTime: hostItemTime, itemTimeForDisplay: nil)
        if pixelBuffer == nil {
            pixelBuffer = videoOutput.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil)
        }
        guard let pixelBuffer else { return false }
        let fastBlackCheck = Self.pixelBufferLooksLikeBlackFrame(pixelBuffer)
        if fastBlackCheck == true { return false }
        seedRecoveryFrameImageAsynchronously(from: pixelBuffer, requiresBlackFrameCheck: fastBlackCheck == nil)
        return true
    }
    func seedRecoveryFrameImageAsynchronously(from pixelBuffer: CVPixelBuffer, requiresBlackFrameCheck: Bool) {
        asyncFirstFrameSeedTask?.cancel()
        let generation = playbackGeneration
        let item = playerItem
        let box = SendablePixelBufferBox(pixelBuffer)
        asyncFirstFrameSeedTask = Task { @MainActor [weak self, weak item] in
            let image: UIImage? = await Task.detached(priority: .utility) {
                guard !Task.isCancelled else { return nil }
                return Self.makeRecoveryImage(from: box.buffer)
            }.value
            guard let self, !Task.isCancelled, self.isCurrentPlaybackGeneration(generation), self.playerItem === item,
                self.player.currentItem === item else { return }
            self.asyncFirstFrameSeedTask = nil
            if let image, !(requiresBlackFrameCheck && image.biliLooksLikeBlackFrame) {
                self.lastVideoFrameImage = image
            }
            self.didAttemptInitialRecoveryFrameSeed = true
            self.detachVideoOutputIfIdle(reason: "asyncFirstFrameSeedFinished")
        }
    }
    func invalidateAudioSessionActivation() {
        audioSessionActivationGeneration &+= 1
        isAwaitingAudioSessionActivation = false
    }
    func configureAudioSession() {
        audioSessionActivationGeneration &+= 1
        let generation = audioSessionActivationGeneration
        // A synchronous completion returns to the caller that is already preparing playback.
        synchronousActivationGeneration = generation
        defer { synchronousActivationGeneration = nil }
        isAwaitingAudioSessionActivation = true
        #if DEBUG
            let phase = debugAudioPhase
            let traceID = debugRecoveryTraceID
            RecoveryTraceStore.shared.event(traceID, "audioSessionActivationStart", fields: ["phase": phase])
        #endif
        audioSession.activate(when: { [weak self] in
                guard let self, !self.isStopped, self.audioSessionActivationGeneration == generation else {
                    return false
                }
                if self.synchronousActivationGeneration != generation, let viewModel = self.viewModel {
                    let isActive = ActivePlaybackCoordinator.shared.isActive(viewModel)
                    if !isActive { self.isAwaitingAudioSessionActivation = false }
                    return isActive
                }
                return true
            }, completion: { [weak self] succeeded in
                guard let self else { return }
                self.isAwaitingAudioSessionActivation = false
                #if DEBUG
                    RecoveryTraceStore.shared.event(traceID, "audioSessionActivationComplete",
                        fields: ["phase": phase, "succeeded": String(succeeded)])
                #endif
                // As before, playback can proceed if the system declines activation.
                if self.synchronousActivationGeneration != generation, self.wantsPlayback { self.beginPlayback() }
            })
    }
    func deactivateAudioSessionIfPossible() {
        guard let viewModel, ActivePlaybackCoordinator.shared.isActive(viewModel) else { return }
        let sampleID = viewModel.manualPauseAudioDeactivationSampleID
        audioSession.deactivate { [weak viewModel] milliseconds, succeeded in
            guard let sampleID else { return }
            viewModel?.recordManualPauseAudioDeactivation(
                milliseconds: milliseconds, succeeded: succeeded, sampleID: sampleID)
        }
    }
    nonisolated static func preservesStandbyBufferOnPromotion(
        hasPreparedItem: Bool, isItemReady _: Bool, bufferedAheadSeconds: TimeInterval
    ) -> Bool {
        guard hasPreparedItem else { return false }
        return bufferedAheadSeconds.isFinite && bufferedAheadSeconds >= 0.5
    }
    func setStandbyPrewarmMode(_ enabled: Bool) {
        guard isStandbyPrewarmMode != enabled else { return }
        let wasStandby = isStandbyPrewarmMode
        isStandbyPrewarmMode = enabled
        if enabled {
            didPromoteFromStandbyPrewarm = false
        } else if wasStandby {
            player.cancelPendingPrerolls()
            didPromoteFromStandbyPrewarm = Self.preservesStandbyBufferOnPromotion(
                hasPreparedItem: playerItem != nil,
                isItemReady: playerItem?.status == .readyToPlay,
                bufferedAheadSeconds: currentBufferAheadSeconds)
            player.automaticallyWaitsToMinimizeStalling =
                LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup(
                    isDirectLiveHLS: isDirectLiveHLS, isLiveStream: source?.isLiveStream ?? false,
                    isStartupFastStartActive: isStartupFastStartActive,
                    fallback: NativePlaybackControlsExperiment.stored())
        }
        guard let item = playerItem else { return }
        if enabled {
            player.automaticallyWaitsToMinimizeStalling = true
            item.preferredForwardBufferDuration = Self.standbyForwardBufferDuration
        } else if let source {
            configureStartupBuffering(for: item, source: source)
        }
    }
    func configureStartupBuffering(for item: AVPlayerItem, source: PlayerStreamSource) {
        let environment = PlaybackEnvironment.current
        if isStandbyPrewarmMode {
            item.preferredForwardBufferDuration = Self.standbyForwardBufferDuration
        } else {
            item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source, environment: environment)
        }
        applyRateAwareAudioPitchAlgorithm(to: item)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = isDirectLiveHLS
        if let manualPreferredPeakBitRate {
            item.preferredPeakBitRate = manualPreferredPeakBitRate
        } else if !Self.shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge: hlsBridge != nil) {
            item.preferredPeakBitRate = 0
        } else if let bandwidth = source.videoStream?.bandwidth, bandwidth > 0 {
            let peakBitRateMultiplier = environment.shouldPreferConservativePlayback ? 0.92 : 1.05
            item.preferredPeakBitRate = Double(bandwidth) * peakBitRateMultiplier
        } else if source.audioURL == nil { item.preferredPeakBitRate = 0 }
    }
    func recordPrepareStage(
        source: PlayerStreamSource, stage: String, startedAt: CFTimeInterval, extra: String? = nil) {
        let elapsedMilliseconds = PlayerMetricsLog.elapsedMilliseconds(since: startedAt)
        PlayerMetricsLog.logger.info(
            "avPlayerBridgePrepareStage id=\(source.metricsID, privacy: .public) stage=\(stage, privacy: .public) elapsedMs=\(elapsedMilliseconds, format: .fixed(precision: 1), privacy: .public)"
        )
        var message = "bridge=\(stage) elapsed=\(String(format: "%.0fms", elapsedMilliseconds))"
        if let videoCodec = source.videoStream?.codecLabel, !videoCodec.isEmpty { message += " codec=\(videoCodec)" }
        if let resolution = source.videoStream?.resolutionLabel, !resolution.isEmpty { message += " res=\(resolution)" }
        if let extra, !extra.isEmpty { message += " \(extra)" }
        PlayerMetricsLog.record(.startupBreakdown, metricsID: source.metricsID, title: source.title, message: message)
    }
    func preferredForwardBufferDuration(
        for source: PlayerStreamSource, environment: PlaybackEnvironment = .current) -> TimeInterval {
        if isStartupFastStartActive, currentRate < 1.75 {
            if didPromoteFromStandbyPrewarm {
                return max(environment.startupForwardBufferDuration, Self.standbyForwardBufferDuration)
            }
            return environment.startupForwardBufferDuration
        }
        let baseDuration = source.audioURL == nil
            ? environment.preferredForwardBufferDuration : environment.separatedTrackForwardBufferDuration
        guard currentRate >= 1.75, !isDirectLiveHLS else { return baseDuration }
        let highRateMultiplier: Double = currentRate >= 2.5 ? 1.5 : 1.0
        return max(baseDuration, environment.highRateForwardBufferDuration * highRateMultiplier)
    }
    func applyRateAwareBuffering() {
        guard let item = player.currentItem, let source else { return }
        if isSeekProtectionActive {
            applySeekProtection(to: item, source: source, shouldRecordMetric: false)
            return }
        item.preferredForwardBufferDuration = preferredForwardBufferDuration(for: source)
    }
    static func preferredAudioTimePitchAlgorithm(forRate rate: Float) -> AVAudioTimePitchAlgorithm {
        rate > 2.0 ? .varispeed : .timeDomain
    }
    func applyRateAwareAudioPitchAlgorithm() {
        guard let item = player.currentItem else { return }
        applyRateAwareAudioPitchAlgorithm(to: item)
    }
    func applyRateAwareAudioPitchAlgorithm(to item: AVPlayerItem) {
        let desiredAlgorithm = Self.preferredAudioTimePitchAlgorithm(forRate: currentRate)
        if item.audioTimePitchAlgorithm != desiredAlgorithm { item.audioTimePitchAlgorithm = desiredAlgorithm }
    }
    #if DEBUG
        func debugInstallCurrentItemForRateTest(_ item: AVPlayerItem, preferredForwardBufferDuration: TimeInterval,
            audioTimePitchAlgorithm: AVAudioTimePitchAlgorithm? = nil) {
            playerItem = item
            item.preferredForwardBufferDuration = preferredForwardBufferDuration
            if let audioTimePitchAlgorithm {
                item.audioTimePitchAlgorithm = audioTimePitchAlgorithm
            } else { applyRateAwareAudioPitchAlgorithm(to: item) }
            player.replaceCurrentItem(with: item)
        }
        var debugDefaultRate: Float { player.defaultRate }
    #endif
}
