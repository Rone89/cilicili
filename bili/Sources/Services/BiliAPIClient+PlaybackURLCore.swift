import Foundation
import OSLog
import QuartzCore

nonisolated enum PlayURLCodecPreference: String, CaseIterable {
    case av1, hevc, automatic, avc
    static func primaryPlaybackOrder(requestedQuality: Int?) -> [PlayURLCodecPreference] {
        playbackOrder(for: VideoCodecPreference.stored(), requestedQuality: requestedQuality)
    }
    static func extendedPlaybackOrder(requestedQuality: Int?) -> [PlayURLCodecPreference] {
        playbackOrder(for: VideoCodecPreference.stored(), requestedQuality: requestedQuality)
    }
    private static func playbackOrder(for preference: VideoCodecPreference, requestedQuality: Int?)
        -> [PlayURLCodecPreference] {
        if requestedQuality.map({ BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: $0) }) == true {
            return [.automatic]
        }
        let configuredOrder = preference.codecOrder.compactMap { codec -> PlayURLCodecPreference? in
            switch codec {
            case .av1: .av1
            case .hevc: .hevc
            case .h264: .avc
            case .unknown: nil
            }
        }
        guard configuredOrder.count > 1 else { return configuredOrder.isEmpty ? [.automatic] : configuredOrder }
        return configuredOrder.first == .av1 ? [.automatic] + configuredOrder : configuredOrder + [.automatic]
    }
    func videoCodecid(requestedQuality: Int) -> String? {
        guard !BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: requestedQuality) else { return nil }
        switch self {
        case .av1: return "13"
        case .hevc: return "12"
        case .automatic: return nil
        case .avc: return "7"
        }
    }
    var stageSuffix: String {
        switch self {
        case .av1: "AV1"
        case .hevc: ""
        case .automatic: "AutoCodec"
        case .avc: "AVC"
        }
    }
    func accepts(_ data: PlayURLData) -> Bool {
        switch self {
        case .av1: data.dash?.video?.contains(where: \.isAV1VideoCodec) == true
        case .hevc: data.dash?.video?.contains(where: \.isHEVCVideoCodec) == true
        case .avc: data.dash?.video?.contains(where: \.isAVCVideoCodec) == true
        case .automatic: true
        }
    }
    var selectionCodecFamily: VideoCodecFamily? {
        switch self {
        case .av1: .av1
        case .hevc: .hevc
        case .avc: .h264
        case .automatic: VideoCodecPreference.stored().codecOrder.first
        }
    }
    var allowsUnavailableQualityFallback: Bool { self != .automatic }
}

