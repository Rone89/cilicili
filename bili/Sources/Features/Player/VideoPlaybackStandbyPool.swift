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
        "\(bvid)|\(cid)|q\(variant.quality)|\(variant.videoURL?.absoluteString ?? "-")|\(variant.audioURL?.absoluteString ?? "-")|\(cdnPreference.rawValue)"
    }

    func prewarmOnPress(
        video: VideoItem,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference,
        cookieHeader: String?,
        autoplayEnabled: Bool,
        trigger: VideoPlaybackStandbyTrigger = .userPress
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
        ) else { return }

        guard !video.bvid.isEmpty, !video.bvid.hasPrefix("av"), !video.isPGCEpisode,
            let cid = video.cid ?? video.pages?.first?.cid, cid > 0
        else { return }

        let now = CACurrentMediaTime()
        if let existing = entry,
            existing.bvid == video.bvid, existing.cid == cid, existing.cdnPreference == cdnPreference,
            now - existing.createdAt <= entryTTL,
            !existing.playerViewModel.didFailStandbyPrewarm, !existing.playerViewModel.isTerminated
        {
            return
        }

        let key = "\(video.bvid)|\(cid)|\(cdnPreference.rawValue)"
        if prepareKey == key, prepareTask != nil {
            return
        }

        prepareTask?.cancel()
        prepareTask = nil
        prepareKey = key

        if let existing = entry, existing.bvid != video.bvid || existing.cid != cid || existing.cdnPreference != cdnPreference {
            existing.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
        }

        let targetBVID = video.bvid
        let title = video.title
        let authorName = video.owner?.name
        let durationHint = video.duration.map(TimeInterval.init)
        let artworkURL = video.portraitFeedCoverURL

        prepareTask = Task(priority: .userInitiated) { [weak self] in
            guard let data = await VideoPreloadCenter.shared.cachedOrPendingPlayURL(
                for: targetBVID, cid: cid, page: nil, waitsForPending: true,
                preferredQuality: preferredQuality, maximumPendingWait: 1_200_000_000
            ) else {
                await MainActor.run {
                    guard let self, self.prepareKey == key else { return }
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
                    guard let self, self.prepareKey == key else { return }
                    self.prepareTask = nil
                }
                return
            }

            await MainActor.run {
                guard let self, !Task.isCancelled, self.prepareKey == key else { return }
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
                    title: title,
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

        guard let current = entry else { return nil }
        if now - current.createdAt > entryTTL
            || current.playerViewModel.didFailStandbyPrewarm
            || current.playerViewModel.isTerminated
        {
            current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
            return nil
        }

        let expectedIdentity = Self.standbyIdentity(
            bvid: bvid, cid: cid, variant: variant, cdnPreference: cdnPreference)
        if current.bvid == bvid && current.cid == cid && current.variantIdentity == expectedIdentity {
            entry = nil
            return current.playerViewModel
        }

        if current.bvid == bvid {
            current.playerViewModel.stop(reason: .replacedByAnotherPlayer)
            entry = nil
        }
        return nil
    }

    func clearIfHolding(bvid: String, reason: String) {
        if entry?.bvid == bvid || prepareKey?.hasPrefix("\(bvid)|") == true {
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
