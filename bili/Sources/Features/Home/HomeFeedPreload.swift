import Foundation
import SwiftUI
import UIKit

struct HomeFeedPreloadContext {
    let api: BiliAPIClient
    let preferredQuality: Int?
    let cdnPreference: PlaybackCDNPreference
    var codecPreference: VideoCodecPreference = VideoCodecPreference.stored()
    var requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.stored()
    var prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored()
    var cookieHeader: String? = nil
    var autoplayEnabled: Bool = true

    @MainActor static func current(from dependencies: AppDependencies) -> HomeFeedPreloadContext {
        let store = dependencies.libraryStore
        return HomeFeedPreloadContext(
            api: dependencies.api,
            preferredQuality: store.effectivePreferredVideoQuality,
            cdnPreference: store.effectivePlaybackCDNPreference,
            codecPreference: store.videoCodecPreference,
            requiresHardwareDecode: store.forceHardwareDecodeEnabled,
            prefersBackupAudioURL: store.prefersBackupAudioURL,
            cookieHeader: dependencies.sessionStore.cookieHeader(),
            autoplayEnabled: store.videoDetailAutoplayEnabled)
    }
}

nonisolated enum HomeFeedImagePrefetchPolicy {
    static func initialPrefetchLimit(layout: HomeFeedLayout, isConservative: Bool) -> Int {
        isConservative ? 4 : (usesDoubleColumn(layout) ? 12 : 8)
    }
    static func maximumConcurrentLoads(isConservative: Bool) -> Int { isConservative ? 2 : 6 }
    static func lookaheadStartIndex(visibleIndex: Int, layout: HomeFeedLayout) -> Int {
        max(0, visibleIndex + (usesDoubleColumn(layout) ? 4 : 3))
    }
    static func lookaheadLimit(layout: HomeFeedLayout, isConservative: Bool) -> Int {
        isConservative ? 4 : (usesDoubleColumn(layout) ? 12 : 8)
    }
    static func lookaheadDebounceNanoseconds() -> UInt64 { 30_000_000 }
    private static func usesDoubleColumn(_ layout: HomeFeedLayout) -> Bool {
        switch layout {
        case .doubleColumn, .borderedDoubleColumn: true
        case .singleColumn, .borderedSingleColumn: false
        }
    }
}

nonisolated struct HomeFeedCoverPrefetchProfile: Equatable {
    private enum Style: String { case maxSide, exactCrop }
    private let style: Style
    private let size: CGSize
    private let displayScale: CGFloat
    private let maximumPixelLength: Int
    var resolvedDisplayScale: CGFloat { max(displayScale, 1) }
    var targetPixelSize: Int {
        String.biliThumbnailMaxPixelSide(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength)
    }
    var cacheIdentity: String {
        let quantized = RemoteImageSizeQuantizer.quantizedSize(size)
        return "\(style.rawValue)|\(Int(quantized.width))x\(Int(quantized.height))|\(displayScale)|\(maximumPixelLength)"
    }
    static func make(layout: HomeFeedLayout, metrics: HomeFeedLayoutMetrics, displayScale: CGFloat)
        -> HomeFeedCoverPrefetchProfile
    {
        let maxLen: Int
        let style: Style
        let size: CGSize?
        switch layout {
        case .singleColumn:
            maxLen = 720
            style = .maxSide
            size = metrics.singleColumnFixedCoverSize
        case .borderedSingleColumn:
            maxLen = 480
            style = .exactCrop
            size = metrics.borderedSingleColumnCoverSize
        case .doubleColumn, .borderedDoubleColumn:
            maxLen = 480
            style = .exactCrop
            size = metrics.doubleColumnFixedCoverSize
        }
        guard let size, size.width > 0, size.height > 0 else { return fallback(for: layout) }
        return HomeFeedCoverPrefetchProfile(
            style: style, size: size, displayScale: max(displayScale, 1), maximumPixelLength: maxLen)
    }
    static func fallback(for layout: HomeFeedLayout) -> HomeFeedCoverPrefetchProfile {
        switch layout {
        case .singleColumn:
            HomeFeedCoverPrefetchProfile(
                style: .maxSide, size: CGSize(width: 240, height: 135), displayScale: 3, maximumPixelLength: 720)
        case .borderedSingleColumn:
            HomeFeedCoverPrefetchProfile(
                style: .exactCrop, size: CGSize(width: 140, height: 88), displayScale: 3, maximumPixelLength: 480)
        case .doubleColumn:
            HomeFeedCoverPrefetchProfile(
                style: .exactCrop, size: CGSize(width: 160, height: 90), displayScale: 3, maximumPixelLength: 480)
        case .borderedDoubleColumn:
            HomeFeedCoverPrefetchProfile(
                style: .exactCrop, size: CGSize(width: 160, height: 100), displayScale: 3, maximumPixelLength: 480)
        }
    }
    func source(for originalSource: String) -> RemoteImageSource? {
        let source = originalSource.normalizedBiliURL()
        let urlString =
            style == .maxSide
            ? source.biliImageThumbnailURL(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength)
            : source.biliCoverThumbnailURL(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength)
        guard let url = URL(string: urlString) else { return nil }
        return RemoteImageSource(url: url, fallbackURL: URL(string: source))
    }
}

