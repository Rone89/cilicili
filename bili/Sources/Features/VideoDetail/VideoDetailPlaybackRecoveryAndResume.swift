import Combine
import Foundation
import OSLog

nonisolated enum CloudHistoryStartupGatePolicy {
    static func startupWaitBudgetNanoseconds(
        hasHistoryHint: Bool,
        isMultiPartVideo: Bool,
        environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        guard hasHistoryHint || isMultiPartVideo else { return 0 }
        switch environment.networkClass {
        case .wifi: return 60_000_000
        case .unknown: return 50_000_000
        case .cellular, .constrained: return 40_000_000
        }
    }
}

struct PlaybackResumeCandidate {
    let time: TimeInterval
    let sourceTitle, reason: String
    let cid: Int?
}

struct PlaybackResumeDiagnostics: Equatable {
    let sourceTitle: String
    let targetTime: TimeInterval?
    let cid: Int?
    let statusTitle, reason: String
    let currentTime: TimeInterval?
    static let none = PlaybackResumeDiagnostics(
        sourceTitle: "无", targetTime: nil, cid: nil, statusTitle: "从头播放", reason: "没有可用历史进度", currentTime: nil)
}

enum VideoDetailPlaybackFallbackKind: String, Sendable {
    case progressiveStream, sameQualityCodec, hdrToSDR, lowerQuality, alternateVariant
}

struct VideoDetailPlaybackFallbackContext: Equatable, Sendable {
    let failedVariant, fallbackVariant: PlayVariant
    var kind: VideoDetailPlaybackFallbackKind {
        if fallbackVariant.isProgressiveFastStart { return .progressiveStream }
        if isSameQualityCodecFallback { return .sameQualityCodec }
        if failedVariant.dynamicRange.isHDR, fallbackVariant.dynamicRange == .sdr { return .hdrToSDR }
        return fallbackVariant.quality != failedVariant.quality ? .lowerQuality : .alternateVariant
    }
    var userMessage: String {
        let target = fallbackTargetTitle
        return switch failedVariant.dynamicRange {
        case .dolbyVision: "杜比视界当前不可播放，已切换到 \(target)"
        case .hdr10, .hlg: "HDR 当前不可播放，已切换到 \(target)"
        case .sdr: isSameQualityCodecFallback ? "\(failedCodecTitle) 当前不可播放，已切换到 \(target)" : "当前线路播放失败，已切换到 \(target)"
        }
    }
    var metricParts: [String] {
        let hwFallback = kind == .progressiveStream ? "progressive" : kind.rawValue
        return [
            "fallbackQ=\(fallbackVariant.quality)", "fallbackCodec=\(fallbackCodecTitle)",
            "fallbackRange=\(fallbackVariant.dynamicRange.rawValue)", "fallbackKind=\(kind.rawValue)",
            "hardwareFallback=\(hwFallback)",
        ]
    }
    var logDescription: String {
        [
            "from=\(failedVariant.quality)", "to=\(fallbackVariant.quality)", "fromCodec=\(failedCodecTitle)",
            "toCodec=\(fallbackCodecTitle)", "fromRange=\(failedVariant.dynamicRange.rawValue)",
            "toRange=\(fallbackVariant.dynamicRange.rawValue)", "kind=\(kind.rawValue)",
        ].joined(separator: " ")
    }
    private var isSameQualityCodecFallback: Bool {
        failedVariant.quality == fallbackVariant.quality && failedCodecFamily != fallbackCodecFamily
            && fallbackCodecFamily != .unknown
    }
    private var fallbackTargetTitle: String {
        if fallbackVariant.isProgressiveFastStart { return "\(fallbackVariant.title) 单流" }
        let rangeTitle: String =
            switch fallbackVariant.dynamicRange {
            case .sdr: "SDR"
            case .hdr10: "HDR10"
            case .hlg: "HLG"
            case .dolbyVision: "Dolby Vision"
            }
        let parts = [fallbackCodecTitle, rangeTitle].filter { !$0.isEmpty }
        return parts.isEmpty ? fallbackVariant.title : parts.joined(separator: " / ")
    }
    private var failedCodecFamily: VideoCodecFamily { codecFamily(for: failedVariant) }
    private var fallbackCodecFamily: VideoCodecFamily { codecFamily(for: fallbackVariant) }
    private var failedCodecTitle: String { codecTitle(family: failedCodecFamily, fallback: failedVariant.codec) }
    private var fallbackCodecTitle: String {
        fallbackVariant.isProgressiveFastStart
            ? "Progressive" : codecTitle(family: fallbackCodecFamily, fallback: fallbackVariant.codec)
    }
    private func codecFamily(for variant: PlayVariant) -> VideoCodecFamily {
        if let videoStream = variant.videoStream { return videoStream.videoCodecFamily }
        let codec = (variant.codec ?? "").lowercased()
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return .hevc
        }
        if codec.contains("avc1") || codec.contains("avc3") || codec.contains("avc") { return .h264 }
        if codec.contains("av01") { return .av1 }
        return .unknown
    }
    private func codecTitle(family: VideoCodecFamily, fallback: String?) -> String {
        if family != .unknown { return family.title }
        let value = fallback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "codec未知" : value
    }
}

enum VideoDetailPlaybackRecoveryFailureSource: String, Sendable { case playerCallback, errorObserver, appResume }

enum VideoDetailPlaybackRecoveryIgnoreReason: String, Sendable, Equatable {
    case navigationInvalidated, navigationInterrupted, staleVariant, duplicateFailure, cancelled, playURLReloadInFlight
}

enum VideoDetailPlaybackRecoveryAction: Sendable, Equatable {
    case ignore(VideoDetailPlaybackRecoveryIgnoreReason)
    case reloadPlayURL, switchVariant, exhausted
}

struct VideoDetailPlaybackRecoveryInput: Sendable, Equatable {
    let source: VideoDetailPlaybackRecoveryFailureSource
    let message: String
    let reason: HLSBridgeFailureReason?
    let failedVariantID: String
    let selectedVariantID: String?
    let hasFallbackVariant, playURLIsLoading: Bool
    let recoveryAttemptCount, maxRecoveryReloadAttempts: Int
    let isPlaybackInvalidatedForNavigation, hasPendingNavigationInterruption: Bool
}

struct VideoDetailPlaybackRecoveryDecision: Sendable, Equatable {
    let action: VideoDetailPlaybackRecoveryAction
    let shouldMarkFailedVariant, shouldRefreshCDN: Bool
    var shouldHandleFailure: Bool {
        if case .ignore = action { return false }
        return true
    }
}

