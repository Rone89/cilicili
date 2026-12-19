import Foundation
import OSLog

nonisolated enum HLSVideoRenditionPlanner {
    static func progressiveFallbackVariant(
        startupVariant: PlayVariant, playURLData: PlayURLData?, cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference
    ) -> PlayVariant? {
        guard let playURLData, startupVariant.audioURL != nil else { return nil }
        return playURLData.playVariants(
            cdnPreference: cdnPreference, codecPreference: codecPreference, requiresHardwareDecode: false
        ).first {
            $0.isPlayable && $0.isProgressiveFastStart && $0.quality == startupVariant.quality
                && $0.id != startupVariant.id
        }
    }
    static func codecFallbackVariant(
        startupVariant: PlayVariant, playURLData: PlayURLData?, cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference, allowsHDRStartupFallback: Bool = false
    ) -> PlayVariant? {
        guard
            let rendition = codecFallbackRenditions(
                startupVariant: startupVariant, playURLData: playURLData, cdnPreference: cdnPreference,
                codecPreference: codecPreference, limit: 1, allowsHDRStartupFallback: allowsHDRStartupFallback
            ).first
        else { return nil }
        let dynamicRange = rendition.dynamicRange
        return PlayVariant(
            quality: startupVariant.quality, title: startupVariant.title, videoURL: rendition.videoURL,
            audioURL: startupVariant.audioURL, videoStream: rendition.videoStream,
            audioStream: startupVariant.audioStream, codec: rendition.videoStream.codecLabel,
            resolution: rendition.videoStream.resolutionLabel, frameRate: rendition.videoStream.frameRate,
            bandwidth: rendition.videoStream.bandwidth, isHDR: dynamicRange.isHDR,
            badge: dynamicRange.isHDR ? startupVariant.badge : nil, dynamicRangeOverride: dynamicRange)
    }
    static func codecFallbackRenditions(
        startupVariant: PlayVariant, playURLData: PlayURLData?, cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference, limit: Int, allowsHDRStartupFallback: Bool = false
    ) -> [PlayerVideoRenditionSource] {
        guard limit > 0, startupVariant.dynamicRange == .sdr || allowsHDRStartupFallback, let playURLData,
            let startupURL = startupVariant.videoURL, startupVariant.audioURL != nil,
            let startupFamily = codecFamily(for: startupVariant)
        else { return [] }
        let order = codecPreference.codecOrder
        guard let startupIndex = order.firstIndex(of: startupFamily) else { return [] }
        let fallbackFamilies = Set(order.dropFirst(startupIndex + 1).filter { $0 != .unknown })
        guard !fallbackFamilies.isEmpty else { return [] }
        let startupIsHighFrameRate = isHighFrameRate(
            quality: startupVariant.quality, title: startupVariant.title, badge: startupVariant.badge,
            frameRate: startupVariant.frameRate)
        var seenURLs = Set([startupURL])
        return (playURLData.dash?.video ?? []).filter { stream in
            guard stream.id == startupVariant.quality, stream.isHardwareDecodingCompatibleVideo,
                fallbackFamilies.contains(stream.videoCodecFamily),
                let url = stream.playURL(cdnPreference: cdnPreference), seenURLs.insert(url).inserted
            else { return false }
            return isHighFrameRate(
                quality: startupVariant.quality, title: startupVariant.title, badge: startupVariant.badge,
                frameRate: stream.frameRate) == startupIsHighFrameRate
        }.sorted { lhs, rhs in
            let lIdx = order.firstIndex(of: lhs.videoCodecFamily) ?? Int.max
            let rIdx = order.firstIndex(of: rhs.videoCodecFamily) ?? Int.max
            return lIdx != rIdx ? lIdx < rIdx : (lhs.bandwidth ?? 0) > (rhs.bandwidth ?? 0)
        }.prefix(limit).compactMap { stream in
            guard let url = stream.playURL(cdnPreference: cdnPreference) else { return nil }
            let range: BiliVideoDynamicRange =
                stream.isDolbyVisionVideoCodec
                ? .dolbyVision : (stream.videoCodecFamily == .h264 ? .sdr : startupVariant.dynamicRange)
            return PlayerVideoRenditionSource(
                quality: startupVariant.quality, title: startupVariant.title, videoURL: url, videoStream: stream,
                dynamicRange: range)
        }
    }
    private static func codecFamily(for variant: PlayVariant) -> VideoCodecFamily? {
        if let videoStream = variant.videoStream { return videoStream.videoCodecFamily }
        let codec = (variant.codec ?? "").lowercased()
        if codec.contains("av01") { return .av1 }
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return .hevc
        }
        if codec.contains("avc1") || codec.contains("avc3") || codec.contains("avc") { return .h264 }
        return nil
    }
    private static func isHighFrameRate(quality: Int, title: String, badge: String?, frameRate: String?) -> Bool {
        if let frameRate = DASHStream.numericFrameRate(from: frameRate) { return frameRate >= 50 }
        return [116, 74].contains(quality) || title.contains("高帧") || title.contains("60")
            || badge?.contains("高帧") == true || badge?.contains("60") == true
    }
}