private nonisolated struct HomeFeedImagePrefetchPlan {
    let coverSources: [RemoteImageSource]
    let coverTargetPixelSize: Int
    static func make(for videos: [VideoItem], profile: HomeFeedCoverPrefetchProfile, startIndex: Int = 0, limit: Int)
        -> HomeFeedImagePrefetchPlan
    {
        var seenCovers = Set<String>()
        var coverSources = [RemoteImageSource]()
        let safeStart = min(max(startIndex, 0), videos.count)
        for video in videos.dropFirst(safeStart).prefix(limit) {
            if let src = video.pic?.normalizedBiliURL(), let cover = profile.source(for: src),
                seenCovers.insert(src).inserted
            {
                coverSources.append(cover)
            }
        }
        return HomeFeedImagePrefetchPlan(coverSources: coverSources, coverTargetPixelSize: profile.targetPixelSize)
    }
}

struct HomeFeedImageLookaheadRequest: Equatable {
    let feedRootBVID: String
    let startIndex: Int
    let profile: HomeFeedCoverPrefetchProfile
}

@MainActor final class HomeFeedMediaPreloadCoordinator {
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    var imagePrefetchTask, imageLookaheadTask, playbackPreloadTask: Task<Void, Never>?
    var imagePrefetchProfile: HomeFeedCoverPrefetchProfile?
    var imageLookaheadRequest: HomeFeedImageLookaheadRequest?
    var imageLookaheadFeedRootBVID = ""
    init(api: BiliAPIClient, libraryStore: LibraryStore) {
        self.api = api
        self.libraryStore = libraryStore
    }
    deinit {
        imagePrefetchTask?.cancel()
        imageLookaheadTask?.cancel()
        playbackPreloadTask?.cancel()
    }
    private var effectiveHomeFeedLayout: HomeFeedLayout {
        let restricts = AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
            for: UIApplication.shared.playbackDetailForegroundKeyWindow)
        return AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            libraryStore.homeFeedLayout, restrictsToAdaptiveGrid: restricts)
    }
    func updateImagePrefetchProfile(_ profile: HomeFeedCoverPrefetchProfile) {
        guard imagePrefetchProfile != profile else { return }
        imagePrefetchProfile = profile
        imageLookaheadTask?.cancel()
        imageLookaheadTask = nil
        imageLookaheadRequest = nil
    }
    func scheduleImagePrefetch(for videos: [VideoItem]) {
        imagePrefetchTask?.cancel()
        resetImageLookaheadIfNeeded(for: videos)
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let layout = effectiveHomeFeedLayout
        let profile = imagePrefetchProfile ?? .fallback(for: layout)
        let plan = HomeFeedImagePrefetchPlan.make(
            for: videos, profile: profile,
            limit: HomeFeedImagePrefetchPolicy.initialPrefetchLimit(layout: layout, isConservative: isConservative))
        guard !plan.coverSources.isEmpty else { return }
        let sources = plan.coverSources
        let targetSize = plan.coverTargetPixelSize
        let scale = profile.resolvedDisplayScale
        imagePrefetchTask = Task(priority: .utility) {
            await RemoteImageCache.shared.prefetch(
                sources, scale: scale, targetPixelSize: targetSize,
                maximumConcurrentLoads: HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(
                    isConservative: isConservative))
        }
    }
    func scheduleImageLookahead(for videos: [VideoItem], visibleIndex: Int) {
        guard videos.indices.contains(visibleIndex) else { return }
        resetImageLookaheadIfNeeded(for: videos)
        let isConservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let layout = effectiveHomeFeedLayout
        let startIndex = HomeFeedImagePrefetchPolicy.lookaheadStartIndex(visibleIndex: visibleIndex, layout: layout)
        guard startIndex < videos.count else { return }
        let profile = imagePrefetchProfile ?? .fallback(for: layout)
        let request = HomeFeedImageLookaheadRequest(
            feedRootBVID: imageLookaheadFeedRootBVID, startIndex: startIndex, profile: profile)
        guard request != imageLookaheadRequest else { return }
        let plan = HomeFeedImagePrefetchPlan.make(
            for: videos, profile: profile, startIndex: startIndex,
            limit: HomeFeedImagePrefetchPolicy.lookaheadLimit(layout: layout, isConservative: isConservative))
        guard !plan.coverSources.isEmpty else { return }
        imageLookaheadTask?.cancel()
        imageLookaheadRequest = request
        let sources = plan.coverSources
        let targetSize = plan.coverTargetPixelSize
        let scale = profile.resolvedDisplayScale
        let concurrency = HomeFeedImagePrefetchPolicy.maximumConcurrentLoads(isConservative: isConservative)
        imageLookaheadTask = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(nanoseconds: HomeFeedImagePrefetchPolicy.lookaheadDebounceNanoseconds()) } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await RemoteImageCache.shared.prefetch(
                sources, scale: scale, targetPixelSize: targetSize, maximumConcurrentLoads: concurrency)
            guard !Task.isCancelled, let self, self.imageLookaheadRequest == request else { return }
            self.imageLookaheadTask = nil
        }
    }
    func schedulePlaybackPreload(for videos: [VideoItem], initialDelay: TimeInterval) {
        playbackPreloadTask?.cancel()
        let environment = PlaybackEnvironment.current
        let isConservative = environment.shouldPreferConservativePlayback
        let allowsCellularMetadata = LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment)
        let limit = isConservative ? (allowsCellularMetadata ? 4 : 1) : 6
        let candidates = Array(
            videos.filter { $0.cid != nil && !$0.bvid.isEmpty && !$0.bvid.hasPrefix("av") }.prefix(limit))
        guard !candidates.isEmpty else {
            playbackPreloadTask = nil
            return
        }
        let preferredQuality = libraryStore.effectivePreferredVideoQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        playbackPreloadTask = Task(priority: .utility) { [api, cdnPreference] in
            let startupDelay = max(0.04, min(initialDelay, 0.14))
            try? await Task.sleep(nanoseconds: UInt64(startupDelay * 1_000_000_000))
            let fgDelay = await ResourceLoadingForegroundPriorityGate.shared.backgroundDelayNanoseconds(for: .home)
            if fgDelay > 0 { try? await Task.sleep(nanoseconds: fgDelay) }
            guard !Task.isCancelled else { return }
            for (index, video) in candidates.enumerated() {
                guard !Task.isCancelled else { return }
                let isPrimary = index == 0
                let currentEnv = PlaybackEnvironment.current
                let currentIsConservative = currentEnv.shouldPreferConservativePlayback
                let currentAllowsCellular = LocalHLSBridge.allowsCellularStartupTailRescue(environment: currentEnv)
                let warmsMedia = isPrimary || !currentIsConservative || (currentAllowsCellular && index < 4)
                let mediaWarmupMode: VideoPreloadMediaWarmupMode =
                    (isPrimary && !currentIsConservative) ? .full : .routePlanOnly
                await VideoPreloadCenter.shared.updatePlaybackPreferences(
                    preferredQuality: preferredQuality, cdnPreference: cdnPreference)
                await VideoPreloadCenter.shared.preloadPlayInfo(
                    video, api: api, preferredQuality: preferredQuality, cdnPreference: cdnPreference,
                    priority: .utility, warmsMedia: warmsMedia, mediaWarmupMode: mediaWarmupMode,
                    mediaWarmupDelay: 0, preloadSource: "startup")
                if index < candidates.count - 1 { try? await Task.sleep(nanoseconds: 40_000_000) }
            }
        }
    }
    private func resetImageLookaheadIfNeeded(for videos: [VideoItem]) {
        let rootBVID = videos.first?.bvid ?? ""
        guard rootBVID != imageLookaheadFeedRootBVID else { return }
        imageLookaheadTask?.cancel()
        imageLookaheadTask = nil
        imageLookaheadRequest = nil
        imageLookaheadFeedRootBVID = rootBVID
    }
}

