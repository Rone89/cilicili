import Foundation

struct VideoListenPlaybackSessionState: Equatable, Sendable {
    let audioPreferenceKey: String?
    let wantsPlayback: Bool
}

@MainActor final class VideoListenPlaybackSessionStore {
    static let shared = VideoListenPlaybackSessionStore()
    private struct Entry {
        let state: VideoListenPlaybackSessionState
        let updatedAt: Date
    }
    private var entries: [String: Entry] = [:]
    private let maximumEntryCount: Int
    init(maximumEntryCount: Int = 12) { self.maximumEntryCount = max(maximumEntryCount, 1) }
    func state(for video: VideoItem) -> VideoListenPlaybackSessionState? {
        Self.contentKey(for: video).flatMap { entries[$0]?.state }
    }
    func save(_ state: VideoListenPlaybackSessionState, for video: VideoItem) {
        guard let key = Self.contentKey(for: video) else { return }
        entries[key] = Entry(state: state, updatedAt: Date())
        if entries.count > maximumEntryCount {
            let overflow = entries.count - maximumEntryCount
            entries.sorted { $0.value.updatedAt < $1.value.updatedAt }.prefix(overflow).forEach {
                entries.removeValue(forKey: $0.key)
            }
        }
    }
    func removeState(for video: VideoItem) {
        if let key = Self.contentKey(for: video) { entries.removeValue(forKey: key) }
    }
    func removeAll() { entries.removeAll() }
    nonisolated static func contentKey(for video: VideoItem) -> String? {
        if let seasonID = video.pgcSeasonID, seasonID > 0 { return "pgc-season:\(seasonID)" }
        if video.isPGCEpisode, let episodeID = video.pgcEpisodeID, episodeID > 0 { return "pgc-episode:\(episodeID)" }
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bvid.isEmpty { return "ugc:\(bvid.lowercased())" }
        if let aid = video.aid, aid > 0 { return "aid:\(aid)" }
        return nil
    }
}

struct VideoListenAudioInterruptionState: Equatable {
    private(set) var isActive = false
    private(set) var shouldResume = false
    @discardableResult mutating func begin(hadPlaybackIntent: Bool) -> Bool {
        isActive = true
        shouldResume = hadPlaybackIntent
        return hadPlaybackIntent
    }
    mutating func cancelAutomaticResume() { if isActive { shouldResume = false } }
    mutating func end(systemAllowsResume: Bool) -> Bool {
        let resumesPlayback = isActive && shouldResume && systemAllowsResume
        reset()
        return resumesPlayback
    }
    mutating func reset() {
        isActive = false
        shouldResume = false
    }
}

enum VideoListenSleepTimerCountdownFormatter {
    static func text(deadline: Date, now: Date = Date()) -> String {
        let s = max(Int(ceil(deadline.timeIntervalSince(now))), 0)
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%02d:%02d", (s % 3_600) / 60, s % 60)
    }
}

enum VideoListenPlaybackOrder: String, CaseIterable, Identifiable, Sendable {
    case sequential, repeatCurrent, repeatList, stopAfterCurrent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sequential: "顺序播放"
        case .repeatCurrent: "单集循环"
        case .repeatList: "列表循环"
        case .stopAfterCurrent: "播完暂停"
        }
    }
    var subtitle: String {
        switch self {
        case .sequential: "播完后自动进入下一分 P 或下一集"
        case .repeatCurrent: "当前内容播完后从头继续"
        case .repeatList: "播完当前列表后从第一项继续循环"
        case .stopAfterCurrent: "当前内容播完后停止，不自动续播"
        }
    }
    var systemImage: String {
        switch self {
        case .sequential: "list.number"
        case .repeatCurrent: "repeat.1"
        case .repeatList: "repeat"
        case .stopAfterCurrent: "stop.circle"
        }
    }
}

enum VideoListenPlaybackEndAction: Equatable { case advance, advanceLoopingList, replayCurrent, pause }

enum VideoListenPlaybackEndResolver {
    static func action(playbackOrder: VideoListenPlaybackOrder, sleepTimerOption: VideoListenSleepTimerOption)
        -> VideoListenPlaybackEndAction
    {
        guard sleepTimerOption != .endOfCurrent else { return .pause }
        return switch playbackOrder {
        case .sequential: .advance
        case .repeatCurrent: .replayCurrent
        case .repeatList: .advanceLoopingList
        case .stopAfterCurrent: .pause
        }
    }
}

enum VideoListenSleepTimerOption: String, CaseIterable, Identifiable, Sendable {
    case off, minutes15, minutes30, minutes45, minutes60, endOfCurrent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "关闭"
        case .minutes15: "15 分钟"
        case .minutes30: "30 分钟"
        case .minutes45: "45 分钟"
        case .minutes60: "60 分钟"
        case .endOfCurrent: "播完当前后暂停"
        }
    }
    var systemImage: String {
        switch self {
        case .off: "timer"
        case .minutes15, .minutes30, .minutes45, .minutes60: "timer.circle"
        case .endOfCurrent: "moon.zzz"
        }
    }
    var durationMinutes: Int? {
        switch self {
        case .minutes15: 15
        case .minutes30: 30
        case .minutes45: 45
        case .minutes60: 60
        case .off, .endOfCurrent: nil
        }
    }
}

enum VideoListenQueueSource: Hashable {
    case currentVideo
    case officialListener(anchorAID: Int, sortOrder: VideoListenPlaylistSortOrder)
    case uploader(mid: Int)
    case pgcSeason(id: Int?)
    case related(anchorBVID: String)
    var title: String {
        switch self {
        case .currentVideo: "当前视频"
        case .officialListener: "B站官方列表"
        case .uploader: "UP 主投稿"
        case .pgcSeason: "剧集列表"
        case .related: "相关推荐"
        }
    }
}

enum VideoListenQueuePaginationDirection: String, Sendable { case previous, next }

