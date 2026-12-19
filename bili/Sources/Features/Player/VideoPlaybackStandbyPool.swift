import Foundation
import QuartzCore

nonisolated enum VideoPlaybackStandbyTrigger: Sendable {
    case userPress
    case postFirstFrameNext
}

nonisolated enum VideoPlaybackStandbyPolicy {
    static func shouldAllowPrewarm(
        trigger: VideoPlaybackStandbyTrigger,
        autoplayEnabled: Bool,
        isAudioOnly: Bool,
        isConstrainedNetwork: Bool,
        isConservativePlayback: Bool,
        isLowPowerMode: Bool,
        thermalState: ProcessInfo.ThermalState,
        isRunningXCTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    ) -> Bool {
        guard !isRunningXCTests, autoplayEnabled, !isAudioOnly, !isLowPowerMode, !isConstrainedNetwork else {
            return false
        }
        switch thermalState {
        case .serious, .critical:
            return false
        default:
            break
        }
        if trigger == .postFirstFrameNext && isConservativePlayback {
            return false
        }
        return true
    }
}

@MainActor final class VideoPlaybackStandbyPool {
    static let shared = VideoPlaybackStandbyPool()
    static let defaultEntryTTL: CFTimeInterval = 20

    struct Entry {
        let bvid: String
        let cid: Int
        let variantIdentity: String
        let quality: Int
        let cdnPreference: PlaybackCDNPreference
        let playerViewModel: PlayerStateViewModel
        let createdAt: CFTimeInterval
    }

    private let entryTTL: CFTimeInterval
    private var entry: Entry?
    private var prepareTask: Task<Void, Never>?
    private var prepareKey: String?

    init(entryTTL: CFTimeInterval = VideoPlaybackStandbyPool.defaultEntryTTL) {
        self.entryTTL = entryTTL
    }

    var currentEntryBVID: String? { entry?.bvid }
    var hasActiveEntry: Bool { entry != nil }

    nonisolated static func standbyIdentity(
        bvid: String, cid: Int, variant: PlayVariant, cdnPreference: PlaybackCDNPreference
    ) -> String {
        let videoKey = variant.videoURL.map { VideoRangeCache.canonicalMediaIdentity(for: $0) } ?? "-"
        let audioKey = variant.audioURL.map { VideoRangeCache.canonicalMediaIdentity(for: $0) } ?? "-"
        let videoCodec = variant.videoStream?.codecs ?? "-"
        let audioCodec = variant.audioStream?.codecs ?? "-"
        return "\(bvid)|\(cid)|q\(variant.quality)|\(variant.dynamicRange.rawValue)|\(videoCodec)|\(audioCodec)|\(videoKey)|\(audioKey)|\(cdnPreference.rawValue)"
    }