@MainActor final class HomeFeedPreloadActions {
    private struct StableCandidate {
        let video: VideoItem
        let index: Int
    }
    private static let stableVisiblePreloadDelayNanoseconds: UInt64 = 160_000_000
    private static let cellularStableVisiblePreloadDelayNanoseconds: UInt64 = 200_000_000
    private static let stableVisibleSecondaryStaggerNanoseconds: UInt64 = 45_000_000
    private static let stableVisiblePreloadLimit = 64
    private static let cellularStableVisiblePreloadLimit = 32
    private static let stableVisibleRoutePlanLimit = 36
    private static let cellularStableVisibleRoutePlanLimit = 28
    private static let stableVisibleRoutePlanPerBatchLimit = 6
    private static let cellularStableVisibleRoutePlanPerBatchLimit = 4
    private static let stableVisibleViewportBatchLimit = 8
    private static let cellularStableVisibleViewportBatchLimit = 4
    private static let belowFoldLookaheadSpan = 4
    private static let pressedPreloadCooldown: CFTimeInterval = 2.0

    nonisolated static func stableVisiblePreloadLimit(
        for environment: PlaybackEnvironment = .current
    ) -> Int {
        if !environment.shouldPreferConservativePlayback { return stableVisiblePreloadLimit }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return cellularStableVisiblePreloadLimit
        }
        return 0
    }

    nonisolated static func stableVisibleRoutePlanLimit(
        for environment: PlaybackEnvironment = .current
    ) -> Int {
        if !environment.shouldPreferConservativePlayback { return stableVisibleRoutePlanLimit }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return cellularStableVisibleRoutePlanLimit
        }
        return 0
    }

    nonisolated static func stableVisibleRoutePlanPerBatchLimit(
        for environment: PlaybackEnvironment = .current
    ) -> Int {
        if !environment.shouldPreferConservativePlayback { return stableVisibleRoutePlanPerBatchLimit }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return cellularStableVisibleRoutePlanPerBatchLimit
        }
        return 0
    }

    nonisolated static func stableVisibleViewportBatchLimit(
        for environment: PlaybackEnvironment = .current
    ) -> Int {
        if !environment.shouldPreferConservativePlayback { return stableVisibleViewportBatchLimit }
        if LocalHLSBridge.allowsCellularStartupTailRescue(environment: environment) {
            return cellularStableVisibleViewportBatchLimit
        }
        return 0
    }

    nonisolated static func stableVisiblePreloadDelayNanoseconds(
        for environment: PlaybackEnvironment = .current
    ) -> UInt64 {
        environment.networkClass == .cellular
            ? cellularStableVisiblePreloadDelayNanoseconds
            : stableVisiblePreloadDelayNanoseconds
    }
    private var pressedPreloadTimestamps = [String: CFTimeInterval]()
    private var stableVisibleCandidates = [String: StableCandidate]()
    private var latestFeedVideos = [VideoItem]()
    private var stableVisiblePreloadedVideos = Set<String>()
    private var stableVisibleRoutePlanWarmedCount = 0
    private var stableVisiblePreloadTask: Task<Void, Never>?
    private var activeStableVisibleCandidateID: String?
    private var stableVisibleFeedRootBVID = ""
    private var latestContext: HomeFeedPreloadContext?
    private var isPaused = false
    var isPausedForTesting: Bool { isPaused }
    deinit { stableVisiblePreloadTask?.cancel() }
    func beginPressedPreloadIfNeeded(
        for video: VideoItem, context: HomeFeedPreloadContext, startsStandbyPrewarm: Bool = true
    ) {
        let bvid = video.bvid
        guard !bvid.isEmpty, !bvid.hasPrefix("av") else { return }
        let now = CACurrentMediaTime()
        if let previous = pressedPreloadTimestamps[bvid], now - previous < Self.pressedPreloadCooldown {
            return
        }
        pressedPreloadTimestamps[bvid] = now
        if pressedPreloadTimestamps.count > 64 {
            pressedPreloadTimestamps = pressedPreloadTimestamps.filter { now - $0.value < Self.pressedPreloadCooldown }
        }
        let startedSyncStandby = startsStandbyPrewarm && VideoPlaybackStandbyPool.shared.prewarmSynchronouslyIfCached(
            video: video, preferredQuality: context.preferredQuality, cdnPreference: context.cdnPreference,
            codecPreference: context.codecPreference, requiresHardwareDecode: context.requiresHardwareDecode,
            prefersBackupAudioURL: context.prefersBackupAudioURL,
            cookieHeader: context.cookieHeader, autoplayEnabled: context.autoplayEnabled)
        let warmsMediaOnPress = !startedSyncStandby
        let pressMediaWarmupMode: VideoPreloadMediaWarmupMode =
            PlaybackEnvironment.current.shouldPreferConservativePlayback ? .routePlanOnly : .full
        let api = context.api
        let preferredQuality = context.preferredQuality
        let cdnPreference = context.cdnPreference
        let preloadTask = Task.detached(priority: .userInitiated) { [video, api, preferredQuality, cdnPreference] in
            await VideoPreloadCenter.shared.beginFocusedPlaybackPreload(
                video, api: api, preferredQuality: preferredQuality,
                cdnPreference: cdnPreference, warmsMedia: warmsMediaOnPress, mediaWarmupMode: pressMediaWarmupMode,
                mediaWarmupDelay: 0, preloadSource: "manual")
        }
        if startsStandbyPrewarm && !startedSyncStandby {
            VideoPlaybackStandbyPool.shared.prewarmOnPress(
                video: video, preferredQuality: context.preferredQuality, cdnPreference: context.cdnPreference,
                codecPreference: context.codecPreference, requiresHardwareDecode: context.requiresHardwareDecode,
                prefersBackupAudioURL: context.prefersBackupAudioURL,
                cookieHeader: context.cookieHeader, autoplayEnabled: context.autoplayEnabled,
                afterPreload: preloadTask)
        }
    }
    func recordVisibleCard(
        _ video: VideoItem, index: Int, allVideos: [VideoItem] = [], context: HomeFeedPreloadContext
    ) {
        let bvid = video.bvid
        guard !bvid.isEmpty else { return }
        if index == 0, stableVisibleFeedRootBVID != bvid {
            cancelStableVisiblePreload()
            stableVisibleCandidates.removeAll()
            latestFeedVideos.removeAll()
            stableVisiblePreloadedVideos.removeAll()
            stableVisibleRoutePlanWarmedCount = 0
            stableVisibleFeedRootBVID = bvid
            latestContext = nil
        }
        if !allVideos.isEmpty { latestFeedVideos = allVideos }
        guard video.cid != nil, !bvid.hasPrefix("av"), !video.isPGCEpisode
        else { return }
        stableVisibleCandidates[bvid] = StableCandidate(video: video, index: index)
        latestContext = context
        guard !isPaused else { return }
        scheduleStableVisiblePreload(context: context)
    }
    func pauseVisiblePreload() {
        isPaused = true
        cancelStableVisiblePreload()
    }
    func resumeVisiblePreloadIfNeeded(context: HomeFeedPreloadContext) {
        isPaused = false
        latestContext = context
        scheduleStableVisiblePreload(context: context)
    }
    func recordCardDisappearance(_ video: VideoItem) {
        guard !video.bvid.isEmpty else { return }
        stableVisibleCandidates.removeValue(forKey: video.bvid)
    }
    nonisolated static func shouldWarmRoutePlanForStableVisibleCard(
        routePlanWarmedCount: Int, positionInViewportBatch: Int = 0, environment: PlaybackEnvironment = .current
    ) -> Bool {
        positionInViewportBatch < stableVisibleRoutePlanPerBatchLimit(for: environment)
            && routePlanWarmedCount < stableVisibleRoutePlanLimit(for: environment)
    }
    private static var isActivePlaybackRunning: Bool {
        guard let player = ActivePlaybackCoordinator.shared.currentActivePlayer() else { return false }
        return player.isPlaying || player.isBuffering
            || player.playbackPhase == .preparing || player.playbackPhase == .buffering
    }
    private func nextUnpreloadedCandidate(excluding attempted: Set<String> = []) -> StableCandidate? {
        if let visible = stableVisibleCandidates.values.filter({
            !stableVisiblePreloadedVideos.contains($0.video.bvid) && !attempted.contains($0.video.bvid)
        }).min(by: { $0.index < $1.index }) {
            return visible
        }
        let maxVisibleIndex = stableVisibleCandidates.values.map(\.index).max() ?? -1
        guard maxVisibleIndex >= 0, !latestFeedVideos.isEmpty else { return nil }
        let startIndex = maxVisibleIndex + 1
        let endIndex = min(latestFeedVideos.count, startIndex + Self.belowFoldLookaheadSpan)
        guard startIndex < endIndex else { return nil }
        for idx in startIndex..<endIndex {
            let item = latestFeedVideos[idx]
            let bvid = item.bvid
            guard !bvid.isEmpty, item.cid != nil, !bvid.hasPrefix("av"), !item.isPGCEpisode,
                !stableVisiblePreloadedVideos.contains(bvid), !attempted.contains(bvid)
            else { continue }
            return StableCandidate(video: item, index: idx)
        }
        return nil
    }
    private func scheduleStableVisiblePreload(context: HomeFeedPreloadContext) {
        guard !isPaused, !Self.isActivePlaybackRunning else {
            cancelStableVisiblePreload()
            return
        }
        let nextCandidate = nextUnpreloadedCandidate()
        let env = PlaybackEnvironment.current
        let limit = Self.stableVisiblePreloadLimit(for: env)
        guard limit > 0,
            stableVisiblePreloadedVideos.count < limit, let candidate = nextCandidate
        else {
            cancelStableVisiblePreload()
            return
        }
        guard activeStableVisibleCandidateID != candidate.video.bvid else { return }
        cancelStableVisiblePreload()
        let candidateBVID = candidate.video.bvid
        let feedRootBVID = stableVisibleFeedRootBVID
        activeStableVisibleCandidateID = candidateBVID
        stableVisiblePreloadTask = Task { [weak self] in
            defer {
                if let self, self.activeStableVisibleCandidateID == candidateBVID {
                    self.stableVisiblePreloadTask = nil
                    self.activeStableVisibleCandidateID = nil
                }
            }
            try? await Task.sleep(nanoseconds: Self.stableVisiblePreloadDelayNanoseconds(for: env))
            let batchLimit = Self.stableVisibleViewportBatchLimit(for: PlaybackEnvironment.current)
            guard batchLimit > 0 else { return }
            var attemptedInBatch = Set<String>()
            for batchIndex in 0..<batchLimit {
                if batchIndex > 0 {
                    try? await Task.sleep(nanoseconds: Self.stableVisibleSecondaryStaggerNanoseconds)
                }
                let currentEnv = PlaybackEnvironment.current
                let currentLimit = Self.stableVisiblePreloadLimit(for: currentEnv)
                guard !Task.isCancelled, let self, !self.isPaused,
                    self.activeStableVisibleCandidateID == candidateBVID,
                    self.stableVisibleFeedRootBVID == feedRootBVID,
                    !Self.isActivePlaybackRunning,
                    currentLimit > 0, self.stableVisiblePreloadedVideos.count < currentLimit
                else { return }
                let targetCandidate: StableCandidate?
                if batchIndex == 0, let primary = self.stableVisibleCandidates[candidateBVID],
                    !self.stableVisiblePreloadedVideos.contains(candidateBVID),
                    !attemptedInBatch.contains(candidateBVID)
                {
                    targetCandidate = primary
                } else {
                    targetCandidate = self.nextUnpreloadedCandidate(excluding: attemptedInBatch)
                }
                guard let targetCandidate else { return }
                attemptedInBatch.insert(targetCandidate.video.bvid)
                let shouldWarmRoutePlan = Self.shouldWarmRoutePlanForStableVisibleCard(
                    routePlanWarmedCount: self.stableVisibleRoutePlanWarmedCount,
                    positionInViewportBatch: batchIndex, environment: currentEnv)
                await VideoPreloadCenter.shared.updatePlaybackPreferences(
                    preferredQuality: context.preferredQuality, cdnPreference: context.cdnPreference)
                let accepted = await VideoPreloadCenter.shared.preloadPlayInfo(
                    targetCandidate.video, api: context.api, preferredQuality: context.preferredQuality,
                    cdnPreference: context.cdnPreference, priority: .utility, warmsMedia: shouldWarmRoutePlan,
                    mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0,
                    preloadSource: "home")
                if accepted {
                    self.stableVisiblePreloadedVideos.insert(targetCandidate.video.bvid)
                    if shouldWarmRoutePlan { self.stableVisibleRoutePlanWarmedCount += 1 }
                }
            }
        }
    }
    private func cancelStableVisiblePreload() {
        stableVisiblePreloadTask?.cancel()
        stableVisiblePreloadTask = nil
        activeStableVisibleCandidateID = nil
    }
}