struct VideoListenQueueSession: Equatable {
    var source: VideoListenQueueSource = .currentVideo
    var videos: [VideoItem]
    var nextPage = 1
    var nextCursor: UploaderVideoPageCursor?
    var listenerPreviousToken, listenerNextToken: String?
    var hasMore = false
    var isLoadingInitial = false
    var isLoadingMore = false
    var errorMessage: String?
    var generation = UUID()
    init(seedVideo: VideoItem) { videos = [seedVideo] }
    mutating func beginInitialLoad(source: VideoListenQueueSource, anchor: VideoItem) -> UUID {
        let nextGen = UUID()
        self = VideoListenQueueSession(seedVideo: anchor)
        self.source = source
        self.isLoadingInitial = true
        self.generation = nextGen
        return nextGen
    }
    @discardableResult mutating func finishInitialLoad(
        videos: [VideoItem], anchor: VideoItem, source: VideoListenQueueSource, nextPage: Int,
        nextCursor: UploaderVideoPageCursor?, hasMore: Bool, listenerPreviousToken: String? = nil,
        listenerNextToken: String? = nil, generation: UUID
    ) -> Bool {
        guard self.generation == generation else { return false }
        var resolved = videos
        if !resolved.contains(where: { VideoListenQueueBuilder.representsSameVideo($0, anchor) }) {
            resolved.insert(anchor, at: 0)
        }
        self.source = source
        self.videos = Self.uniqueVideos(resolved, anchor: anchor)
        self.nextPage = nextPage
        self.nextCursor = nextCursor
        self.listenerPreviousToken = listenerPreviousToken
        self.listenerNextToken = listenerNextToken
        self.hasMore = hasMore || listenerPreviousToken != nil || listenerNextToken != nil
        isLoadingInitial = false
        isLoadingMore = false
        errorMessage = nil
        return true
    }
    mutating func failInitialLoad(_ message: String, generation: UUID) {
        guard self.generation == generation else { return }
        isLoadingInitial = false
        isLoadingMore = false
        hasMore = false
        listenerPreviousToken = nil
        listenerNextToken = nil
        errorMessage = message
    }
    mutating func beginLoadMore() -> UUID? {
        guard hasMore, !isLoadingInitial, !isLoadingMore else { return nil }
        isLoadingMore = true
        errorMessage = nil
        return generation
    }
    @discardableResult mutating func finishLoadMore(
        videos: [VideoItem], nextPage: Int, nextCursor: UploaderVideoPageCursor?, hasMore: Bool,
        listenerDirection: VideoListenQueuePaginationDirection? = nil, listenerPreviousToken: String? = nil,
        listenerNextToken: String? = nil, generation: UUID
    ) -> Bool {
        guard self.generation == generation else { return false }
        if listenerDirection == .previous {
            let newVideos = Self.uniqueVideos(videos, anchor: nil).filter { video in
                !self.videos.contains { VideoListenQueueBuilder.representsSameVideo($0, video) }
            }
            self.videos = newVideos + self.videos
        } else {
            self.videos = Self.uniqueVideos(self.videos + videos, anchor: nil)
        }
        self.nextPage = nextPage
        self.nextCursor = nextCursor
        switch listenerDirection {
        case .previous: self.listenerPreviousToken = listenerPreviousToken
        case .next: self.listenerNextToken = listenerNextToken
        case nil:
            self.listenerPreviousToken = nil
            self.listenerNextToken = nil
        }
        self.hasMore =
            listenerDirection == nil ? hasMore : self.listenerPreviousToken != nil || self.listenerNextToken != nil
        isLoadingMore = false
        errorMessage = nil
        return true
    }
    mutating func failLoadMore(_ message: String, generation: UUID) {
        guard self.generation == generation else { return }
        isLoadingMore = false
        errorMessage = message
    }
    mutating func cancelLoading(generation: UUID) {
        guard self.generation == generation else { return }
        isLoadingInitial = false
        isLoadingMore = false
    }
    mutating func replaceVideo(with video: VideoItem) {
        if let index = videos.firstIndex(where: { VideoListenQueueBuilder.representsSameVideo($0, video) }) {
            videos[index] = video
        } else {
            videos.append(video)
        }
    }
    func video(relativeTo current: VideoItem, direction: VideoListenAdvanceDirection) -> VideoItem? {
        guard let index = videos.firstIndex(where: { VideoListenQueueBuilder.representsSameVideo($0, current) }) else {
            return nil
        }
        let targetIndex = direction == .next ? index + 1 : index - 1
        return videos.indices.contains(targetIndex) ? videos[targetIndex] : nil
    }
    private static func uniqueVideos(_ videos: [VideoItem], anchor: VideoItem?) -> [VideoItem] {
        var result = [VideoItem]()
        for video in videos where !VideoListenQueueBuilder.contentKey(for: video).isEmpty {
            guard !result.contains(where: { VideoListenQueueBuilder.representsSameVideo($0, video) }) else { continue }
            result.append(anchor.flatMap { VideoListenQueueBuilder.representsSameVideo(video, $0) ? $0 : nil } ?? video)
        }
        return result
    }
}

enum VideoListenQueueTarget: Hashable {
    case page(VideoPage)
    case video(VideoItem)
    case episode(VideoItem)
}

struct VideoListenQueueEntry: Identifiable, Hashable {
    let id, title: String
    let subtitle: String?
    let isCurrent: Bool
    let target: VideoListenQueueTarget
}

enum VideoListenQueueBuilder {
    static func entries(videos: [VideoItem], current detail: VideoItem, selectedCID: Int?) -> [VideoListenQueueEntry] {
        let queueVideos = videos.contains(where: { representsSameVideo($0, detail) }) ? videos : [detail] + videos
        return queueVideos.flatMap { video in
            let isCurrentVideo = representsSameVideo(video, detail)
            let resolvedVideo = isCurrentVideo ? detail : video
            if isCurrentVideo, !detail.isPGCEpisode, let pages = detail.pages, pages.count > 1 {
                return self.pages(pages, selectedCID: selectedCID)
            }
            return [videoEntry(resolvedVideo, isCurrent: isCurrentVideo)]
        }
    }
    static func pages(_ pages: [VideoPage], selectedCID: Int?) -> [VideoListenQueueEntry] {
        pages.enumerated().map { index, page in
            let part = page.part?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = part?.isEmpty == false ? part! : "第 \(page.page ?? index + 1) P"
            return VideoListenQueueEntry(
                id: "page:\(page.cid)", title: title, subtitle: durationText(page.duration),
                isCurrent: page.cid == selectedCID, target: .page(page))
        }
    }
    static func episodes(in season: PgcSeasonInfo, current detail: VideoItem) -> [VideoListenQueueEntry] {
        season.allPlayableEpisodes.enumerated().compactMap { index, episode in
            guard let video = episode.videoItem(in: season) else { return nil }
            return VideoListenQueueEntry(
                id: "episode:\(episode.id)-\(index)", title: episode.displayTitle,
                subtitle: durationText(episode.durationSeconds), isCurrent: representsSameVideo(video, detail),
                target: .episode(video))
        }
    }
    static func contentKey(for video: VideoItem) -> String {
        if let episodeID = video.pgcEpisodeID, episodeID > 0 { return "episode:\(episodeID)" }
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !bvid.isEmpty { return "bvid:\(bvid)" }
        if let aid = video.aid, aid > 0 { return "aid:\(aid)" }
        return ""
    }
    static func representsSameVideo(_ lhs: VideoItem, _ rhs: VideoItem) -> Bool {
        if let l = lhs.pgcEpisodeID, l > 0, let r = rhs.pgcEpisodeID, r > 0 { return l == r }
        if let l = lhs.aid, l > 0, let r = rhs.aid, r > 0 { return l == r }
        let lb = lhs.bvid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rb = rhs.bvid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !lb.isEmpty && lb == rb
    }
    private static func videoEntry(_ video: VideoItem, isCurrent: Bool) -> VideoListenQueueEntry {
        let owner = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = [owner?.isEmpty == false ? owner : nil, durationText(video.duration)].compactMap { $0 }.joined(
            separator: " · ")
        return VideoListenQueueEntry(
            id: "video:\(contentKey(for: video))", title: video.title, subtitle: subtitle.isEmpty ? nil : subtitle,
            isCurrent: isCurrent, target: video.isPGCEpisode ? .episode(video) : .video(video))
    }
    private static func durationText(_ duration: Int?) -> String? {
        guard let s = duration, s > 0 else { return nil }
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%d:%02d", (s % 3_600) / 60, s % 60)
    }
}