struct VideoDetailPlaybackRecoveryCoordinator: Sendable, Equatable {
    private struct FailureSignature: Hashable, Sendable {
        let selectedVariantID: String?
        let failedVariantID: String
        let recoveryAttemptCount: Int
        let reasonKey: String
        init(_ input: VideoDetailPlaybackRecoveryInput) {
            selectedVariantID = input.selectedVariantID
            failedVariantID = input.failedVariantID
            recoveryAttemptCount = input.recoveryAttemptCount
            if let reason = input.reason {
                reasonKey = [
                    reason.category.rawValue, reason.layer.rawValue, reason.statusCode.map(String.init) ?? "-",
                ].joined(separator: ":")
            } else {
                let normalized = input.message.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(
                    in: .whitespacesAndNewlines)
                reasonKey = "message:\(normalized.prefix(96))"
            }
        }
    }
    private var handledFailureSignatures = Set<FailureSignature>()
    mutating func reset() { handledFailureSignatures.removeAll() }
    mutating func receiveFailure(_ input: VideoDetailPlaybackRecoveryInput) -> VideoDetailPlaybackRecoveryDecision {
        if input.isPlaybackInvalidatedForNavigation { return ignored(.navigationInvalidated) }
        if input.hasPendingNavigationInterruption { return ignored(.navigationInterrupted) }
        if input.selectedVariantID != input.failedVariantID { return ignored(.staleVariant) }
        if input.reason?.category == .cancelled { return ignored(.cancelled) }
        guard handledFailureSignatures.insert(FailureSignature(input)).inserted else {
            return ignored(.duplicateFailure)
        }
        let shouldRefreshCDN = Self.shouldRefreshCDN(for: input.reason)
        let canReloadPlayURL = input.recoveryAttemptCount < input.maxRecoveryReloadAttempts && !input.playURLIsLoading
        let prefersReload = Self.prefersPlayURLReload(message: input.message, reason: input.reason)
        let requiresReload = Self.requiresPlayURLReload(input.reason)
        if prefersReload || requiresReload, input.playURLIsLoading { return ignored(.playURLReloadInFlight) }
        if prefersReload || requiresReload, canReloadPlayURL {
            return handled(.reloadPlayURL, shouldRefreshCDN: shouldRefreshCDN)
        }
        if Self.shouldRetrySameVariantOnAlternateCDN(input.reason), input.recoveryAttemptCount == 0, canReloadPlayURL {
            return handled(.reloadPlayURL, shouldRefreshCDN: shouldRefreshCDN)
        }
        if input.hasFallbackVariant { return handled(.switchVariant, shouldRefreshCDN: shouldRefreshCDN) }
        return handled(canReloadPlayURL ? .reloadPlayURL : .exhausted, shouldRefreshCDN: shouldRefreshCDN)
    }
    static func shouldRefreshCDN(for reason: HLSBridgeFailureReason?) -> Bool {
        guard let reason else { return true }
        if reason.category == .terminalStall || reason.category == .timeout { return true }
        guard reason.layer != .local, reason.layer != .avPlayerItem else { return false }
        return switch reason.category {
        case .cancelled, .authDenied, .urlExpired: false
        default: true
        }
    }
    static func prefersPlayURLReload(message: String, reason: HLSBridgeFailureReason?) -> Bool {
        if let category = reason?.category, category == .authDenied || category == .urlExpired { return true }
        return message.contains("播放地址已过期") || message.contains("重新获取播放地址")
    }
    static func requiresPlayURLReload(_ reason: HLSBridgeFailureReason?) -> Bool {
        guard let category = reason?.category else { return false }
        return category == .authDenied || category == .urlExpired || category == .rateLimited
    }
    private static func shouldRetrySameVariantOnAlternateCDN(_ reason: HLSBridgeFailureReason?) -> Bool {
        guard let category = reason?.category else { return false }
        return switch category {
        case .serverUnavailable, .timeout, .network, .invalidResponse, .terminalStall: true
        default: false
        }
    }
    private func ignored(_ reason: VideoDetailPlaybackRecoveryIgnoreReason) -> VideoDetailPlaybackRecoveryDecision {
        VideoDetailPlaybackRecoveryDecision(
            action: .ignore(reason), shouldMarkFailedVariant: false, shouldRefreshCDN: false)
    }
    private func handled(_ action: VideoDetailPlaybackRecoveryAction, shouldRefreshCDN: Bool)
        -> VideoDetailPlaybackRecoveryDecision
    {
        VideoDetailPlaybackRecoveryDecision(
            action: action, shouldMarkFailedVariant: true, shouldRefreshCDN: shouldRefreshCDN)
    }
}