struct VideoDetailPlaybackQualityMenuItem: Identifiable, Equatable {
    let variant: PlayVariant
    let title: String
    let subtitle: String?
    let systemImage: String
    let isDisabled: Bool
    var id: String { variant.id }
}

enum VideoDetailPlaybackQualityMenuBuilder {
    static func inlineQualityButtonTitle(selectedPlayVariant: PlayVariant?) -> String {
        selectedPlayVariant?.compactAccessoryTitle ?? "清晰度"
    }
    static func accessoryQualityButtonTitle(selectedPlayVariant: PlayVariant?, isSwitchingPlayQuality: Bool) -> String {
        isSwitchingPlayQuality ? "切换中" : (selectedPlayVariant?.compactAccessoryTitle ?? "清晰度")
    }
    static func makeQualityMenuItems(
        playVariants: [PlayVariant], selectedPlayVariant: PlayVariant?, pendingPlayVariantID: String?,
        isSwitchingPlayQuality: Bool
    ) -> [VideoDetailPlaybackQualityMenuItem] {
        var seenQualities = Set<Int>()
        let compactVariants = playVariants.filter { seenQualities.insert($0.quality).inserted }
        return compactVariants.map { variant in
            let isPending =
                pendingPlayVariantID.map { pendingID in
                    pendingID == variant.id || playVariants.first { $0.id == pendingID }?.quality == variant.quality
                } ?? false
            let systemImage: String =
                if !variant.isPlayable { "lock.fill" } else if isPending {
                    "arrow.triangle.2.circlepath"
                } else if selectedPlayVariant?.quality == variant.quality { "largecircle.fill.circle" } else {
                    "circle"
                }
            return VideoDetailPlaybackQualityMenuItem(
                variant: variant, title: variant.qualityMenuTitle,
                subtitle: routeSubtitle(for: variant, selectedPlayVariant: selectedPlayVariant),
                systemImage: systemImage, isDisabled: !variant.isPlayable || isSwitchingPlayQuality)
        }
    }
    private static func routeSubtitle(for menuVariant: PlayVariant, selectedPlayVariant: PlayVariant?) -> String? {
        if menuVariant.isAvailabilityPending {
            let details = menuVariant.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return details.isEmpty ? "DASH" : "\(details) · DASH"
        }
        let isSelectedQuality = selectedPlayVariant?.quality == menuVariant.quality
        let routeVariant = isSelectedQuality ? (selectedPlayVariant ?? menuVariant) : menuVariant
        let isFallback = isSelectedQuality && selectedPlayVariant?.id != menuVariant.id
        guard routeVariant.isPlayable else { return nil }
        if routeVariant.isProgressiveFastStart { return isFallback ? "单流兜底" : "单流" }
        guard let videoStream = routeVariant.videoStream else { return "DASH" }
        if !videoStream.isHardwareDecodingCompatibleVideo { return isFallback ? "软解兜底" : "软解 DASH" }
        return switch videoStream.videoCodecFamily {
        case .h264: isFallback ? "H.264 兜底" : "H.264 DASH"
        case .hevc: isFallback ? "HEVC 兜底" : "硬解 DASH"
        case .av1: isFallback ? "AV1 兜底" : "AV1 DASH"
        case .unknown: isFallback ? "编码兜底" : "硬解 DASH"
        }
    }
}

/// Speculative downloads must leave enough contiguous playback time for the active stream.
nonisolated enum VideoDetailMediaWarmupPolicy {
    static func allowsWarmup(
        snapshot: PlayerPlaybackSnapshot, playbackRate: Double, isBuffering: Bool, isSeeking: Bool
    ) -> Bool {
        guard !isBuffering, !isSeeking, snapshot.isPlaying, snapshot.bufferObservationAvailable,
            playbackRate.isFinite, playbackRate > 0
        else { return false }
        let coverage = PlaybackRecoveryBaseline(
            sampleID: "warmup", mode: "playback", networkClass: "-", targetTime: snapshot.currentTime,
            ranges: snapshot.bufferedRanges)
        guard let ahead = coverage.bufferAheadSeconds else { return false }
        return ahead / playbackRate > 2.5
    }
}

