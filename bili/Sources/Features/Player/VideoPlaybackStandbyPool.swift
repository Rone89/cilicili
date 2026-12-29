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
    static let abandonedPressGraceNanoseconds: UInt64 = 260_000_000

    struct Entry {
        let token: UUID
        let bvid: String
        let cid: Int
        let variantIdentity: String
        let quality: Int
        let cdnPreference: PlaybackCDNPreference
        let trigger: VideoPlaybackStandbyTrigger
        let playerViewModel: PlayerStateViewModel
        let createdAt: CFTimeInterval

        init(
            token: UUID = UUID(),
            bvid: String,
            cid: Int,
            variantIdentity: String,
            quality: Int,
            cdnPreference: PlaybackCDNPreference,
            trigger: VideoPlaybackStandbyTrigger,
            playerViewModel: PlayerStateViewModel,
            createdAt: CFTimeInterval
        ) {
            self.token = token
            self.bvid = bvid
            self.cid = cid
            self.variantIdentity = variantIdentity
            self.quality = quality
            self.cdnPreference = cdnPreference
            self.trigger = trigger
            self.playerViewModel = playerViewModel
            self.createdAt = createdAt
        }
    }

    private let entryTTL: CFTimeInterval
    private var entry: Entry?
    private var entryTTLTask: Task<Void, Never>?
    private var prepareTask: Task<Void, Never>?
    private var prepareKey: String?
    private var abandonedPressCleanupTask: Task<Void, Never>?

    init(entryTTL: CFTimeInterval = VideoPlaybackStandbyPool.defaultEntryTTL) {
        self.entryTTL = entryTTL
    }

    var currentEntryBVID: String? { entry?.bvid }
    var hasActiveEntry: Bool { entry != nil }
    var hasScheduledTTLReclaimTaskForTesting: Bool { entryTTLTask != nil }
    func hasReusableEntry(bvid: String, cid: Int, now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        guard let current = entry, current.bvid == bvid, current.cid == cid,
            now - current.createdAt <= entryTTL,
            !current.playerViewModel.didFailStandbyPrewarm,
            !current.playerViewModel.isTerminated
        else { return false }
        return true
    }

    nonisolated static func standbyIdentity(
        bvid: String, cid: Int, variant: PlayVariant, cdnPreference: PlaybackCDNPreference
    ) -> String {
        let videoCodec = variant.videoStream?.codecs ?? "-"
        let audioCodec = variant.audioStream?.codecs ?? "-"
        if let videoStream = variant.videoStream {
            let videoID = videoStream.id ?? variant.quality
            let videoBW = videoStream.bandwidth ?? 0
            let videoIdx = videoStream.segmentBase?.indexRange ?? "-"
            let audioID = variant.audioStream?.id ?? 0
            let audioBW = variant.audioStream?.bandwidth ?? 0
            let audioIdx = variant.audioStream?.segmentBase?.indexRange ?? "-"
            return "\(bvid)|\(cid)|q\(variant.quality)|\(variant.dynamicRange.rawValue)|\(videoCodec)|\(audioCodec)|dash:v\(videoID):\(videoBW):\(videoIdx)|a\(audioID):\(audioBW):\(audioIdx)|\(cdnPreference.rawValue)"
        }
        let videoKey = variant.videoURL.map { VideoRangeCache.canonicalMediaIdentity(for: $0) } ?? "-"
        let audioKey = variant.audioURL.map { VideoRangeCache.canonicalMediaIdentity(for: $0) } ?? "-"
        return "\(bvid)|\(cid)|q\(variant.quality)|\(variant.dynamicRange.rawValue)|\(videoCodec)|\(audioCodec)|\(videoKey)|\(audioKey)|\(cdnPreference.rawValue)"
    }

    nonisolated static func selectDefaultVariant(
        from data: PlayURLData,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference = VideoCodecPreference.stored(),
        requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.stored(),
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored(),
        environment: PlaybackEnvironment = .current
    ) -> PlayVariant? {
        let variants = data.playVariants(
            cdnPreference: cdnPreference,
            codecPreference: codecPreference,
            requiresHardwareDecode: requiresHardwareDecode,
            prefersBackupAudioURL: prefersBackupAudioURL)
        let sortedPlayable = VideoDetailViewModel.sortedPlayVariants(
            variants, shouldPreferEfficientVideo: environment.shouldPreferConservativePlayback
        ).filter(\.isPlayable)
        let effectiveQuality = preferredQuality ?? LibraryStore.defaultPreferredVideoQuality
        return VideoDetailViewModel.preferredPlayableVariant(
            in: sortedPlayable, preferredQuality: effectiveQuality)
    }

    @discardableResult
    func prewarmSynchronouslyIfCached(
        video: VideoItem,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference = VideoCodecPreference.stored(),
        requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.stored(),
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored(),
        cookieHeader: String?,
        autoplayEnabled: Bool,
        trigger: VideoPlaybackStandbyTrigger = .userPress,
        overrideCID: Int? = nil,
        allowsPrewarmInTests: Bool = false
    ) -> Bool {
        let env = PlaybackEnvironment.current
        let processInfo = ProcessInfo.processInfo
        let isRunningXCTests =
            !allowsPrewarmInTests && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
            trigger: trigger,
            autoplayEnabled: autoplayEnabled,
            isAudioOnly: false,
            isConstrainedNetwork: env.networkClass == .constrained,
            isConservativePlayback: env.shouldPreferConservativePlayback,
            isLowPowerMode: processInfo.isLowPowerModeEnabled,
            thermalState: processInfo.thermalState,
            isRunningXCTests: isRunningXCTests
        ) else {
            return false
        }

        guard !video.bvid.hasPrefix("av"), !video.isPGCEpisode, !video.bvid.isEmpty else { return false }
        let initialCID = overrideCID ?? video.cid ?? video.pages?.first?.cid
        let syncCID = initialCID ?? VideoPreloadCenter.shared.peekCachedDetail(for: video.bvid).flatMap {
            $0.pages?.first?.cid ?? $0.cid
        }
        guard let cid = syncCID, cid > 0 else { return false }

        let now = CACurrentMediaTime()
        if let existing = entry,
            existing.bvid == video.bvid, existing.cid == cid, existing.cdnPreference == cdnPreference,
            now - existing.createdAt <= entryTTL,
            !existing.playerViewModel.didFailStandbyPrewarm, !existing.playerViewModel.isTerminated
        {
            abandonedPressCleanupTask?.cancel()
            abandonedPressCleanupTask = nil
            return true
        }

        let effectivePreferredQuality = preferredQuality ?? LibraryStore.defaultPreferredVideoQuality
        guard let syncHit = VideoPreloadCenter.shared.peekStartupPlayURL(
            for: video.bvid, cid: cid, page: nil, preferredQuality: effectivePreferredQuality),
            let variant = Self.selectDefaultVariant(
                from: syncHit.data,
                preferredQuality: effectivePreferredQuality,
                cdnPreference: cdnPreference,
                codecPreference: codecPreference,
                requiresHardwareDecode: requiresHardwareDecode,
                prefersBackupAudioURL: prefersBackupAudioURL),
            variant.videoURL != nil
        else {
            return false
        }

        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = nil
        if let old = entry {
            let isDifferentTarget = old.bvid != video.bvid || old.cid != cid || old.cdnPreference != cdnPreference
            cancelEntryTTLTask()
            old.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
            if isDifferentTarget, self === Self.shared {
                StartupAccelerationMetricsStore.shared.recordStandbyEvicted()
            }
        }
        let standbyPlayer = PlayerStateViewModel(
            videoURL: variant.videoURL,
            audioURL: variant.audioURL,
            videoStream: variant.videoStream,
            audioStream: variant.audioStream,
            alternateVideoRenditions: [],
            title: video.title,
            authorName: video.owner?.name,
            referer: "https://www.bilibili.com/video/\(video.bvid)",
            durationHint: video.duration.map(TimeInterval.init),
            resumeTime: 0,
            startupResumePolicy: .deferred,
            dynamicRange: variant.dynamicRange,
            cdnPreference: cdnPreference,
            metricsID: video.bvid,
            httpHeaders: BiliHLSManifestBuilder.httpHeaders(
                referer: "https://www.bilibili.com/video/\(video.bvid)", cookieHeader: cookieHeader
            ),
            artworkURL: video.portraitFeedCoverURL,
            playbackContentMode: .video
        )
        standbyPlayer.prepareForStandbyPrewarm(priority: trigger == .userPress ? .userInitiated : .utility)
        if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyPrewarmStarted() }
        installEntry(
            Entry(
                bvid: video.bvid,
                cid: cid,
                variantIdentity: Self.standbyIdentity(
                    bvid: video.bvid, cid: cid, variant: variant, cdnPreference: cdnPreference),
                quality: variant.quality,
                cdnPreference: cdnPreference,
                trigger: trigger,
                playerViewModel: standbyPlayer,
                createdAt: CACurrentMediaTime()
            ))
        return true
    }

    func prewarmOnPress(
        video: VideoItem,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        codecPreference: VideoCodecPreference = VideoCodecPreference.stored(),
        requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.stored(),
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored(),
        cookieHeader: String?,
        autoplayEnabled: Bool,
        trigger: VideoPlaybackStandbyTrigger = .userPress,
        overrideCID: Int? = nil,
        afterPreload: Task<Void, Never>? = nil,
        allowsPrewarmInTests: Bool = false
    ) {
        let env = PlaybackEnvironment.current
        let processInfo = ProcessInfo.processInfo
        let isRunningXCTests =
            !allowsPrewarmInTests && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard VideoPlaybackStandbyPolicy.shouldAllowPrewarm(
            trigger: trigger,
            autoplayEnabled: autoplayEnabled,
            isAudioOnly: false,
            isConstrainedNetwork: env.networkClass == .constrained,
            isConservativePlayback: env.shouldPreferConservativePlayback,
            isLowPowerMode: processInfo.isLowPowerModeEnabled,
            thermalState: processInfo.thermalState,
            isRunningXCTests: isRunningXCTests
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
            abandonedPressCleanupTask?.cancel()
            abandonedPressCleanupTask = nil
            return
        }

        if prepareKey == seedKey, prepareTask != nil {
            abandonedPressCleanupTask?.cancel()
            abandonedPressCleanupTask = nil
            return
        }

        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = nil
        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = seedKey

        if let existing = entry,
            existing.bvid != video.bvid || (initialCID != nil && existing.cid != initialCID)
                || existing.cdnPreference != cdnPreference
        {
            cancelEntryTTLTask()
            existing.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
            if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyEvicted() }
        }

        if prewarmSynchronouslyIfCached(
            video: video, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
            codecPreference: codecPreference, requiresHardwareDecode: requiresHardwareDecode,
            prefersBackupAudioURL: prefersBackupAudioURL, cookieHeader: cookieHeader,
            autoplayEnabled: autoplayEnabled, trigger: trigger, overrideCID: overrideCID,
            allowsPrewarmInTests: allowsPrewarmInTests)
        {
            return
        }

        let seedBVID = video.bvid
        let seedTitle = video.title
        let seedCover = video.pic
        let authorName = video.owner?.name
        let durationHint = video.duration.map(TimeInterval.init)
        let artworkURL = video.portraitFeedCoverURL
        let pgcEpisodeID = video.pgcEpisodeID
        let pgcSeasonID = video.pgcSeasonID
        let effectivePreferredQuality = preferredQuality ?? LibraryStore.defaultPreferredVideoQuality

        prepareTask = Task(priority: .userInitiated) { [weak self] in
            var targetBVID = seedBVID
            var resolvedCID = initialCID
            var preResolvedPlayURLData: PlayURLData?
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
                if resolvedCID == nil {
                    enum StandbyMissingCIDResult: Sendable {
                        case detailCID(Int)
                        case webpage(PlayURLData, Int)
                        case none
                    }
                    let bvidSnapshot = targetBVID
                    let raceResult: StandbyMissingCIDResult = await withTaskGroup(of: StandbyMissingCIDResult.self) {
                        group in
                        group.addTask {
                            if let data = await VideoPreloadCenter.shared.cachedOrPendingWebPagePlayInfo(
                                for: bvidSnapshot, preferredQuality: effectivePreferredQuality,
                                maximumPendingWait: 1_200_000_000),
                                let inferredCID = data.inferredCIDFromStreamURLs, inferredCID > 0,
                                VideoPlaybackStandbyPool.selectDefaultVariant(
                                    from: data, preferredQuality: effectivePreferredQuality,
                                    cdnPreference: cdnPreference, codecPreference: codecPreference,
                                    requiresHardwareDecode: requiresHardwareDecode,
                                    prefersBackupAudioURL: prefersBackupAudioURL) != nil
                            {
                                return .webpage(data, inferredCID)
                            }
                            return .none
                        }
                        group.addTask {
                            if let detail = await VideoPreloadCenter.shared.cachedOrPendingDetail(
                                for: bvidSnapshot, maximumPendingWait: 1_200_000_000),
                                let cid = detail.pages?.first?.cid ?? detail.cid, cid > 0
                            {
                                return .detailCID(cid)
                            }
                            return .none
                        }
                        for await outcome in group {
                            switch outcome {
                            case .webpage, .detailCID:
                                group.cancelAll()
                                return outcome
                            case .none:
                                continue
                            }
                        }
                        return .none
                    }
                    switch raceResult {
                    case .webpage(let data, let inferredCID):
                        resolvedCID = inferredCID
                        preResolvedPlayURLData = data
                    case .detailCID(let detailCID):
                        resolvedCID = detailCID
                    case .none:
                        break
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

            var loadedData = preResolvedPlayURLData
            if loadedData == nil {
                loadedData = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                    for: targetBVID, cid: cid, page: nil, waitsForPending: true,
                    preferredQuality: effectivePreferredQuality, maximumPendingWait: 1_200_000_000
                )
            }
            if loadedData == nil, let afterPreload {
                await afterPreload.value
                guard !Task.isCancelled else { return }
                loadedData = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                    for: targetBVID, cid: cid, page: nil, waitsForPending: false,
                    preferredQuality: effectivePreferredQuality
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

            let preferredVariant = Self.selectDefaultVariant(
                from: data,
                preferredQuality: effectivePreferredQuality,
                cdnPreference: cdnPreference,
                codecPreference: codecPreference,
                requiresHardwareDecode: requiresHardwareDecode,
                prefersBackupAudioURL: prefersBackupAudioURL)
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
                    self.cancelEntryTTLTask()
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
                standbyPlayer.prepareForStandbyPrewarm(priority: trigger == .userPress ? .userInitiated : .utility)
                if self === Self.shared { StartupAccelerationMetricsStore.shared.recordStandbyPrewarmStarted() }
                self.installEntry(
                    Entry(
                        bvid: targetBVID,
                        cid: cid,
                        variantIdentity: Self.standbyIdentity(
                            bvid: targetBVID, cid: cid, variant: variant, cdnPreference: cdnPreference),
                        quality: variant.quality,
                        cdnPreference: cdnPreference,
                        trigger: trigger,
                        playerViewModel: standbyPlayer,
                        createdAt: CACurrentMediaTime()
                    ))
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

    /// Schedules reclamation of a `.userPress` standby entry when `isPressed` releases without
    /// opening the card (e.g. a scroll drag touch), keeping a short grace window so normal taps still hit.
    func scheduleAbandonedPressCleanup(
        forBVID bvid: String,
        graceNanoseconds: UInt64 = VideoPlaybackStandbyPool.abandonedPressGraceNanoseconds
    ) {
        guard !bvid.isEmpty else { return }
        let holdsPressEntry = entry?.bvid == bvid && entry?.trigger == .userPress
        let holdsPressTask = prepareKey?.hasPrefix("\(bvid)|") == true && prepareTask != nil
        guard holdsPressEntry || holdsPressTask else { return }
        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = Task { @MainActor [weak self] in
            if graceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: graceNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            self.abandonedPressCleanupTask = nil
            var reclaimed = false
            if let current = self.entry, current.bvid == bvid, current.trigger == .userPress {
                self.cancelEntryTTLTask()
                current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
                self.entry = nil
                reclaimed = true
            }
            if let key = self.prepareKey, key.hasPrefix("\(bvid)|"), self.prepareTask != nil {
                self.prepareTask?.cancel()
                self.prepareTask = nil
                self.prepareKey = nil
                reclaimed = true
            }
            if reclaimed, self === Self.shared {
                StartupAccelerationMetricsStore.shared.recordStandbyPressCancelled()
            }
        }
    }

    func consume(
        bvid: String,
        cid: Int,
        variant: PlayVariant,
        cdnPreference: PlaybackCDNPreference,
        now: CFTimeInterval = CACurrentMediaTime()
    ) -> PlayerStateViewModel? {
        cancelEntryTTLTask()
        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = nil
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

        let isSameVideo = current.bvid == bvid
        let sameVideoReason: String? = isSameVideo ? {
            var diffs: [String] = []
            if current.cid != cid { diffs.append("cid") }
            if current.quality != variant.quality { diffs.append("q\(current.quality)→\(variant.quality)") }
            if current.cdnPreference != cdnPreference {
                diffs.append("cdn:\(current.cdnPreference.rawValue)→\(cdnPreference.rawValue)")
            }
            if diffs.isEmpty { diffs.append("stream") }
            return diffs.joined(separator: ",")
        }() : nil
        // Foreground playback is taking over immediately; stop any stale/mismatched standby player
        // (including cross-video abandoned press touches) so it never competes for cellular radio or proxy slots.
        current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
        entry = nil
        if self === Self.shared {
            if isSameVideo {
                StartupAccelerationMetricsStore.shared.recordStandbyMissVariantMismatch(reason: sameVideoReason)
            } else {
                StartupAccelerationMetricsStore.shared.recordStandbyMissOtherVideo()
            }
        }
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
        cancelEntryTTLTask()
        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = nil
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
        trigger: VideoPlaybackStandbyTrigger = .userPress,
        createdAt: CFTimeInterval = CACurrentMediaTime()
    ) {
        cancelEntryTTLTask()
        abandonedPressCleanupTask?.cancel()
        abandonedPressCleanupTask = nil
        if let old = entry {
            old.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
        }
        installEntry(
            Entry(
                bvid: bvid,
                cid: cid,
                variantIdentity: Self.standbyIdentity(
                    bvid: bvid, cid: cid, variant: variant, cdnPreference: cdnPreference),
                quality: variant.quality,
                cdnPreference: cdnPreference,
                trigger: trigger,
                playerViewModel: playerViewModel,
                createdAt: createdAt
            ))
    }

    private func installEntry(_ newEntry: Entry) {
        cancelEntryTTLTask()
        entry = newEntry
        guard entryTTL.isFinite, entryTTL > 0 else { return }
        let token = newEntry.token
        let clampedSeconds = min(entryTTL, 3600)
        let ttlNanoseconds = UInt64((clampedSeconds * 1_000_000_000).rounded())
        entryTTLTask = Task { @MainActor [weak self] in
            if ttlNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: ttlNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            self.reclaimExpiredEntryIfMatching(token: token)
        }
    }

    private func cancelEntryTTLTask() {
        entryTTLTask?.cancel()
        entryTTLTask = nil
    }

    private func reclaimExpiredEntryIfMatching(token: UUID) {
        entryTTLTask = nil
        guard let current = entry, current.token == token else { return }
        current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
        entry = nil
        if self === Self.shared {
            StartupAccelerationMetricsStore.shared.recordStandbyEvicted()
        }
    }
}