enum VideoListenAdvanceDirection: Equatable { case previous, next }

enum VideoListenAdvanceReason: String { case playbackEnded, systemControl, queueSelection }

enum VideoListenAudioFallbackResolver {
    static func fallback(
        automatic: VideoListenAudioVariant?, variants: [VideoListenAudioVariant], failedIDs: Set<String>
    ) -> VideoListenAudioVariant? {
        if let automatic, !failedIDs.contains(automatic.id) { return automatic }
        return variants.filter { !failedIDs.contains($0.id) }.sorted { lhs, rhs in
            if (lhs.kind == .aac) != (rhs.kind == .aac) { return lhs.kind == .aac }
            return lhs.kind.sortRank < rhs.kind.sortRank
        }.first
    }
}

enum VideoListenSequenceResolver {
    static func page(in pages: [VideoPage], selectedCID: Int?, direction: VideoListenAdvanceDirection) -> VideoPage? {
        guard !pages.isEmpty else { return nil }
        let currentIndex = selectedCID.flatMap { cid in pages.firstIndex { $0.cid == cid } } ?? 0
        let targetIndex = direction == .next ? currentIndex + 1 : currentIndex - 1
        return pages.indices.contains(targetIndex) ? pages[targetIndex] : nil
    }
    static func episode(in season: PgcSeasonInfo, current detail: VideoItem, direction: VideoListenAdvanceDirection)
        -> VideoItem?
    {
        let episodes = season.allPlayableEpisodes
        guard
            let currentIndex = episodes.firstIndex(where: { episode in
                if let episodeID = detail.pgcEpisodeID, episode.epID == episodeID || episode.idValue == episodeID {
                    return true
                }
                if let cid = detail.cid, episode.cid == cid { return true }
                return episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) == detail.bvid
            })
        else { return nil }
        let targetIndex = direction == .next ? currentIndex + 1 : currentIndex - 1
        return episodes.indices.contains(targetIndex) ? episodes[targetIndex].videoItem(in: season) : nil
    }
}