extension VideoDetailViewModel {
    func playbackFallbackVariant(excluding failedVariant: PlayVariant) -> PlayVariant? {
        if let progressive = HLSVideoRenditionPlanner.progressiveFallbackVariant(
            startupVariant: failedVariant, playURLData: currentPlayURLData,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference,
            codecPreference: libraryStore.videoCodecPreference), !failedPlayVariantIDs.contains(progressive.id)
        {
            return progressive
        }
        if let codecFallback = HLSVideoRenditionPlanner.codecFallbackVariant(
            startupVariant: failedVariant, playURLData: currentPlayURLData,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference,
            codecPreference: libraryStore.videoCodecPreference, allowsHDRStartupFallback: true),
            !failedPlayVariantIDs.contains(codecFallback.id)
        {
            return codecFallback
        }
        if failedVariant.dynamicRange.isHDR {
            let sdrCandidates = sortedPlayVariants(playVariants).filter {
                $0.isPlayable && $0.id != failedVariant.id && !failedPlayVariantIDs.contains($0.id)
                    && $0.dynamicRange == .sdr && !$0.isProgressiveFastStart
            }
            for quality in [116, 112, 80, 120, 74, 64, 32] {
                if let variant = sdrCandidates.first(where: { $0.quality == quality }) { return variant }
            }
            if let fallback = sdrCandidates.first
                ?? sortedPlayVariants(playVariants).first(where: {
                    $0.isPlayable && $0.id != failedVariant.id && $0.dynamicRange == .sdr
                })
            {
                return fallback
            }
        }
        let candidates = sortedPlayVariants(playVariants).filter {
            $0.isPlayable && $0.id != failedVariant.id && !failedPlayVariantIDs.contains($0.id)
        }
        guard !candidates.isEmpty else { return nil }
        let lowerOrEqual = candidates.filter { $0.quality <= failedVariant.quality }
        return lowerOrEqual.first { !$0.isProgressiveFastStart } ?? lowerOrEqual.first ?? candidates.first {
            !$0.isProgressiveFastStart
        } ?? candidates.first
    }
    func handlePlaybackError(_ message: String, for failedVariant: PlayVariant) {
        handlePlaybackError(message, reason: nil, for: failedVariant, source: .errorObserver)
    }
    func handlePlaybackError(
        _ message: String, reason: HLSBridgeFailureReason?, for failedVariant: PlayVariant,
        source: VideoDetailPlaybackRecoveryFailureSource = .playerCallback
    ) {
        let fallbackVariant = playbackFallbackVariant(excluding: failedVariant)
        let decision = playbackRecoveryCoordinator.receiveFailure(
            VideoDetailPlaybackRecoveryInput(
                source: source, message: message, reason: reason, failedVariantID: failedVariant.id,
                selectedVariantID: selectedPlayVariant?.id, hasFallbackVariant: fallbackVariant != nil,
                playURLIsLoading: playURLState.isLoading, recoveryAttemptCount: playbackRecoveryAttemptCount,
                maxRecoveryReloadAttempts: Self.playbackRecoveryReloadAttemptLimit,
                isPlaybackInvalidatedForNavigation: isPlaybackInvalidatedForNavigation,
                hasPendingNavigationInterruption: hasPendingNavigationInterruption))
        recordPlaybackRecoveryDecision(
            decision, source: source, message: message, reason: reason, failedVariant: failedVariant,
            fallbackVariant: fallbackVariant)
        guard decision.shouldHandleFailure else { return }
        if decision.shouldMarkFailedVariant { failedPlayVariantIDs.insert(failedVariant.id) }
        if decision.shouldRefreshCDN {
            let avoidanceReason =
                reason.map {
                    "playbackError reason=\($0.category.rawValue)\($0.statusCode.map { " status=\($0)" } ?? "")"
                } ?? "playbackError"
            temporarilyAvoidCurrentAutomaticPlaybackCDN(reason: avoidanceReason)
            PlaybackCDNProbeCoordinator.shared.refreshForPlaybackPressure(libraryStore: libraryStore)
        }
        switch decision.action {
        case .ignore: return
        case .reloadPlayURL:
            schedulePlaybackRecoveryReload(after: message, failedVariant: failedVariant, reason: reason)
        case .exhausted: playbackFallbackMessage = "当前线路多次恢复失败，请稍后重试或手动切换清晰度"
        case .switchVariant:
            guard let fallbackVariant else {
                schedulePlaybackRecoveryReload(after: message, failedVariant: failedVariant, reason: reason)
                return
            }
            let resumeTime = currentPlaybackResumeTime()
            let shouldResumePlayback = currentPlaybackIntent()
            let playbackRate = stablePlayerViewModel?.playbackRate ?? .x10
            let fallbackContext = VideoDetailPlaybackFallbackContext(
                failedVariant: failedVariant, fallbackVariant: fallbackVariant)
            PlayerMetricsLog.logger.error(
                "playbackFallback \(fallbackContext.logDescription, privacy: .public) error=\(message, privacy: .public)"
            )
            playbackFallbackMessage = fallbackContext.userMessage
            recordPlaybackRecoveryStage(
                "fallbackApplied", status: "done", attempt: playbackRecoveryAttemptCount, failedVariant: failedVariant,
                reason: reason,
                extraParts: fallbackContext.metricParts + [
                    "resume=\(String(format: "%.2fs", resumeTime))", "autoplay=\(shouldResumePlayback)",
                ])
            selectedPlayVariant = fallbackVariant
            updateStablePlayerViewModelIfNeeded(
                resumeTimeOverride: resumeTime, shouldResumePlayback: shouldResumePlayback,
                playbackRateOverride: playbackRate, preservesPreviousPlayerUntilFirstFrame: true)
        }
    }
    private func recordPlaybackRecoveryDecision(
        _ decision: VideoDetailPlaybackRecoveryDecision, source: VideoDetailPlaybackRecoveryFailureSource,
        message: String, reason: HLSBridgeFailureReason?, failedVariant: PlayVariant, fallbackVariant: PlayVariant?
    ) {
        let (stage, status): (String, String) =
            switch decision.action {
            case .ignore: ("ignored", "ignored")
            case .reloadPlayURL: ("reloadScheduled", "started")
            case .switchVariant: ("fallbackVariant", "started")
            case .exhausted: ("exhausted", "exhausted")
            }
        var parts = playbackRecoveryMetricParts(
            stage: stage, status: status, source: source, attempt: playbackRecoveryAttemptCount,
            failedVariant: failedVariant, reason: reason)
        if let fallbackVariant {
            parts.append(
                contentsOf: VideoDetailPlaybackFallbackContext(
                    failedVariant: failedVariant, fallbackVariant: fallbackVariant
                ).metricParts)
        }
        if decision.shouldRefreshCDN { parts.append("cdnRefresh=queued") }
        if case .ignore(let ignoreReason) = decision.action { parts.append("ignore=\(ignoreReason.rawValue)") }
        parts.append("error=\(diagnosticToken(message))")
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title, message: parts.joined(separator: " "))
    }
    private func recordPlaybackRecoveryStage(
        _ stage: String, status: String, attempt: Int, failedVariant: PlayVariant, reason: HLSBridgeFailureReason?,
        extraParts: [String] = []
    ) {
        let parts =
            playbackRecoveryMetricParts(
                stage: stage, status: status, source: nil, attempt: attempt, failedVariant: failedVariant,
                reason: reason) + extraParts
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title, message: parts.joined(separator: " "))
    }
    private func playbackRecoveryMetricParts(
        stage: String, status: String, source: VideoDetailPlaybackRecoveryFailureSource?, attempt: Int,
        failedVariant: PlayVariant, reason: HLSBridgeFailureReason?
    ) -> [String] {
        var parts = [
            "stage=\(stage)", "status=\(status)", "attempt=\(attempt)", "q=\(failedVariant.quality)",
            "variant=\(diagnosticToken(failedVariant.id))", "codec=\(diagnosticToken(failedVariant.codec ?? "-"))",
            "range=\(failedVariant.dynamicRange.rawValue)",
        ]
        if let source { parts.append("source=\(source.rawValue)") }
        if let reason {
            parts.append("reason=\(reason.category.rawValue)")
            parts.append("layer=\(reason.layer.rawValue)")
            if let statusCode = reason.statusCode { parts.append("http=\(statusCode)") }
            if let host = reason.urlHost, !host.isEmpty { parts.append("host=\(diagnosticToken(host))") }
        } else {
            parts.append("reason=message")
        }
        return parts
    }
    @discardableResult func schedulePlaybackRecoveryReload(
        after message: String, failedVariant: PlayVariant, reason: HLSBridgeFailureReason? = nil
    ) -> Bool {
        guard playbackRecoveryAttemptCount < Self.playbackRecoveryReloadAttemptLimit, !playURLState.isLoading,
            !isPlaybackInvalidatedForNavigation
        else { return false }
        playbackRecoveryAttemptCount += 1
        let attempt = playbackRecoveryAttemptCount
        let resumeTime = currentPlaybackResumeTime()
        let shouldResumePlayback = currentPlaybackIntent()
        let playbackRate = stablePlayerViewModel?.playbackRate ?? .x10
        let (aid, bvid, cid, failedVariantID) = (detail.aid, detail.bvid, selectedCID, failedVariant.id)
        cancelPlaybackRecoveryReloadTask(advancesGeneration: false)
        playbackRecoveryReloadGeneration += 1
        let generation = playbackRecoveryReloadGeneration
        playbackFallbackMessage = {
            if let category = reason?.category {
                switch category {
                case .authDenied: return "播放鉴权失效，正在重新获取播放地址（第 \(attempt) 次）"
                case .urlExpired: return "播放地址可能已过期，正在重新获取播放地址（第 \(attempt) 次）"
                case .rateLimited: return "当前 CDN 被临时限制，正在换线重试（第 \(attempt) 次）"
                default: break
                }
            }
            let expired = message.contains("播放地址已过期") || message.contains("重新获取播放地址")
            return expired ? "播放地址可能已过期，正在重新获取播放地址（第 \(attempt) 次）" : "当前线路播放失败，正在重新获取播放地址（第 \(attempt) 次）"
        }()
        let reasonText: String = {
            guard let reason else { return "reason=unknown" }
            var p = ["reason=\(reason.category.rawValue)", "layer=\(reason.layer.rawValue)"]
            if let sc = reason.statusCode { p.append("status=\(sc)") }
            if let host = reason.urlHost, !host.isEmpty { p.append("host=\(host)") }
            if let rng = reason.rangeDescription, !rng.isEmpty { p.append("range=\(rng)") }
            return p.joined(separator: " ")
        }()
        PlayerMetricsLog.record(
            .failed, metricsID: bvid, title: detail.title,
            message: "recoveryReload attempt=\(attempt) q=\(failedVariant.quality) \(reasonText) error=\(message)")
        recordPlaybackRecoveryStage(
            "reloadScheduled", status: "started", attempt: attempt, failedVariant: failedVariant, reason: reason,
            extraParts: ["resume=\(String(format: "%.2fs", resumeTime))", "autoplay=\(shouldResumePlayback)"])
        selectedPlayVariant = nil
        stopAndClearStablePlayer()
        finishPlaybackStartupWaiters(with: nil)
        playURLState = .idle
        playbackRecoveryReloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.playbackRecoveryReloadGeneration == generation { self.playbackRecoveryReloadTask = nil } }
            let isStillCurrent = {
                !self.isPlaybackInvalidatedForNavigation && self.playbackRecoveryReloadGeneration == generation
                    && self.selectedCID == cid
                    && (self.selectedPlayVariant?.id == failedVariantID || self.selectedPlayVariant == nil)
                    && self.isCurrentVideoContext(aid: aid, bvid: bvid)
            }
            guard isStillCurrent() else { return }
            await PlayURLCache.shared.invalidate(bvid: bvid)
            await VideoPreloadCenter.shared.invalidatePlayURLCache(for: bvid)
            await self.api.clearCachedPlayURLFailures(bvid: bvid)
            self.recordPlaybackRecoveryStage(
                "cacheInvalidated", status: "done", attempt: attempt, failedVariant: failedVariant, reason: reason)
            guard isStillCurrent() else { return }
            self.cancelStartupPlayURLTask()
            self.recordPlaybackRecoveryStage(
                "playURLReloadStart", status: "started", attempt: attempt, failedVariant: failedVariant, reason: reason)
            await self.loadPlayURL(mode: .playbackRecovery)
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.playbackRecoveryReloadGeneration == generation, self.isCurrentVideoContext(aid: aid, bvid: bvid),
                self.selectedCID == cid, self.selectedPlayVariant?.isPlayable == true
            else { return }
            self.recordPlaybackRecoveryStage(
                "playerRecreated", status: "started", attempt: attempt, failedVariant: failedVariant, reason: reason,
                extraParts: ["selectedQ=\(self.selectedPlayVariant?.quality ?? 0)"])
            self.updateStablePlayerViewModelIfNeeded(
                resumeTimeOverride: resumeTime, shouldResumePlayback: shouldResumePlayback,
                playbackRateOverride: playbackRate)
        }
        return true
    }
    func cancelPlaybackRecoveryReloadTask(advancesGeneration: Bool = true) {
        playbackRecoveryReloadTask?.cancel()
        playbackRecoveryReloadTask = nil
        if advancesGeneration { playbackRecoveryReloadGeneration += 1 }
    }
    /// Synchronous non-suspending fast-start history gate. Returns:
    /// - `false` when history resume (or 0-wait background cloud history) has been resolved synchronously with NO CID redirect;
    /// - `true` when `selectedCID` redirected to a different history CID;
    /// - `nil` when an async cloud history lookup (e.g. multi-part video or explicit history hint) is required.
    func prepareHistoryResumeSynchronouslyIfPossible(_ data: PlayURLData, cid: Int) -> Bool? {
        guard stablePlayerViewModel == nil, playbackOptions.resumesPlaybackHistory else { return false }
        if VideoDetailPlaybackHistorySelectionPolicy.preservesManualPage(
            manuallySelectedCID: manuallySelectedPageCID, currentCID: cid)
        {
            if pendingPlaybackHistoryResumeTime == nil,
                let resumeTime = libraryStore.localPlaybackResumeTime(
                    for: detail, cid: cid, duration: resumeDurationHint(for: cid))
            {
                setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            }
            return false
        }
        if redirectToHistoryCIDIfNeeded(data.lastPlayCID, currentCID: cid) { return true }
        let usesMainHistory =
            sessionStore.credentialSnapshot(for: .historyRead, multiAccountEnabled: libraryStore.multiAccountEnabled)
            .accountMID == sessionStore.mainAccountMID
        if usesMainHistory, redirectToHistoryCIDIfNeeded(detail.historyCID, currentCID: cid) { return true }
        let durationHint = detail.duration.map(TimeInterval.init)
        let minimumProgress = TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds)
        if let localProgress = libraryStore.localPlaybackProgress(for: detail, duration: durationHint),
            redirectToHistoryCIDIfNeeded(localProgress.cid, currentCID: cid)
        {
            return true
        }
        if let resumeTime = libraryStore.localPlaybackResumeTime(for: detail, cid: cid, duration: durationHint) {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        if let resumeTime = data.resumeTime(duration: durationHint, minimumProgress: minimumProgress) {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        if usesMainHistory, let resumeTime = detail.historyResumeTime, resumeTime >= minimumProgress,
            detail.historyCID == nil || detail.historyCID == cid
        {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        guard pendingPlaybackHistoryResumeTime == nil else { return false }
        if didResolveCloudHistoryResume || libraryStore.incognitoModeEnabled || detail.aid == nil {
            return false
        }
        let hasHistoryHint = detail.historyCID != nil || detail.historyResumeTime != nil
        let isMultiPartVideo = (detail.pages?.count ?? 0) > 1
        let grace = CloudHistoryStartupGatePolicy.startupWaitBudgetNanoseconds(
            hasHistoryHint: hasHistoryHint, isMultiPartVideo: isMultiPartVideo)
        guard grace == 0 else { return nil }
        beginCloudHistoryResumeFetchIfNeeded()
        didResolveCloudHistoryResume = true
        if let aid = detail.aid, let task = cloudHistoryResumeTask, cloudHistoryResumeTaskAid == aid {
            let bvid = detail.bvid
            cloudHistoryResumeTask = nil
            cloudHistoryResumeTaskAid = nil
            Task { @MainActor [weak self] in
                let history = await task.value
                self?.applyLateCloudHistory(history, currentCID: cid, bvid: bvid)
            }
        }
        return false
    }
    func prepareHistoryResumeBeforeApplyingPlayURL(_ data: PlayURLData, cid: Int) async -> Bool {
        guard stablePlayerViewModel == nil, playbackOptions.resumesPlaybackHistory else { return false }
        if VideoDetailPlaybackHistorySelectionPolicy.preservesManualPage(
            manuallySelectedCID: manuallySelectedPageCID, currentCID: cid)
        {
            if pendingPlaybackHistoryResumeTime == nil,
                let resumeTime = libraryStore.localPlaybackResumeTime(
                    for: detail, cid: cid, duration: resumeDurationHint(for: cid))
            {
                setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            }
            return false
        }
        if redirectToHistoryCIDIfNeeded(data.lastPlayCID, currentCID: cid) { return true }
        let usesMainHistory =
            sessionStore.credentialSnapshot(for: .historyRead, multiAccountEnabled: libraryStore.multiAccountEnabled)
            .accountMID == sessionStore.mainAccountMID
        if usesMainHistory, redirectToHistoryCIDIfNeeded(detail.historyCID, currentCID: cid) { return true }
        let durationHint = detail.duration.map(TimeInterval.init)
        let minimumProgress = TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds)
        if let localProgress = libraryStore.localPlaybackProgress(for: detail, duration: durationHint),
            redirectToHistoryCIDIfNeeded(localProgress.cid, currentCID: cid)
        {
            return true
        }
        if let resumeTime = libraryStore.localPlaybackResumeTime(for: detail, cid: cid, duration: durationHint) {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        if let resumeTime = data.resumeTime(duration: durationHint, minimumProgress: minimumProgress) {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        if usesMainHistory, let resumeTime = detail.historyResumeTime, resumeTime >= minimumProgress,
            detail.historyCID == nil || detail.historyCID == cid
        {
            setPendingPlaybackHistoryResumeTime(resumeTime, cid: cid)
            return false
        }
        guard pendingPlaybackHistoryResumeTime == nil else { return false }
        await prepareCloudHistoryResumeIfNeeded(currentCID: cid)
        return selectedCID != cid
    }
    func consumePendingPlaybackHistoryResumeTime(for cid: Int?) -> TimeInterval? {
        guard stablePlayerViewModel == nil, let resumeTime = pendingPlaybackHistoryResumeTime, resumeTime > 0.25 else {
            return nil
        }
        if let pendingCID = pendingPlaybackHistoryResumeCID, let cid, pendingCID != cid { return nil }
        pendingPlaybackHistoryResumeTime = nil
        pendingPlaybackHistoryResumeCID = nil
        return resumeTime
    }
    private func prepareCloudHistoryResumeIfNeeded(currentCID: Int) async {
        guard
            !VideoDetailPlaybackHistorySelectionPolicy.preservesManualPage(
                manuallySelectedCID: manuallySelectedPageCID, currentCID: currentCID), !didResolveCloudHistoryResume,
            !libraryStore.incognitoModeEnabled, let aid = detail.aid
        else { return }
        let bvid = detail.bvid
        if let cachedHistory = await VideoPreloadCenter.shared.cachedCloudHistoryProgress(for: aid) {
            didResolveCloudHistoryResume = true
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid,
                selectedCID == currentCID
            else { return }
            let targetCID = matchingHistoryCID(cachedHistory.lastPlayCid) ?? currentCID
            if let resumeTime = cachedHistory.resumeTime(
                duration: detail.duration.map(TimeInterval.init),
                minimumProgress: TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds))
            {
                setPendingPlaybackHistoryResumeTime(resumeTime, cid: targetCID)
            }
            if targetCID != currentCID { selectedCID = targetCID }
            return
        }
        beginCloudHistoryResumeFetchIfNeeded()
        didResolveCloudHistoryResume = true
        guard let task = cloudHistoryResumeTask, cloudHistoryResumeTaskAid == aid else { return }
        let hasHistoryHint = detail.historyCID != nil || detail.historyResumeTime != nil
        let isMultiPartVideo = (detail.pages?.count ?? 0) > 1
        let grace = CloudHistoryStartupGatePolicy.startupWaitBudgetNanoseconds(
            hasHistoryHint: hasHistoryHint, isMultiPartVideo: isMultiPartVideo)
        guard grace > 0 else {
            if cloudHistoryResumeTaskAid == aid {
                cloudHistoryResumeTask = nil
                cloudHistoryResumeTaskAid = nil
            }
            Task { @MainActor [weak self] in
                let history = await task.value
                self?.applyLateCloudHistory(history, currentCID: currentCID, bvid: bvid)
            }
            return
        }
        let finishedInTime = await PendingTaskDeadline.finishes(task, within: grace)
        if cloudHistoryResumeTaskAid == aid {
            cloudHistoryResumeTask = nil
            cloudHistoryResumeTaskAid = nil
        }
        if finishedInTime {
            let history = await task.value
            guard let history, !Task.isCancelled, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid,
                selectedCID == currentCID
            else { return }
            let targetCID = matchingHistoryCID(history.lastPlayCid) ?? currentCID
            if let resumeTime = history.resumeTime(
                duration: detail.duration.map(TimeInterval.init),
                minimumProgress: TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds))
            {
                setPendingPlaybackHistoryResumeTime(resumeTime, cid: targetCID)
            }
            if targetCID != currentCID { selectedCID = targetCID }
        } else {
            PlayerMetricsLog.logger.info(
                "cloudHistoryResumeDeferred graceMs=\(grace / 1_000_000) aid=\(aid, privacy: .public)")
            Task { @MainActor [weak self] in
                let history = await task.value
                self?.applyLateCloudHistory(history, currentCID: currentCID, bvid: bvid)
            }
        }
    }
    private func applyLateCloudHistory(_ history: VideoHistoryProgress?, currentCID: Int, bvid: String) {
        guard let history, !isPlaybackInvalidatedForNavigation, detail.bvid == bvid, selectedCID == currentCID else {
            return
        }
        let targetCID = matchingHistoryCID(history.lastPlayCid) ?? currentCID
        let durationHint = detail.duration.map(TimeInterval.init)
        let resumeTime = history.resumeTime(
            duration: durationHint, minimumProgress: TimeInterval(libraryStore.playbackHistorySyncThresholdSeconds))
        guard let player = stablePlayerViewModel, !player.isTerminated else {
            if let resumeTime { setPendingPlaybackHistoryResumeTime(resumeTime, cid: targetCID) }
            if targetCID != currentCID {
                selectedCID = targetCID
                Task { @MainActor [weak self] in await self?.loadPlayURL() }
            }
            return
        }
        guard targetCID == currentCID, let resumeTime, player.lastUserSeekAt == nil, player.currentTime < resumeTime
        else {
            PlayerMetricsLog.logger.info(
                "cloudHistoryLateResumeSkipped bvid=\(bvid, privacy: .public) targetCID=\(targetCID) currentCID=\(currentCID)"
            )
            return
        }
        Task { @MainActor [weak self, weak player] in
            let deadline = ContinuousClock.now + .seconds(2)
            while let player, !player.isTerminated, !player.hasPresentedPlayback, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, let player, !player.isTerminated, !self.isPlaybackInvalidatedForNavigation,
                self.detail.bvid == bvid, self.selectedCID == currentCID, player.lastUserSeekAt == nil,
                player.currentTime < resumeTime
            else { return }
            let duration = player.duration ?? self.detail.duration.map(TimeInterval.init) ?? 0
            guard duration > 0 else { return }
            player.seek(to: min(max(resumeTime / duration, 0), 1))
            PlayerMetricsLog.logger.info(
                "cloudHistoryLateResumeApplied bvid=\(bvid, privacy: .public) target=\(resumeTime, format: .fixed(precision: 2))"
            )
        }
    }
    func beginCloudHistoryResumeFetchIfNeeded() {
        guard playbackOptions.resumesPlaybackHistory, manuallySelectedPageCID == nil, !didResolveCloudHistoryResume,
            pendingPlaybackHistoryResumeTime == nil, !libraryStore.incognitoModeEnabled, let aid = detail.aid, aid > 0,
            cloudHistoryResumeTask == nil || cloudHistoryResumeTaskAid != aid
        else { return }
        cloudHistoryResumeTask?.cancel()
        cloudHistoryResumeTaskAid = aid
        let api = api
        cloudHistoryResumeTask = Task(priority: .userInitiated) {
            await VideoPreloadCenter.shared.cloudHistoryProgress(for: aid, api: api)
        }
    }
    private func redirectToHistoryCIDIfNeeded(_ rawCID: Int?, currentCID: Int) -> Bool {
        guard let targetCID = matchingHistoryCID(rawCID), targetCID != currentCID else { return false }
        selectedCID = targetCID
        return true
    }
    private func matchingHistoryCID(_ rawCID: Int?) -> Int? {
        guard let rawCID, rawCID > 0 else { return nil }
        guard let pages = detail.pages, !pages.isEmpty else { return rawCID }
        return pages.contains { $0.cid == rawCID } ? rawCID : nil
    }
    private func setPendingPlaybackHistoryResumeTime(_ resumeTime: TimeInterval, cid: Int?) {
        pendingPlaybackHistoryResumeTime = resumeTime
        pendingPlaybackHistoryResumeCID = cid
    }
    @discardableResult func applyResumeTimeToCurrentPlayerIfPossible(
        _ resumeTime: TimeInterval, reason: String, shouldResumePlayback: Bool?, playbackRateOverride: BiliPlaybackRate?
    ) -> Bool {
        let sourceTitle = resumeSourceTitle(for: reason)
        let signpostState = PlayerMetricsLog.beginSignpostedInterval(
            "VideoDetailResume",
            message: "source=\(sourceTitle) reason=\(reason) target=\(String(format: "%.2f", resumeTime))")
        var signpostMessage = "source=\(sourceTitle) pending"
        defer { PlayerMetricsLog.endSignpostedInterval("VideoDetailResume", signpostState, message: signpostMessage) }
        guard let player = stablePlayerViewModel else {
            updateResumeDiagnostics(
                source: sourceTitle, targetTime: resumeTime, cid: selectedCID, status: "等待播放器", reason: reason)
            signpostMessage = "source=\(sourceTitle) waiting player"
            return false
        }
        let snapshot = player.playbackSnapshot()
        let currentTime = max(snapshot.currentTime ?? 0, player.currentTime)
        guard currentTime.isFinite else {
            updateResumeDiagnostics(
                source: sourceTitle, targetTime: resumeTime, cid: selectedCID, status: "等待时间轴", reason: reason)
            signpostMessage = "source=\(sourceTitle) waiting timeline"
            return false
        }
        guard resumeTime > currentTime + 2 else {
            updateResumeDiagnostics(
                source: sourceTitle, targetTime: resumeTime, cid: selectedCID, status: "跳过，当前位置更新", reason: reason,
                currentTime: currentTime)
            signpostMessage = "source=\(sourceTitle) stale"
            return false
        }
        if let playbackRateOverride { player.setPlaybackRate(playbackRateOverride) }
        let wasPlaying = shouldResumePlayback ?? (player.wantsAutoplay || player.isPlaying || snapshot.isPlaying)
        let didApply = player.applyStartupResumeTime(resumeTime, reason: reason)
        updateResumeDiagnostics(
            source: sourceTitle, targetTime: resumeTime, cid: selectedCID,
            status: didApply ? "已提交并完成 seek" : "已排队等待播放器就绪", reason: reason, currentTime: currentTime)
        signpostMessage = "source=\(sourceTitle) \(didApply ? "applied" : "queued")"
        if wasPlaying {
            player.setPlaybackIntent(true)
            player.resumePlaybackAfterUserSeek()
        }
        return didApply
    }
    func currentPlaybackResumeTime() -> TimeInterval {
        guard let player = stablePlayerViewModel else { return 0 }
        let bestTime = max(player.playbackSnapshot().currentTime ?? 0, player.currentTime)
        return bestTime.isFinite ? max(bestTime, 0) : 0
    }
    func playbackResumeCandidate(resumeTimeOverride: TimeInterval?, localResumeTime: TimeInterval)
        -> PlaybackResumeCandidate
    {
        if let resumeTimeOverride, resumeTimeOverride > 0.25 {
            return PlaybackResumeCandidate(
                time: resumeTimeOverride, sourceTitle: resumeSourceTitle(for: "override"), reason: "显式续播目标",
                cid: selectedCID)
        }
        if localResumeTime > 0.25 {
            return PlaybackResumeCandidate(
                time: localResumeTime, sourceTitle: "当前播放", reason: "复用当前播放器快照", cid: selectedCID)
        }
        return PlaybackResumeCandidate(time: 0, sourceTitle: "无", reason: "没有可用历史进度", cid: selectedCID)
    }
    func resumeSourceTitle(for reason: String) -> String {
        reason == "stableIdentityResume" || reason == "override" ? "指定进度" : "当前播放"
    }
    func currentPlaybackIntent() -> Bool {
        if let pendingAutomaticPlaybackIntent { return pendingAutomaticPlaybackIntent }
        if let pendingVideoListenPlaybackIntent { return pendingVideoListenPlaybackIntent }
        guard let player = stablePlayerViewModel else { return libraryStore.videoDetailAutoplayEnabled }
        let snapshot = player.playbackSnapshot()
        return player.wantsAutoplay || player.isPlaying || snapshot.isPlaying
    }
    func updateResumeDiagnostics(
        source: String, targetTime: TimeInterval?, cid: Int?, status: String, reason: String,
        currentTime: TimeInterval? = nil
    ) {
        let diagnostics = PlaybackResumeDiagnostics(
            sourceTitle: source, targetTime: targetTime, cid: cid, statusTitle: status, reason: reason,
            currentTime: currentTime)
        guard diagnostics != resumeDiagnostics else { return }
        resumeDiagnostics = diagnostics
        let targetText = targetTime.map { String(format: "%.2fs", $0) } ?? "none"
        let currentText = currentTime.map { String(format: "%.2fs", $0) } ?? "unknown"
        PlayerMetricsLog.record(
            .resumeDecision, metricsID: detail.bvid, title: detail.title,
            message:
                "source=\(source) status=\(status) target=\(targetText) cid=\(cid ?? 0) current=\(currentText) reason=\(reason)"
        )
    }
    func observePlaybackErrors(_ playerViewModel: PlayerStateViewModel, variant: PlayVariant) {
        stablePlayerErrorCancellable = playerViewModel.$errorMessage.compactMap { $0 }.removeDuplicates().sink {
            [weak self, weak playerViewModel] message in
            guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel,
                playerViewModel.onPlaybackFailureWithReason == nil
            else { return }
            self.finishPlaybackStartupWaiters(with: .failed)
            self.handlePlaybackError(message, for: variant)
        }
    }
    func observeFirstFrameMetrics(
        _ playerViewModel: PlayerStateViewModel, variant: PlayVariant, resumeCandidate: PlaybackResumeCandidate
    ) {
        stablePlayerFirstFrameCancellable = playerViewModel.diagnosticsStore.$firstFrameElapsedMilliseconds.compactMap { $0 }.first()
            .sink { [weak self, weak playerViewModel] firstFrameElapsedMilliseconds in
                guard let self, let playerViewModel, self.stablePlayerViewModel === playerViewModel else { return }
                self.finishPlaybackStartupWaiters(with: .firstFrame)
                self.recordStartupPlaybackMetrics(
                    variant: variant, resumeCandidate: resumeCandidate, playerViewModel: playerViewModel,
                    firstFrameElapsedMilliseconds: firstFrameElapsedMilliseconds)
                self.releasePlaybackTransitionPlayer(after: Self.playbackTransitionReleaseDelayNanoseconds)
            }
    }
    private func recordStartupPlaybackMetrics(
        variant: PlayVariant, resumeCandidate: PlaybackResumeCandidate, playerViewModel: PlayerStateViewModel,
        firstFrameElapsedMilliseconds: Int
    ) {
        let detailElapsed = detailLoadElapsedMilliseconds ?? elapsedMilliseconds(since: detailLoadStartTime)
        let playURLElapsed = playURLElapsedMilliseconds ?? elapsedMilliseconds(since: playURLLoadStartTime)
        let prepareElapsed = playerViewModel.prepareElapsedMilliseconds
        let playbackElapsed = playerViewModel.firstFrameElapsedMilliseconds ?? firstFrameElapsedMilliseconds
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let resumeText = resumeCandidate.time > 0.25 ? String(format: "%.2fs", resumeCandidate.time) : "none"
        let summary = [
            "detail=\(formattedMilliseconds(detailElapsed))", "playurl=\(formattedMilliseconds(playURLElapsed))",
            "prepare=\(formattedMilliseconds(prepareElapsed))", "firstFrame=\(formatMilliseconds(playbackElapsed))",
            "resume=\(resumeText)", "cid=\(selectedCID ?? 0)", "source=\(lastPlayURLSource ?? "-")",
            "q=\(variant.quality)", "targetQ=\(targetPlaybackPreferredQuality ?? 0)", "cdn=\(cdnPreference.rawValue)",
            "network=\(PlaybackEnvironment.current.networkClass.performanceSampleKey)",
        ].joined(separator: " ")
        PlayerMetricsLog.signpostEvent("VideoDetailStartupBreakdown", message: summary)
        PlayerMetricsLog.logger.info(
            "startupBreakdown bvid=\(self.detail.bvid, privacy: .public) \(summary, privacy: .public)")
        PlayerMetricsLog.record(.startupBreakdown, metricsID: detail.bvid, title: detail.title, message: summary)
        let (playURL, prepare, bufferingCount) = (
            playURLElapsed ?? 0, prepareElapsed ?? 0, playerViewModel.bufferingCount
        )
        let hasStartupBuffering = bufferingCount > 0
        let (status, reason, shouldAvoidCDN, penalty): (String, String, Bool, Int) =
            if prepare >= 2_400 {
                ("poor", "slowPrepare", true, 1)
            } else if playbackElapsed >= 3_400, hasStartupBuffering || prepare >= 1_800 {
                ("poor", "slowFirstFrame", true, 1)
            } else if playURL >= 1_500 {
                ("slow", "slowPlayURL", false, 0)
            } else if playbackElapsed >= 2_600 || prepare >= 1_800 || hasStartupBuffering {
                ("slow", hasStartupBuffering ? "startupBuffering" : "startupLatency", false, 0)
            } else { ("healthy", "startupOK", false, 0) }
        if let videoURL = variant.videoURL {
            let transferMs = max(prepareElapsed ?? 0, min(playbackElapsed, 8_000))
            let kbps = max((variant.bandwidth ?? variant.videoStream?.bandwidth ?? 0) / 1_000, 0)
            if transferMs > 0, kbps > 0 || penalty > 0 {
                PlaybackURLPreferenceStore.shared.recordPlaybackFeedback(
                    url: videoURL, observedKilobitsPerSecond: kbps, transferMilliseconds: transferMs, bytes: 0,
                    stallCount: penalty)
            }
        }
        PlayerMetricsLog.record(
            .network, metricsID: detail.bvid, title: detail.title,
            message: [
                "qualityFeedback", "status=\(status)", "reason=\(reason)",
                "action=\(shouldAvoidCDN ? "avoidCDN" : "observe")", "q=\(variant.quality)",
                "cdn=\(diagnosticToken(cdnPreference.rawValue))",
                "videoHost=\(diagnosticToken(variant.videoURL?.host ?? "-"))",
                "audioHost=\(diagnosticToken(variant.audioURL?.host ?? "-"))",
                "playurl=\(playURLElapsed.map { "\($0)ms" } ?? "-")",
                "prepare=\(prepareElapsed.map { "\($0)ms" } ?? "-")", "firstFrame=\(playbackElapsed)ms",
                "buffering=\(bufferingCount)",
            ].joined(separator: " "))
        guard shouldAvoidCDN, libraryStore.playbackCDNPreference == .automatic else { return }
        temporarilyAvoidCurrentAutomaticPlaybackCDN(reason: "startupQuality \(reason)", duration: 15 * 60)
        PlaybackCDNProbeCoordinator.shared.refreshForPlaybackPressure(libraryStore: libraryStore)
    }
    func prioritizeCurrentPlaybackForStartup() async {
        await VideoPreloadCenter.shared.updatePlaybackPreferences(
            preferredQuality: adaptiveStartupPreferredQuality, targetPreferredQuality: targetPlaybackPreferredQuality,
            cdnPreference: libraryStore.effectivePlaybackCDNPreference)
        await VideoPreloadCenter.shared.prioritizePlayback(for: detail)
    }
    private func immediatePlaybackStartupRelease(acceptsFailure: Bool) -> VideoDetailPlaybackStartupRelease? {
        if stablePlayerViewModel?.hasPresentedPlayback == true || playbackStartupRelease == .firstFrame {
            return .firstFrame
        }
        if isPlaybackStartupFailed { return acceptsFailure ? .failed : nil }
        guard let release = playbackStartupRelease else { return nil }
        return release == .firstFrame ? .firstFrame : (acceptsFailure ? .failed : nil)
    }
    private var isPlaybackStartupFailed: Bool {
        if stablePlayerViewModel?.errorMessage != nil { return true }
        if case .failed = playURLState { return true }
        return false
    }
    func beginPlaybackStartupAttempt() {
        if stablePlayerViewModel?.hasPresentedPlayback == true {
            finishPlaybackStartupWaiters(with: .firstFrame)
        } else {
            playbackStartupRelease = nil
        }
    }
    func finishPlaybackStartupWaiters(with release: VideoDetailPlaybackStartupRelease?) {
        playbackStartupRelease = release
        if release == .failed {
            let bvid = detail.bvid
            if !bvid.isEmpty {
                Task { await VideoPreloadCenter.shared.releasePlaybackPriority(for: bvid) }
            }
        } else if release == .firstFrame {
            let bvid = detail.bvid
            if !bvid.isEmpty {
                trackBackgroundTask(
                    Task(priority: .utility) { [weak self] in
                        guard let self, await self.waitForHealthyBufferAfterFirstFrame() else { return }
                        await VideoPreloadCenter.shared.releasePlaybackPriority(for: bvid)
                    })
            }
        }
        guard !playbackStartupWaiters.isEmpty else { return }
        let waiters = playbackStartupWaiters
        playbackStartupWaiters.removeAll()
        for waiter in waiters.values {
            switch release {
            case .firstFrame: waiter.continuation.resume(returning: .firstFrame)
            case .failed: waiter.continuation.resume(returning: waiter.acceptsFailure ? .failed : nil)
            case .none: waiter.continuation.resume(returning: nil)
            }
        }
    }
    nonisolated enum VideoBackgroundPreloadGatePolicy {
        static let defaultMinimumDelayNanoseconds: UInt64 = 1_500_000_000
        static let defaultMinimumBufferAheadSeconds: TimeInterval = 3.0
        static let defaultMaxWaitNanoseconds: UInt64 = 8_000_000_000
        static let pollIntervalNanoseconds: UInt64 = 250_000_000

        static func isBufferHealthy(isBuffering: Bool, bufferAheadSeconds: TimeInterval,
            minimumBufferAheadSeconds: TimeInterval = defaultMinimumBufferAheadSeconds) -> Bool
        {
            !isBuffering && bufferAheadSeconds.isFinite && bufferAheadSeconds >= minimumBufferAheadSeconds
        }
    }
    func waitForFirstFrameOrFailure() async -> Bool {
        await waitForPlaybackStartupRelease(acceptsFailure: false) == .firstFrame
    }
    /// Delays heavy background preloads (T4: next-episode standby pre-decode, CDN probing/ranking)
    /// until the active video has both passed first frame and accumulated a healthy buffer cushion.
    func waitForHealthyBufferAfterFirstFrame(
        minimumDelayNanoseconds: UInt64 = VideoBackgroundPreloadGatePolicy.defaultMinimumDelayNanoseconds,
        minimumBufferAheadSeconds: TimeInterval = VideoBackgroundPreloadGatePolicy.defaultMinimumBufferAheadSeconds,
        maxWaitNanoseconds: UInt64 = VideoBackgroundPreloadGatePolicy.defaultMaxWaitNanoseconds
    ) async -> Bool {
        guard await waitForFirstFrameOrFailure(), !Task.isCancelled, !isPlaybackInvalidatedForNavigation else {
            return false
        }
        if minimumDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: minimumDelayNanoseconds)
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation else { return false }
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .nanoseconds(Int64(clamping: maxWaitNanoseconds)))
        while !Task.isCancelled && !isPlaybackInvalidatedForNavigation {
            guard let player = stablePlayerViewModel, !player.isTerminated else { return false }
            if VideoBackgroundPreloadGatePolicy.isBufferHealthy(
                isBuffering: player.isBuffering,
                bufferAheadSeconds: player.currentBufferAheadSeconds,
                minimumBufferAheadSeconds: minimumBufferAheadSeconds)
            {
                return true
            }
            if clock.now >= deadline { return false }
            try? await Task.sleep(nanoseconds: VideoBackgroundPreloadGatePolicy.pollIntervalNanoseconds)
        }
        return false
    }
    func waitForPlaybackStartupRelease(acceptsFailure: Bool) async -> VideoDetailPlaybackStartupRelease? {
        guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation else { return nil }
        if let release = immediatePlaybackStartupRelease(acceptsFailure: acceptsFailure) { return release }
        if isPlaybackStartupFailed { return nil }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation else {
                    continuation.resume(returning: nil)
                    return
                }
                if let release = immediatePlaybackStartupRelease(acceptsFailure: acceptsFailure) {
                    continuation.resume(returning: release)
                    return
                }
                if isPlaybackStartupFailed {
                    continuation.resume(returning: nil)
                    return
                }
                playbackStartupWaiters[waiterID] = VideoDetailPlaybackStartupWaiter(
                    acceptsFailure: acceptsFailure, continuation: continuation)
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                if let waiter = self?.playbackStartupWaiters.removeValue(forKey: waiterID) {
                    waiter.continuation.resume(returning: nil)
                }
            }
        }
    }
}