    func prewarmOnPress(
        video: VideoItem,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        cookieHeader: String?,
        autoplayEnabled: Bool,
        trigger: VideoPlaybackStandbyTrigger = .userPress,
        overrideCID: Int? = nil,
        afterPreload: Task<Void, Never>? = nil
    ) {
        let env = PlaybackEnvironment.current
        let processInfo = ProcessInfo.processInfo
        guard VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
            trigger: trigger,
            autoplayEnabled: autoplayEnabled,
            isAudioOnly: false,
            isConstrainedNetwork: env.networkClass == .constrained,
            isConservativePlayback: env.shouldPreferConservativePlayback,
            isLowPowerMode: processInfo.isLowPowerModeEnabled,
            thermalState: processInfo.thermalState
        ) else {
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyRejectedByPolicy() }
            return
        }

        guard !video.bvid.hasPrefix("av") else { return }
        let initialCID = overrideCID ?? video.cid ?? video.pages?.first?.cid
        let isPGC = video.isPGCEpisode
        guard !video.bvid.isEmpty || (isPGC && (video.pgcEpisodeID ?? 0) > 0) else { return }
        guard initialCID != nil || (isPGC && (video.pgcEpisodeID ?? 0) > 0) || afterPreload != nil else { return }

        let seedKey = Self.prepareKey(
            bvid: video.bvid, cid: initialCID, pgcEpisodeID: video.pgcEpisodeID, cdnPreference: cdnPreference)
        let now = CACurrentMediaTime()
        if let initialCID, initialCID > 0, let existing = entry,
            existing.bvid == video.bvid, existing.cid == initialCID, existing.cdnPreference == cdnPreference,
            now - existing.createdAt <= entryTTL,
            !existing.playerViewModel.didFailStandbyPrewarm, !existing.playerViewModel.isTerminated
        {
            return
        }

        if prepareKey == seedKey, prepareTask != nil {
            return
        }

        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = seedKey

        if let existing = entry,
            existing.bvid != video.bvid || (initialCID != nil && existing.cid != initialCID)
                || existing.cdnPreference != cdnPreference
        {
            existing.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyEvicted() }
        }

        let seedBVID = video.bvid
        let seedTitle = video.title
        let seedCover = video.pic
        let authorName = video.owner?.name
        let durationHint = video.duration.map(TimeInterval.init)
        let artworkURL = video.portraitFeedCoverURL
        let pgcEpisodeID = video.pgcEpisodeID
        let pgcSeasonID = video.pgcSeasonID

        prepareTask = Task(priority: .userInitiated) { [weak self] in
            var targetBVID = seedBVID
            var resolvedCID = initialCID
            if (resolvedCID == nil || targetBVID.isEmpty), isPGC, let epID = pgcEpisodeID, epID > 0 {
                if let cachedPGC = await VideoPreloadCenter.shared.cachedPgcResolvedVideo(
                    episodeID: epID, seasonID: pgcSeasonID, title: seedTitle, cover: seedCover)
                {
                    if targetBVID.isEmpty { targetBVID = cachedPGC.bvid }
                    if resolvedCID == nil { resolvedCID = cachedPGC.pages?.first?.cid ?? cachedPGC.cid }
                }
            }
            if !isPGC, resolvedCID == nil, !targetBVID.isEmpty {
                if let cachedDetail = await VideoPreloadCenter.shared.cachedDetail(for: targetBVID) {
                    resolvedCID = cachedDetail.pages?.first?.cid ?? cachedDetail.cid
                }
                if resolvedCID == nil, let afterPreload {
                    await afterPreload.value
                    guard !Task.isCancelled else { return }
                    if let cachedDetail = await VideoPreloadCenter.shared.cachedDetail(for: targetBVID) {
                        resolvedCID = cachedDetail.pages?.first?.cid ?? cachedDetail.cid
                    }
                }
            }
            guard !Task.isCancelled, !targetBVID.isEmpty, let cid = resolvedCID, cid > 0 else {
                await MainActor.run {
                    guard let self, self.prepareKey == seedKey else { return }
                    self.prepareTask = nil
                }
                return
            }

            var loadedData = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                for: targetBVID, cid: cid, page: nil, waitsForPending: true,
                preferredQuality: preferredQuality, maximumPendingWait: 1_200_000_000
            )
            if loadedData == nil, let afterPreload {
                await afterPreload.value
                guard !Task.isCancelled else { return }
                loadedData = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                    for: targetBVID, cid: cid, page: nil, waitsForPending: false,
                    preferredQuality: preferredQuality
                )
            }
            guard let data = loadedData else {
                await MainActor.run {
                    guard let self, self.prepareKey == seedKey else { return }
                    self.prepareTask = nil
                }
                return
            }
            guard !Task.isCancelled else { return }

            let variants = data.playVariants(cdnPreference: cdnPreference).filter(\.isPlayable)
            let preferredVariant: PlayVariant? = {
                if let preferredQuality,
                    let match = variants.first(where: { $0.satisfiesPreferredQuality(preferredQuality) })
                {
                    return match
                }
                return variants.first
            }()
            guard let variant = preferredVariant, variant.videoURL != nil else {
                await MainActor.run {
                    guard let self, self.prepareKey == seedKey else { return }
                    self.prepareTask = nil
                }
                return
            }

            await MainActor.run {
                guard let self, !Task.isCancelled, self.prepareKey == seedKey else { return }
                self.prepareTask = nil
                if let old = self.entry {
                    old.playerViewModel.stop(reason: .replacedByAnotherPlayer)
                    self.entry = nil
                }
                let standbyPlayer = PlayerStateViewModel(
                    videoURL: variant.videoURL,
                    audioURL: variant.audioURL,
                    videoStream: variant.videoStream,
                    audioStream: variant.audioStream,
                    alternateVideoRenditions: [],
                    title: seedTitle,
                    authorName: authorName,
                    referer: "https://www.bilibili.com/video/\(targetBVID)",
                    durationHint: durationHint,
                    resumeTime: 0,
                    startupResumePolicy: .deferred,
                    dynamicRange: variant.dynamicRange,
                    cdnPreference: cdnPreference,
                    metricsID: targetBVID,
                    httpHeaders: BiliHLSManifestBuilder.httpHeaders(
                        referer: "https://www.bilibili.com/video/\(targetBVID)", cookieHeader: cookieHeader
                    ),
                    artworkURL: artworkURL,
                    playbackContentMode: .video
                )
                standbyPlayer.prepareForStandbyPrewarm()
                if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyPrewarmStarted() }
                self.entry = Entry(
                    bvid: targetBVID,
                    cid: cid,
                    variantIdentity: Self.standbyIdentity(
                        bvid: targetBVID, cid: cid, variant: variant, cdnPreference: cdnPreference),
                    quality: variant.quality,
                    cdnPreference: cdnPreference,
                    playerViewModel: standbyPlayer,
                    createdAt: CACurrentMediaTime()
                )
            }
        }
    }

    nonisolated static func prepareKey(
        bvid: String, cid: Int?, pgcEpisodeID: Int?, cdnPreference: PlaybackCDNPreference
    ) -> String {
        if let pgcEpisodeID, pgcEpisodeID > 0 {
            return "pgc:\(pgcEpisodeID)|\(cid ?? 0)|\(cdnPreference.rawValue)"
        }
        return "\(bvid)|\(cid ?? 0)|\(cdnPreference.rawValue)"
    }

    func consume(
        bvid: String,
        cid: Int,
        variant: PlayVariant,
        cdnPreference: PlaybackCDNPreference,
        now: CFTimeInterval = CACurrentMediaTime()
    ) -> PlayerStateViewModel? {
        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = nil

        guard let current = entry else {
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyMissEmpty() }
            return nil
        }
        if now - current.createdAt > entryTTL
            || current.playerViewModel.didFailStandbyPrewarm
            || current.playerViewModel.isTerminated
        {
            current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyMissExpired() }
            return nil
        }

        let expectedIdentity = Self.standbyIdentity(
            bvid: bvid, cid: cid, variant: variant, cdnPreference: cdnPreference)
        if current.bvid == bvid && current.cid == cid && current.variantIdentity == expectedIdentity {
            entry = nil
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyHit() }
            return current.playerViewModel
        }

        if current.bvid == bvid {
            current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
        }
        if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyMissMismatch() }
        return nil
    }

    func clearIfHolding(bvid: String, cid: Int? = nil, reason: String) {
        let matchesEntry: Bool = {
            guard let entry else { return false }
            if let cid { return entry.bvid == bvid && entry.cid == cid }
            return entry.bvid == bvid
        }()
        let matchesPrepareKey: Bool = {
            guard let prepareKey else { return false }
            if let cid { return prepareKey.hasPrefix("\(bvid)|\(cid)|") }
            return prepareKey.hasPrefix("\(bvid)|")
        }()
        if matchesEntry || matchesPrepareKey {
            clear(reason: reason)
        }
    }

    func clear(reason _: String) {
        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = nil
        if let current = entry {
            current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
        }
    }

    func storeForTesting(
        bvid: String,
        cid: Int,
        variant: PlayVariant,
        cdnPreference: PlaybackCDNPreference,
        playerViewModel: PlayerStateViewModel,
        createdAt: CFTimeInterval = CACurrentMediaTime()
    ) {
        if let old = entry {
            old.playerViewModel.stop(reason: .replacedByAnotherPlayer)
        }
        entry = Entry(
            bvid: bvid,
            cid: cid,
            variantIdentity: Self.standbyIdentity(
                bvid: bvid, cid: cid, variant: variant, cdnPreference: cdnPreference),
            quality: variant.quality,
            cdnPreference: cdnPreference,
            playerViewModel: playerViewModel,
            createdAt: createdAt
        )
    }
}