extension VideoDetailViewModel {
    var isVideoListenModeEnabled: Bool { playbackContentMode == .audioOnly }
    var canUseVideoListenMode: Bool { resolvedVideoListenAudioVariant != nil }
    var automaticVideoListenAudioVariant: VideoListenAudioVariant? {
        guard let automaticVideoListenAudioVariantID else { return videoListenAudioVariants.first }
        return videoListenAudioVariants.first { $0.id == automaticVideoListenAudioVariantID }
            ?? videoListenAudioVariants.first
    }
    var selectedVideoListenAudioVariant: VideoListenAudioVariant? {
        selectedVideoListenAudioPreferenceKey.flatMap { key in
            videoListenAudioVariants.first { $0.preferenceKey == key }
        }
    }
    var resolvedVideoListenAudioVariant: VideoListenAudioVariant? {
        if let explicit = selectedVideoListenAudioVariant ?? automaticVideoListenAudioVariant { return explicit }
        if let audioStream = selectedPlayVariant?.audioStream, let audioURL = selectedPlayVariant?.audioURL {
            return VideoListenAudioVariant(stream: audioStream, url: audioURL)
        }
        return nil
    }
    var videoListenAudioAccessoryTitle: String {
        if selectedVideoListenAudioPreferenceKey == nil {
            return automaticVideoListenAudioVariant.map { "自动 · \($0.title)" } ?? "自动"
        }
        return selectedVideoListenAudioVariant?.title ?? "自动降级"
    }
    func applyVideoListenAudioVariants(from data: PlayURLData) {
        let variants = data.videoListenAudioVariants(
            cdnPreference: libraryStore.effectivePlaybackCDNPreference,
            prefersBackupAudioURL: libraryStore.prefersBackupAudioURL)
        let automaticStream = data.dash?.bestAudioStream
        videoListenAudioVariants = variants
        automaticVideoListenAudioVariantID = variants.first { $0.stream == automaticStream }?.id ?? variants.first?.id
        failedVideoListenAudioVariantIDs.removeAll()
    }
    func clearVideoListenAudioVariants() {
        videoListenAudioVariants = []
        automaticVideoListenAudioVariantID = nil
        failedVideoListenAudioVariantIDs.removeAll()
    }
    func selectVideoListenAudioVariant(_ variant: VideoListenAudioVariant?) {
        guard playbackContentMode == .audioOnly, !isPlaybackInvalidatedForNavigation, !isSwitchingVideoListenMode else {
            return
        }
        let previousVariant = resolvedVideoListenAudioVariant
        let preferenceKey = variant?.preferenceKey
        guard selectedVideoListenAudioPreferenceKey != preferenceKey else { return }
        selectedVideoListenAudioPreferenceKey = preferenceKey
        failedVideoListenAudioVariantIDs.removeAll()
        persistVideoListenPlaybackSession()
        guard let nextVariant = resolvedVideoListenAudioVariant else { return }
        PlayerMetricsLog.record(
            .qualitySupplement, metricsID: detail.bvid, title: detail.title,
            message:
                "listenAudioSelect mode=\(preferenceKey == nil ? "auto" : "manual") stream=\(nextVariant.diagnosticSummary)"
        )
        guard previousVariant?.url != nextVariant.url || previousVariant?.stream != nextVariant.stream else {
            updateVideoListenRemoteNavigationAvailability()
            return
        }
        recreatePlayerPreservingPlaybackState(seamlessHandoff: true)
    }
    func setVideoListenModeEnabled(_ isEnabled: Bool) {
        guard !isPlaybackInvalidatedForNavigation, !isSwitchingPlayQuality, !isSwitchingVideoListenMode,
            let variant = selectedPlayVariant
        else { return }
        let nextMode: PlayerPlaybackContentMode = isEnabled ? .audioOnly : .video
        guard nextMode != playbackContentMode else { return }
        guard isEnabled ? resolvedVideoListenAudioVariant != nil : variant.videoURL != nil else { return }
        let shouldResumePlayback = currentPlaybackIntent()
        cancelHLSRenditionPrebuildTask()
        playbackContentMode = nextMode
        if isEnabled {
            persistVideoListenPlaybackSession(wantsPlayback: shouldResumePlayback)
            scheduleVideoListenQueuePreparation()
            scheduleVideoListenContinuationPreload()
        } else {
            cancelVideoListenQueueTasks(resetSession: false)
            clearSavedVideoListenSession()
        }
        recreatePlayerPreservingPlaybackState(seamlessHandoff: true)
    }
    private func clearSavedVideoListenSession() {
        videoListenPlaybackSessionStore.removeState(for: detail)
        pendingVideoListenPlaybackSessionState = nil
    }
    private func recreatePlayerPreservingPlaybackState(seamlessHandoff: Bool) {
        let resumeTime = currentPlaybackResumeTime()
        let shouldResumePlayback = currentPlaybackIntent()
        let playbackRate = stablePlayerViewModel?.playbackRate ?? .x10
        isSwitchingVideoListenMode = true
        playbackFallbackMessage = nil
        updateStablePlayerViewModelIfNeeded(
            resumeTimeOverride: resumeTime, shouldResumePlayback: shouldResumePlayback,
            playbackRateOverride: playbackRate,
            preservesPreviousPlayerUntilFirstFrame: seamlessHandoff && shouldResumePlayback,
            usesSeamlessPlaybackHandoff: seamlessHandoff && shouldResumePlayback)
        if !shouldResumePlayback { isSwitchingVideoListenMode = false }
    }
    func normalizeVideoListenMode(for variant: PlayVariant) {
        guard playbackContentMode == .audioOnly, resolvedVideoListenAudioVariant == nil else { return }
        playbackContentMode = .video
        isSwitchingVideoListenMode = false
        clearSavedVideoListenSession()
        playbackFallbackMessage = "当前分 P 没有独立音频，已切回视频"
    }
    @discardableResult func restoreCompatibleVideoListenAudioAfterFailure(_ message: String?) -> Bool {
        guard playbackContentMode == .audioOnly, let failedVariant = resolvedVideoListenAudioVariant else {
            return false
        }
        failedVideoListenAudioVariantIDs.insert(failedVariant.id)
        guard
            let fallbackVariant = VideoListenAudioFallbackResolver.fallback(
                automatic: automaticVideoListenAudioVariant, variants: videoListenAudioVariants,
                failedIDs: failedVideoListenAudioVariantIDs)
        else { return false }
        let resumeTime = currentPlaybackResumeTime()
        let playbackRate = stablePlayerViewModel?.playbackRate ?? .x10
        selectedVideoListenAudioPreferenceKey = fallbackVariant.preferenceKey
        persistVideoListenPlaybackSession(wantsPlayback: true)
        isSwitchingVideoListenMode = true
        playbackFallbackMessage = "当前音质播放失败，已切换到 \(fallbackVariant.title)\(failureSuffix(message))"
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title,
            message:
                "listenAudioFallback from=\(failedVariant.diagnosticSummary) to=\(fallbackVariant.diagnosticSummary)")
        updateStablePlayerViewModelIfNeeded(
            resumeTimeOverride: resumeTime, shouldResumePlayback: true, playbackRateOverride: playbackRate,
            preservesPreviousPlayerUntilFirstFrame: false)
        return true
    }
    @discardableResult func restoreVideoAfterVideoListenFailure(_ message: String?) -> Bool {
        guard playbackContentMode == .audioOnly, let variant = selectedPlayVariant, variant.videoURL != nil else {
            return false
        }
        let resumeTime = currentPlaybackResumeTime()
        let playbackRate = stablePlayerViewModel?.playbackRate ?? .x10
        playbackContentMode = .video
        isSwitchingVideoListenMode = false
        clearSavedVideoListenSession()
        playbackFallbackMessage = "听视频播放失败，已切回视频\(failureSuffix(message))"
        updateStablePlayerViewModelIfNeeded(
            resumeTimeOverride: resumeTime, shouldResumePlayback: true, playbackRateOverride: playbackRate,
            preservesPreviousPlayerUntilFirstFrame: false)
        return true
    }
    private func failureSuffix(_ message: String?) -> String {
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "" : "：\(trimmed)"
    }
    func advanceVideoListenPlayback(
        direction: VideoListenAdvanceDirection, reason: VideoListenAdvanceReason, loopsList: Bool = false
    ) {
        guard playbackContentMode == .audioOnly, !isPlaybackInvalidatedForNavigation else { return }
        if let targetPage = VideoListenSequenceResolver.page(
            in: detail.pages ?? [], selectedCID: selectedCID, direction: direction)
        {
            beginVideoListenAdvance(target: "p\(targetPage.page ?? 0)", reason: reason)
            selectPage(targetPage)
            return
        }
        let sourceBVID = detail.bvid
        let sourceCID = selectedCID
        trackBackgroundTask(
            Task(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                await self.prepareVideoListenQueue()
                guard !Task.isCancelled, self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID) else { return }
                var targetVideo = self.videoListenQueueSession.video(relativeTo: self.detail, direction: direction)
                if targetVideo == nil, let currentEntry = self.videoListenQueueEntries.first(where: \.isCurrent) {
                    await self.loadMoreVideoListenQueueIfNeeded(current: currentEntry, preferredDirection: direction)
                    targetVideo = self.videoListenQueueSession.video(relativeTo: self.detail, direction: direction)
                }
                guard let targetVideo else {
                    if direction == .next, loopsList {
                        if let firstVideo = self.videoListenQueueSession.videos.first,
                            !VideoListenQueueBuilder.representsSameVideo(firstVideo, self.detail)
                        {
                            self.beginVideoListenAdvance(
                                target: VideoListenQueueBuilder.contentKey(for: firstVideo), reason: reason)
                            self.selectVideoListenQueueVideo(firstVideo, direction: .next, shouldAutoplay: true)
                            return
                        }
                        if let pages = self.detail.pages, pages.count > 1, let firstPage = pages.first,
                            firstPage.cid != self.selectedCID
                        {
                            self.beginVideoListenAdvance(target: "p\(firstPage.page ?? 1)", reason: reason)
                            self.selectPage(firstPage)
                            return
                        }
                        self.persistVideoListenPlaybackSession(wantsPlayback: true)
                        self.stablePlayerViewModel?.seek(to: 0)
                        self.stablePlayerViewModel?.play()
                        self.updateVideoListenRemoteNavigationAvailability()
                        return
                    }
                    if direction == .previous {
                        self.stablePlayerViewModel?.seek(to: 0)
                        self.stablePlayerViewModel?.play()
                    }
                    self.updateVideoListenRemoteNavigationAvailability()
                    return
                }
                self.beginVideoListenAdvance(
                    target: VideoListenQueueBuilder.contentKey(for: targetVideo), reason: reason)
                self.selectVideoListenQueueVideo(targetVideo, direction: direction, shouldAutoplay: true)
            })
    }
    var videoListenQueueEntries: [VideoListenQueueEntry] {
        VideoListenQueueBuilder.entries(
            videos: videoListenQueueSession.videos, current: detail, selectedCID: selectedCID)
    }
    var isLoadingVideoListenQueue: Bool { videoListenQueueSession.isLoadingInitial }
    var videoListenQueueLoadFailed: Bool { videoListenQueueSession.errorMessage != nil }
    var videoListenQueueAccessoryTitle: String {
        let entries = videoListenQueueEntries
        if isLoadingVideoListenQueue, entries.count <= 1 { return "载入中" }
        guard !entries.isEmpty else { return "无可播放内容" }
        let currentIndex = entries.firstIndex(where: \.isCurrent).map { $0 + 1 } ?? 1
        return "\(currentIndex)/\(entries.count)\(videoListenQueueSession.isLoadingMore ? " · 载入更多" : "")"
    }
    var videoListenSleepTimerAccessoryTitle: String { videoListenSleepTimerOption.title }
    func prepareVideoListenQueue() async {
        guard playbackContentMode == .audioOnly, !isLoadingVideoListenQueue, !videoListenQueueIsReadyForCurrentContext
        else { return }
        let anchor = detail
        if detail.isPGCEpisode {
            let source = VideoListenQueueSource.pgcSeason(id: detail.pgcSeasonID)
            let generation = videoListenQueueSession.beginInitialLoad(source: source, anchor: anchor)
            guard let season = await videoListenSeasonInfoIfNeeded() else {
                if Task.isCancelled {
                    videoListenQueueSession.cancelLoading(generation: generation)
                } else {
                    videoListenQueueSession.failInitialLoad("剧集列表载入失败", generation: generation)
                }
                return
            }
            finalizeInitialListenQueue(
                videos: season.allPlayableEpisodes.compactMap { $0.videoItem(in: season) }, anchor: anchor,
                source: source, generation: generation)
            return
        }
        if let anchorAID = anchor.aid, anchorAID > 0,
            let anchorCID = selectedCID ?? anchor.cid ?? anchor.pages?.first?.cid, anchorCID > 0
        {
            let sortOrder = libraryStore.videoListenPlaylistSortOrder
            let source = VideoListenQueueSource.officialListener(anchorAID: anchorAID, sortOrder: sortOrder)
            let generation = videoListenQueueSession.beginInitialLoad(source: source, anchor: anchor)
            do {
                let page = try await api.fetchOfficialVideoListenPlaylist(
                    aid: anchorAID, cid: anchorCID, sortOrder: sortOrder)
                guard !cancelInitialQueueIfInvalid(anchor: anchor, generation: generation) else { return }
                guard page.videos.contains(where: { !VideoListenQueueBuilder.representsSameVideo($0, anchor) }) else {
                    throw BiliListenerPlaylistError.emptyPlaylist
                }
                if finalizeInitialListenQueue(
                    videos: page.videos, anchor: anchor, source: source, listenerPreviousToken: page.previousToken,
                    listenerNextToken: page.nextToken, generation: generation)
                {
                    PlayerMetricsLog.record(
                        .network, metricsID: anchor.bvid, title: anchor.title,
                        message:
                            "listenQueue source=listener count=\(videoListenQueueSession.videos.count) total=\(page.totalCount ?? -1) prev=\(page.previousToken == nil ? 0 : 1) next=\(page.nextToken == nil ? 0 : 1) order=\(sortOrder.rawValue)"
                    )
                }
                return
            } catch {
                if Task.isCancelled {
                    videoListenQueueSession.cancelLoading(generation: generation)
                    return
                }
                let reason =
                    (error as? BiliListenerPlaylistError)?.diagnosticReason ?? String(describing: type(of: error))
                PlayerMetricsLog.record(
                    .network, metricsID: anchor.bvid, title: anchor.title,
                    message: "listenQueue listenerFailure=\(reason) fallback=uploader")
            }
        }
        guard let ownerMID = detail.owner?.mid, ownerMID > 0 else {
            await loadRelatedVideoListenQueue(anchor: anchor)
            return
        }
        let source = VideoListenQueueSource.uploader(mid: ownerMID)
        let generation = videoListenQueueSession.beginInitialLoad(source: source, anchor: anchor)
        do {
            let page = try await api.fetchUploaderVideoPage(mid: ownerMID, page: 1)
            guard !cancelInitialQueueIfInvalid(anchor: anchor, generation: generation) else { return }
            guard page.videos.contains(where: { !VideoListenQueueBuilder.representsSameVideo($0, anchor) }) else {
                PlayerMetricsLog.record(
                    .network, metricsID: anchor.bvid, title: anchor.title,
                    message: "listenQueue uploaderEmpty fallback=related")
                await loadRelatedVideoListenQueue(anchor: anchor, generation: generation)
                return
            }
            if finalizeInitialListenQueue(
                videos: page.videos, anchor: anchor, source: source, nextCursor: page.nextCursor, hasMore: page.hasMore,
                generation: generation)
            {
                PlayerMetricsLog.record(
                    .network, metricsID: detail.bvid, title: detail.title,
                    message:
                        "listenQueue source=uploader count=\(videoListenQueueSession.videos.count) hasMore=\(page.hasMore)"
                )
            }
        } catch {
            if Task.isCancelled {
                videoListenQueueSession.cancelLoading(generation: generation)
                return
            }
            PlayerMetricsLog.record(
                .network, metricsID: anchor.bvid, title: anchor.title,
                message: "listenQueue uploaderFailure=\(error.localizedDescription) fallback=related")
            await loadRelatedVideoListenQueue(anchor: anchor, generation: generation)
        }
    }
    private func cancelInitialQueueIfInvalid(anchor: VideoItem, generation: UUID) -> Bool {
        guard !Task.isCancelled, playbackContentMode == .audioOnly,
            VideoListenQueueBuilder.representsSameVideo(detail, anchor)
        else {
            videoListenQueueSession.cancelLoading(generation: generation)
            return true
        }
        return false
    }
    @discardableResult private func finalizeInitialListenQueue(
        videos: [VideoItem], anchor: VideoItem, source: VideoListenQueueSource,
        nextCursor: UploaderVideoPageCursor? = nil, hasMore: Bool = false, listenerPreviousToken: String? = nil,
        listenerNextToken: String? = nil, generation: UUID
    ) -> Bool {
        guard
            videoListenQueueSession.finishInitialLoad(
                videos: videos, anchor: anchor, source: source, nextPage: 1, nextCursor: nextCursor, hasMore: hasMore,
                listenerPreviousToken: listenerPreviousToken, listenerNextToken: listenerNextToken,
                generation: generation)
        else { return false }
        updateVideoListenRemoteNavigationAvailability()
        scheduleVideoListenContinuationPreload()
        return true
    }
    func selectVideoListenQueueEntry(_ entry: VideoListenQueueEntry) {
        guard playbackContentMode == .audioOnly, !isPlaybackInvalidatedForNavigation, !entry.isCurrent else { return }
        let shouldResumePlayback = currentPlaybackIntent()
        switch entry.target {
        case .page(let page):
            beginVideoListenAdvance(
                target: "p\(page.page ?? 0)", reason: .queueSelection, shouldAutoplay: shouldResumePlayback)
            selectPage(page)
        case .video(let video):
            beginVideoListenAdvance(
                target: VideoListenQueueBuilder.contentKey(for: video), reason: .queueSelection,
                shouldAutoplay: shouldResumePlayback)
            selectVideoListenQueueVideo(video, direction: .next, shouldAutoplay: shouldResumePlayback)
        case .episode(let video):
            beginVideoListenAdvance(
                target: "ep\(video.pgcEpisodeID ?? 0)", reason: .queueSelection, shouldAutoplay: shouldResumePlayback)
            selectPgcEpisode(video)
        }
    }
    func loadMoreVideoListenQueueIfNeeded(
        current entry: VideoListenQueueEntry, preferredDirection: VideoListenAdvanceDirection? = nil
    ) async {
        guard playbackContentMode == .audioOnly else { return }
        switch videoListenQueueSession.source {
        case .officialListener(let anchorAID, let sortOrder):
            await loadMoreOfficialVideoListenQueueIfNeeded(
                current: entry, anchorAID: anchorAID, sortOrder: sortOrder, preferredDirection: preferredDirection)
        case .uploader(let ownerMID): await loadMoreUploaderVideoListenQueueIfNeeded(current: entry, ownerMID: ownerMID)
        case .currentVideo, .pgcSeason, .related: return
        }
    }
    private func loadMoreUploaderVideoListenQueueIfNeeded(current entry: VideoListenQueueEntry, ownerMID: Int) async {
        guard videoListenQueueEntries.suffix(5).contains(where: { $0.id == entry.id }),
            let generation = videoListenQueueSession.beginLoadMore()
        else { return }
        let nextPage = videoListenQueueSession.nextPage + 1
        let cursor = videoListenQueueSession.nextCursor
        do {
            let page = try await api.fetchUploaderVideoPage(mid: ownerMID, page: nextPage, cursor: cursor)
            guard !Task.isCancelled, playbackContentMode == .audioOnly,
                case .uploader(let currentMID) = videoListenQueueSession.source, currentMID == ownerMID
            else {
                videoListenQueueSession.cancelLoading(generation: generation)
                return
            }
            if videoListenQueueSession.finishLoadMore(
                videos: page.videos, nextPage: nextPage, nextCursor: page.nextCursor, hasMore: page.hasMore,
                generation: generation)
            {
                updateVideoListenRemoteNavigationAvailability()
            }
        } catch {
            finishLoadMoreError(error, generation: generation)
        }
    }
    private func finishLoadMoreError(_ error: Error, generation: UUID) {
        if Task.isCancelled {
            videoListenQueueSession.cancelLoading(generation: generation)
        } else {
            videoListenQueueSession.failLoadMore(error.localizedDescription, generation: generation)
        }
    }
    private func loadMoreOfficialVideoListenQueueIfNeeded(
        current entry: VideoListenQueueEntry, anchorAID: Int, sortOrder: VideoListenPlaylistSortOrder,
        preferredDirection: VideoListenAdvanceDirection?
    ) async {
        let entries = videoListenQueueEntries
        let isNearStart = entries.prefix(5).contains { $0.id == entry.id }
        let isNearEnd = entries.suffix(5).contains { $0.id == entry.id }
        let candidates: [VideoListenQueuePaginationDirection] =
            switch preferredDirection {
            case .next: [.next, .previous]
            case .previous: [.previous, .next]
            case nil: [.next]
            }
        guard
            let direction = candidates.first(where: {
                $0 == .previous
                    ? isNearStart && videoListenQueueSession.listenerPreviousToken != nil
                    : isNearEnd && videoListenQueueSession.listenerNextToken != nil
            }),
            let cursor = direction == .previous
                ? videoListenQueueSession.listenerPreviousToken : videoListenQueueSession.listenerNextToken,
            let generation = videoListenQueueSession.beginLoadMore()
        else { return }
        do {
            let page = try await api.fetchOfficialVideoListenPlaylist(
                aid: anchorAID, cid: nil, cursor: cursor, sortOrder: sortOrder)
            guard !Task.isCancelled, playbackContentMode == .audioOnly,
                case .officialListener(let currentAID, let currentOrder) = videoListenQueueSession.source,
                currentAID == anchorAID, currentOrder == sortOrder
            else {
                videoListenQueueSession.cancelLoading(generation: generation)
                return
            }
            guard
                videoListenQueueSession.finishLoadMore(
                    videos: page.videos, nextPage: videoListenQueueSession.nextPage + 1, nextCursor: nil,
                    hasMore: false, listenerDirection: direction, listenerPreviousToken: page.previousToken,
                    listenerNextToken: page.nextToken, generation: generation)
            else { return }
            PlayerMetricsLog.record(
                .network, metricsID: detail.bvid, title: detail.title,
                message:
                    "listenQueue source=listener direction=\(direction.rawValue) added=\(page.videos.count) total=\(page.totalCount ?? -1) prev=\(videoListenQueueSession.listenerPreviousToken == nil ? 0 : 1) next=\(videoListenQueueSession.listenerNextToken == nil ? 0 : 1)"
            )
            updateVideoListenRemoteNavigationAvailability()
        } catch {
            finishLoadMoreError(error, generation: generation)
        }
    }
    var videoListenQueueIsReadyForCurrentContext: Bool {
        guard !videoListenQueueSession.isLoadingInitial, videoListenQueueSession.errorMessage == nil else {
            return false
        }
        switch videoListenQueueSession.source {
        case .currentVideo: return false
        case .officialListener(_, let sortOrder):
            return sortOrder == libraryStore.videoListenPlaylistSortOrder && !detail.isPGCEpisode
                && videoListenQueueSession.videos.contains { VideoListenQueueBuilder.representsSameVideo($0, detail) }
        case .pgcSeason(let seasonID): return detail.isPGCEpisode && seasonID == detail.pgcSeasonID
        case .uploader(let ownerMID): return !detail.isPGCEpisode && ownerMID == detail.owner?.mid
        case .related:
            return videoListenQueueSession.videos.contains { VideoListenQueueBuilder.representsSameVideo($0, detail) }
        }
    }
    func scheduleVideoListenQueuePreparation() {
        guard playbackContentMode == .audioOnly, !videoListenQueueIsReadyForCurrentContext, !isLoadingVideoListenQueue,
            videoListenQueueTask == nil
        else { return }
        videoListenQueueTaskGeneration &+= 1
        let taskGeneration = videoListenQueueTaskGeneration
        videoListenQueueTask = Task(priority: .utility) { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.videoListenQueueTaskGeneration == taskGeneration else { return }
            await self.prepareVideoListenQueue()
            if self.videoListenQueueTaskGeneration == taskGeneration { self.videoListenQueueTask = nil }
        }
    }
    func cancelVideoListenQueueTasks(resetSession: Bool) {
        videoListenQueueTaskGeneration &+= 1
        videoListenQueueTask?.cancel()
        videoListenQueueTask = nil
        videoListenContentSwitchTask?.cancel()
        videoListenContentSwitchTask = nil
        if resetSession {
            videoListenQueueSession = VideoListenQueueSession(seedVideo: detail)
        } else {
            videoListenQueueSession.isLoadingInitial = false
            videoListenQueueSession.isLoadingMore = false
        }
    }
    private func loadRelatedVideoListenQueue(anchor: VideoItem, generation existingGeneration: UUID? = nil) async {
        let source = VideoListenQueueSource.related(anchorBVID: anchor.bvid)
        let generation = existingGeneration ?? videoListenQueueSession.beginInitialLoad(source: source, anchor: anchor)
        do {
            let videos = related.isEmpty ? try await api.fetchVideoRelated(bvid: anchor.bvid) : related
            guard !cancelInitialQueueIfInvalid(anchor: anchor, generation: generation) else { return }
            finalizeInitialListenQueue(videos: videos, anchor: anchor, source: source, generation: generation)
        } catch {
            if Task.isCancelled {
                videoListenQueueSession.cancelLoading(generation: generation)
            } else {
                videoListenQueueSession.failInitialLoad(error.localizedDescription, generation: generation)
            }
            updateVideoListenRemoteNavigationAvailability()
        }
    }
    private func selectVideoListenQueueVideo(
        _ video: VideoItem, direction: VideoListenAdvanceDirection, shouldAutoplay: Bool
    ) {
        guard !VideoListenQueueBuilder.representsSameVideo(video, detail) else { return }
        if video.isPGCEpisode {
            selectPgcEpisode(video)
            return
        }
        let sourceBVID = detail.bvid
        let sourceCID = selectedCID
        let queueGeneration = videoListenQueueSession.generation
        let identity = videoLoadIdentity(for: video)
        videoListenContentSwitchTask?.cancel()
        videoListenContentSwitchTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fullDetail = try await self.fetchFullDetail(identity: identity, priority: .userInitiated)
                guard !Task.isCancelled, self.playbackContentMode == .audioOnly,
                    self.videoListenQueueSession.generation == queueGeneration,
                    self.isCurrentPlaybackContext(bvid: sourceBVID, cid: sourceCID)
                else { return }
                self.applyVideoListenContentSwitch(fullDetail, direction: direction, shouldAutoplay: shouldAutoplay)
                self.videoListenContentSwitchTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.videoListenContentSwitchTask = nil
                self.playbackFallbackMessage = "下一项载入失败：\(error.localizedDescription)"
                PlayerMetricsLog.record(
                    .network, metricsID: self.detail.bvid, title: self.detail.title,
                    message:
                        "listenQueue contentFailure target=\(VideoListenQueueBuilder.contentKey(for: video)) error=\(error.localizedDescription)"
                )
            }
        }
    }
    func videoLoadIdentity(for video: VideoItem) -> VideoDetailLoadIdentity {
        if video.bvid.hasPrefix("av"), let aid = video.aid, aid > 0 { return .aid(aid) }
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bvid.isEmpty { return .bvid(bvid) }
        if let aid = video.aid, aid > 0 { return .aid(aid) }
        return .bvid(video.bvid)
    }
    private func applyVideoListenContentSwitch(
        _ video: VideoItem, direction: VideoListenAdvanceDirection, shouldAutoplay: Bool
    ) {
        guard playbackContentMode == .audioOnly, !isPlaybackTerminatedForNavigation else { return }
        let pages = video.pages ?? []
        let targetCID = direction == .previous ? (pages.last?.cid ?? video.cid) : (pages.first?.cid ?? video.cid)
        applySwitchedVideoContent(
            video, targetCID: targetCID, didResolveResume: true, reloadsInlineContent: true, setsLoadedState: true
        ) {
            pendingVideoListenPlaybackIntent = shouldAutoplay
            videoListenQueueSession.replaceVideo(with: video)
        }
        startPagePlayURLLoadTask { vm, _ in VideoListenQueueBuilder.representsSameVideo(vm.detail, video) }
    }
    func setVideoListenSleepTimer(_ option: VideoListenSleepTimerOption) {
        videoListenSleepTimerTask?.cancel()
        videoListenSleepTimerTask = nil
        videoListenSleepTimerOption = option
        videoListenSleepTimerDeadline = nil
        guard let durationMinutes = option.durationMinutes else { return }
        let deadline = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
        videoListenSleepTimerDeadline = deadline
        videoListenSleepTimerTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(durationMinutes) * 60 * 1_000_000_000) } catch { return }
            guard let self, self.videoListenSleepTimerOption == option, self.videoListenSleepTimerDeadline == deadline
            else { return }
            self.stablePlayerViewModel?.pause()
            if self.playbackContentMode == .audioOnly { self.persistVideoListenPlaybackSession(wantsPlayback: false) }
            self.cancelVideoListenSleepTimer()
            PlayerMetricsLog.record(
                .playbackRecovery, metricsID: self.detail.bvid, title: self.detail.title,
                message: "sleepTimer expired mode=\(self.playbackContentMode) option=\(option.rawValue)")
        }
    }
    func cancelVideoListenSleepTimer() {
        videoListenSleepTimerTask?.cancel()
        videoListenSleepTimerTask = nil
        videoListenSleepTimerOption = .off
        videoListenSleepTimerDeadline = nil
    }
    func handleVideoListenPlaybackEnded() {
        guard playbackContentMode == .audioOnly, !isPlaybackInvalidatedForNavigation else { return }
        let action = VideoListenPlaybackEndResolver.action(
            playbackOrder: libraryStore.videoListenPlaybackOrder, sleepTimerOption: videoListenSleepTimerOption)
        if videoListenSleepTimerOption == .endOfCurrent { cancelVideoListenSleepTimer() }
        switch action {
        case .advance: advanceVideoListenPlayback(direction: .next, reason: .playbackEnded, loopsList: false)
        case .advanceLoopingList: advanceVideoListenPlayback(direction: .next, reason: .playbackEnded, loopsList: true)
        case .replayCurrent:
            persistVideoListenPlaybackSession(wantsPlayback: true)
            stablePlayerViewModel?.seek(to: 0)
            stablePlayerViewModel?.play()
        case .pause:
            persistVideoListenPlaybackSession(wantsPlayback: false)
            stablePlayerViewModel?.pause()
        }
    }
    func updateVideoListenRemoteNavigationAvailability(for player: PlayerStateViewModel? = nil) {
        guard let player = player ?? stablePlayerViewModel else { return }
        guard playbackContentMode == .audioOnly else {
            player.setTrackNavigationAvailability(hasPrevious: false, hasNext: false)
            return
        }
        let pages = detail.pages ?? []
        let hasPrev =
            VideoListenSequenceResolver.page(in: pages, selectedCID: selectedCID, direction: .previous) != nil
            || videoListenQueueSession.video(relativeTo: detail, direction: .previous) != nil
            || videoListenQueueSession.listenerPreviousToken != nil
        let canLoadQueue =
            !videoListenQueueIsReadyForCurrentContext
            && (detail.isPGCEpisode || (detail.owner?.mid ?? 0) > 0
                || ((detail.aid ?? 0) > 0 && (selectedCID ?? detail.cid ?? 0) > 0))
        let hasNext =
            VideoListenSequenceResolver.page(in: pages, selectedCID: selectedCID, direction: .next) != nil
            || videoListenQueueSession.video(relativeTo: detail, direction: .next) != nil
            || videoListenQueueSession.listenerNextToken != nil || canLoadQueue
        player.setTrackNavigationAvailability(hasPrevious: hasPrev, hasNext: hasNext)
    }
    func scheduleVideoListenContinuationPreload() {
        guard playbackContentMode == .audioOnly, !isPlaybackInvalidatedForNavigation else { return }
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let api = api
        if let nextPage = VideoListenSequenceResolver.page(
            in: detail.pages ?? [], selectedCID: selectedCID, direction: .next)
        {
            let bvid = detail.bvid
            let pageNumber = (nextPage.page ?? 1) > 1 ? nextPage.page : nil
            trackBackgroundTask(
                Task(priority: .utility) {
                    await VideoPreloadCenter.shared.preloadPlayInfo(
                        bvid: bvid, cid: nextPage.cid, page: pageNumber, api: api, preferredQuality: preferredQuality,
                        targetPreferredQuality: targetQuality, cdnPreference: cdnPreference, preloadSource: "history")
                })
            updateVideoListenRemoteNavigationAvailability()
            return
        }
        guard let nextVideo = videoListenQueueSession.video(relativeTo: detail, direction: .next) else {
            scheduleVideoListenQueuePreparation()
            updateVideoListenRemoteNavigationAvailability()
            return
        }
        if nextVideo.isPGCEpisode {
            trackBackgroundTask(
                Task(priority: .utility) { [weak self] in await self?.preloadVideoListenPgcEpisode(nextVideo) })
        } else {
            trackBackgroundTask(
                Task(priority: .utility) {
                    await VideoPreloadCenter.shared.preloadPlayInfo(
                        nextVideo, api: api, preferredQuality: preferredQuality, targetPreferredQuality: targetQuality,
                        cdnPreference: cdnPreference, priority: .utility, warmsMedia: false,
                        mediaWarmupMode: .routePlanOnly, mediaWarmupDelay: 0, preloadSource: "history")
                })
        }
        if let currentEntry = videoListenQueueEntries.first(where: \.isCurrent) {
            trackBackgroundTask(
                Task(priority: .utility) { [weak self] in
                    await self?.loadMoreVideoListenQueueIfNeeded(current: currentEntry)
                })
        }
        updateVideoListenRemoteNavigationAvailability()
    }
    private func beginVideoListenAdvance(target: String, reason: VideoListenAdvanceReason, shouldAutoplay: Bool = true)
    {
        pendingVideoListenPlaybackIntent = shouldAutoplay
        persistVideoListenPlaybackSession(wantsPlayback: shouldAutoplay)
        PlayerMetricsLog.record(
            .playbackRecovery, metricsID: detail.bvid, title: detail.title,
            message: "listenAdvance reason=\(reason.rawValue) target=\(target) autoplay=\(shouldAutoplay)")
    }
    func captureVideoListenPlaybackIntentForContentSwitch() {
        guard playbackContentMode == .audioOnly else { return }
        let shouldResumePlayback = currentPlaybackIntent()
        pendingVideoListenPlaybackIntent = shouldResumePlayback
        persistVideoListenPlaybackSession(wantsPlayback: shouldResumePlayback)
    }
    func persistVideoListenPlaybackSession(wantsPlayback: Bool? = nil) {
        guard playbackContentMode == .audioOnly else { return }
        videoListenPlaybackSessionStore.save(
            VideoListenPlaybackSessionState(
                audioPreferenceKey: selectedVideoListenAudioPreferenceKey,
                wantsPlayback: wantsPlayback ?? currentPlaybackIntent()), for: detail)
    }
    private func videoListenSeasonInfoIfNeeded() async -> PgcSeasonInfo? {
        playbackContentMode == .audioOnly ? await resolvedPgcSeasonInfoIfNeeded() : nil
    }
    private func preloadVideoListenPgcEpisode(_ video: VideoItem) async {
        guard let cid = video.cid else { return }
        do {
            let data: PlayURLData
            do {
                data = try await api.fetchPgcPlayURL(
                    bvid: video.bvid, cid: cid, seasonID: video.pgcSeasonID, epID: video.pgcEpisodeID,
                    preferredQuality: adaptiveStartupPreferredQuality)
            } catch {
                guard !Task.isCancelled else { throw error }
                data = try await api.fetchPlayURL(
                    bvid: video.bvid, cid: cid, page: nil, preferredQuality: adaptiveStartupPreferredQuality)
            }
            guard !Task.isCancelled else { return }
            await VideoPreloadCenter.shared.store(
                data, bvid: video.bvid, cid: cid, page: nil, preferredQuality: adaptiveStartupPreferredQuality,
                targetPreferredQuality: targetPlaybackPreferredQuality,
                cdnPreference: libraryStore.effectivePlaybackCDNPreference, warmsMedia: false, mediaWarmupDelay: 0)
            PlayerMetricsLog.record(
                .manifestStage, metricsID: detail.bvid, title: detail.title,
                message: "listenNextAudioPreload ready target=ep\(video.pgcEpisodeID ?? 0)")
        } catch {
            PlayerMetricsLog.record(
                .network, metricsID: detail.bvid, title: detail.title,
                message: "listenNextAudioPreload failure target=ep\(video.pgcEpisodeID ?? 0)")
        }
    }
}