extension VideoDetailViewModel {
    /// Bound retries to the current player and stop promptly on navigation or cancellation.
    func waitForMediaWarmupHeadroom() async -> Bool {
        guard let player = stablePlayerViewModel else { return false }
        for attempt in 0...16 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, !isPlaybackInvalidatedForNavigation, !isPlaybackTerminatedForNavigation,
                !isExitingVideoDetailRoute, !isPlaybackStopPending, stablePlayerViewModel === player,
                !player.isTerminated, player.errorMessage == nil, player.playbackPhase != .ended,
                !PlaybackEnvironment.current.shouldPreferConservativePlayback
            else { return false }
            if VideoDetailMediaWarmupPolicy.allowsWarmup(
                snapshot: player.playbackSnapshot(), playbackRate: player.playbackRate.rawValue,
                isBuffering: player.isBuffering, isSeeking: player.isUserSeeking)
            { return true }
        }
        return false
    }
    var hlsRenditionPrebuildLimit: Int {
        let environment = PlaybackEnvironment.current
        guard !environment.shouldPreferConservativePlayback else { return 0 }
        return switch environment.networkClass {
        case .wifi: 2
        case .unknown: 1
        case .cellular, .constrained: 0
        }
    }
    func scheduleHLSRenditionPrebuildAfterFirstFrameIfNeeded(
        startupVariant: PlayVariant?, targetVariant: PlayVariant?, cid: Int?, page: Int?
    ) {
        cancelHLSRenditionPrebuildTask(advancesGeneration: false)
        hlsRenditionPrebuildGeneration += 1
        let prebuildGeneration = hlsRenditionPrebuildGeneration
        let limit = hlsRenditionPrebuildLimit
        guard playbackContentMode == .video, !isPlaybackInvalidatedForNavigation, let cid, let startupVariant,
            let startupAudioURL = startupVariant.audioURL, limit > 0
        else { return }
        let pool = sortedPlayVariants(playVariants).filter {
            $0.isPlayable && $0.id != startupVariant.id && $0.audioURL == startupAudioURL
                && $0.videoStream?.isHardwareDecodingCompatibleVideo == true && $0.videoURL != nil
        }
        guard !pool.isEmpty else { return }
        var candidates = [PlayVariant]()
        var seen = Set<String>()
        func append(_ variant: PlayVariant?) {
            if candidates.count < limit, let variant, seen.insert(variant.id).inserted { candidates.append(variant) }
        }
        append(pool.first { $0.id == targetVariant?.id })
        let targetQuality = targetVariant?.quality ?? startupVariant.quality
        for quality in [targetQuality, 112, 80, 64, 32] { append(pool.first { $0.quality == quality }) }
        pool.forEach(append)
        guard !candidates.isEmpty else { return }
        let bvid = detail.bvid
        PlayerMetricsLog.record(
            .manifestStage, metricsID: bvid, title: detail.title,
            message: "prebuildQueued=\(Self.hlsQualitySummary(candidates.map(\.quality)))")
        hlsRenditionPrebuildTask = Task(priority: .utility) { [weak self, candidates] in
            guard let self else { return }
            defer {
                if self.hlsRenditionPrebuildGeneration == prebuildGeneration { self.hlsRenditionPrebuildTask = nil }
            }
            let canContinue = {
                !Task.isCancelled && !self.isPlaybackInvalidatedForNavigation && self.detail.bvid == bvid
                    && self.selectedCID == cid
                    && self.hlsRenditionPrebuildGeneration == prebuildGeneration
            }
            guard canContinue(), await self.waitForFirstFrameOrFailure(), canContinue() else { return }
            try? await Task.sleep(nanoseconds: Self.hlsRenditionPrebuildDelayNanoseconds)
            guard canContinue(), self.stablePlayerViewModel != nil else { return }
            for (index, candidate) in candidates.enumerated() {
                guard canContinue() else { break }
                if index > 0 {
                    try? await Task.sleep(nanoseconds: Self.hlsRenditionPrebuildStepNanoseconds)
                    guard canContinue() else { break }
                }
                guard await self.waitForMediaWarmupHeadroom(), canContinue() else { break }
                let playbackTime = self.currentPlaybackResumeTime()
                let didWarm =
                    playbackTime > 0.25
                    ? await VideoPreloadCenter.shared.warmVariantAroundSeek(
                        candidate, bvid: bvid, cid: cid, page: page, playbackTime: playbackTime,
                        timeout: Self.hlsRenditionPrebuildTimeout)
                    : await VideoPreloadCenter.shared.warmVariantAndWaitCached(
                        candidate, bvid: bvid, cid: cid, page: page, delay: 0, timeout: Self.hlsRenditionPrebuildTimeout
                    )
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.hlsRenditionPrebuildGeneration == prebuildGeneration
                else { break }
                PlayerMetricsLog.record(
                    .manifestStage, metricsID: self.detail.bvid, title: self.detail.title,
                    message: "prebuild q\(candidate.quality)=\(didWarm ? "ready" : "skip")")
            }
        }
    }
    func cancelHLSRenditionPrebuildTask(advancesGeneration: Bool = true) {
        hlsRenditionPrebuildTask?.cancel()
        hlsRenditionPrebuildTask = nil
        if advancesGeneration { hlsRenditionPrebuildGeneration += 1 }
    }
    func recordHLSVideoVariantPlan(startupVariant: PlayVariant, alternateVideoRenditions: [PlayerVideoRenditionSource])
    {
        guard !alternateVideoRenditions.isEmpty else { return }
        let qualities = [startupVariant.quality] + alternateVideoRenditions.map(\.quality)
        PlayerMetricsLog.record(
            .manifestStage, metricsID: detail.bvid, title: detail.title,
            message: "plannedDetailVideo=\(Self.hlsQualitySummary(qualities))")
    }
    nonisolated static func hlsQualitySummary(_ qualities: [Int]) -> String {
        var seen = Set<Int>()
        let unique = qualities.filter { seen.insert($0).inserted }
        return unique.isEmpty ? "-" : unique.map { "q\($0)" }.joined(separator: "/")
    }
    func handleBufferingPressure(_ count: Int) {
        guard !isPlaybackInvalidatedForNavigation, count >= 2, count != lastBufferingCDNRefreshCount else { return }
        lastBufferingCDNRefreshCount = count
        let (bvid, cid, page, title) = (detail.bvid, selectedCID, selectedPageNumber, detail.title)
        let previousPreference = libraryStore.effectivePlaybackCDNPreference
        temporarilyAvoidCurrentAutomaticPlaybackCDN(reason: "bufferingPressure count=\(count)")
        PlayerMetricsLog.record(
            .network, metricsID: bvid, title: title, message: "bufferingPressure count=\(count) cdnRefresh=queued")
        PlaybackCDNProbeCoordinator.shared.refreshForPlaybackPressure(libraryStore: libraryStore)
        cancelBufferingCDNRefreshTask(advancesGeneration: false)
        bufferingCDNRefreshGeneration += 1
        let refreshGeneration = bufferingCDNRefreshGeneration
        bufferingCDNRefreshTask = Task { @MainActor [weak self, previousPreference] in
            defer {
                if self?.bufferingCDNRefreshGeneration == refreshGeneration { self?.bufferingCDNRefreshTask = nil }
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                self.bufferingCDNRefreshGeneration == refreshGeneration
            else { return }
            let updatedPreference = self.libraryStore.effectivePlaybackCDNPreference
            if updatedPreference != previousPreference {
                PlayerMetricsLog.record(
                    .network, metricsID: bvid, title: title,
                    message:
                        "bufferingPressure cdnPreference \(previousPreference.rawValue)->\(updatedPreference.rawValue)")
            }
        }
    }
    func cancelBufferingCDNRefreshTask(advancesGeneration: Bool = true) {
        bufferingCDNRefreshTask?.cancel()
        bufferingCDNRefreshTask = nil
        if advancesGeneration { bufferingCDNRefreshGeneration += 1 }
    }
    func temporarilyAvoidCurrentAutomaticPlaybackCDN(reason: String, duration: TimeInterval = 10 * 60) {
        guard libraryStore.playbackCDNPreference == .automatic else { return }
        let currentPreference = libraryStore.effectivePlaybackCDNPreference
        guard currentPreference != .automatic,
            libraryStore.temporarilyAvoidAutomaticPlaybackCDN(currentPreference, duration: duration)
        else { return }
        PlayerMetricsLog.record(
            .network, metricsID: detail.bvid, title: detail.title,
            message:
                "automaticCDNAvoided cdn=\(currentPreference.rawValue) duration=\(Int(duration.rounded()))s reason=\(diagnosticToken(reason))"
        )
    }
    func rankPlaybackCDNCandidatesAfterFirstFrameIfNeeded(_ variant: PlayVariant?, cid: Int?) {
        guard !isPlaybackInvalidatedForNavigation, libraryStore.playbackCDNPreference == .automatic,
            !PlaybackEnvironment.current.shouldPreferConservativePlayback, let cid, let variant, variant.isPlayable,
            variant.videoStream?.backupPlayURLs.isEmpty == false || variant.audioStream?.backupPlayURLs.isEmpty == false
        else { return }
        let (bvid, variantID) = (detail.bvid, variant.id)
        trackBackgroundTask(
            Task(priority: .utility) { [weak self, variant] in
                guard let self, await self.waitForFirstFrameOrFailure() else { return }
                let isCurrent = {
                    !Task.isCancelled && !self.isPlaybackInvalidatedForNavigation && self.detail.bvid == bvid
                        && self.selectedCID == cid && self.selectedPlayVariant?.id == variantID
                }
                guard isCurrent() else { return }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard isCurrent() else { return }
                let cdnPreference = self.libraryStore.effectivePlaybackCDNPreference
                let headers = BiliHLSManifestBuilder.httpHeaders(referer: "https://www.bilibili.com/video/\(bvid)")
                await PlayerMetricsLog.withSignpostedInterval(
                    "VideoDetailCDNRanking", message: "bvid=\(bvid) q=\(variant.quality)"
                ) {
                    await PlaybackStartupURLProbeService.rankVariantCandidates(
                        for: variant, cdnPreference: cdnPreference, headers: headers)
                }
            })
    }
    func warmSelectedVariantAfterFirstFrameIfNeeded(_ variant: PlayVariant?, cid: Int?, page: Int?) {
        guard !isPlaybackInvalidatedForNavigation, let cid, let variant, variant.isPlayable,
            !variant.isProgressiveFastStart
        else { return }
        let (bvid, variantID) = (detail.bvid, variant.id)
        trackBackgroundTask(
            Task(priority: .utility) { [weak self, variant] in
                guard let self, await self.waitForFirstFrameOrFailure() else { return }
                guard await self.waitForMediaWarmupHeadroom(),
                    self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                    self.selectedPlayVariant?.id == variantID
                else { return }
                await VideoPreloadCenter.shared.warmVariant(variant, bvid: bvid, cid: cid, page: page, delay: 0.2)
            })
    }
    func schedulePgcPlaybackSigningKeyWarmup() {
        guard detail.isPGCEpisode, playbackOptions.usesStartupCaches, !isPlaybackInvalidatedForNavigation else {
            return
        }
        trackBackgroundTask(
            Task(priority: .userInitiated) { [api] in
                if !Task.isCancelled { await api.prewarmPlaybackSigningKeys(priority: URLSessionTask.highPriority) }
            })
    }
    func scheduleDetailAndPlaybackPreloadIfMissingCID(priority: TaskPriority = .utility) {
        guard playbackOptions.usesStartupCaches, !detail.isPGCEpisode, !isPlaybackInvalidatedForNavigation,
            selectedCID == nil, !detail.bvid.isEmpty
        else { return }
        let (seedDetail, preferredQuality, targetPreferredQuality, cdnPreference) = (
            detail, adaptiveStartupPreferredQuality, targetPlaybackPreferredQuality,
            libraryStore.effectivePlaybackCDNPreference
        )
        trackBackgroundTask(
            Task(priority: priority) { [api] in
                guard !Task.isCancelled else { return }
                await VideoPreloadCenter.shared.prioritizePlayback(for: seedDetail)
                guard !Task.isCancelled else { return }
                await VideoPreloadCenter.shared.preloadDetailAndPlayback(
                    seedDetail, api: api, preferredQuality: preferredQuality,
                    targetPreferredQuality: targetPreferredQuality, cdnPreference: cdnPreference, warmsMedia: true,
                    mediaWarmupDelay: 0.15, priority: priority)
            })
    }
    func videoCodecFamily(_ variant: PlayVariant) -> String? {
        if let codecid = variant.videoStream?.codecid {
            switch codecid {
            case 7: return "avc"
            case 12: return "hevc"
            case 13: return "av1"
            default: break
            }
        }
        let codec = (variant.videoStream?.codecs ?? variant.codec ?? "").lowercased()
        if codec.contains("avc1") || codec.contains("avc3") { return "avc" }
        if codec.contains("hvc1") || codec.contains("hev1") || codec.contains("dvh1") || codec.contains("dvhe") {
            return "hevc"
        }
        if codec.contains("av01") { return "av1" }
        return nil
    }
    func playerIdentity(for variant: PlayVariant) -> String {
        let audioIdentity =
            playbackContentMode == .audioOnly ? (resolvedVideoListenAudioVariant?.id ?? "audio-missing") : "video-audio"
        return "\(selectedCID ?? 0)-\(variant.id)-\(playbackContentMode.rawValue)-\(audioIdentity)"
    }
    var selectedPageNumber: Int? {
        guard let selectedCID, let page = detail.pages?.first(where: { $0.cid == selectedCID })?.page, page > 1 else {
            return nil
        }
        return page
    }
    var selectedPage: VideoPage? {
        guard let selectedCID else { return detail.pages?.first }
        return detail.pages?.first(where: { $0.cid == selectedCID }) ?? detail.pages?.first
    }
    var targetPlaybackPreferredQuality: Int? {
        libraryStore.effectivePreferredVideoQuality ?? LibraryStore.defaultPreferredVideoQuality
    }
    var adaptiveStartupPreferredQuality: Int? { targetPlaybackPreferredQuality }
    func playVariants(from data: PlayURLData) -> [PlayVariant] {
        data.playVariants(
            cdnPreference: libraryStore.effectivePlaybackCDNPreference,
            codecPreference: libraryStore.videoCodecPreference,
            requiresHardwareDecode: libraryStore.forceHardwareDecodeEnabled,
            prefersBackupAudioURL: libraryStore.prefersBackupAudioURL)
    }
    func shouldRefetchForPreferredQuality(_ data: PlayURLData) -> Bool {
        guard let preferredQuality = targetPlaybackPreferredQuality else { return false }
        let variants = playVariants(from: data)
        if variants.contains(where: { $0.satisfiesPreferredQuality(preferredQuality) }) { return false }
        let playable = variants.filter(\.isPlayable)
        if preferredQuality > (playable.map(\.quality).max() ?? 0), !playable.isEmpty,
            playable.allSatisfy(\.isProgressiveFastStart)
        {
            return true
        }
        return data.shouldRefetchForPreferredQuality(preferredQuality)
    }
    func shouldRefetchForStartupQuality(_ data: PlayURLData) -> Bool {
        !playVariants(from: data).contains(where: \.isPlayable)
    }
    func logSelectedPlayVariant(_ variant: PlayVariant?, availableVariants: [PlayVariant], source: String) {
        let selectedFPS = variant.flatMap { DASHStream.displayFrameRate(from: $0.frameRate) } ?? "-"
        PlayerMetricsLog.logger.info(
            "selectedVariant source=\(source, privacy: .public) bvid=\(self.detail.bvid, privacy: .public) preferred=\(self.libraryStore.effectivePreferredVideoQuality ?? 0, privacy: .public) selectedQ=\(variant?.quality ?? 0, privacy: .public) selectedTitle=\(variant?.title ?? "-", privacy: .public) codec=\(variant?.codec ?? "-", privacy: .public) fps=\(selectedFPS, privacy: .public) bandwidth=\(variant?.bandwidth ?? 0, privacy: .public) progressive=\((variant?.isProgressiveFastStart ?? false), privacy: .public) conservative=\(PlaybackEnvironment.current.shouldPreferConservativePlayback, privacy: .public) available=\(Self.qualitySummary(availableVariants), privacy: .public)"
        )
    }
    func variantFrameRate(_ variant: PlayVariant) -> Double {
        if let frameRate = DASHStream.numericFrameRate(from: variant.frameRate) { return frameRate }
        if [116, 74].contains(variant.quality) || variant.title.contains("高帧") || variant.title.contains("60")
            || variant.badge?.contains("高帧") == true || variant.badge?.contains("60") == true
        {
            return 60
        }
        return 0
    }
    var requestedPlaybackQuality: Int? {
        didSelectPlayVariantManually ? manuallySelectedPlayVariantQuality : targetPlaybackPreferredQuality
    }
    func hasRequestedPlayableVariant(in variants: [PlayVariant]) -> Bool {
        guard let requestedPlaybackQuality else { return true }
        return variants.contains { $0.satisfiesPreferredQuality(requestedPlaybackQuality) }
    }
    func preferredDefaultVariant(in variants: [PlayVariant], preferredQuality: Int? = nil) -> PlayVariant? {
        let playableVariants = sortedPlayVariants(variants).filter(\.isPlayable)
        guard let requestedQuality = preferredQuality ?? requestedPlaybackQuality else {
            return playableVariants.first ?? variants.first
        }
        return Self.preferredPlayableVariant(in: playableVariants, preferredQuality: requestedQuality)
    }
    nonisolated static func preferredPlayableVariant(in sortedPlayableVariants: [PlayVariant], preferredQuality: Int)
        -> PlayVariant?
    {
        if let exact = sortedPlayableVariants.first(where: { $0.satisfiesPreferredQuality(preferredQuality) }) {
            return exact
        }
        guard let idx = LibraryStore.supportedVideoQualities.firstIndex(of: preferredQuality) else { return nil }
        for quality in LibraryStore.supportedVideoQualities.dropFirst(idx + 1) {
            if let variant = sortedPlayableVariants.first(where: { $0.quality == quality }) { return variant }
        }
        return nil
    }
    func variant(_ candidate: PlayVariant, isBetterThan current: PlayVariant) -> Bool {
        if candidate.isProgressiveFastStart != current.isProgressiveFastStart {
            return !candidate.isProgressiveFastStart && current.isProgressiveFastStart
        }
        if candidate.quality != current.quality { return candidate.quality > current.quality }
        let (candidateFPS, currentFPS) = (variantFrameRate(candidate), variantFrameRate(current))
        return candidateFPS != currentFPS
            ? candidateFPS > currentFPS : (candidate.bandwidth ?? 0) > (current.bandwidth ?? 0)
    }
    func sortedPlayVariants(_ variants: [PlayVariant]) -> [PlayVariant] {
        let shouldPreferEfficientVideo = PlaybackEnvironment.current.shouldPreferConservativePlayback
        return variants.sorted { lhs, rhs in
            if lhs.isPlayable != rhs.isPlayable { return lhs.isPlayable && !rhs.isPlayable }
            let (lhsFPS, rhsFPS) = (variantFrameRate(lhs), variantFrameRate(rhs))
            if shouldPreferEfficientVideo {
                if lhs.isHardwareDecodingCompatible != rhs.isHardwareDecodingCompatible {
                    return lhs.isHardwareDecodingCompatible && !rhs.isHardwareDecodingCompatible
                }
                if (lhsFPS >= 50) != (rhsFPS >= 50) { return lhsFPS < 50 }
            }
            if lhs.isProgressiveFastStart != rhs.isProgressiveFastStart {
                return !lhs.isProgressiveFastStart && rhs.isProgressiveFastStart
            }
            if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
            return lhsFPS != rhsFPS ? lhsFPS > rhsFPS : (lhs.bandwidth ?? 0) > (rhs.bandwidth ?? 0)
        }
    }
    nonisolated static func qualitySummary(_ variants: [PlayVariant]) -> String {
        let summary = variants.filter(\.isPlayable).map { "\($0.quality)\($0.isProgressiveFastStart ? "p" : "d")" }
            .joined(separator: ",")
        return summary.isEmpty ? "-" : summary
    }
    func cancelPlayVariantSwitchTask() {
        playVariantSwitchTask?.cancel()
        playVariantSwitchTask = nil
        playVariantSwitchToken = nil
        pendingPlayVariantID = nil
        isSwitchingPlayQuality = false
    }
    func selectPlayVariant(_ variant: PlayVariant) {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard variant.isPlayable else {
            if variant.isAvailabilityPending { resolveAdvertisedPlayVariant(variant) }
            return
        }
        guard selectedPlayVariant?.id != variant.id else { return }
        let initialResumeTime = currentPlaybackResumeTime()
        let initialShouldResumePlayback = currentPlaybackIntent()
        let initialPlaybackRate = stablePlayerViewModel?.playbackRate ?? .x10
        let cid = selectedCID
        let token = beginManualPlayVariantSelection(for: variant)
        if switchPlayVariantInPlaceIfPossible(variant) {
            clearPlayVariantSwitchIfCurrent(token)
            return
        }
        playVariantSwitchToken = token
        isSwitchingPlayQuality = true
        pendingPlayVariantID = variant.id
        let (bvid, page, variantID) = (detail.bvid, selectedPageNumber, variant.id)
        playVariantSwitchTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer { self.clearPlayVariantSwitchIfCurrent(token) }
            let didWarmVariant: Bool
            if self.playbackContentMode == .audioOnly {
                didWarmVariant = true
            } else if let cid {
                didWarmVariant = await VideoPreloadCenter.shared.warmVariantAndWaitCached(
                    variant, bvid: bvid, cid: cid, page: page, timeout: Self.qualitySwitchWarmupTimeout)
            } else {
                didWarmVariant = await VideoPreloadCenter.shared.warmVariantAndWait(
                    variant, bvid: bvid, timeout: Self.qualitySwitchWarmupTimeout)
            }
            if !didWarmVariant {
                PlayerMetricsLog.record(
                    .qualitySupplement, metricsID: bvid, title: self.detail.title,
                    message: "manualQuality warmTimeoutContinue q\(variant.quality)")
            }
            guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page), self.playVariantSwitchToken == token,
                self.pendingPlayVariantID == variantID
            else { return }
            let resumeTime = max(initialResumeTime, self.currentPlaybackResumeTime())
            let shouldResumePlayback = initialShouldResumePlayback || self.currentPlaybackIntent()
            let playbackRate = self.stablePlayerViewModel?.playbackRate ?? initialPlaybackRate
            self.selectedPlayVariant = variant
            self.playbackFallbackMessage = nil
            self.updateStablePlayerViewModelIfNeeded(
                resumeTimeOverride: resumeTime, shouldResumePlayback: shouldResumePlayback,
                playbackRateOverride: playbackRate, preservesPreviousPlayerUntilFirstFrame: true,
                usesSeamlessPlaybackHandoff: self.playbackContentMode == .audioOnly && shouldResumePlayback)
        }
    }
    private func beginManualPlayVariantSelection(for variant: PlayVariant) -> UUID {
        didSelectPlayVariantManually = true
        manuallySelectedPlayVariantQuality = variant.quality
        failedPlayVariantIDs.removeAll()
        playbackRecoveryAttemptCount = 0
        playbackRecoveryCoordinator.reset()
        lastBufferingCDNRefreshCount = 0
        cancelPlayVariantSwitchTask()
        return UUID()
    }
    private func resolveAdvertisedPlayVariant(_ variant: PlayVariant) {
        guard let cid = selectedCID else { return }
        let token = beginManualPlayVariantSelection(for: variant)
        playVariantSwitchToken = token
        isSwitchingPlayQuality = true
        pendingPlayVariantID = variant.id
        let (bvid, page, requestedQuality) = (detail.bvid, selectedPageNumber, variant.quality)
        playVariantSwitchTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer { self.clearPlayVariantSwitchIfCurrent(token) }
            do {
                let requestedData = try await self.fetchPlayURLWithTimeout(
                    timeout: self.playURLFullRecoveryTimeoutNanoseconds
                ) { [self] in
                    try await self.fetchPlayURLForManualQuality(
                        bvid: bvid, cid: cid, page: page, requestedQuality: requestedQuality)
                }
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                    self.playVariantSwitchToken == token, self.pendingPlayVariantID == variant.id
                else { return }
                let mergedData = self.currentPlayURLData?.mergingPlayableStreams(from: requestedData) ?? requestedData
                let mergedVariants = self.sortedPlayVariants(self.playVariants(from: mergedData))
                guard
                    let resolvedVariant = mergedVariants.first(where: {
                        $0.quality == requestedQuality && $0.isPlayable
                    })
                else {
                    self.playbackFallbackMessage = "该清晰度当前账号或设备不可用"
                    PlayerMetricsLog.record(
                        .qualitySupplement, metricsID: bvid, title: self.detail.title,
                        message: "manualAvailability unavailable q\(requestedQuality)")
                    return
                }
                self.currentPlayURLData = mergedData
                self.applyVideoListenAudioVariants(from: mergedData)
                self.playVariants = mergedVariants
                PlayerMetricsLog.record(
                    .qualitySupplement, metricsID: bvid, title: self.detail.title,
                    message: "manualAvailability resolved q\(requestedQuality)")
                self.clearPlayVariantSwitchIfCurrent(token)
                self.selectPlayVariant(resolvedVariant)
            } catch {
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.isCurrentPlaybackContext(bvid: bvid, cid: cid, page: page),
                    self.playVariantSwitchToken == token
                else { return }
                self.playbackFallbackMessage = "清晰度加载失败，请稍后重试"
                PlayerMetricsLog.record(
                    .qualitySupplement, metricsID: bvid, title: self.detail.title,
                    message: "manualAvailability failed q\(requestedQuality) error=\(error.localizedDescription)")
            }
        }
    }
    func switchPlayVariantInPlaceIfPossible(_ variant: PlayVariant) -> Bool {
        if playbackContentMode == .audioOnly, let playerViewModel = stablePlayerViewModel,
            selectedPlayVariant?.audioURL == variant.audioURL, selectedPlayVariant?.audioStream == variant.audioStream
        {
            selectedPlayVariant = variant
            stablePlayerIdentity = playerIdentity(for: variant)
            playbackFallbackMessage = nil
            observePlaybackErrors(playerViewModel, variant: variant)
            logSelectedPlayVariant(variant, availableVariants: playVariants, source: "audioOnlyQualitySelection")
            return true
        }
        guard let playerViewModel = stablePlayerViewModel, playerViewModel.engineDiagnostics.hlsVideoVariantCount > 1,
            playerViewModel.preferVideoRenditionInCurrentItem(variant)
        else { return false }
        selectedPlayVariant = variant
        stablePlayerIdentity = playerIdentity(for: variant)
        playbackFallbackMessage = nil
        observePlaybackErrors(playerViewModel, variant: variant)
        logSelectedPlayVariant(variant, availableVariants: playVariants, source: "manualInPlaceQuality")
        PlayerMetricsLog.record(
            .qualitySupplement, metricsID: detail.bvid, title: detail.title,
            message: "manualInPlaceQuality q\(variant.quality)")
        return true
    }
    func clearPlayVariantSwitchIfCurrent(_ token: UUID) {
        guard playVariantSwitchToken == token else { return }
        playVariantSwitchTask = nil
        playVariantSwitchToken = nil
        pendingPlayVariantID = nil
        isSwitchingPlayQuality = false
    }
    private func fetchPlayURLForManualQuality(bvid: String, cid: Int, page: Int?, requestedQuality: Int) async throws
        -> PlayURLData
    {
        var lastError: Error?
        if detail.isPGCEpisode {
            do {
                return try await api.fetchPgcPlayURL(
                    bvid: bvid, cid: cid, seasonID: detail.pgcSeasonID, epID: detail.pgcEpisodeID,
                    preferredQuality: requestedQuality)
            } catch {
                guard !Task.isCancelled else { throw error }
                lastError = error
            }
        }
        do {
            return try await api.fetchPlayURL(bvid: bvid, cid: cid, page: page, preferredQuality: requestedQuality)
        } catch {
            guard !Task.isCancelled else { throw error }
            lastError = error
        }
        do {
            return try await api.fetchPiliPlusStyleStartupPlayURL(
                bvid: bvid, cid: cid, requestedQuality: requestedQuality)
        } catch {
            guard !Task.isCancelled else { throw error }
            lastError = error
        }
        do {
            return try await api.fetchWebPagePlayURL(
                bvid: bvid, cid: cid, page: page, preferredQuality: requestedQuality)
        } catch { throw lastError ?? error }
    }
}