private actor PendingPlayURLRequestStartGate {
    private var isOpen = false
    private var waiters = [CheckedContinuation<Void, Never>]()
    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            if isOpen { continuation.resume() } else { waiters.append(continuation) }
        }
    }
    func open() {
        guard !isOpen else { return }
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

extension BiliAPIClient {
    struct TargetQualityUnavailableError: LocalizedError, Sendable {
        let requestedQuality: Int
        let fallbackQuality: Int?
        let fallbackData: PlayURLData?
        init(requestedQuality: Int, fallbackQuality: Int?, fallbackData: PlayURLData? = nil) {
            self.requestedQuality = requestedQuality
            self.fallbackQuality = fallbackQuality
            self.fallbackData = fallbackData
        }
        var errorDescription: String? { "目标清晰度 \(requestedQuality) 明确不可用" }
    }
    // MARK: - Quality Selection & Codec Support
    nonisolated static func canUseUnavailablePreferredStartupFallback(
        _ data: PlayURLData, requestedQuality: Int, isAuthoritativeSource: Bool) -> Bool {
        guard isAuthoritativeSource, data.hasPlayableStreamPayload,
            !data.shouldRefetchForPreferredQuality(requestedQuality)
        else { return false }
        if data.hasExplicitlyUnavailableQuality(requestedQuality) {
            guard
                let fallbackQuality = BiliVideoQuality.supportedQualities.first(where: {
                    $0 < requestedQuality && data.advertisedQualities.contains($0)
                })
            else { return false }
            return data.hasPlayableMediaQuality(fallbackQuality)
        }
        guard let fallbackQuality = nextLowerVideoQuality(after: requestedQuality) else { return true }
        return data.hasPlayableMediaQuality(fallbackQuality)
    }
    nonisolated static func canUsePiliPlusCompatibilityResponse(_ data: PlayURLData, requestedQuality: Int) -> Bool {
        data.hasPlayableMediaQuality(requestedQuality) || canUseUnavailablePreferredStartupFallback(
                data, requestedQuality: requestedQuality, isAuthoritativeSource: true)
    }
    nonisolated func userAgent(for streamSource: PlaybackStreamSourcePreference) -> String {
        streamSource == .web ? Self.webUserAgent : Self.mobileUserAgent
    }
    nonisolated func preferredStartupCandidate(_ lhs: PlayURLData?, _ rhs: PlayURLData, requestedQuality: Int)
        -> PlayURLData? {
        guard let rhsQuality = Self.startupCandidateQuality(in: rhs, requestedQuality: requestedQuality) else {
            return lhs
        }
        guard let lhs, let lhsQuality = Self.startupCandidateQuality(in: lhs, requestedQuality: requestedQuality) else {
            return rhs
        }
        return rhsQuality > lhsQuality ? rhs : lhs
    }
    nonisolated func requireRequestedQualityIfNeeded(_ data: PlayURLData, requestedQuality: Int) throws -> PlayURLData {
        guard Self.requiresAutomaticCodecNegotiation(requestedQuality: requestedQuality),
            !data.hasMediaPayloadQuality(requestedQuality)
        else { return data }
        throw BiliAPIError.emptyPlayURL
    }
    nonisolated func shouldTryAlternatePlayURLCodec(after error: Error) -> Bool {
        guard let biliError = error as? BiliAPIError else { return false }
        switch biliError {
        case .emptyPlayURL, .unsupportedHardwarePlayback: return true
        default: return false
        }
    }
    nonisolated static func hasPlayableDASHMedia(in data: PlayURLData, quality: Int, codecFamily: VideoCodecFamily)
        -> Bool {
        guard data.dash?.bestAudioStream?.playURL(cdnPreference: .automatic) != nil else { return false }
        return (data.dash?.video ?? []).contains { stream in
            guard stream.id == quality, stream.videoCodecFamily == codecFamily,
                stream.isHardwareDecodingCompatibleVideo, stream.playURL(cdnPreference: .automatic) != nil
            else { return false }
            guard [116, 74].contains(quality) else { return true }
            return DASHStream.numericFrameRate(from: stream.frameRate).map { $0 >= 50 } ?? false
        }
    }
    nonisolated func shouldAcceptPlayURLData(_ data: PlayURLData, requestedQuality: Int) -> Bool {
        data.hasPlayableMediaQuality(requestedQuality)
    }
    nonisolated func preferredPlayURLCandidate(_ lhs: PlayURLData?, _ rhs: PlayURLData, requestedQuality: Int)
        -> PlayURLData {
        guard let lhs else { return rhs }
        let lhsMatches = shouldAcceptPlayURLData(lhs, requestedQuality: requestedQuality)
        let rhsMatches = shouldAcceptPlayURLData(rhs, requestedQuality: requestedQuality)
        if lhsMatches != rhsMatches { return rhsMatches ? rhs : lhs }
        guard let rhsQuality = Self.startupCandidateQuality(in: rhs, requestedQuality: requestedQuality) else {
            return lhs
        }
        guard let lhsQuality = Self.startupCandidateQuality(in: lhs, requestedQuality: requestedQuality) else {
            return rhs
        }
        return rhsQuality > lhsQuality ? rhs : lhs
    }
    func logPreferredQualityMiss(stage: String, bvid: String, cid: Int, requestedQuality: Int, data: PlayURLData) {
        let qualities = data.playVariants.filter(\.isPlayable).map {
            "\($0.quality)\($0.audioURL == nil ? "p" : "d")"
        }.joined(separator: ",")
        PlayerMetricsLog.logger.info(
            "preferredQualityMiss stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) requested=\(requestedQuality, privacy: .public) available=\(qualities.isEmpty ? "-" : qualities, privacy: .public)"
        )
    }
    nonisolated static func requiresAutomaticCodecNegotiation(requestedQuality: Int) -> Bool {
        [125, 126, 129].contains(requestedQuality)
    }
    nonisolated static func shouldContinueCodecFallback(
        for data: PlayURLData, requestedQuality: Int, requestedCodecFamily: VideoCodecFamily? = nil,
        allowsUnavailableQualityFallback: Bool = false) -> Bool {
        if data.hasPlayableMediaQuality(requestedQuality) {
            guard let requestedCodecFamily else { return false }
            return !hasPlayableDASHMedia(in: data, quality: requestedQuality, codecFamily: requestedCodecFamily)
        }
        guard allowsUnavailableQualityFallback, let requestedCodecFamily,
            data.hasExplicitlyUnavailableQuality(requestedQuality),
            let fallbackQuality = BiliVideoQuality.supportedQualities.first(where: {
                $0 < requestedQuality && data.advertisedQualities.contains($0)
            })
        else { return true }
        return !hasPlayableDASHMedia(in: data, quality: fallbackQuality, codecFamily: requestedCodecFamily)
    }
    nonisolated static func startupCandidateQuality(in data: PlayURLData, requestedQuality: Int) -> Int? {
        data.playVariants.lazy.filter { variant in
            variant.isPlayable && variant.quality <= requestedQuality
                && (variant.quality < requestedQuality || variant.satisfiesPreferredQuality(requestedQuality))
        }.map(\.quality).max()
    }
    nonisolated static func nextLowerVideoQuality(after quality: Int) -> Int? {
        BiliVideoQuality.supportedQualities.first { $0 < quality }
    }
    // MARK: - PlayURL Cache & Codec Fallbacks
    nonisolated func logPlayURLStage(_ stage: String, bvid: String, cid: Int, start: CFTimeInterval,
        data: PlayURLData? = nil, error: Error? = nil) {
        let elapsed = PlayerMetricsLog.elapsedMilliseconds(since: start)
        if let error {
            PlayerMetricsLog.logger.error(
                "playURLStage stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) elapsedMs=\(elapsed, format: .fixed(precision: 1), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return
        }
        let variants = data?.playVariants ?? []
        let playableVariants = variants.filter(\.isPlayable)
        let qualities = playableVariants.map { "\($0.quality)\($0.audioURL == nil ? "p" : "d")" }.joined(separator: ",")
        PlayerMetricsLog.logger.info(
            "playURLStage stage=\(stage, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) elapsedMs=\(elapsed, format: .fixed(precision: 1), privacy: .public) variants=\(variants.count, privacy: .public) playable=\(playableVariants.count, privacy: .public) highest=\(data?.highestPlayableQuality ?? 0, privacy: .public) durl=\((data?.durl?.isEmpty == false), privacy: .public) dash=\((data?.dash?.video?.isEmpty == false), privacy: .public) qualities=\(qualities.isEmpty ? "-" : qualities, privacy: .public) raw=\(data?.rawPlayURLSummary ?? "-", privacy: .public)"
        )
    }
    func clearCachedPlayURLFailures(bvid: String) async { await state.clearPlayURLFailuresAndTasks(containing: bvid) }
    func clearPlaybackPerformanceTestState(bvid: String) async {
        await state.clearPlayURLFailuresAndTasks(containing: bvid)
        await state.clearVideoDetailTasks(containing: bvid)
    }
    func cachedPlayablePlayURLFallback(bvid: String, cid: Int) async -> PlayURLData? {
        let context = await playbackAPIRequestContext()
        let scope = PlayURLCacheLoginScope(isLoggedIn: context.isLoggedIn, userMID: context.currentUserMID,
            guestModeEnabled: context.guestModeEnabled, credentialVersion: context.playbackCredentialVersion,
            anonymous1080PEnabled: context.anonymous1080PEnabled)
        guard let data = await playURLCache.playableFallback(bvid: bvid, cid: cid, platform: nil, scope: scope) else {
            return nil
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: context.currentUserMID)
    }
    func cachedPlayURL(for key: PlayURLCacheKey, scope: PlayURLCacheLoginScope, requiredQuality: Int) async
        -> PlayURLData?
    { await playURLCache.value(for: key, scope: scope, requiredQuality: requiredQuality) }
    func fetchPlayURLWithPendingRequest(cacheKey: PlayURLCacheKey, scope: PlayURLCacheLoginScope, bvid: String,
        cid: Int, requestedQuality: Int, source: String, cachePlatform: String, isStartup: Bool,
        operation: @escaping () async throws -> PlayURLData) async throws -> PlayURLData {
        let coordinatorStart = CACurrentMediaTime()
        let pendingKey = PendingPlayURLRequestKey(cacheKey: cacheKey, scope: scope)
        if let existingRequest = await state.pendingPlayURLRequest(for: pendingKey) {
            PlayerMetricsLog.logger.info(
                "playURLRequestJoined source=\(source, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return try await awaitPendingPlayURLRequest(existingRequest.task, role: "joined", source: source,
                bvid: bvid, cid: cid, requestID: existingRequest.id, requestedQuality: requestedQuality,
                isStartup: isStartup, coordinatorStart: coordinatorStart)
        }
        let requestID = UUID()
        let startGate = PendingPlayURLRequestStartGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) {
            await startGate.wait()
            do {
                try Task.checkCancellation()
                let data = try await operation()
                let storageKey: PlayURLCacheKey
                if data.hasPlayableMediaQuality(requestedQuality) {
                    storageKey = cacheKey
                } else if let actualQuality = Self.startupCandidateQuality(
                    in: data, requestedQuality: requestedQuality), actualQuality < requestedQuality {
                    if isStartup, PiliPlusStylePlayURLSelectionExperiment.stored(),
                        (data.verifiedUnavailableAboveQuality.map { requestedQuality > $0 } == true
                            || Self.canUseUnavailablePreferredStartupFallback(
                                data, requestedQuality: requestedQuality, isAuthoritativeSource: true)) {
                        storageKey = cacheKey
                    } else {
                        storageKey = PlayURLCacheKey(
                            bvid: bvid, cid: cid, requestedQuality: actualQuality,
                            audioLanguage: cacheKey.audioLanguage, fnval: cacheKey.fnval, fnver: cacheKey.fnver,
                            platform: Self.playURLCachePlatform(
                                cachePlatform, requestedQuality: actualQuality, isStartup: isStartup))
                    }
                } else { storageKey = cacheKey }
                await self.playURLCache.store(data, for: storageKey, scope: scope)
                await self.state.clearPendingPlayURLRequest(for: pendingKey, id: requestID)
                return data
            } catch {
                await self.state.clearPendingPlayURLRequest(for: pendingKey, id: requestID)
                throw error
            }
        }
        let request = PendingPlayURLRequest(id: requestID, task: task)
        if let existingRequest = await state.insertPendingPlayURLRequestIfAbsent(request, for: pendingKey) {
            task.cancel()
            await startGate.open()
            PlayerMetricsLog.logger.info(
                "playURLRequestJoinedAfterRace source=\(source, privacy: .public) bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return try await awaitPendingPlayURLRequest(existingRequest.task, role: "raceJoined", source: source,
                bvid: bvid, cid: cid, requestID: existingRequest.id, requestedQuality: requestedQuality,
                isStartup: isStartup, coordinatorStart: coordinatorStart)
        }
        await startGate.open()
        return try await awaitPendingPlayURLRequest(
            task, role: "owner", source: source, bvid: bvid, cid: cid, requestID: requestID,
            requestedQuality: requestedQuality, isStartup: isStartup, coordinatorStart: coordinatorStart)
    }
    private func awaitPendingPlayURLRequest(_ task: Task<PlayURLData, Error>, role: String, source: String,
        bvid: String, cid: Int, requestID: UUID, requestedQuality: Int, isStartup: Bool,
        coordinatorStart: CFTimeInterval) async throws -> PlayURLData {
        let lookupMilliseconds = Int(PlayerMetricsLog.elapsedMilliseconds(since: coordinatorStart).rounded())
        let waitStart = CACurrentMediaTime()
        func recordResult(_ result: String) {
            guard isStartup else { return }
            let waitMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: waitStart).rounded())
            let totalMs = Int(PlayerMetricsLog.elapsedMilliseconds(since: coordinatorStart).rounded())
            let message =
                "playURLPending source=\(source) role=\(role) request=\(requestID.uuidString.prefix(8)) cid=\(cid) result=\(result) q=\(requestedQuality) lookup=\(lookupMilliseconds)ms wait=\(waitMs)ms total=\(totalMs)ms"
            Task(priority: .utility) { [self] in await recordStartupSchedulerMessage(message, bvid: bvid) }
        }
        do {
            let data = try await Self.awaitSharedTask(task)
            recordResult("success")
            return data
        } catch {
            recordResult(
                error is CancellationError || (error as? URLError)?.code == .cancelled ? "cancelled" : "failure")
            throw error
        }
    }
    nonisolated static func playURLCachePlatform(_ basePlatform: String, requestedQuality: Int?,
        isStartup: Bool = false) -> String {
        let base = isStartup ? "startup-\(basePlatform)" : basePlatform
        let strategy = isStartup && PiliPlusStylePlayURLSelectionExperiment.stored()
            ? PiliPlusStylePlayURLSelectionExperiment.currentStrategyKey : "strictTargetQualityV1"
        return "\(base)-\(strategy)-\(playURLCodecCachePolicyToken(requestedQuality: requestedQuality))"
    }
    nonisolated static func playURLCodecCachePolicyToken(requestedQuality: Int?) -> String {
        let preference = VideoCodecPreference.stored()
        let policy =
            requestedQuality.map({ Self.requiresAutomaticCodecNegotiation(requestedQuality: $0) }) == true
            ? "hdrAutoStrictV2" : (preference.codecOrder.first == .av1 && PlaybackCodecPolicy.canDecodeAV1
                ? "av1FirstHardwareV1" : "hevcFirstV2")
        return "codec-\(preference.rawValue)-\(policy)"
    }
    func runCachedPlayURLStage(_ stage: String, bvid: String, cid: Int, qn: Int, cookieMode: String,
        credentialVersion: Int, start: CFTimeInterval, operation: @escaping () async throws -> PlayURLData
    ) async throws -> PlayURLData {
        let cacheKey = Self.playURLFailureCacheKey(
            stage: stage, bvid: bvid, cid: cid, qn: qn, cookieMode: cookieMode, credentialVersion: credentialVersion)
        if let cachedFailure = await state.cachedPlayURLFailure(for: cacheKey) {
            logPlayURLStage("\(stage)CachedFailure", bvid: bvid, cid: cid, start: start, error: cachedFailure)
            throw cachedFailure
        }
        if let existingTask = await state.playURLStageTask(for: cacheKey) {
            logPlayURLStage("\(stage)Joined", bvid: bvid, cid: cid, start: start)
            return try await Self.awaitSharedTask(existingTask.task)
        }
        let requestID = UUID()
        let startGate = PendingPlayURLRequestStartGate()
        let task = Task<PlayURLData, Error>(priority: .userInitiated) {
            await startGate.wait()
            try Task.checkCancellation()
            return try await operation()
        }
        let request = PendingPlayURLStageRequest(id: requestID, task: task)
        if let existingTask = await state.insertPlayURLStageTaskIfAbsent(request, for: cacheKey) {
            task.cancel()
            await startGate.open()
            logPlayURLStage("\(stage)JoinedAfterRace", bvid: bvid, cid: cid, start: start)
            return try await Self.awaitSharedTask(existingTask.task)
        }
        await startGate.open()
        Task(priority: .utility) { [self] in
            do {
                _ = try await task.value
                await state.clearPlayURLStageTask(for: cacheKey, id: requestID)
            } catch {
                await state.clearPlayURLStageTask(for: cacheKey, id: requestID)
                logPlayURLStage(stage, bvid: bvid, cid: cid, start: start, error: error)
                await state.storePlayURLFailure(error, for: cacheKey)
            }
        }
        return try await Self.awaitSharedTask(task)
    }
    nonisolated static func playURLFailureCacheKey(
        stage: String, bvid: String, cid: Int, qn: Int, cookieMode: String, credentialVersion: Int
    ) -> String { "\(stage)|\(bvid)|\(cid)|\(qn)|\(cookieMode)|credential=\(credentialVersion)" }
    nonisolated static func cacheablePlayURLFailure(_ error: Error) -> BiliAPIError? {
        guard !(error is CancellationError), let biliError = error as? BiliAPIError,
            case .api(let code, _) = biliError, code == -351
        else { return nil }
        return biliError
    }
    nonisolated static func playURLFailureTTL(for error: BiliAPIError) -> CFTimeInterval {
        switch error {
        case .api(let code, _) where code == -351: 45
        case .emptyPlayURL: 10
        default: 6
        }
    }
    nonisolated func requirePlayURLData(_ response: BiliResponse<PlayURLData>, requirePlayablePayload: Bool = false)
        throws -> PlayURLData {
        let data = try response.unwrap()
        if let code = data.code, code != 0 { throw BiliAPIError.api(code: code, message: data.message) }
        if requirePlayablePayload, data.playVariants.isEmpty {
            if data.hasAnyPlayURLPayload {
                throw BiliAPIError.unsupportedHardwarePlayback(
                    "播放接口已返回地址，但没有可用的 HEVC/AAC 硬解组合（\(data.rawPlayURLSummary)）")
            }
            throw BiliAPIError.emptyPlayURL
        }
        return data
    }
    nonisolated static func shouldUseTryLook(isLoggedIn: Bool, anonymous1080PEnabled: Bool) -> Bool {
        !isLoggedIn && anonymous1080PEnabled
    }
    nonisolated static func effectivePlaybackRequestedQuality(
        requestedQuality: Int, isLoggedIn: Bool, anonymous1080PEnabled: Bool
    ) -> Int {
        guard !isLoggedIn else { return requestedQuality }
        let ceiling = anonymous1080PEnabled ? 80 : 64
        return min(requestedQuality, ceiling)
    }
    nonisolated static func playURLQuery(bvid: String, cid: Int, qn: Int, streamSource: PlaybackStreamSourcePreference,
        codecPreference: PlayURLCodecPreference = .hevc, tryLook: Bool = true) -> [String: String] {
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        var query = [idParam.key: idParam.value, "cid": String(cid), "qn": String(qn), "fnval": "4048", "fnver": "0",
            "fourk": "1", "platform": streamSource.playURLPlatform, "high_quality": "1", "otype": "json",
            "gaia_source": "pre-load", "isGaiaAvoided": "true", "web_location": "1315873", "dm_img_list": "[]",
            "dm_img_str": Self.randomAlphaNumeric(length: 16), "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
            "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#]
        if tryLook { query["try_look"] = "1" }
        if let videoCodecid = codecPreference.videoCodecid(requestedQuality: qn) {
            query["video_codecid"] = videoCodecid
        }
        return query
    }
    nonisolated static func piliPlusCompatibilityPlayURLQuery(
        bvid: String, cid: Int, qn: Int, streamSource: PlaybackStreamSourcePreference, tryLook: Bool
    ) -> [String: String] {
        playURLQuery(
            bvid: bvid, cid: cid, qn: qn, streamSource: streamSource, codecPreference: .automatic, tryLook: tryLook)
    }
    nonisolated static func piliPlusStylePlayURLQuery(bvid: String, cid: Int, qn: Int, tryLook: Bool) -> [String:
        String] {
        func dmParam(_ range: ClosedRange<Int>) -> String {
            let bytes = (0..<Int.random(in: range)).map { _ in UInt8.random(in: 0x26...0x7e) }
            return String(Data(bytes).base64EncodedString().dropLast(2))
        }
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        var query = [idParam.key: idParam.value, "cid": String(cid), "qn": String(qn), "fnval": "4048", "fourk": "1",
            "fnver": "0", "voice_balance": "0", "gaia_source": "pre-load", "isGaiaAvoided": "true",
            "web_location": "1315873", "dm_img_list": "[]", "dm_img_str": dmParam(16...64),
            "dm_cover_img_str": dmParam(32...128), "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#]
        if tryLook { query["try_look"] = "1" }
        return query
    }
    nonisolated func fetchLegacyPlayURLWithCodecFallbacks(
        bvid: String, cid: Int, requestedQuality: Int, referer: String, cookieHeader: String,
        streamSource: PlaybackStreamSourcePreference, priority: Float,
        codecPreferences: [PlayURLCodecPreference]? = nil, tryLook: Bool = true,
        allowsCodecFallbackAfterAnyError: Bool = false
    ) async throws -> PlayURLData {
        let ordered = codecPreferences?.isEmpty == false
            ? codecPreferences! : PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality)
        var lastError: Error?
        var bestFallbackData: PlayURLData?
        for codecPreference in ordered {
            do {
                let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality, streamSource: streamSource,
                    codecPreference: codecPreference, tryLook: tryLook)
                let response: BiliResponse<PlayURLData> = try await get(
                    base: baseURL, path: "/x/player/playurl", query: query, referer: referer,
                    userAgent: userAgent(for: streamSource), cookieHeader: cookieHeader,
                    cachePolicy: .reloadIgnoringLocalCacheData, priority: priority)
                let requestedData = try requireRequestedQualityIfNeeded(
                    try requirePlayURLData(response, requirePlayablePayload: true), requestedQuality: requestedQuality)
                guard codecPreference.accepts(requestedData) else { throw BiliAPIError.emptyPlayURL }
                if Self.shouldContinueCodecFallback(for: requestedData, requestedQuality: requestedQuality,
                    requestedCodecFamily: codecPreference.selectionCodecFamily,
                    allowsUnavailableQualityFallback: codecPreference.allowsUnavailableQualityFallback) {
                    bestFallbackData = preferredStartupCandidate(
                        bestFallbackData, requestedData, requestedQuality: requestedQuality)
                    continue
                }
                return requestedData
            } catch {
                guard !Task.isCancelled else { throw error }
                lastError = error
                guard shouldTryAlternatePlayURLCodec(after: error) else { break }
            }
        }
        if let bestFallbackData { return bestFallbackData }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    nonisolated func fetchWBIPlayURLWithCodecFallbacks(
        bvid: String, cid: Int, requestedQuality: Int, keys: WBIKeys, referer: String, cookieHeader: String,
        stagePrefix: String, cookieModePrefix: String, credentialVersion: Int,
        streamSource: PlaybackStreamSourcePreference, priority: Float,
        codecPreferences: [PlayURLCodecPreference]? = nil, requiresRequestedQuality: Bool = true, tryLook: Bool = true,
        allowsCodecFallbackAfterAnyError: Bool = false) async throws -> PlayURLData {
        let ordered = codecPreferences?.isEmpty == false
            ? codecPreferences! : PlayURLCodecPreference.extendedPlaybackOrder(requestedQuality: requestedQuality)
        var lastError: Error?
        var bestFallbackData: PlayURLData?
        for codecPreference in ordered {
            let stage = "\(stagePrefix)\(codecPreference.stageSuffix)"
            do {
                let data = try await runCachedPlayURLStage(
                    stage, bvid: bvid, cid: cid, qn: requestedQuality,
                    cookieMode: "\(cookieModePrefix)-\(codecPreference.rawValue)", credentialVersion: credentialVersion,
                    start: CACurrentMediaTime()
                ) { [self] in
                    let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality,
                        streamSource: streamSource, codecPreference: codecPreference, tryLook: tryLook)
                    let response: BiliResponse<PlayURLData> = try await get(
                        base: baseURL, path: "/x/player/wbi/playurl", query: WBISigner.sign(query, keys: keys),
                        referer: referer, userAgent: userAgent(for: streamSource), cookieHeader: cookieHeader,
                        cachePolicy: .reloadIgnoringLocalCacheData, priority: priority)
                    let base = try requirePlayURLData(response, requirePlayablePayload: true)
                    let requested = requiresRequestedQuality
                        ? try requireRequestedQualityIfNeeded(base, requestedQuality: requestedQuality) : base
                    guard codecPreference.accepts(requested) else { throw BiliAPIError.emptyPlayURL }
                    return requested
                }
                if codecPreference != .hevc {
                    logPlayURLStage(stage, bvid: bvid, cid: cid, start: CACurrentMediaTime(), data: data)
                }
                if Self.shouldContinueCodecFallback(for: data, requestedQuality: requestedQuality,
                    requestedCodecFamily: codecPreference.selectionCodecFamily,
                    allowsUnavailableQualityFallback: codecPreference.allowsUnavailableQualityFallback) {
                    bestFallbackData = preferredStartupCandidate(
                        bestFallbackData, data, requestedQuality: requestedQuality)
                    continue
                }
                return data
            } catch {
                guard !Task.isCancelled else { throw error }
                lastError = error
                guard allowsCodecFallbackAfterAnyError || shouldTryAlternatePlayURLCodec(after: error) else { break }
            }
        }
        if let bestFallbackData { return bestFallbackData }
        throw lastError ?? BiliAPIError.emptyPlayURL
    }
    nonisolated static func isRiskControlSigningError(_ error: Error) -> Bool {
        guard case .api(let code, _) = error as? BiliAPIError else { return false }
        return code == -352
    }
    nonisolated func shouldRefreshWBIKeys(after error: Error) -> Bool {
        shouldTryAlternatePlayURLCodec(after: error) || Self.isRiskControlSigningError(error)
    }
    nonisolated func shouldRetryWBIAnonymously(after error: Error) -> Bool {
        guard let biliError = error as? BiliAPIError else { return false }
        switch biliError {
        case .emptyPlayURL, .unsupportedHardwarePlayback: return true
        case .api(let code, _) where code == -351: return true
        default: return false
        }
    }
    nonisolated func shouldTryExtendedPlayURLCodecFallback(after error: Error) -> Bool {
        if case .unsupportedHardwarePlayback = error as? BiliAPIError { return true }
        return false
    }
    // MARK: - Video Playback Core & App Endpoint Rescue
    func fetchPlayURL(bvid: String, cid: Int, qn: Int = 112, page: Int? = nil, preferredQuality: Int? = nil)
        async throws -> PlayURLData {
        let context = await playbackAPIRequestContext()
        let rawRequestedQuality = preferredQuality ?? context.effectivePreferredVideoQuality ?? qn
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: context.isLoggedIn,
            anonymous1080PEnabled: context.anonymous1080PEnabled)
        let key = PlayURLCacheKey(
            bvid: bvid, cid: cid, requestedQuality: requestedQuality, audioLanguage: "default", fnval: "4048",
            fnver: "0", platform: Self.playURLCachePlatform(
                context.playbackStreamSourcePreference.cachePlatform, requestedQuality: requestedQuality))
        let scope = PlayURLCacheLoginScope(isLoggedIn: context.isLoggedIn, userMID: context.currentUserMID,
            guestModeEnabled: context.guestModeEnabled, credentialVersion: context.playbackCredentialVersion,
            anonymous1080PEnabled: context.anonymous1080PEnabled)
        if let cached = await cachedPlayURL(for: key, scope: scope, requiredQuality: requestedQuality) {
            PlayerMetricsLog.logger.info(
                "playURLMemoryCacheHit bvid=\(bvid, privacy: .public) cid=\(cid, privacy: .public) qn=\(requestedQuality, privacy: .public)"
            )
            return await applyingConfiguredHistoryAccount(to: cached, playbackUserMID: context.currentUserMID)
        }
        let data = try await fetchPlayURLWithPendingRequest(
            cacheKey: key, scope: scope, bvid: bvid, cid: cid, requestedQuality: requestedQuality, source: "playURL",
            cachePlatform: context.playbackStreamSourcePreference.cachePlatform, isStartup: false
        ) { [self] in
            try await fetchPlayURLUncached(bvid: bvid, cid: cid, qn: qn, page: page, preferredQuality: preferredQuality)
        }
        return await applyingConfiguredHistoryAccount(to: data, playbackUserMID: context.currentUserMID)
    }
    func fetchPlayURLUncached(bvid: String, cid: Int, qn: Int = 112, page: Int? = nil, preferredQuality: Int? = nil)
        async throws -> PlayURLData {
        let requestStart = CACurrentMediaTime()
        let referer = "https://www.bilibili.com/video/\(bvid)"
        let snapshot = requestSnapshot(purpose: .playback)
        let anonymousCookieHeader = snapshot.anonymousCookieHeader
        let playCookieHeader = snapshot.cookieHeader
        let rawRequestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? qn
        let requestedQuality = Self.effectivePlaybackRequestedQuality(
            requestedQuality: rawRequestedQuality, isLoggedIn: snapshot.isLoggedIn,
            anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let primaryTryLook = Self.shouldUseTryLook(
            isLoggedIn: snapshot.isLoggedIn, anonymous1080PEnabled: snapshot.anonymous1080PEnabled)
        let anonymousTryLook = snapshot.anonymous1080PEnabled
        let streamSource = snapshot.playbackStreamSourcePreference
        let initialCodecPreference =
            PlayURLCodecPreference.primaryPlaybackOrder(requestedQuality: requestedQuality).first ?? .hevc
        let query = Self.playURLQuery(bvid: bvid, cid: cid, qn: requestedQuality, streamSource: streamSource,
            codecPreference: initialCodecPreference, tryLook: anonymousTryLook)
        var lastError: Error?
        var bestPlayableData: PlayURLData?
        logPlayURLStage("start", bvid: bvid, cid: cid, start: requestStart)
        let wbiStageStart = CACurrentMediaTime()
        do {
            let playable = try await runCachedPlayURLStage(
                "wbiPrimary", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-wbi-\(streamSource.cachePlatform)-tl\(primaryTryLook ? 1 : 0)",
                credentialVersion: snapshot.playbackCredentialVersion, start: wbiStageStart
            ) { [self] in
                let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                return try await fetchWBIPlayURLWithCodecFallbacks(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                    cookieHeader: playCookieHeader, stagePrefix: "wbiPrimary",
                    cookieModePrefix: "auth-wbi-\(streamSource.cachePlatform)-tl\(primaryTryLook ? 1 : 0)",
                    credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                    priority: URLSessionTask.highPriority, tryLook: primaryTryLook)
            }
            logPlayURLStage("wbiPrimary", bvid: bvid, cid: cid, start: wbiStageStart, data: playable)
            if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                logPlayURLStage("completeWBIPrimary", bvid: bvid, cid: cid, start: requestStart, data: playable)
                return playable
            }
            logPreferredQualityMiss(
                stage: "wbiPrimary", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: playable)
            bestPlayableData = playable
        } catch {
            if Self.isRiskControlSigningError(error), let refreshedKeys = try? await refreshPlaybackSigningKeys() {
                let refreshStageStart = CACurrentMediaTime()
                do {
                    let playable = try await runCachedPlayURLStage(
                        "wbiPrimaryRefreshed", bvid: bvid, cid: cid, qn: requestedQuality,
                        cookieMode: "auth-wbi-refreshed-\(streamSource.cachePlatform)-tl\(primaryTryLook ? 1 : 0)",
                        credentialVersion: snapshot.playbackCredentialVersion, start: refreshStageStart
                    ) { [self] in
                        try await fetchWBIPlayURLWithCodecFallbacks(
                            bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: refreshedKeys,
                            referer: referer, cookieHeader: playCookieHeader, stagePrefix: "wbiPrimaryRefreshed",
                            cookieModePrefix: "auth-wbi-refreshed-\(streamSource.cachePlatform)-tl\(primaryTryLook ? 1 : 0)",
                            credentialVersion: snapshot.playbackCredentialVersion, streamSource: streamSource,
                            priority: URLSessionTask.highPriority, tryLook: primaryTryLook)
                    }
                    logPlayURLStage("wbiPrimaryRefreshed", bvid: bvid, cid: cid, start: refreshStageStart, data: playable)
                    if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                        logPlayURLStage(
                            "completeWBIPrimaryRefreshed", bvid: bvid, cid: cid, start: requestStart, data: playable)
                        return playable
                    }
                    logPreferredQualityMiss(
                        stage: "wbiPrimaryRefreshed", bvid: bvid, cid: cid, requestedQuality: requestedQuality,
                        data: playable)
                    bestPlayableData = preferredPlayURLCandidate(
                        bestPlayableData, playable, requestedQuality: requestedQuality)
                } catch { lastError = error }
            } else {
                lastError = error
            }
        }
        if streamSource != .web {
            let webQualityProbeStart = CACurrentMediaTime()
            let webMode = "auth-wbi-webQualityProbe-\(PlaybackStreamSourcePreference.web.cachePlatform)-tl\(primaryTryLook ? 1 : 0)"
            do {
                let playable = try await runCachedPlayURLStage(
                    "wbiWebQualityProbe", bvid: bvid, cid: cid, qn: requestedQuality, cookieMode: webMode,
                    credentialVersion: snapshot.playbackCredentialVersion, start: webQualityProbeStart
                ) { [self] in
                    let keys = try await fetchWBIKeys(priority: URLSessionTask.highPriority)
                    return try await fetchWBIPlayURLWithCodecFallbacks(
                        bvid: bvid, cid: cid, requestedQuality: requestedQuality, keys: keys, referer: referer,
                        cookieHeader: playCookieHeader, stagePrefix: "wbiWebQualityProbe", cookieModePrefix: webMode,
                        credentialVersion: snapshot.playbackCredentialVersion, streamSource: .web,
                        priority: URLSessionTask.highPriority, tryLook: primaryTryLook)
                }
                logPlayURLStage("wbiWebQualityProbe", bvid: bvid, cid: cid, start: webQualityProbeStart, data: playable)
                if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                    logPlayURLStage(
                        "completeWBIWebQualityProbe", bvid: bvid, cid: cid, start: requestStart, data: playable)
                    return playable
                }
                logPreferredQualityMiss(stage: "wbiWebQualityProbe", bvid: bvid, cid: cid,
                    requestedQuality: requestedQuality, data: playable)
                bestPlayableData = preferredPlayURLCandidate(
                    bestPlayableData, playable, requestedQuality: requestedQuality)
            } catch { lastError = error }
        }
        let legacyStageStart = CACurrentMediaTime()
        do {
            let playable = try await runCachedPlayURLStage(
                "legacyPrimary", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-legacy-\(streamSource.cachePlatform)-tl\(primaryTryLook ? 1 : 0)",
                credentialVersion: snapshot.playbackCredentialVersion, start: legacyStageStart
            ) { [self] in
                try await fetchLegacyPlayURLWithCodecFallbacks(
                    bvid: bvid, cid: cid, requestedQuality: requestedQuality, referer: referer,
                    cookieHeader: playCookieHeader, streamSource: streamSource, priority: URLSessionTask.highPriority,
                    tryLook: primaryTryLook)
            }
            logPlayURLStage("legacyPrimary", bvid: bvid, cid: cid, start: legacyStageStart, data: playable)
            if shouldAcceptPlayURLData(playable, requestedQuality: requestedQuality) {
                logPlayURLStage("completeLegacyPrimary", bvid: bvid, cid: cid, start: requestStart, data: playable)
                return playable
            }
            logPreferredQualityMiss(
                stage: "legacyPrimary", bvid: bvid, cid: cid, requestedQuality: requestedQuality, data: playable)
            bestPlayableData = preferredPlayURLCandidate(bestPlayableData, playable, requestedQuality: requestedQuality)
        } catch { lastError = error }
        let metadataStageStart = CACurrentMediaTime()
        do {
            let metadata = try await runCachedPlayURLStage(
                "anonymousMetadata", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "anon-metadata-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: metadataStageStart
            ) { [self] in
                try await fetchAnonymousPlayURLMetadata(
                    bvid: bvid, cid: cid, referer: referer, query: query, streamSource: streamSource)
            }
            logPlayURLStage("anonymousMetadata", bvid: bvid, cid: cid, start: metadataStageStart, data: metadata)
            if !metadata.playVariants.isEmpty {
                let merged = bestPlayableData?.mergingPlayableStreams(from: metadata) ?? metadata
                if merged.highestPlayableQuality >= (bestPlayableData?.highestPlayableQuality ?? 0) {
                    bestPlayableData = merged
                }
            }
        } catch { lastError = error }
        let legacyAnonymousStageStart = CACurrentMediaTime()
        do {
            let playableFallback = try await runCachedPlayURLStage(
                "legacyAnonymousFallback", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "anon-legacy-\(streamSource.cachePlatform)-tl\(anonymousTryLook ? 1 : 0)",
                credentialVersion: snapshot.playbackCredentialVersion, start: legacyAnonymousStageStart
            ) { [self] in
                try await fetchLegacyPlayURLWithCodecFallbacks(bvid: bvid, cid: cid,
                    requestedQuality: requestedQuality, referer: referer, cookieHeader: anonymousCookieHeader,
                    streamSource: streamSource, priority: URLSessionTask.highPriority, tryLook: anonymousTryLook)
            }
            logPlayURLStage("legacyAnonymousFallback", bvid: bvid, cid: cid, start: legacyAnonymousStageStart,
                data: playableFallback)
            if let existing = bestPlayableData {
                let merged = existing.mergingPlayableStreams(from: playableFallback)
                if merged.highestPlayableQuality > existing.highestPlayableQuality
                    || playableFallback.durl?.isEmpty == false { bestPlayableData = merged }
            } else if playableFallback.highestPlayableQuality > 0 { bestPlayableData = playableFallback }
        } catch { lastError = error }
        let webpageStageStart = CACurrentMediaTime()
        do {
            let webpagePlayable = try await runCachedPlayURLStage(
                "webpagePlayInfo", bvid: bvid, cid: cid, qn: requestedQuality,
                cookieMode: "auth-webpage-\(streamSource.cachePlatform)",
                credentialVersion: snapshot.playbackCredentialVersion, start: webpageStageStart
            ) { [self] in
                try await fetchWebPagePlayInfo(bvid: bvid, page: page, referer: referer, cookieHeader: playCookieHeader)
            }
            logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: webpageStageStart, data: webpagePlayable)
            if let bestPlayableData {
                let merged = bestPlayableData.mergingPlayableStreams(from: webpagePlayable)
                logPlayURLStage("completeWebpageMerged", bvid: bvid, cid: cid, start: requestStart, data: merged)
                return merged
            }
            logPlayURLStage("completeWebpage", bvid: bvid, cid: cid, start: requestStart, data: webpagePlayable)
            return webpagePlayable
        } catch {
            if let bestPlayableData {
                logPlayURLStage("webpagePlayInfo", bvid: bvid, cid: cid, start: webpageStageStart, error: error)
                logPlayURLStage(
                    "completeBestFallback", bvid: bvid, cid: cid, start: requestStart, data: bestPlayableData)
                return bestPlayableData
            }
            logPlayURLStage("completeFailed", bvid: bvid, cid: cid, start: requestStart, error: lastError ?? error)
            throw lastError ?? error
        }
    }
    func appEndpointPlayURLRescue(bvid: String, cid: Int, requestedQuality: Int, raceStart: CFTimeInterval,
        lastError: Error?) async -> StartupPlayURLRaceResult? {
        let start = CACurrentMediaTime()
        let context = await playbackAPIRequestContext()
        guard !Task.isCancelled else { return nil }
        guard let accessKey = context.appAccessKey, !accessKey.isEmpty else {
            await recordStartupSchedulerMessage(
                "startupAppEndpointRescue skipped reason=noAccessKey bvid=\(bvid)", bvid: bvid)
            return nil
        }
        do {
            let data = try await fetchAppEndpointPlayURL(bvid: bvid, cid: cid, requestedQuality: requestedQuality,
                accessKey: accessKey, cookieHeader: context.cookieHeader)
            let hasPlayable =
                data.dash?.video?.contains(where: { $0.playURL(cdnPreference: .automatic) != nil }) == true
                ? data.dash?.bestAudioStream?.playURL(cdnPreference: .automatic) != nil : !(data.durl ?? []).isEmpty
            guard hasPlayable else { throw BiliAPIError.emptyPlayURL }
            await recordStartupSchedulerMessage(
                Self.appEndpointRescueMessage(
                    result: "success", requestedQuality: requestedQuality,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start), lastError: lastError,
                    data: data), bvid: bvid)
            logPlayURLStage("startupAppEndpointRescue", bvid: bvid, cid: cid, start: raceStart, data: data)
            return StartupPlayURLRaceResult(data: data, isVerifiedUnavailablePreferredFallback: false)
        } catch {
            await recordStartupSchedulerMessage(
                Self.appEndpointRescueMessage(
                    result: "failure", requestedQuality: requestedQuality,
                    elapsedMilliseconds: PlayerMetricsLog.elapsedMilliseconds(since: start), lastError: error,
                    data: nil), bvid: bvid)
            return nil
        }
    }
    func fetchAppEndpointPlayURL(bvid: String, cid: Int, requestedQuality: Int, accessKey: String,
        cookieHeader: String?) async throws -> PlayURLData {
        let profile = BiliAppSigner.Profile.androidLogin
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        let query = BiliAppSigner.sign(
            [
                "access_key": accessKey, idParam.key: idParam.value, "cid": String(cid), "fnval": "4048", "fnver": "0",
                "fourk": "1", "mobi_app": profile.mobiApp, "platform": profile.platform, "build": profile.build,
                "qn": String(requestedQuality), ], profile: profile)
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL, path: "/x/player/playurl", query: query, userAgent: profile.userAgent,
            cookieHeader: cookieHeader)
        try response.checkCode()
        guard let data = response.payload else { throw BiliAPIError.emptyPlayURL }
        return data
    }
    struct CastResolvedMedia: Equatable, Sendable {
        let url: URL
        let backupURLs: [URL]
        let title: String
        let mimeType: String
        let headers: [String: String]
        let requiresHeaderProxyByDefault: Bool
        let isLive: Bool
        let qualityTitle: String?
        let actualQuality: Int?
        let availableQualities: [CastQualityOption]

        var actualQualityDescription: String? { qualityTitle }

        init(
            url: URL,
            backupURLs: [URL],
            title: String,
            mimeType: String,
            headers: [String: String],
            requiresHeaderProxyByDefault: Bool,
            isLive: Bool,
            qualityTitle: String?,
            actualQuality: Int? = nil,
            availableQualities: [CastQualityOption] = []
        ) {
            self.url = url
            self.backupURLs = backupURLs
            self.title = title
            self.mimeType = mimeType
            self.headers = headers
            self.requiresHeaderProxyByDefault = requiresHeaderProxyByDefault
            self.isLive = isLive
            self.qualityTitle = qualityTitle
            self.actualQuality = actualQuality
            self.availableQualities = availableQualities
        }
    }
    func fetchCastPlayURL(
        bvid: String,
        aid: Int?,
        cid: Int,
        pgcEpisodeID: Int?,
        title: String,
        preferredQuality: Int?,
        cdnPreference: PlaybackCDNPreference
    ) async throws -> CastResolvedMedia {
        let snapshot = requestSnapshot(purpose: .playback)
        let requestedQuality = preferredQuality ?? snapshot.effectivePreferredVideoQuality ?? 80
        let referer: String = if !bvid.isEmpty {
            "https://www.bilibili.com/video/\(bvid)"
        } else if let aid, aid > 0 {
            "https://www.bilibili.com/video/av\(aid)"
        } else {
            "https://www.bilibili.com"
        }
        let webHeaders = [
            "Referer": referer,
            "User-Agent": userAgent(for: .web),
        ]
        // 1. Primary: Bilibili TV projection playurl (/x/tv/playurl, is_proj=1), matching PiliPlus.
        if let objectID = pgcEpisodeID ?? aid ?? BiliVideoID.bvToAV(bvid), objectID > 0 {
            let profile = BiliAppSigner.Profile.androidLogin
            var rawParams: [String: String] = [
                "actionKey": "appkey",
                "cid": String(cid),
                "fourk": "1",
                "is_proj": "1",
                "object_id": String(objectID),
                "mobi_app": "android",
                "platform": "android",
                "playurl_type": pgcEpisodeID != nil ? "2" : "1",
                "protocol": "0",
                "qn": String(requestedQuality),
            ]
            if let accessKey = snapshot.appAccessKey, !accessKey.isEmpty {
                rawParams["access_key"] = accessKey
                rawParams["mobile_access_key"] = accessKey
            }
            let signedQuery = BiliAppSigner.sign(rawParams, profile: profile)
            if let response: BiliResponse<PlayURLData> = try? await get(
                base: baseURL,
                path: "/x/tv/playurl",
                query: signedQuery,
                userAgent: profile.userAgent,
                cookieHeader: snapshot.cookieHeader,
                cachePolicy: .reloadIgnoringLocalCacheData
            ),
               response.code == 0,
               let data = response.payload,
               let firstSegment = data.durl?.first,
               let resolvedURLs = Self.resolvedCastURLs(from: firstSegment, cdnPreference: cdnPreference)
            {
                let actualQuality = data.quality ?? requestedQuality
                let qualityTitle = Self.castQualityTitle(for: actualQuality, data: data)
                let availableQualities = CastQualityOption.vodOptions(
                    from: data,
                    fallbackQuality: actualQuality,
                    fallbackTitle: qualityTitle
                )
                return CastResolvedMedia(
                    url: resolvedURLs.primary,
                    backupURLs: resolvedURLs.backups,
                    title: title,
                    mimeType: "video/mp4",
                    headers: webHeaders,
                    requiresHeaderProxyByDefault: false,
                    isLive: false,
                    qualityTitle: qualityTitle,
                    actualQuality: actualQuality,
                    availableQualities: availableQualities
                )
            }
        }
        // 2. Fallback: Web WBI single-stream MP4 (fnval=1) with optional LAN proxy for Referer header.
        let idParam = BiliVideoID.playURLIdentifierQueryItem(for: bvid)
        let rawQuery: [String: String] = [
            idParam.key: idParam.value,
            "cid": String(cid),
            "qn": String(requestedQuality),
            "fnval": "1",
            "fnver": "0",
            "fourk": "1",
            "platform": "html5",
            "high_quality": "1",
        ]
        let signedQuery: [String: String]
        let path: String
        if let keys = try? await fetchWBIKeys() {
            signedQuery = WBISigner.sign(rawQuery, keys: keys)
            path = "/x/player/wbi/playurl"
        } else {
            signedQuery = rawQuery
            path = "/x/player/playurl"
        }
        let response: BiliResponse<PlayURLData> = try await get(
            base: baseURL,
            path: path,
            query: signedQuery,
            referer: referer,
            userAgent: userAgent(for: .web),
            cookieHeader: snapshot.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        try response.checkCode()
        guard let data = response.payload,
              let firstSegment = data.durl?.first,
              let resolvedURLs = Self.resolvedCastURLs(from: firstSegment, cdnPreference: cdnPreference)
        else {
            throw BiliAPIError.emptyPlayURL
        }
        let actualQuality = data.quality ?? requestedQuality
        let qualityTitle = Self.castQualityTitle(for: actualQuality, data: data)
        let availableQualities = CastQualityOption.vodOptions(
            from: data,
            fallbackQuality: actualQuality,
            fallbackTitle: qualityTitle
        )
        return CastResolvedMedia(
            url: resolvedURLs.primary,
            backupURLs: resolvedURLs.backups,
            title: title,
            mimeType: "video/mp4",
            headers: webHeaders,
            requiresHeaderProxyByDefault: true,
            isLive: false,
            qualityTitle: qualityTitle,
            actualQuality: actualQuality,
            availableQualities: availableQualities
        )
    }
    private nonisolated static func resolvedCastURLs(
        from segment: PlayDURL,
        cdnPreference: PlaybackCDNPreference
    ) -> (primary: URL, backups: [URL])? {
        let primaryCandidate = URL(string: segment.url)
        let backupCandidates = segment.backupURL?.compactMap(URL.init(string:)) ?? []
        let resolved = cdnPreference.preferredURLs(primary: primaryCandidate, backups: backupCandidates)
        guard let primary = resolved.primary ?? primaryCandidate ?? backupCandidates.first else { return nil }
        return (primary, resolved.backups.filter { $0 != primary })
    }
    nonisolated static func castQualityTitle(for quality: Int, data: PlayURLData) -> String? {
        if let qualities = data.acceptQuality, let descriptions = data.acceptDescription,
           let index = qualities.firstIndex(of: quality), descriptions.indices.contains(index)
        {
            let cleaned = descriptions[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        if let matched = data.supportFormats?.first(where: { $0.quality == quality })?.title {
            return matched
        }
        return quality > 0 ? CastQualityOption.defaultVODTitle(for: quality) : nil
    }
    private nonisolated static func appEndpointRescueMessage(
        result: String, requestedQuality: Int, elapsedMilliseconds: Double?, lastError: Error?, data: PlayURLData?
    ) -> String {
        var parts = ["startupAppEndpointRescue", "result=\(result)", "target=\(requestedQuality)"]
        if let elapsedMilliseconds { parts.append("elapsed=\(Int(elapsedMilliseconds.rounded()))ms") }
        if let data {
            parts.append("qualities=\(data.advertisedQualities.sorted().map(String.init).joined(separator: ","))")
        }
        if let lastError { parts.append("priorError=\(String(describing: lastError).prefix(160))") }
        return parts.joined(separator: " ")
    }
}
