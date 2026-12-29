import AVFoundation
import Combine
import Foundation
import UIKit

struct LiveStreamMenuItem: Identifiable, Hashable {
    let id: Int
    let title: String
    let isSelected: Bool
}

struct LiveRoomFeedbackNotice: Equatable, Identifiable, Sendable {
    let id: Int
    let message: String
    let systemImage: String
}

struct LiveStreamQualityMenuItem: Identifiable, Hashable {
    var id: Int { qn }
    let qn: Int
    let title: String
    let isSelected: Bool
}

@MainActor final class LiveRoomViewModel: ObservableObject {
    @Published private(set) var roomSummary: LiveRoomSummary?
    @Published private(set) var roomInfo: LiveRoomInfo?
    @Published private(set) var anchorInfo: LiveAnchorInfoData?
    @Published var playerViewModel: PlayerStateViewModel? {
        didSet { playbackSession.replaceActivePlayer(with: playerViewModel) }
    }
    let playbackSession = PlaybackSession()
    @Published var state: LoadingState = .idle
    @Published var streamFallbackMessage: String? {
        didSet {
            guard let text = streamFallbackMessage?.nilIfEmpty else { return }
            publishFeedbackNotice(text, systemImage: Self.streamFeedbackSymbol(for: text))
        }
    }
    @Published var streamMenuItems: [LiveStreamMenuItem] = []
    @Published var qualityMenuItems: [LiveStreamQualityMenuItem] = []
    @Published var currentQualityTitle: String?
    @Published var isDanmakuEnabled: Bool
    @Published private(set) var danmakuSettings: DanmakuSettings
    @Published var isShowingLivePlaybackDiagnostics = false {
        didSet { syncLiveDanmakuVerboseDiagnostics() }
    }
    @Published var isShowingLiveDanmakuSettings = false
    @Published var isShowingPortraitPlaybackSettings = false
    @Published var isShowingPortraitCast = false
    @Published var isRefreshingLiveEdge = false
    @Published var isLiveListenModeEnabled = false
    @Published var isSwitchingLiveListenMode = false
    @Published var slowStartupRouteSwitchStatus = "未运行"
    @Published private(set) var isFollowingAnchor = false
    @Published private(set) var isMutatingAnchorFollow = false
    @Published private(set) var interactionMessage: String? {
        didSet {
            guard let text = interactionMessage?.nilIfEmpty else { return }
            publishFeedbackNotice(text, systemImage: Self.interactionFeedbackSymbol(for: text))
        }
    }
    @Published private(set) var feedbackNotice: LiveRoomFeedbackNotice?
    private var feedbackNoticeSequence = 0
    let seedRoom: LiveRoom
    let liveDanmakuRenderStore: LiveDanmakuRenderStore
    let liveRotationSurfaceAlignmentState = LiveRotationSurfaceAlignmentState()
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    var streamCandidates: [LiveStreamURLCandidate] = []
    var availableQualities: [LiveStreamQuality] = []
    var currentCandidateIndex = 0
    var selectedQualityQN: Int? = LiveStreamQuality.defaultPreferredQN
    private var loadingTask, metadataTask, metadataFallbackTask, anchorFollowStatusTask: Task<Void, Never>?
    private var anchorFollowLoadedUID: Int?
    private var anchorFollowMutationRevision = 0
    var streamHTTPHeaders: [String: String] = [:]
    var qualitySwitchTask, liveEdgeRefreshTask, startupWatchdogTask, slowStartupRouteSwitchTask: Task<Void, Never>?
    var playbackStallWatchdogTask, liveListenModeSwitchTask: Task<Void, Never>?
    var cachedVideoStreamCandidates: [LiveStreamURLCandidate] = []
    var needsAdoptedSessionRefresh = false
    var didTransferToSystemMiniPlayer = false
    var pendingInAppMiniPlayerAfterSettingsDismiss = false
    var liveDanmakuService: LiveDanmakuService?
    private var diagnosticsObserverCount = 0
    var isObservingLiveDiagnostics: Bool { isShowingLivePlaybackDiagnostics || diagnosticsObserverCount > 0 }
    var liveDanmakuClockTask, liveDanmakuHistoryTask, liveDanmakuFallbackTask: Task<Void, Never>?
    var liveDanmakuStartDate: Date?
    var liveDanmakuDiagnosticsDraft = LiveDanmakuDiagnosticSnapshot(roomID: 0)
    var liveDanmakuHistoryLoadedRoomID: Int?
    var liveDanmakuDraft = ""
    private var lastLiveDanmakuSentAt: Date?
    private var triedSlowStartupHosts = Set<String>()
    private var remainingSlowStartupRouteSwitches = LivePlaybackPolicy.maxSlowStartupRouteSwitches
    private var ignoresPreloadCacheOnNextLoad = false
    static let liveDanmakuSendCooldownSeconds: TimeInterval = 2
    private var cancellables = Set<AnyCancellable>()
    private var loadGeneration = 0
    var onRequestInAppMiniPlayer: (() -> Void)?
    var onRequestExitFullscreenForListenMode: (() -> Void)?
    var surfaceWindowPlacementProvider: (() -> (frameInWindow: CGRect?, window: UIWindow?))?
    var onPrepareSurfaceForMiniPlayerTransfer: (() -> Void)?
    init(seedRoom: LiveRoom, api: BiliAPIClient, libraryStore: LibraryStore) {
        self.seedRoom = seedRoom
        self.api = api
        self.libraryStore = libraryStore
        self.selectedQualityQN = libraryStore.effectivePreferredLiveQuality
        self.isDanmakuEnabled = libraryStore.danmakuEnabled
        self.danmakuSettings = libraryStore.danmakuSettings
        let initialDiagnostics = LiveDanmakuDiagnosticSnapshot(roomID: seedRoom.roomID)
        self.liveDanmakuDiagnosticsDraft = initialDiagnostics
        self.liveDanmakuRenderStore = LiveDanmakuRenderStore(
            isEnabled: libraryStore.danmakuEnabled, settings: libraryStore.danmakuSettings,
            diagnostics: initialDiagnostics)
        self.liveDanmakuRenderStore.updateSettings(self.effectiveDanmakuSettings)
        libraryStore.$danmakuEnabled.removeDuplicates().sink { [weak self] isEnabled in
            self?.applyGlobalDanmakuEnabled(isEnabled)
        }.store(in: &cancellables)
        libraryStore.$danmakuSettings.removeDuplicates().sink { [weak self] settings in
            guard let self else { return }
            self.danmakuSettings = settings.normalized
            self.liveDanmakuRenderStore.updateSettings(self.effectiveDanmakuSettings)
        }.store(in: &cancellables)
        api.sessionStore.$accountConfigurationVersion.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.handleAccountConfigurationChanged()
        }.store(in: &cancellables)
    }
    deinit {
        loadingTask?.cancel()
        metadataTask?.cancel()
        metadataFallbackTask?.cancel()
        anchorFollowStatusTask?.cancel()
        qualitySwitchTask?.cancel()
        liveEdgeRefreshTask?.cancel()
        startupWatchdogTask?.cancel()
        slowStartupRouteSwitchTask?.cancel()
        playbackStallWatchdogTask?.cancel()
        liveDanmakuClockTask?.cancel()
        liveDanmakuHistoryTask?.cancel()
        liveDanmakuFallbackTask?.cancel()
        liveDanmakuService?.stop()
    }
    var roomID: Int { roomInfo?.roomID ?? roomSummary?.roomID ?? seedRoom.roomID }
    var title: String { (roomInfo?.title ?? roomSummary?.title ?? seedRoom.title).nilIfEmpty ?? "直播间" }
    var coverURL: String? {
        (roomInfo?.displayCover ?? roomSummary?.cover ?? seedRoom.displayCover)?.normalizedBiliURL()
    }
    var displayCoverImageURL: URL? {
        [coverURL, anchorFace].compactMap { $0?.nilIfEmpty }.compactMap(URL.init(string:)).first
    }
    var areaText: String? {
        [roomInfo?.parentAreaName ?? seedRoom.parentAreaName, roomInfo?.areaName ?? seedRoom.areaName]
            .compactMap { $0?.nilIfEmpty }.joined(separator: " / ").nilIfEmpty
    }
    var onlineText: String {
        let online = roomInfo?.online ?? roomSummary?.online ?? seedRoom.online
        guard let online, online > 0 else { return "在线人数 -" }
        return "在线 \(BiliFormatters.compactCount(online))"
    }
    var onlineActionText: String {
        let online = roomInfo?.online ?? roomSummary?.online ?? seedRoom.online
        guard let online, online > 0 else { return "-" }
        return BiliFormatters.compactCount(online)
    }
    var liveTimeText: String? { roomInfo?.liveTime?.nilIfEmpty }
    var descriptionText: String? { roomInfo?.description?.nilIfEmpty }
    var anchorName: String { anchorInfo?.info?.uname?.nilIfEmpty ?? seedRoom.uname }
    var anchorFace: String? { anchorInfo?.info?.face?.normalizedBiliURL() ?? seedRoom.face?.normalizedBiliURL() }
    var anchorUIDForFollow: Int? {
        let uid = anchorInfo?.info?.uid ?? roomInfo?.uid ?? seedRoom.uid
        return (uid ?? 0) > 0 ? uid : nil
    }
    var anchorOwner: VideoOwner { VideoOwner(mid: anchorUIDForFollow ?? 0, name: anchorName, face: anchorFace) }
    var isLive: Bool {
        if let roomInfo { return roomInfo.isLive }
        if let liveStatus = roomSummary?.liveStatus { return liveStatus == 1 }
        return seedRoom.isLive
    }
    var isConfirmedOffline: Bool {
        guard !isLive else { return false }
        if roomInfo != nil || roomSummary?.liveStatus != nil { return true }
        if case .failed = state { return true }
        return false
    }
    func publishFeedbackNotice(_ message: String, systemImage: String = "info.circle") {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        feedbackNoticeSequence &+= 1
        feedbackNotice = LiveRoomFeedbackNotice(
            id: feedbackNoticeSequence,
            message: trimmed,
            systemImage: systemImage
        )
    }
    private static func interactionFeedbackSymbol(for message: String) -> String {
        if message.contains("请先登录") { return "person.crop.circle.badge.exclamationmark" }
        if message.contains("已关注") { return "checkmark.circle.fill" }
        if message.contains("取消关注") { return "person.badge.minus" }
        if message.contains("失败") || message.contains("无法") { return "exclamationmark.triangle.fill" }
        return "info.circle"
    }
    private static func streamFeedbackSymbol(for message: String) -> String {
        if message.contains("失败") || message.contains("不可用") || message.contains("无法") {
            return "exclamationmark.triangle.fill"
        }
        if message.contains("刷新") { return "arrow.clockwise" }
        if message.contains("备用") || message.contains("线路") { return "bolt.horizontal.circle" }
        return "sparkles"
    }
    var hasMultipleStreamCandidates: Bool { streamMenuItems.count > 1 }
    var hasMultipleQualities: Bool { qualityMenuItems.count > 1 }
    var effectiveDanmakuSettings: DanmakuSettings {
        var settings = danmakuSettings.normalized
        settings.loadFactor = min(settings.loadFactor, 0.75)
        return settings
    }
    var currentStreamTitle: String? {
        guard streamCandidates.indices.contains(currentCandidateIndex) else { return nil }
        return Self.streamTitle(for: streamCandidates[currentCandidateIndex], index: currentCandidateIndex)
    }
    var castAvailableQualities: [CastQualityOption] {
        let source: [LiveStreamQuality] = availableQualities.isEmpty
            ? LiveStreamQuality.merged(streamCandidates.compactMap { candidate in
                guard let qn = candidate.currentQN, qn > 0 else { return nil }
                return LiveStreamQuality(qn: qn, description: candidate.qualityTitle)
            })
            : availableQualities
        return CastQualityOption.normalized(
            source.map { CastQualityOption(qn: $0.qn, title: $0.title) }
        )
    }
    var currentCastQualityQN: Int? {
        if streamCandidates.indices.contains(currentCandidateIndex),
           let candidateQN = streamCandidates[currentCandidateIndex].currentQN,
           candidateQN > 0
        {
            return candidateQN
        }
        return selectedQualityQN
    }
    func makeCastResolvedMedia() throws -> BiliAPIClient.CastResolvedMedia {
        guard streamCandidates.indices.contains(currentCandidateIndex) else {
            throw BiliAPIError.emptyPlayURL
        }
        let current = streamCandidates[currentCandidateIndex]
        let backups = streamCandidates.enumerated().compactMap { index, candidate in
            index == currentCandidateIndex ? nil : candidate.url
        }
        let actualQN = current.currentQN ?? selectedQualityQN
        let resolvedQualityTitle = currentQualityTitle ?? actualQN.map { LiveStreamQuality.defaultTitle(for: $0) }
        return BiliAPIClient.CastResolvedMedia(
            url: current.url,
            backupURLs: backups,
            title: title.isEmpty ? "直播间 \(roomID)" : title,
            mimeType: "application/x-mpegURL",
            headers: streamHTTPHeaders,
            requiresHeaderProxyByDefault: false,
            isLive: true,
            qualityTitle: resolvedQualityTitle,
            actualQuality: actualQN,
            availableQualities: castAvailableQualities
        )
    }
    /// Lightweight cast-only quality fetch: updates candidates & quality metadata WITHOUT calling
    /// `installPlayer` or `playerViewModel?.play()`, preventing local wake during DLNA and AVPlayer teardown during AirPlay.
    func fetchCastLiveStream(quality qn: Int) async throws -> BiliAPIClient.CastResolvedMedia {
        guard roomID > 0, qn > 0 else { throw BiliAPIError.emptyPlayURL }
        let previousCandidate = streamCandidates.indices.contains(currentCandidateIndex)
            ? streamCandidates[currentCandidateIndex]
            : nil
        let streamResult = try await api.fetchLiveStreamInfo(roomID: roomID, quality: qn)
        guard !streamResult.candidates.isEmpty else {
            throw BiliAPIError.emptyPlayURL
        }
        let candidates = LiveStreamStartupHealthMemory.shared.orderedStartupCandidates(streamResult.candidates)
        streamCandidates = candidates
        if !streamResult.playableQualities.isEmpty {
            availableQualities = streamResult.playableQualities
        }
        currentCandidateIndex = Self.preferredCandidateIndex(
            in: candidates,
            preferredQuality: qn,
            preferredSource: previousCandidate
        )
        let selectedCandidate = streamCandidates[currentCandidateIndex]
        selectedQualityQN = selectedCandidate.currentQN ?? qn
        updateStreamMenuItems()
        updateQualityMenuItems()
        return try makeCastResolvedMedia()
    }
    var currentLoadGeneration: Int { loadGeneration }
    var isBackgroundPlaybackEnabled: Bool { libraryStore.backgroundPlaybackEnabled }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        libraryStore.setBackgroundPlaybackEnabled(isEnabled)
        playerViewModel?.setBackgroundPlaybackEnabled(isEnabled)
    }
    func requestInAppMiniPlayer() { onRequestInAppMiniPlayer?() }
    func prepareForSystemMiniPlayerTransfer() {
        guard !didTransferToSystemMiniPlayer else { return }
        didTransferToSystemMiniPlayer = true
        onPrepareSurfaceForMiniPlayerTransfer?()
    }
    func startLoading() {
        guard playerViewModel == nil, loadingTask == nil else { return }
        slowStartupRouteSwitchStatus = "加载中"
        let generation = nextLoadGeneration()
        loadingTask = Task { [weak self] in await self?.loadFromNetwork(generation: generation) }
    }
    func resumePlaybackAfterCoveredNavigationIfNeeded() {
        if let playerViewModel, !playerViewModel.isTerminated {
            resumeLiveDanmakuIfNeeded()
            if let uid = anchorUIDForFollow {
                scheduleAnchorFollowStatusLoad(uid: uid, generation: currentLoadGeneration, force: true)
            }
            return }
        playerViewModel = nil
        startLoading()
    }
    func reload() {
        stopCurrentLoadAndPlayback()
        resetStreamSelectionState()
        anchorFollowLoadedUID = nil
        ignoresPreloadCacheOnNextLoad = true
        if roomID > 0 { LiveRoomPreloadCenter.shared.invalidate(roomID: roomID) }
        state = .idle
        startLoading()
    }
    func stopPlaybackForNavigation() {
        cancelLiveListenModeResetOnNavigation()
        stopCurrentLoadAndPlayback()
        resetStreamSelectionState()
        if state.isLoading { state = .idle }
    }
    private func resetStreamSelectionState() {
        streamCandidates = []
        availableQualities = []
        streamHTTPHeaders = [:]
        currentCandidateIndex = 0
        selectedQualityQN = libraryStore.effectivePreferredLiveQuality
        updateStreamMenuItems()
        updateQualityMenuItems()
        streamFallbackMessage = nil
    }
    func adoptRetainedPlayerViewModel(_ player: PlayerStateViewModel, isRestoringUserInterface: Bool = false) {
        let adoptionGeneration = loadGeneration
        didTransferToSystemMiniPlayer = false
        player.onPlaybackFailure = { [weak self] message in
            self?.handlePlaybackFailure(message: message, generation: adoptionGeneration)
        }
        player.onFirstFramePresented = { [weak self, weak player] in
            guard let self, let player, self.isCurrentLoad(adoptionGeneration), self.playerViewModel === player else {
                return }
        }
        player.restoreUserInterfaceForPictureInPictureStop = { [weak self, weak player] in
            guard let self, let player, self.playerViewModel === player else { return false }
            if !self.didTransferToSystemMiniPlayer { return true }
            return await PictureInPictureRestoreCoordinator.shared.restoreLiveRoomUI(for: self.seedRoom)
        }
        let isAudioOnly = player.isAudioOnlyPlayback
        player.setBackgroundPlaybackEnabled(isBackgroundPlaybackEnabled || isAudioOnly)
        player.setAutomaticPictureInPictureFromInlineAllowed(libraryStore.pictureInPictureEnabled && !isAudioOnly)
        player.setPictureInPictureEnabled(libraryStore.allowsPictureInPictureController && !isAudioOnly)
        player.beginSurfaceMigrationHold()
        playerViewModel = player
        isLiveListenModeEnabled = isAudioOnly
        isSwitchingLiveListenMode = false
        needsAdoptedSessionRefresh = true
        state = .loaded
        refreshMetadataAndStreamsForAdoptedSession()
        if !isRestoringUserInterface {
            Task { @MainActor [weak player] in
                await Task.yield()
                player?.stopPictureInPictureIfNeeded()
            }
        }
    }
    func detachPlaybackForMiniPlayerTransfer() {
        _ = nextLoadGeneration()
        cancelStreamAndMetadataTasks()
        liveListenModeSwitchTask?.cancel()
        liveListenModeSwitchTask = nil
        isSwitchingLiveListenMode = false
        isShowingLivePlaybackDiagnostics = false
        isShowingLiveDanmakuSettings = false
        isShowingPortraitPlaybackSettings = false
        isShowingPortraitCast = false
        needsAdoptedSessionRefresh = false
        stopLiveDanmaku(clearItems: false)
        surfaceWindowPlacementProvider = nil
        onPrepareSurfaceForMiniPlayerTransfer = nil
        onRequestExitFullscreenForListenMode = nil
        playerViewModel = nil
    }
    func advanceLoadGenerationForListenMode() -> Int { nextLoadGeneration() }
    func startAdoptedSessionMetadataRefresh(roomID: Int, generation: Int) {
        metadataTask?.cancel()
        metadataFallbackTask?.cancel()
        metadataTask = Task { @MainActor [weak self] in
            await self?.loadRoomMetadata(roomID: roomID, generation: generation)
        }
    }
    private func cancelStreamAndMetadataTasks() {
        loadingTask?.cancel()
        loadingTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        metadataFallbackTask?.cancel()
        metadataFallbackTask = nil
        anchorFollowStatusTask?.cancel()
        anchorFollowStatusTask = nil
        qualitySwitchTask?.cancel()
        qualitySwitchTask = nil
        liveEdgeRefreshTask?.cancel()
        liveEdgeRefreshTask = nil
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        slowStartupRouteSwitchTask?.cancel()
        slowStartupRouteSwitchTask = nil
        playbackStallWatchdogTask?.cancel()
        playbackStallWatchdogTask = nil
        liveDanmakuFallbackTask?.cancel()
        liveDanmakuFallbackTask = nil
        isRefreshingLiveEdge = false
    }
    private func stopCurrentLoadAndPlayback() {
        loadGeneration += 1
        isShowingLivePlaybackDiagnostics = false
        isShowingLiveDanmakuSettings = false
        cancelStreamAndMetadataTasks()
        anchorFollowLoadedUID = nil
        slowStartupRouteSwitchStatus = "未运行"
        playerViewModel?.onPlaybackFailure = nil
        playerViewModel?.stop()
        playerViewModel = nil
        stopLiveDanmaku(clearItems: true)
    }
    private func nextLoadGeneration() -> Int {
        loadGeneration += 1
        return loadGeneration
    }
    func isCurrentLoad(_ generation: Int) -> Bool { generation == loadGeneration }
    private func loadFromNetwork(generation: Int) async {
        guard isCurrentLoad(generation), playerViewModel == nil else {
            loadingTask = nil
            return }
        state = .loading
        defer { if isCurrentLoad(generation) { loadingTask = nil } }
        let api = self.api
        let resolvedRoomID: Int
        if seedRoom.roomID > 0 {
            resolvedRoomID = seedRoom.roomID
        } else if let uid = seedRoom.uid, uid > 0 {
            do {
                let summary = try await api.fetchLiveRoomSummary(uid: uid)
                guard !Task.isCancelled, isCurrentLoad(generation) else { return }
                roomSummary = summary
                resolvedRoomID = summary.roomID
            } catch {
                guard !Task.isCancelled, isCurrentLoad(generation) else { return }
                state = .failed("没有找到这个 UP 的直播间")
                return }
        } else {
            state = .failed("这条直播动态缺少直播间信息")
            return }
        let metricsID = "live-\(resolvedRoomID)"
        PlayerMetricsLog.record(.routeOpen, metricsID: metricsID, title: title, message: "source=live")
        PlayerMetricsLog.record(.playURLStart, metricsID: metricsID, title: title, message: "source=liveV2")
        let ignorePreloadCache = ignoresPreloadCacheOnNextLoad
        ignoresPreloadCacheOnNextLoad = false
        do {
            let preloaded = try await LiveRoomPreloadCenter.shared.claimOrFetch(
                roomID: resolvedRoomID, quality: selectedQualityQN, api: api, ignoreCache: ignorePreloadCache)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            let candidates = preloaded.candidates
            guard let firstCandidate = candidates.first else {
                startRoomMetadataLoad(roomID: resolvedRoomID, generation: generation)
                state = .failed("没有获取到可播放的直播流")
                return }
            self.streamHTTPHeaders = preloaded.headers
            streamCandidates = candidates
            availableQualities = preloaded.playableQualities
            currentCandidateIndex = Self.preferredCandidateIndex(
                in: candidates, preferredQuality: selectedQualityQN, preferredSource: nil)
            selectedQualityQN = candidates[currentCandidateIndex].currentQN ?? selectedQualityQN
            PlayerMetricsLog.record(.startupScheduler, metricsID: metricsID, title: title,
                message: "liveCDN=adaptive candidateHost=\(candidates[currentCandidateIndex].url.host ?? "-") probed=\(preloaded.probedCount) probeWinner=\(preloaded.probedWinnerHost ?? "-") probeMs=\(preloaded.probeElapsedMilliseconds)")
            updateStreamMenuItems()
            updateQualityMenuItems()
            let selectedCandidate = streamCandidates.indices.contains(currentCandidateIndex)
                ? streamCandidates[currentCandidateIndex] : firstCandidate
            PlayerMetricsLog.record(.playURLLoaded, metricsID: metricsID, title: title,
                message: "source=liveV2 candidates=\(candidates.count) q=\(selectedCandidate.currentQN ?? 0)")
            triedSlowStartupHosts.removeAll()
            remainingSlowStartupRouteSwitches = LivePlaybackPolicy.maxSlowStartupRouteSwitches
            installPlayer(for: selectedCandidate, generation: generation, warmStartup: preloaded.warmStartup)
            if let playerViewModel {
                scheduleRoomMetadataLoad(
                    roomID: resolvedRoomID, playerViewModel: playerViewModel, candidate: selectedCandidate,
                    generation: generation)
                scheduleLiveDanmakuStart(
                    roomID: resolvedRoomID, playerViewModel: playerViewModel, candidate: selectedCandidate,
                    generation: generation)
            }
            state = .loaded
        } catch {
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            startRoomMetadataLoad(roomID: resolvedRoomID, generation: generation)
            if roomInfo?.isLive == false || seedRoom.isLive == false {
                state = .failed("这个直播间当前未开播")
            } else { state = .failed("没有获取到可播放的直播流：\(error.localizedDescription)") }
        }
    }
    private func scheduleRoomMetadataLoad(
        roomID: Int, playerViewModel: PlayerStateViewModel, candidate: LiveStreamURLCandidate, generation: Int) {
        metadataTask?.cancel()
        metadataTask = nil
        metadataFallbackTask?.cancel()
        let defersForTS = LiveStartupAuxiliaryPolicy.defersUntilFirstFrame(streamFormat: candidate.formatName)
        let existingFirstFrameHandler = playerViewModel.onFirstFramePresented
        playerViewModel.onFirstFramePresented = { [weak self, weak playerViewModel] in
            existingFirstFrameHandler?()
            guard let self, let playerViewModel, self.isCurrentLoad(generation),
                self.playerViewModel === playerViewModel, defersForTS else { return }
            self.startRoomMetadataLoad(roomID: roomID, generation: generation)
        }
        let metricsID = "live-\(roomID)"
        if defersForTS {
            PlayerMetricsLog.record(
                .startupScheduler, metricsID: metricsID, title: title, message: "liveAuxiliary=deferredUntilFirstFrame")
            if playerViewModel.hasPresentedPlayback {
                startRoomMetadataLoad(roomID: roomID, generation: generation)
                return
            }
            metadataFallbackTask = Task { [weak self, weak playerViewModel] in
                try? await Task.sleep(nanoseconds: LivePlaybackPolicy.auxiliaryFallbackDelayNanoseconds)
                guard !Task.isCancelled, let self, let playerViewModel, self.isCurrentLoad(generation),
                    self.playerViewModel === playerViewModel else { return }
                self.startRoomMetadataLoad(roomID: roomID, generation: generation)
            }
            return }
        PlayerMetricsLog.record(
            .startupScheduler, metricsID: metricsID, title: title, message: "liveAuxiliary=parallel metadataDelay=180ms")
        metadataFallbackTask = Task { [weak self, weak playerViewModel] in
            try? await Task.sleep(nanoseconds: LivePlaybackPolicy.auxiliaryLoadDelayNanoseconds)
            guard !Task.isCancelled, let self, let playerViewModel, self.isCurrentLoad(generation),
                self.playerViewModel === playerViewModel else { return }
            self.startRoomMetadataLoad(roomID: roomID, generation: generation)
        }
    }
    private func startRoomMetadataLoad(roomID: Int, generation: Int) {
        guard isCurrentLoad(generation), metadataTask == nil else { return }
        metadataFallbackTask?.cancel()
        metadataFallbackTask = nil
        metadataTask = Task { [weak self] in
            await self?.loadRoomMetadata(roomID: roomID, generation: generation)
            guard let self, self.isCurrentLoad(generation) else { return }
            self.metadataTask = nil
        }
    }
    func toggleFollowAnchor() async {
        guard !isMutatingAnchorFollow else { return }
        guard let uid = anchorUIDForFollow else {
            interactionMessage = "没有找到主播 UID，无法关注"
            return }
        anchorFollowStatusTask?.cancel()
        anchorFollowStatusTask = nil
        anchorFollowMutationRevision &+= 1
        let mutationRevision = anchorFollowMutationRevision
        let generation = currentLoadGeneration
        isMutatingAnchorFollow = true
        interactionMessage = nil
        let targetState = !isFollowingAnchor
        do {
            try await api.setUploaderFollowing(mid: uid, following: targetState)
            guard isCurrentLoad(generation), anchorFollowMutationRevision == mutationRevision,
                anchorUIDForFollow == uid
            else {
                isMutatingAnchorFollow = false
                return
            }
            isFollowingAnchor = targetState
            anchorFollowLoadedUID = uid
            interactionMessage = targetState ? "已关注主播" : "已取消关注"
        } catch BiliAPIError.missingSESSDATA {
            interactionMessage = "请先登录后再关注主播"
        } catch { interactionMessage = "关注操作失败：\(error.localizedDescription)" }
        isMutatingAnchorFollow = false
    }
    func refreshAnchorFollowStatus(force: Bool = false) async {
        guard let uid = anchorUIDForFollow else {
            isFollowingAnchor = false
            anchorFollowLoadedUID = nil
            return
        }
        await loadAnchorFollowStatus(uid: uid, generation: currentLoadGeneration, force: force)
    }
    private func scheduleAnchorFollowStatusLoad(uid: Int, generation: Int, force: Bool = false) {
        guard uid > 0, isCurrentLoad(generation), !isMutatingAnchorFollow else { return }
        if !force, anchorFollowLoadedUID == uid, anchorFollowStatusTask == nil { return }
        anchorFollowStatusTask?.cancel()
        anchorFollowStatusTask = Task { @MainActor [weak self] in
            await self?.loadAnchorFollowStatus(uid: uid, generation: generation, force: force)
            guard let self, self.isCurrentLoad(generation) else { return }
            self.anchorFollowStatusTask = nil
        }
    }
    private func loadAnchorFollowStatus(uid: Int, generation: Int, force: Bool) async {
        guard uid > 0, isCurrentLoad(generation), !isMutatingAnchorFollow else { return }
        if !force, anchorFollowLoadedUID == uid { return }
        let mutationRevision = anchorFollowMutationRevision
        let accountVersion = api.sessionStore.accountConfigurationVersion
        do {
            let relation = try await api.fetchUploaderViewerRelation(mid: uid)
            guard !Task.isCancelled, isCurrentLoad(generation), !isMutatingAnchorFollow,
                anchorFollowMutationRevision == mutationRevision,
                api.sessionStore.accountConfigurationVersion == accountVersion, anchorUIDForFollow == uid
            else { return }
            if let following = relation.following {
                isFollowingAnchor = following
                anchorFollowLoadedUID = uid
            }
        } catch BiliAPIError.missingSESSDATA {
            guard !Task.isCancelled, isCurrentLoad(generation), !isMutatingAnchorFollow,
                anchorFollowMutationRevision == mutationRevision,
                api.sessionStore.accountConfigurationVersion == accountVersion, anchorUIDForFollow == uid
            else { return }
            isFollowingAnchor = false
            anchorFollowLoadedUID = uid
        } catch {}
    }
    private func handleAccountConfigurationChanged() {
        anchorFollowStatusTask?.cancel()
        anchorFollowStatusTask = nil
        anchorFollowMutationRevision &+= 1
        anchorFollowLoadedUID = nil
        isFollowingAnchor = false
        guard api.sessionStore.isLoggedIn, let uid = anchorUIDForFollow else { return }
        scheduleAnchorFollowStatusLoad(uid: uid, generation: currentLoadGeneration, force: true)
    }
    private func loadRoomMetadata(roomID: Int, generation: Int) async {
        let api = self.api
        async let roomInfoTask: LiveRoomInfo? = try? await api.fetchLiveRoomInfo(roomID: roomID)
        async let anchorInfoTask: LiveAnchorInfoData? = try? await api.fetchLiveAnchorInfo(roomID: roomID)
        let (loadedRoomInfo, loadedAnchorInfo) = await (roomInfoTask, anchorInfoTask)
        guard !Task.isCancelled, isCurrentLoad(generation) else { return }
        roomInfo = loadedRoomInfo
        anchorInfo = loadedAnchorInfo
        if let uid = anchorUIDForFollow {
            await loadAnchorFollowStatus(
                uid: uid, generation: generation, force: anchorFollowLoadedUID != uid || needsAdoptedSessionRefresh)
        }
    }
    func showLivePlaybackDiagnostics() { isShowingLivePlaybackDiagnostics = true }
    func beginLiveDiagnosticsObservation() {
        diagnosticsObserverCount += 1
        syncLiveDanmakuVerboseDiagnostics()
    }
    func endLiveDiagnosticsObservation() {
        diagnosticsObserverCount = max(0, diagnosticsObserverCount - 1)
        syncLiveDanmakuVerboseDiagnostics()
    }
    private func syncLiveDanmakuVerboseDiagnostics() {
        liveDanmakuService?.setVerboseDiagnosticsEnabled(isObservingLiveDiagnostics)
    }
    func refreshLiveToLatest() {
        guard !isRefreshingLiveEdge else { return }
        isRefreshingLiveEdge = true
        if playerViewModel?.jumpToLiveEdge() == true {
            liveEdgeRefreshTask?.cancel()
            liveEdgeRefreshTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled else { return }
                self.isRefreshingLiveEdge = false
                self.liveEdgeRefreshTask = nil
            }
            return }
        guard roomID > 0 else {
            isRefreshingLiveEdge = false
            reload()
            return }
        let generation = currentLoadGeneration
        liveEdgeRefreshTask?.cancel()
        liveEdgeRefreshTask = Task { [weak self] in await self?.reloadCurrentStreamAtLiveEdge(generation: generation) }
    }
    private func reloadCurrentStreamAtLiveEdge(generation: Int) async {
        defer {
            if isCurrentLoad(generation) {
                isRefreshingLiveEdge = false
                liveEdgeRefreshTask = nil
            }
        }
        let previousCandidate =
            streamCandidates.indices.contains(currentCandidateIndex) ? streamCandidates[currentCandidateIndex] : nil
        do {
            let preloaded = try await LiveRoomPreloadCenter.shared.claimOrFetch(
                roomID: roomID, quality: selectedQualityQN, api: api, ignoreCache: true)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            let candidates = preloaded.candidates
            guard !candidates.isEmpty else {
                streamFallbackMessage = "暂时无法刷新直播进度"
                return }
            self.streamHTTPHeaders = preloaded.headers
            streamCandidates = candidates
            availableQualities = preloaded.playableQualities
            currentCandidateIndex = Self.preferredCandidateIndex(
                in: candidates, preferredQuality: selectedQualityQN, preferredSource: previousCandidate)
            let candidate = streamCandidates[currentCandidateIndex]
            selectedQualityQN = candidate.currentQN ?? selectedQualityQN
            updateStreamMenuItems()
            updateQualityMenuItems()
            streamFallbackMessage = "正在刷新到直播最新进度"
            triedSlowStartupHosts.removeAll()
            remainingSlowStartupRouteSwitches = LivePlaybackPolicy.maxSlowStartupRouteSwitches
            installPlayer(for: candidate, generation: generation, warmStartup: preloaded.warmStartup)
            state = .loaded
            playerViewModel?.play()
        } catch {
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            streamFallbackMessage = "刷新直播进度失败：\(error.localizedDescription)"
        }
    }
    func installPlayer(for candidate: LiveStreamURLCandidate, generation: Int, allowSlowStartupRouteSwitch: Bool =
        true, warmStartup: LiveHLSWarmStartupPayload? = nil) {
        guard isCurrentLoad(generation) else { return }
        startupWatchdogTask?.cancel()
        slowStartupRouteSwitchTask?.cancel()
        playbackStallWatchdogTask?.cancel()
        playerViewModel?.onPlaybackFailure = nil
        playerViewModel?.stop()
        let startupStartedAt = Date()
        let playbackContentMode: PlayerPlaybackContentMode = isLiveListenModeEnabled ? .audioOnly : .video
        let siblingLiveHLSFallbackURLs: [URL] =
            candidate.isLikelyHLS
            ? streamCandidates.compactMap { other in
                guard other.url != candidate.url, other.isLikelyHLS else { return nil }
                if let targetFormat = candidate.formatName?.lowercased(),
                    let otherFormat = other.formatName?.lowercased(),
                    targetFormat != otherFormat
                {
                    return nil
                }
                if let targetQN = candidate.currentQN, let otherQN = other.currentQN, targetQN != otherQN {
                    return nil
                }
                return other.url
            }
            : []
        let resolvedWarmStartup = (warmStartup?.playlist.requestedURL == candidate.url) ? warmStartup : nil
        let viewModel = PlayerStateViewModel(videoURL: playbackContentMode == .video ? candidate.url : nil,
            audioURL: playbackContentMode == .audioOnly ? candidate.url : nil, videoStream: nil, audioStream: nil,
            title: title, authorName: anchorName, referer: "https://live.bilibili.com/\(roomID)", isLiveStream: true,
            isLiveHLS: candidate.isLikelyHLS, liveHLSFormat: candidate.formatName, metricsID: "live-\(roomID)",
            httpHeaders: streamHTTPHeaders.isEmpty ? nil : streamHTTPHeaders, artworkURL: displayCoverImageURL,
            playbackContentMode: playbackContentMode, liveFallbackURLs: siblingLiveHLSFallbackURLs,
            liveWarmStartup: resolvedWarmStartup, engine: DefaultPlayerRenderingEngine.make())
        viewModel.onPlaybackFailure = { [weak self] message in
            self?.handlePlaybackFailure(message: message, generation: generation)
        }
        viewModel.resolveAirPlayDirectStream = { [weak self] preferredQuality in
            guard let self else { throw BiliAPIError.emptyPlayURL }
            if let preferredQuality, preferredQuality > 0, self.currentCastQualityQN != preferredQuality {
                return try await self.fetchCastLiveStream(quality: preferredQuality)
            }
            return try self.makeCastResolvedMedia()
        }
        viewModel.onFirstFramePresented = { [weak self, weak viewModel] in
            guard let self, let viewModel, self.isCurrentLoad(generation), self.playerViewModel === viewModel else {
                return }
            self.handleLiveStartupFirstFrame(
                for: candidate, playerViewModel: viewModel, generation: generation, startedAt: startupStartedAt)
        }
        playerViewModel = viewModel
        viewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        if playbackContentMode == .video {
            viewModel.prepareForImmediateLiveStartup()
        }
        if let host = candidate.normalizedStartupHost {
            triedSlowStartupHosts.insert(host)
        }
        if candidate.isLikelyHLS {
            let usesImmediatePlayback = LiveHLSFastStartPolicy.usesImmediatePlayback(
                isDirectLiveHLS: true, isLiveStream: true, isStartupFastStartActive: true)
            let initialEdgeSeek =
                LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek(streamFormat: candidate.formatName) ? "deferred" : "edge"
            PlayerMetricsLog.record(.startupScheduler, metricsID: "live-\(roomID)", title: title, message:
                    "liveHLSFastStart=on protocol=\(candidate.protocolName ?? "-") format=\(candidate.formatName ?? "-") immediatePlay=\(usesImmediatePlayback) initialEdgeSeek=\(initialEdgeSeek)"
            )
        }
        updateStreamMenuItems()
        updateQualityMenuItems()
        scheduleStartupWatchdog(for: viewModel, candidate: candidate, generation: generation)
        if allowSlowStartupRouteSwitch && remainingSlowStartupRouteSwitches > 0 {
            scheduleSlowStartupRouteSwitch(for: viewModel, candidate: candidate, generation: generation)
        } else { slowStartupRouteSwitchStatus = "已切换备用线路，等待首帧" }
        schedulePlaybackStallWatchdog(for: viewModel, generation: generation)
    }
    func handlePlaybackFailure(message: String?, generation: Int) {
        guard isCurrentLoad(generation) else { return }
        startupWatchdogTask?.cancel()
        slowStartupRouteSwitchTask?.cancel()
        if streamCandidates.indices.contains(currentCandidateIndex) {
            LiveStreamStartupHealthMemory.shared.recordStartupFailure(for: streamCandidates[currentCandidateIndex])
        }
        guard currentCandidateIndex + 1 < streamCandidates.count else {
            streamFallbackMessage = nil
            playerViewModel?.onPlaybackFailure = nil
            playerViewModel?.stop()
            playerViewModel = nil
            state = .failed(message ?? "这个直播流暂时无法播放")
            return }
        currentCandidateIndex += 1
        streamFallbackMessage = "正在切换到 \(currentStreamTitle ?? "备用直播源")"
        state = .loading
        installPlayer(for: streamCandidates[currentCandidateIndex], generation: generation)
        state = .loaded
        playerViewModel?.play()
    }
    func selectStreamCandidate(id: Int) {
        guard streamCandidates.indices.contains(id), id != currentCandidateIndex else { return }
        let generation = currentLoadGeneration
        currentCandidateIndex = id
        updateStreamMenuItems()
        streamFallbackMessage = "正在切换到 \(currentStreamTitle ?? "直播线路")"
        state = .loading
        installPlayer(for: streamCandidates[id], generation: generation)
        state = .loaded
        playerViewModel?.play()
    }
    func selectQuality(qn: Int) {
        guard qn > 0, qn != selectedQualityQN || currentQualityTitle == nil else { return }
        let generation = currentLoadGeneration
        qualitySwitchTask?.cancel()
        qualitySwitchTask = Task { [weak self] in await self?.switchQuality(to: qn, generation: generation) }
    }
    func switchQuality(to qn: Int, generation: Int) async {
        guard isCurrentLoad(generation), roomID > 0 else { return }
        let previousCandidate =
            streamCandidates.indices.contains(currentCandidateIndex) ? streamCandidates[currentCandidateIndex] : nil
        streamFallbackMessage = "正在切换到 \(LiveStreamQuality.defaultTitle(for: qn))"
        state = .loading
        do {
            let preloaded = try await LiveRoomPreloadCenter.shared.claimOrFetch(
                roomID: roomID, quality: qn, api: api, ignoreCache: true)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            guard !preloaded.candidates.isEmpty else {
                streamFallbackMessage = "这个画质暂时不可用"
                state = .loaded
                return }
            let candidates = preloaded.candidates
            streamHTTPHeaders = preloaded.headers
            streamCandidates = candidates
            availableQualities = preloaded.playableQualities
            currentCandidateIndex = Self.preferredCandidateIndex(
                in: candidates, preferredQuality: qn, preferredSource: previousCandidate)
            let selectedCandidate = streamCandidates[currentCandidateIndex]
            selectedQualityQN = qn
            updateStreamMenuItems()
            updateQualityMenuItems()
            streamFallbackMessage =
                selectedCandidate.currentQN != qn ? "该画质暂不可用，已切到 \(currentQualityTitle ?? "可用画质")" : nil
            triedSlowStartupHosts.removeAll()
            remainingSlowStartupRouteSwitches = LivePlaybackPolicy.maxSlowStartupRouteSwitches
            installPlayer(for: selectedCandidate, generation: generation, warmStartup: preloaded.warmStartup)
            state = .loaded
            playerViewModel?.play()
        } catch {
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            streamFallbackMessage = "画质切换失败：\(error.localizedDescription)"
            updateQualityMenuItems()
            state = playerViewModel == nil ? .failed(streamFallbackMessage ?? "画质切换失败") : .loaded
        }
    }
    func scheduleStartupWatchdog(for viewModel: PlayerStateViewModel, candidate: LiveStreamURLCandidate, generation: Int
    ) {
        let hasRecentFailure = LiveStreamStartupHealthMemory.shared.hasRecentFailure(for: candidate)
        let delaySeconds =
            hasRecentFailure ? LivePlaybackPolicy.knownUnhealthyHostWatchdogSeconds
            : LivePlaybackPolicy.defaultStartupWatchdogSeconds
        if hasRecentFailure {
            PlayerMetricsLog.record(.startupScheduler, metricsID: "live-\(roomID)", title: title, message:
                    "liveCDN=shortWatchdog host=\(candidate.url.host ?? "-") timeout=\(String(format: "%.1f", delaySeconds))s"
            )
        }
        startupWatchdogTask = Task { [weak self, weak viewModel] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, let viewModel, self.isCurrentLoad(generation), self.playerViewModel === viewModel,
                    !viewModel.hasPresentedPlayback else { return }
                self.handlePlaybackFailure(message: "直播流首帧加载超时", generation: generation)
            }
        }
    }
    private func handleLiveStartupFirstFrame(
        for candidate: LiveStreamURLCandidate, playerViewModel: PlayerStateViewModel, generation: Int, startedAt: Date
    ) {
        guard isCurrentLoad(generation), self.playerViewModel === playerViewModel else { return }
        startupWatchdogTask?.cancel()
        startupWatchdogTask = nil
        slowStartupRouteSwitchTask?.cancel()
        slowStartupRouteSwitchTask = nil
        let elapsedMilliseconds = max(0, Int((Date().timeIntervalSince(startedAt) * 1_000.0).rounded()))
        LiveStreamStartupHealthMemory.shared.recordStartupResult(
            for: candidate, firstFrameMilliseconds: elapsedMilliseconds)
        let routeNumber = currentCandidateIndex + 1
        slowStartupRouteSwitchStatus = "线路 \(routeNumber) 首帧 \(elapsedMilliseconds)ms"
        PlayerMetricsLog.record(.startupScheduler, metricsID: "live-\(roomID)", title: title, message:
                "liveSlowStartSwitch=firstFrame route=\(routeNumber) host=\(candidate.url.host ?? "-") elapsed=\(elapsedMilliseconds)ms"
        )
        resumeLiveDanmakuIfNeeded()
    }
    private func scheduleSlowStartupRouteSwitch(
        for viewModel: PlayerStateViewModel, candidate: LiveStreamURLCandidate, generation: Int) {
        guard let plan = LiveSlowStartupRouteSwitchPlan.make(
                candidates: streamCandidates, primaryIndex: currentCandidateIndex,
                excludedHosts: triedSlowStartupHosts),
            plan.primaryIndex == currentCandidateIndex else {
            slowStartupRouteSwitchStatus = "未触发：没有同规格的备用 HLS 线路"
            return }
        let fallbackCandidate = streamCandidates[plan.fallbackIndex]
        let delayMilliseconds = plan.delayMilliseconds
        let delayText = String(format: "%.1f", Double(delayMilliseconds) / 1_000)
        let condition = plan.requiresNoMediaProgress ? "无媒体缓冲" : "未出画面"
        slowStartupRouteSwitchStatus = "观察线路 \(plan.primaryIndex + 1)，\(delayText) 秒后\(condition)则换线"
        PlayerMetricsLog.record(.startupScheduler, metricsID: "live-\(roomID)", title: title, message:
                "liveSlowStartSwitch=armed primary=\(plan.primaryIndex + 1) fallback=\(plan.fallbackIndex + 1) host=\(candidate.url.host ?? "-") fallbackHost=\(fallbackCandidate.url.host ?? "-") timeout=\(delayText)s"
        )
        slowStartupRouteSwitchTask = Task { [weak self, weak viewModel] in
            try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, let viewModel, self.isCurrentLoad(generation), self.playerViewModel === viewModel,
                    !viewModel.hasPresentedPlayback, self.currentCandidateIndex == plan.primaryIndex,
                    self.streamCandidates.indices.contains(plan.fallbackIndex) else { return }
                if plan.requiresNoMediaProgress {
                    guard viewModel.wantsAutoplay, let item = viewModel.danmakuSyncPlayer?.currentItem else { return }
                    let hasBufferedMedia = item.loadedTimeRanges.contains { value in
                        let duration = value.timeRangeValue.duration.seconds
                        return duration.isFinite && duration > 0.1
                    }
                    guard plan.canSwitch(
                            hasReadyItem: item.status == .readyToPlay, hasBufferedMedia: hasBufferedMedia,
                            hasReceivedBytes: item.accessLog()?.events.contains { $0.numberOfBytesTransferred > 0 }
                                == true) else {
                        self.slowStartupRouteSwitchStatus = "线路已有媒体缓冲，继续等待首帧"
                        return }
                }
                LiveStreamStartupHealthMemory.shared.recordStartupResult(
                    for: candidate, firstFrameMilliseconds: delayMilliseconds)
                self.remainingSlowStartupRouteSwitches = max(0, self.remainingSlowStartupRouteSwitches - 1)
                self.currentCandidateIndex = plan.fallbackIndex
                self.updateStreamMenuItems()
                self.updateQualityMenuItems()
                self.streamFallbackMessage = "首帧较慢，正在切换到备用直播线路"
                self.slowStartupRouteSwitchStatus =
                    "线路 \(plan.primaryIndex + 1) 超过 \(delayText) 秒\(condition)，切换线路 \(plan.fallbackIndex + 1)"
                PlayerMetricsLog.record(.startupScheduler, metricsID: "live-\(self.roomID)", title: self.title, message:
                        "liveSlowStartSwitch=triggered primary=\(plan.primaryIndex + 1) fallback=\(plan.fallbackIndex + 1) host=\(candidate.url.host ?? "-") fallbackHost=\(fallbackCandidate.url.host ?? "-") elapsed=\(delayMilliseconds)ms"
                )
                self.installPlayer(for: self.streamCandidates[plan.fallbackIndex], generation: generation,
                    allowSlowStartupRouteSwitch: self.remainingSlowStartupRouteSwitches > 0)
                self.state = .loaded
                self.playerViewModel?.play()
            }
        }
    }
    func schedulePlaybackStallWatchdog(
        for viewModel: PlayerStateViewModel,
        generation: Int,
        initialDelayNanoseconds: UInt64 = 12_000_000_000,
        pollIntervalNanoseconds: UInt64 = 6_000_000_000
    ) {
        playbackStallWatchdogTask?.cancel()
        playbackStallWatchdogTask = Task { @MainActor [weak self, weak viewModel] in
            if initialDelayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: initialDelayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            let shouldStartMonitoring = await MainActor.run { () -> Bool in
                guard let self, let viewModel, self.isCurrentLoad(generation),
                    self.playerViewModel === viewModel, !viewModel.isTerminated,
                    viewModel.hasPresentedPlayback
                else { return false }
                return true
            }
            guard shouldStartMonitoring else { return }
            var lastTime = viewModel?.currentTime ?? 0
            var stalledChecks = 0
            while !Task.isCancelled {
                if pollIntervalNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
                }
                guard !Task.isCancelled else { return }
                let snapshotLastTime = lastTime
                let snapshotStalledChecks = stalledChecks
                let step = await MainActor.run {
                    () -> (shouldContinue: Bool, nextLastTime: TimeInterval, nextStalledChecks: Int) in
                    guard let self, let viewModel, self.isCurrentLoad(generation),
                        self.playerViewModel === viewModel, !viewModel.isTerminated
                    else { return (false, snapshotLastTime, 0) }
                    if viewModel.errorMessage != nil {
                        self.handlePlaybackFailure(message: "直播流长时间无画面", generation: generation)
                        return (false, snapshotLastTime, 0)
                    }
                    let currentTime = viewModel.currentTime
                    guard viewModel.wantsAutoplay else {
                        return (true, currentTime, 0)
                    }
                    let nextStalledChecks =
                        (viewModel.isBuffering || abs(currentTime - snapshotLastTime) < 0.1)
                        ? snapshotStalledChecks + 1 : 0
                    if nextStalledChecks >= 2 && self.currentCandidateIndex + 1 < self.streamCandidates.count {
                        self.handlePlaybackFailure(message: "直播流长时间无画面", generation: generation)
                        return (false, currentTime, nextStalledChecks)
                    }
                    return (true, currentTime, nextStalledChecks)
                }
                lastTime = step.nextLastTime
                stalledChecks = step.nextStalledChecks
                guard step.shouldContinue else { break }
            }
        }
    }
    func updateStreamMenuItems() {
        streamMenuItems = streamCandidates.indices.map { index in
            LiveStreamMenuItem(id: index, title: Self.streamTitle(for: streamCandidates[index], index: index),
                isSelected: index == currentCandidateIndex)
        }
    }
    func updateQualityMenuItems() {
        let currentQN = streamCandidates.indices.contains(currentCandidateIndex)
            ? streamCandidates[currentCandidateIndex].currentQN : selectedQualityQN
        let qualities = availableQualities.isEmpty ? LiveStreamQuality.merged(streamCandidates.compactMap { candidate in
                    candidate.currentQN.map { LiveStreamQuality(qn: $0, description: candidate.qualityTitle) }
                }) : availableQualities
        qualityMenuItems = qualities.map { quality in
            LiveStreamQualityMenuItem(qn: quality.qn, title: quality.title,
                isSelected: quality.qn == currentQN || (currentQN == nil && quality.qn == selectedQualityQN))
        }
        currentQualityTitle = currentQN.map { qn in
            qualities.first(where: { $0.qn == qn })?.title ?? LiveStreamQuality.defaultTitle(for: qn)
        }
    }
    func showLiveDanmakuSettings() { isShowingLiveDanmakuSettings = true }
    func toggleDanmaku() { setDanmakuEnabled(!isDanmakuEnabled) }
    func setDanmakuEnabled(_ isEnabled: Bool) {
        guard libraryStore.danmakuEnabled != isEnabled else { return }
        libraryStore.setDanmakuEnabled(isEnabled)
    }
    func updateDanmakuSettings(_ settings: DanmakuSettings) {
        let normalizedSettings = settings.normalized
        guard danmakuSettings != normalizedSettings else { return }
        libraryStore.setDanmakuSettings(normalizedSettings)
    }
    func setDanmakuHidesInPortrait(_ hidesInPortrait: Bool) {
        guard danmakuSettings.hidesInPortrait != hidesInPortrait else { return }
        var settings = danmakuSettings
        settings.hidesInPortrait = hidesInPortrait
        libraryStore.setDanmakuSettings(settings)
    }
    func suspendLiveDanmaku() { stopLiveDanmaku(clearItems: false) }
    func resumeLiveDanmakuIfNeeded() {
        guard isDanmakuEnabled, playerViewModel != nil, roomID > 0 else { return }
        startLiveDanmakuIfNeeded(roomID: roomID)
    }
    func applyGlobalDanmakuEnabled(_ isEnabled: Bool) {
        guard isDanmakuEnabled != isEnabled else { return }
        isDanmakuEnabled = isEnabled
        liveDanmakuRenderStore.updateEnabled(isEnabled)
        if isEnabled { resumeLiveDanmakuIfNeeded() } else { stopLiveDanmaku(clearItems: true) }
    }
    func startLiveDanmakuIfNeeded(roomID: Int) {
        liveDanmakuFallbackTask?.cancel()
        liveDanmakuFallbackTask = nil
        guard isDanmakuEnabled, liveDanmakuService == nil else { return }
        liveDanmakuRenderStore.updateConnectionState(phase: .fetchingConfig, error: nil)
        prefetchLiveDanmakuHistoryIfNeeded(roomID: roomID)
        liveDanmakuStartDate = Date()
        liveDanmakuRenderStore.updatePlaybackTime(0)
        let service = LiveDanmakuService(roomID: roomID, api: api,
            onDiagnosticBatch: { [weak self] events in self?.handleLiveDanmakuDiagnosticEvents(events) },
            onItems: { [weak self] items in self?.appendLiveDanmakuItems(items) })
        service.setVerboseDiagnosticsEnabled(isObservingLiveDiagnostics)
        liveDanmakuService = service
        service.start()
        startLiveDanmakuClock()
    }
    func scheduleLiveDanmakuStart(
        roomID: Int, playerViewModel: PlayerStateViewModel, candidate: LiveStreamURLCandidate, generation: Int) {
        liveDanmakuFallbackTask?.cancel()
        liveDanmakuFallbackTask = nil
        guard isDanmakuEnabled else { return }
        if LiveStartupAuxiliaryPolicy.defersUntilFirstFrame(streamFormat: candidate.formatName) {
            let existingFirstFrameHandler = playerViewModel.onFirstFramePresented
            playerViewModel.onFirstFramePresented = { [weak self, weak playerViewModel] in
                existingFirstFrameHandler?()
                guard let self, let playerViewModel, self.isCurrentLoad(generation),
                    self.playerViewModel === playerViewModel else { return }
                self.startLiveDanmakuIfNeeded(roomID: roomID)
            }
            PlayerMetricsLog.record(.network, metricsID: "live-\(roomID)", title: title,
                message: "liveDanmakuStartup=deferredUntilFirstFrame")
            if playerViewModel.hasPresentedPlayback {
                startLiveDanmakuIfNeeded(roomID: roomID)
                return
            }
            liveDanmakuFallbackTask = Task { [weak self, weak playerViewModel] in
                try? await Task.sleep(nanoseconds: LivePlaybackPolicy.auxiliaryFallbackDelayNanoseconds)
                guard !Task.isCancelled, let self, let playerViewModel, self.isCurrentLoad(generation),
                    self.playerViewModel === playerViewModel else { return }
                self.startLiveDanmakuIfNeeded(roomID: roomID)
            }
            return }
        PlayerMetricsLog.record(
            .network, metricsID: "live-\(roomID)", title: title, message: "liveDanmakuStartup=parallelBeforeFirstFrame")
        guard isCurrentLoad(generation), self.playerViewModel === playerViewModel else { return }
        startLiveDanmakuIfNeeded(roomID: roomID)
    }
    func stopLiveDanmaku(clearItems: Bool) {
        liveDanmakuRenderStore.flushPendingLiveItems()
        liveDanmakuService?.stop()
        liveDanmakuService = nil
        liveDanmakuClockTask?.cancel()
        liveDanmakuClockTask = nil
        liveDanmakuHistoryTask?.cancel()
        liveDanmakuHistoryTask = nil
        liveDanmakuStartDate = nil
        liveDanmakuRenderStore.updatePlaybackTime(0)
        liveDanmakuRenderStore.updateConnectionState(phase: .stopped, error: nil)
        liveDanmakuRenderStore.resetHistoryState()
        if clearItems {
            liveDanmakuHistoryLoadedRoomID = nil
            liveDanmakuRenderStore.clearItems()
        } else { liveDanmakuRenderStore.clearOverlayItems() }
    }
    func startLiveDanmakuClock() {
        liveDanmakuClockTask?.cancel()
        liveDanmakuClockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let isPlaying = (self.playerViewModel?.isPlaying ?? false) || (self.playerViewModel?.wantsAutoplay ?? true)
                let env = PlaybackEnvironment.current
                let interval = LivePlaybackPolicy.liveDanmakuClockIntervalNanoseconds(
                    isPlaying: isPlaying, isPowerConstrained: env.isLowPowerModeEnabled || env.isThermallyConstrained)
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, let liveDanmakuStartDate = self.liveDanmakuStartDate else { return }
                let stillActive = (self.playerViewModel?.isPlaying ?? false) || (self.playerViewModel?.wantsAutoplay ?? true)
                guard stillActive else { continue }
                self.liveDanmakuRenderStore.updatePlaybackTime(
                    max(0, Date().timeIntervalSince(liveDanmakuStartDate)))
            }
        }
    }
    func appendLiveDanmakuItems(_ items: [DanmakuItem]) {
        guard isDanmakuEnabled, !items.isEmpty else { return }
        liveDanmakuRenderStore.appendItems(items, retainingLimit: 240)
        if let liveDanmakuStartDate {
            liveDanmakuRenderStore.updatePlaybackTime(max(0, Date().timeIntervalSince(liveDanmakuStartDate)))
        }
    }
    func remainingLiveDanmakuCooldownSeconds(now: Date = Date()) -> Int {
        guard let lastSentAt = lastLiveDanmakuSentAt else { return 0 }
        let elapsed = now.timeIntervalSince(lastSentAt)
        guard elapsed >= 0, elapsed < Self.liveDanmakuSendCooldownSeconds else { return 0 }
        return Int(ceil(Self.liveDanmakuSendCooldownSeconds - elapsed))
    }
    func sendLiveDanmaku(message: String, style: DanmakuSendStylePreference) async throws {
        guard roomID > 0 else { throw BiliAPIError.missingPayload }
        let remainingCooldown = remainingLiveDanmakuCooldownSeconds()
        if remainingCooldown > 0 {
            throw BiliAPIError.api(code: 10_031, message: "发送弹幕过于频繁，请 \(remainingCooldown) 秒后再试")
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BiliAPIError.api(code: -400, message: "请输入弹幕内容") }
        let normalizedStyle = style.normalized
        libraryStore.setDanmakuSendStyle(normalizedStyle)
        let request = LiveDanmakuPostRequest(
            roomID: roomID,
            message: trimmed,
            mode: normalizedStyle.mode,
            fontSize: normalizedStyle.fontSize,
            colorRGB: normalizedStyle.colorRGB
        )
        try await api.sendLiveDanmaku(request)
        lastLiveDanmakuSentAt = Date()
        liveDanmakuDraft = ""
        if !isDanmakuEnabled { setDanmakuEnabled(true) }
        publishFeedbackNotice("弹幕已发送", systemImage: "checkmark.circle.fill")
        switch liveDanmakuRenderStore.connectionPhase {
        case .idle, .failed, .stopped:
            let targetMID = api.sessionStore.interactionAccountMID ?? api.sessionStore.mainAccountMID
            let senderName = api.sessionStore.accounts.first(where: { $0.mid == targetMID })?.name?.nilIfEmpty
                ?? api.sessionStore.user?.uname?.nilIfEmpty
                ?? "我"
            let localTime = liveDanmakuStartDate.map { max(0, Date().timeIntervalSince($0)) } ?? 0
            let echoItem = DanmakuItem(
                id: "live-self-\(roomID)-\(UUID().uuidString)",
                time: localTime,
                mode: normalizedStyle.mode.rawValue,
                fontSize: Double(normalizedStyle.fontSize.rawValue),
                color: normalizedStyle.colorRGB,
                text: trimmed,
                senderName: senderName,
                isSelfSent: true
            )
            appendLiveDanmakuItems([echoItem])
        default:
            break
        }
    }
    func prefetchLiveDanmakuHistoryIfNeeded(roomID: Int) {
        guard liveDanmakuHistoryLoadedRoomID != roomID, liveDanmakuHistoryTask == nil else { return }
        liveDanmakuRenderStore.updateHistoryLoading(true)
        let api = self.api
        liveDanmakuHistoryTask = Task { [weak self, api] in
            do {
                let result = try await api.fetchLiveDanmakuHistory(roomID: roomID)
                guard !Task.isCancelled, let self else { return }
                self.liveDanmakuHistoryTask = nil
                self.liveDanmakuRenderStore.updateHistoryLoading(false)
                self.appendLiveDanmakuHistory(result, roomID: roomID)
                self.liveDanmakuHistoryLoadedRoomID = roomID
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.liveDanmakuHistoryTask = nil
                self.liveDanmakuRenderStore.recordHistoryFailure(error.localizedDescription)
            }
        }
    }
    func appendLiveDanmakuHistory(_ messages: [LiveDanmakuHistoryMessage], roomID: Int) {
        guard isDanmakuEnabled else { return }
        let items = messages.enumerated().compactMap { index, message -> DanmakuItem? in
            guard let text = message.text.nilIfEmpty else { return nil }
            let timeline = message.timeline?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
            return DanmakuItem(
                id: "live-history-\(roomID)-\(index)-\(timeline)", time: 0, mode: 1, fontSize: 24, color: 0xE5E7EB,
                text: text, senderName: message.nickname?.nilIfEmpty)
        }
        liveDanmakuRenderStore.prependHistoryItems(items, retainingLimit: 240)
    }
    func handleLiveDanmakuDiagnosticEvent(_ event: LiveDanmakuDiagnosticEvent) {
        liveDanmakuDiagnosticsDraft.apply(event)
        liveDanmakuRenderStore.updateConnectionState(
            phase: liveDanmakuDiagnosticsDraft.phase, error: liveDanmakuDiagnosticsDraft.lastError)
    }
    func handleLiveDanmakuDiagnosticEvents(_ events: [LiveDanmakuDiagnosticEvent]) {
        guard !events.isEmpty else { return }
        for event in events { liveDanmakuDiagnosticsDraft.apply(event) }
        liveDanmakuRenderStore.updateConnectionState(
            phase: liveDanmakuDiagnosticsDraft.phase, error: liveDanmakuDiagnosticsDraft.lastError)
    }
    func cancelLiveListenModeResetOnNavigation() {
        liveListenModeSwitchTask?.cancel()
        liveListenModeSwitchTask = nil
        isLiveListenModeEnabled = false
        isSwitchingLiveListenMode = false
        cachedVideoStreamCandidates = []
        needsAdoptedSessionRefresh = false
    }
    func toggleLiveListenMode() { setLiveListenModeEnabled(!isLiveListenModeEnabled) }
    func setLiveListenModeEnabled(_ isEnabled: Bool) {
        guard isLiveListenModeEnabled != isEnabled else { return }
        liveListenModeSwitchTask?.cancel()
        liveListenModeSwitchTask = nil
        isLiveListenModeEnabled = isEnabled
        if isEnabled {
            onRequestExitFullscreenForListenMode?()
        } else if playerViewModel != nil {
            playerViewModel?.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        }
        let switchGeneration = advanceLoadGenerationForListenMode()
        isSwitchingLiveListenMode = true
        liveListenModeSwitchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.isCurrentLoad(switchGeneration) {
                    self.isSwitchingLiveListenMode = false
                    self.liveListenModeSwitchTask = nil
                }
            }
            if isEnabled {
                await switchToLiveListenAudioStream(generation: switchGeneration)
            } else { await switchToLiveVideoStream(generation: switchGeneration) }
        }
    }
    func refreshMetadataAndStreamsForAdoptedSession() {
        let roomID = roomID
        guard roomID > 0 else { return }
        let generation = currentLoadGeneration
        startAdoptedSessionMetadataRefresh(roomID: roomID, generation: generation)
        resumeLiveDanmakuIfNeeded()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let qualityRequest = selectedQualityQN
            guard let fetched = try? await api.fetchLiveStreamInfo(roomID: roomID, quality: qualityRequest),
                !Task.isCancelled, isCurrentLoad(generation) else { return }
            let headers = await api.livePlaybackHTTPHeaders(roomID: roomID)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            streamHTTPHeaders = headers
            streamCandidates = fetched.candidates
            availableQualities = fetched.playableQualities
            selectedQualityQN = fetched.candidates.first(where: { $0.currentQN != nil })?.currentQN
                ?? fetched.playableQualities.first?.qn ?? selectedQualityQN
            let currentURL = playerViewModel?.videoStreamURL ?? playerViewModel?.audioStreamURL
            currentCandidateIndex =
                currentURL.flatMap { url in self.streamCandidates.firstIndex(where: { $0.url == url }) } ?? 0
            updateStreamMenuItems()
            updateQualityMenuItems()
        }
    }
    private func switchToLiveListenAudioStream(generation: Int) async {
        let roomID = roomID
        let wantsAudioPlayback = playerViewModel?.wantsAutoplay != false
        if cachedVideoStreamCandidates.isEmpty, streamCandidates.contains(where: { !$0.source.contains("only_audio") }) {
            cachedVideoStreamCandidates = streamCandidates
        }
        let currentFallbackCandidate = resolvedFallbackLiveCandidate(preferringHLS: true)
        var targetCandidate: LiveStreamURLCandidate?
        let qualityRequest = selectedQualityQN
        if let audioResult = try? await api.fetchLiveStreamInfo(
            roomID: roomID, quality: qualityRequest, onlyAudio: true), !Task.isCancelled, isCurrentLoad(generation) {
            targetCandidate = audioResult.candidates.first(where: \.isLikelyHLS)
        }
        if targetCandidate == nil { targetCandidate = currentFallbackCandidate }
        if targetCandidate == nil, let fetchedVideo = try? await api.fetchLiveStreamInfo(
                roomID: roomID, quality: qualityRequest, onlyAudio: false), !Task.isCancelled, isCurrentLoad(generation)
        {
            cachedVideoStreamCandidates = fetchedVideo.candidates
            streamCandidates = fetchedVideo.candidates
            availableQualities = fetchedVideo.playableQualities
            updateStreamMenuItems()
            updateQualityMenuItems()
            targetCandidate = fetchedVideo.candidates.first(where: \.isLikelyHLS) ?? fetchedVideo.candidates.first
        }
        guard !Task.isCancelled, isCurrentLoad(generation), isLiveListenModeEnabled, let candidate = targetCandidate
        else { return }
        await installSwitchedLiveStreamCandidate(
            candidate, roomID: roomID, generation: generation, wantsPlayback: wantsAudioPlayback,
            forcesBackgroundPlayback: true)
    }
    private func switchToLiveVideoStream(generation: Int) async {
        let roomID = roomID
        let wantsVideoPlayback = playerViewModel?.wantsAutoplay != false
        let qualityRequest = selectedQualityQN
        var videoCandidates = cachedVideoStreamCandidates
        var qualities = availableQualities
        if let fetched = try? await api.fetchLiveStreamInfo(roomID: roomID, quality: qualityRequest, onlyAudio: false),
            !Task.isCancelled, isCurrentLoad(generation), !fetched.candidates.isEmpty {
            videoCandidates = fetched.candidates
            qualities = fetched.playableQualities
            cachedVideoStreamCandidates = fetched.candidates
        }
        if videoCandidates.isEmpty { videoCandidates = streamCandidates }
        guard !Task.isCancelled, isCurrentLoad(generation), !isLiveListenModeEnabled,
            let candidate = videoCandidates.first(where: \.isLikelyHLS) ?? videoCandidates.first else { return }
        streamCandidates = videoCandidates
        availableQualities = qualities
        currentCandidateIndex = videoCandidates.firstIndex(of: candidate) ?? 0
        updateStreamMenuItems()
        updateQualityMenuItems()
        await installSwitchedLiveStreamCandidate(
            candidate, roomID: roomID, generation: generation, wantsPlayback: wantsVideoPlayback,
            forcesBackgroundPlayback: false)
    }
    private func installSwitchedLiveStreamCandidate(
        _ candidate: LiveStreamURLCandidate, roomID: Int, generation: Int, wantsPlayback: Bool,
        forcesBackgroundPlayback: Bool) async {
        if streamHTTPHeaders.isEmpty {
            let headers = await api.livePlaybackHTTPHeaders(roomID: roomID)
            guard !Task.isCancelled, isCurrentLoad(generation) else { return }
            streamHTTPHeaders = headers
        }
        installPlayer(for: candidate, generation: generation, allowSlowStartupRouteSwitch: false)
        if forcesBackgroundPlayback { playerViewModel?.setBackgroundPlaybackEnabled(true) }
        state = .loaded
        if wantsPlayback { playerViewModel?.play() }
    }
    private func resolvedFallbackLiveCandidate(preferringHLS: Bool) -> LiveStreamURLCandidate? {
        if preferringHLS {
            if let hls = streamCandidates.first(where: \.isLikelyHLS) { return hls }
            if streamCandidates.indices.contains(currentCandidateIndex),
                streamCandidates[currentCandidateIndex].isLikelyHLS
            { return streamCandidates[currentCandidateIndex] }
        }
        if streamCandidates.indices.contains(currentCandidateIndex) { return streamCandidates[currentCandidateIndex] }
        if let first = streamCandidates.first { return first }
        return (playerViewModel?.videoStreamURL ?? playerViewModel?.audioStreamURL).map {
            LiveStreamURLCandidate(
                url: $0, protocolName: "hls", formatName: playerViewModel?.liveHLSStreamFormat, codecName: nil,
                currentQN: selectedQualityQN, qualityTitle: currentQualityTitle, source: "active")
        }
    }
    static func streamTitle(for candidate: LiveStreamURLCandidate, index: Int) -> String {
        var parts = ["线路 \(index + 1)"]
        if let currentQN = candidate.currentQN, currentQN > 0 { parts.append(liveQualityTitle(currentQN)) }
        if let protocolName = candidate.protocolName?.uppercased(), !protocolName.isEmpty {
            parts.append(protocolName)
        } else if candidate.isLikelyHLS { parts.append("HLS") }
        if let formatName = candidate.formatName?.uppercased(), !formatName.isEmpty { parts.append(formatName) }
        if let codecName = candidate.codecName?.uppercased(), !codecName.isEmpty { parts.append(codecName) }
        return parts.joined(separator: " · ")
    }
    static func liveQualityTitle(_ quality: Int) -> String {
        switch quality {
        case 10000: return "原画"
        case 400: return "蓝光"
        case 250: return "超清"
        case 150: return "高清"
        case 80: return "流畅"
        default: return "清晰度 \(quality)"
        }
    }
    static func preferredCandidateIndex(
        in candidates: [LiveStreamURLCandidate], preferredQuality: Int?, preferredSource: LiveStreamURLCandidate?
    ) -> Int {
        guard !candidates.isEmpty else { return 0 }
        let qualityMatches = candidates.indices.filter {
            preferredQuality == nil || candidates[$0].currentQN == preferredQuality
        }
        let searchIndices = qualityMatches.isEmpty ? Array(candidates.indices) : qualityMatches
        if let preferredSource, let matchingSource = searchIndices.first(where: { index in
                let candidate = candidates[index]
                return candidate.source == preferredSource.source
                    && candidate.protocolName == preferredSource.protocolName
                    && candidate.formatName == preferredSource.formatName
                    && candidate.codecName == preferredSource.codecName
            })
        { return matchingSource }
        return searchIndices.first(where: { candidates[$0].isLikelyHLS }) ?? searchIndices.first ?? 0
    }
}
