import Darwin
import Foundation

nonisolated enum PlaybackCDNProbeDepth: String, Codable, Equatable, Sendable {
    case latencyOnly, adaptiveThroughput, fullThroughput
}

nonisolated enum PlaybackCDNProbeScope: String, CaseIterable, Identifiable, Sendable {
    case domestic, all
    var id: String { rawValue }
    var title: String { self == .domestic ? "仅测国内主流" : "全部线路" }
    var candidates: [PlaybackCDNPreference] {
        self == .domestic ? PlaybackCDNPreference.domesticProbeCandidates : PlaybackCDNPreference.manualProbeCandidates
    }
}

nonisolated enum PlaybackCDNProbeMode: String, Codable, Equatable, Sendable {
    case realPlaybackURL, bareHostFallback
    var title: String { self == .realPlaybackURL ? "真实播放 URL" : "Host 裸探测" }
}

nonisolated struct PlaybackCDNProbeResult: Identifiable, Codable, Equatable, Sendable {
    static let throttledThroughputThresholdKBps: Double = 512
    let preference: PlaybackCDNPreference
    let elapsedMilliseconds: Int?
    let didSucceed: Bool
    let errorDescription: String?
    let addressFamily: PlaybackNetworkAddressFamily?
    let probeMode: PlaybackCDNProbeMode
    let httpStatusCode: Int?
    let hostWasRewritten, isWeakReference, isCandidateCompatible: Bool
    let probedHost, probePathDescription: String?
    let measuredBytes: Int?
    let downloadKilobytesPerSecond: Double?
    private enum CodingKeys: String, CodingKey {
        case preference, elapsedMilliseconds, didSucceed, errorDescription, addressFamily, probeMode, httpStatusCode
        case hostWasRewritten, isWeakReference, isCandidateCompatible, probedHost, probePathDescription, measuredBytes
        case downloadKilobytesPerSecond
    }
    init(preference: PlaybackCDNPreference, elapsedMilliseconds: Int?, didSucceed: Bool, errorDescription: String?,
        addressFamily: PlaybackNetworkAddressFamily? = nil, probeMode: PlaybackCDNProbeMode = .bareHostFallback,
        httpStatusCode: Int? = nil, hostWasRewritten: Bool = false, isWeakReference: Bool = false,
        isCandidateCompatible: Bool = true, probedHost: String? = nil, probePathDescription: String? = nil,
        measuredBytes: Int? = nil, downloadKilobytesPerSecond: Double? = nil) {
        self.preference = preference
        self.elapsedMilliseconds = elapsedMilliseconds
        self.didSucceed = didSucceed
        self.errorDescription = errorDescription
        self.addressFamily = addressFamily
        self.probeMode = probeMode
        self.httpStatusCode = httpStatusCode
        self.hostWasRewritten = hostWasRewritten
        self.isWeakReference = isWeakReference
        self.isCandidateCompatible = isCandidateCompatible
        self.probedHost = probedHost
        self.probePathDescription = probePathDescription
        self.measuredBytes = measuredBytes
        self.downloadKilobytesPerSecond = downloadKilobytesPerSecond
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preference = try c.req(.preference)
        elapsedMilliseconds = try c.opt(.elapsedMilliseconds)
        didSucceed = try c.req(.didSucceed)
        errorDescription = try c.opt(.errorDescription)
        addressFamily = try c.opt(.addressFamily)
        probeMode = try c.opt(.probeMode) ?? .bareHostFallback
        httpStatusCode = try c.opt(.httpStatusCode)
        hostWasRewritten = try c.opt(.hostWasRewritten) ?? false
        isWeakReference = try c.opt(.isWeakReference) ?? false
        isCandidateCompatible = try c.opt(.isCandidateCompatible) ?? true
        probedHost = try c.opt(.probedHost)
        probePathDescription = try c.opt(.probePathDescription)
        measuredBytes = try c.opt(.measuredBytes)
        downloadKilobytesPerSecond = try c.opt(.downloadKilobytesPerSecond)
    }
    var id: PlaybackCDNPreference { preference }
    var isActionableForPlaybackRecommendation: Bool { didSucceed && !isWeakReference && elapsedMilliseconds != nil }
    var isThrottledThroughput: Bool {
        downloadKilobytesPerSecond.map { $0 < Self.throttledThroughputThresholdKBps } ?? false
    }
    var formattedThroughput: String? {
        guard let kbps = downloadKilobytesPerSecond, kbps > 0 else { return nil }
        return kbps >= 1024 ? String(format: "%.1f MB/s", kbps / 1024.0) : "\(Int(kbps.rounded())) KB/s"
    }
    var formattedMetricsSummary: String {
        if didSucceed {
            switch (elapsedMilliseconds, formattedThroughput) {
            case (let elapsed?, let throughput?): return "\(elapsed) ms · \(throughput)"
            case (let elapsed?, nil): return "\(elapsed) ms"
            case (nil, let throughput?): return throughput
            case (nil, nil): return "可用"
            }
        }
        if !isCandidateCompatible { return preference.requiresIntactSignedHost ? "未下发签名" : "不可改写" }
        return elapsedMilliseconds.map { "失败 · \($0) ms" } ?? "失败"
    }
    var failureReason: String? { didSucceed ? nil : (errorDescription?.emptyToNil ?? "连接失败") }
    var userFacingStatus: String {
        if didSucceed {
            return probeMode == .realPlaybackURL ? (downloadKilobytesPerSecond != nil ? "真实流吞吐测速成功" : "真实播放 URL 探测成功")
                : "Host 可达（弱参考）"
        }
        if !isCandidateCompatible {
            return errorDescription
                ?? (preference.requiresIntactSignedHost ? "当前视频未下发 Akamai 签名地址" : "当前播放 URL 不能安全改写到该 CDN")
        }
        if probeMode == .bareHostFallback, let httpStatusCode, httpStatusCode == 403 || httpStatusCode == 959 {
            return "CDN 拒绝裸探测（弱参考）"
        }
        return failureReason ?? "连接失败"
    }
    var httpStatusTitle: String? { httpStatusCode.map { "HTTP \($0)" } }
}

nonisolated struct PlaybackCDNProbeSnapshot: Codable, Equatable, Sendable {
    static let defaultFreshnessInterval: TimeInterval = 24 * 60 * 60
    private static let minimumSwitchAdvantageMilliseconds = 80
    private static let minimumSwitchAdvantageRatio = 0.25
    let probedAt: Date
    let recommendedPreference: PlaybackCDNPreference?
    let results: [PlaybackCDNProbeResult]
    var actionableResults: [PlaybackCDNProbeResult] { results.filter(\.isActionableForPlaybackRecommendation) }
    var isWeakReferenceOnly: Bool { !results.isEmpty && results.allSatisfy(\.isWeakReference) }
    func result(for preference: PlaybackCDNPreference) -> PlaybackCDNProbeResult? {
        results.first { $0.preference == preference }
    }
    func isExpired(now: Date = Date(), freshnessInterval: TimeInterval = Self.defaultFreshnessInterval) -> Bool {
        now.timeIntervalSince(probedAt) >= freshnessInterval
    }
    func stabilizedRecommendation(previous: PlaybackCDNProbeSnapshot?, keepsCurrentRecommendation: Bool = true)
        -> PlaybackCDNProbeSnapshot {
        guard let previous,
            let currentPreference = previous.recommendedPreference ?? previous.actionableResults.first?.preference,
            previous.result(for: currentPreference)?.isActionableForPlaybackRecommendation == true
        else { return self }
        if !keepsCurrentRecommendation {
            return actionableResults.isEmpty ? preservingActionableResults(from: previous) : self
        }
        if actionableResults.isEmpty { return preservingActionableResults(from: previous) }
        guard let challengerPreference = recommendedPreference,
            let challengerResult = result(for: challengerPreference),
            challengerResult.isActionableForPlaybackRecommendation,
            let challengerElapsed = challengerResult.elapsedMilliseconds
        else { return preservingActionableResults(from: previous) }
        guard challengerPreference != currentPreference else { return self }
        guard let currentResult = result(for: currentPreference) else {
            return preservingActionableResults(from: previous)
        }
        guard currentResult.isActionableForPlaybackRecommendation,
            let currentElapsed = currentResult.elapsedMilliseconds
        else { return !currentResult.isCandidateCompatible ? preservingActionableResults(from: previous) : self }
        if currentResult.isThrottledThroughput, !challengerResult.isThrottledThroughput,
            (challengerResult.downloadKilobytesPerSecond ?? 0) >= 1_536 { return self }
        let requiredAdvantage = max(Self.minimumSwitchAdvantageMilliseconds,
            Int((Double(currentElapsed) * Self.minimumSwitchAdvantageRatio).rounded(.up)))
        guard currentElapsed - challengerElapsed >= requiredAdvantage else {
            return PlaybackCDNProbeSnapshot(
                probedAt: probedAt, recommendedPreference: currentPreference, results: results)
        }
        return self
    }
    private func preservingActionableResults(from previous: PlaybackCDNProbeSnapshot) -> PlaybackCDNProbeSnapshot {
        var mergedResults = results
        for previousResult in previous.actionableResults {
            if let index = mergedResults.firstIndex(where: { $0.preference == previousResult.preference }) {
                if !mergedResults[index].isActionableForPlaybackRecommendation { mergedResults[index] = previousResult }
            } else { mergedResults.append(previousResult) }
        }
        return PlaybackCDNProbeSnapshot(probedAt: probedAt,
            recommendedPreference: previous.recommendedPreference ?? previous.actionableResults.first?.preference,
            results: mergedResults)
    }
}

@MainActor final class PlaybackCDNProbeCoordinator {
    static let shared = PlaybackCDNProbeCoordinator()
    private var refreshTask: Task<PlaybackCDNProbeSnapshot?, Never>?
    private var refreshToken: UUID?
    private var refreshUsesPlaybackURLs = false
    private var lastPressureRefreshAt: Date?
    private let pressureRefreshInterval: TimeInterval = 10 * 60
    private let failedProbeRetryInterval: TimeInterval = 15 * 60
    private init() {}
    func refreshIfNeeded(libraryStore: LibraryStore) {
        guard refreshTask == nil, shouldRefresh(libraryStore: libraryStore) else { return }
        PlayerMetricsLog.signpostEvent(
            "PlaybackCDNRefresh", message: "trigger=adaptive preference=\(libraryStore.playbackCDNPreference.rawValue)")
        startRefresh(libraryStore: libraryStore)
    }
    func refreshOnAppActivationIfNeeded(libraryStore: LibraryStore) {
        guard libraryStore.playbackCDNProbeRefreshPolicy == .appLaunch else {
            refreshIfNeeded(libraryStore: libraryStore)
            return
        }
        refreshNow(libraryStore: libraryStore, trigger: "appActivation")
    }
    func refreshNow(libraryStore: LibraryStore, trigger: String = "manual") {
        guard refreshTask == nil, libraryStore.playbackCDNPreference == .automatic else { return }
        PlayerMetricsLog.signpostEvent("PlaybackCDNRefresh",
            message: "trigger=\(trigger) preference=\(libraryStore.playbackCDNPreference.rawValue)")
        startRefresh(libraryStore: libraryStore)
    }
    func refreshForPlaybackPressure(libraryStore: LibraryStore) {
        guard refreshTask == nil, libraryStore.playbackCDNPreference == .automatic else { return }
        let now = Date()
        if let lastPressureRefreshAt, now.timeIntervalSince(lastPressureRefreshAt) < pressureRefreshInterval { return }
        lastPressureRefreshAt = now
        PlayerMetricsLog.signpostEvent(
            "PlaybackCDNRefresh", message: "trigger=pressure preference=\(libraryStore.playbackCDNPreference.rawValue)")
        startRefresh(libraryStore: libraryStore)
    }
    func refreshAfterSuccessfulPlaybackIfNeeded(libraryStore: LibraryStore, playbackURLs: [URL]) {
        let playbackURLs = playbackURLs.removingDuplicates()
        guard libraryStore.playbackCDNPreference == .automatic, !playbackURLs.isEmpty else { return }
        let snapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext
        let hasVerified = snapshot?.actionableResults.isEmpty == false
        let sticky = snapshot?.recommendedPreference
        let isStickyAvoided = sticky != nil && sticky != libraryStore.automaticPlaybackCDNRecommendation
        guard !hasVerified || isStickyAvoided || shouldRefresh(libraryStore: libraryStore) else { return }
        if refreshTask != nil {
            guard !refreshUsesPlaybackURLs else { return }
            refreshTask?.cancel()
            refreshTask = nil
            refreshToken = nil
        }
        PlayerMetricsLog.signpostEvent(
            "PlaybackCDNRefresh", message: "trigger=postFirstFrame mode=realURL urls=\(playbackURLs.count)")
        startRefresh(libraryStore: libraryStore, playbackURLs: playbackURLs)
    }
    private func shouldRefresh(libraryStore: LibraryStore) -> Bool {
        guard libraryStore.playbackCDNPreference == .automatic else { return false }
        guard let snapshot = libraryStore.playbackCDNProbeSnapshotForCurrentContext else { return true }
        return snapshot.isExpired(freshnessInterval: libraryStore.playbackCDNProbeRefreshInterval)
            || (snapshot.recommendedPreference == nil
                && snapshot.isExpired(freshnessInterval: failedProbeRetryInterval))
    }
    private func startRefresh(libraryStore: LibraryStore, playbackURLs: [URL] = []) {
        let token = UUID()
        refreshToken = token
        refreshUsesPlaybackURLs = !playbackURLs.isEmpty
        let mode = playbackURLs.isEmpty ? "host" : "realURL"
        let runKey = libraryStore.playbackCDNProbeRunKey
        let addressFamilyPreference = libraryStore.playbackNetworkAddressFamilyPreference
        refreshTask = Task(priority: .utility) { [weak self, weak libraryStore] in
            defer {
                if let self, self.refreshToken == token {
                    self.refreshTask = nil
                    self.refreshToken = nil
                    self.refreshUsesPlaybackURLs = false
                }
            }
            guard let libraryStore, !Task.isCancelled, runKey == libraryStore.playbackCDNProbeRunKey else { return nil }
            let signpostState = PlayerMetricsLog.beginSignpostedInterval(
                "PlaybackCDNRefresh",
                message: "mode=\(mode) preference=\(libraryStore.playbackCDNPreference.rawValue)")
            var signpostMessage = "mode=\(mode) loading"
            defer {
                PlayerMetricsLog.endSignpostedInterval("PlaybackCDNRefresh", signpostState, message: signpostMessage)
            }
            let snapshot = await PlaybackCDNProbeService.recommendedSnapshot(
                addressFamilyPreference: addressFamilyPreference, playbackURLs: playbackURLs)
            guard self?.refreshToken == token, !Task.isCancelled, runKey == libraryStore.playbackCDNProbeRunKey else {
                signpostMessage = "mode=\(mode) discarded"
                return nil
            }
            libraryStore.setPlaybackCDNProbeSnapshot(snapshot)
            signpostMessage = "mode=\(mode) result=\(snapshot.recommendedPreference?.rawValue ?? "-")"
            return snapshot
        }
    }
}

nonisolated enum PlaybackCDNProbeService {
    private static let probePath = "/upgcxcode/00/00/1/1.m4s"
    private static let timeout: TimeInterval = 2.2
    private static let throughputTimeout: TimeInterval = 3.8
    private static let acceptedSmallBodyLimit = 16 * 1024
    private static let latencyProbeMaxConcurrency = 5
    private static let throughputProbeMaxConcurrency = 4
    private static let adaptiveThroughputCandidateLimit = 3
    private static let adaptiveThroughputByteLength = 256 * 1024
    private static let manualThroughputWiFiByteLength = 512 * 1024
    private static let manualThroughputCellularByteLength = 256 * 1024
    private static let minimumBytesForThroughputEstimate = 8 * 1024
    static func probeAll(addressFamilyPreference: PlaybackNetworkAddressFamilyPreference = .automatic,
        playbackURLs: [URL] = [], scope: PlaybackCDNProbeScope = .all,
        depth: PlaybackCDNProbeDepth = .adaptiveThroughput,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil) async -> [PlaybackCDNProbeResult] {
        let candidates = scope.candidates
        let hasRealPlaybackURLs = !playbackURLs.isEmpty
        switch depth {
        case .latencyOnly, .adaptiveThroughput:
            let rankedStage1 = sortedResults(
                await runBoundedProbes(
                    candidates: candidates, maxConcurrency: latencyProbeMaxConcurrency,
                    operation: {
                        await probe($0, addressFamilyPreference: addressFamilyPreference, playbackURLs: playbackURLs,
                            rangeByteLength: 1, timeout: timeout)
                    }, onProgress: onProgress))
            guard depth == .adaptiveThroughput, hasRealPlaybackURLs, !Task.isCancelled else { return rankedStage1 }
            let topCandidates = Array(
                rankedStage1.filter(\.isActionableForPlaybackRecommendation).prefix(adaptiveThroughputCandidateLimit))
            guard !topCandidates.isEmpty else { return rankedStage1 }
            let stage1ByPreference = Dictionary(uniqueKeysWithValues: topCandidates.map { ($0.preference, $0) })
            let throughputResults = await runBoundedProbes(
                candidates: topCandidates.map(\.preference),
                maxConcurrency: min(adaptiveThroughputCandidateLimit, throughputProbeMaxConcurrency),
                operation: { candidate in
                    let measured = await probe(
                        candidate, addressFamilyPreference: addressFamilyPreference, playbackURLs: playbackURLs,
                        rangeByteLength: adaptiveThroughputByteLength, timeout: throughputTimeout)
                    guard measured.didSucceed, let stage1 = stage1ByPreference[candidate] else { return measured }
                    return PlaybackCDNProbeResult(preference: measured.preference,
                        elapsedMilliseconds: stage1.elapsedMilliseconds ?? measured.elapsedMilliseconds,
                        didSucceed: true, errorDescription: nil, addressFamily: measured.addressFamily,
                        probeMode: measured.probeMode, httpStatusCode: measured.httpStatusCode,
                        hostWasRewritten: measured.hostWasRewritten, isWeakReference: measured.isWeakReference,
                        isCandidateCompatible: measured.isCandidateCompatible, probedHost: measured.probedHost,
                        probePathDescription: measured.probePathDescription, measuredBytes: measured.measuredBytes,
                        downloadKilobytesPerSecond: measured.downloadKilobytesPerSecond)
                }, onProgress: onProgress)
            return mergedResults(rankedStage1, updates: throughputResults)
        case .fullThroughput:
            let chunkBytes = hasRealPlaybackURLs ? (PlaybackEnvironment.current.shouldPreferConservativePlayback
                    ? manualThroughputCellularByteLength : manualThroughputWiFiByteLength) : 1
            return sortedResults(
                await runBoundedProbes(
                    candidates: candidates,
                    maxConcurrency: hasRealPlaybackURLs ? throughputProbeMaxConcurrency : latencyProbeMaxConcurrency,
                    operation: {
                        await probe($0, addressFamilyPreference: addressFamilyPreference, playbackURLs: playbackURLs,
                            rangeByteLength: chunkBytes, timeout: hasRealPlaybackURLs ? throughputTimeout : timeout)
                    }, onProgress: onProgress))
        }
    }
    static func recommendedPreference(
        addressFamilyPreference: PlaybackNetworkAddressFamilyPreference = .automatic, playbackURLs: [URL] = [],
        scope: PlaybackCDNProbeScope = .all, depth: PlaybackCDNProbeDepth = .adaptiveThroughput,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil
    ) async -> (preference: PlaybackCDNPreference?, results: [PlaybackCDNProbeResult]) {
        let results = await probeAll(addressFamilyPreference: addressFamilyPreference, playbackURLs: playbackURLs,
            scope: scope, depth: depth, onProgress: onProgress)
        return (results.first(where: \.isActionableForPlaybackRecommendation)?.preference, results)
    }
    static func recommendedSnapshot(addressFamilyPreference: PlaybackNetworkAddressFamilyPreference = .automatic,
        playbackURLs: [URL] = [], scope: PlaybackCDNProbeScope = .all,
        depth: PlaybackCDNProbeDepth = .adaptiveThroughput,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil) async -> PlaybackCDNProbeSnapshot {
        let r = await recommendedPreference(addressFamilyPreference: addressFamilyPreference,
            playbackURLs: playbackURLs, scope: scope, depth: depth, onProgress: onProgress)
        return PlaybackCDNProbeSnapshot(probedAt: Date(), recommendedPreference: r.preference, results: r.results)
    }
    static func mergedResults(_ existing: [PlaybackCDNProbeResult], updates: some Sequence<PlaybackCDNProbeResult>)
        -> [PlaybackCDNProbeResult]
    {
        var byPreference = [PlaybackCDNPreference: PlaybackCDNProbeResult]()
        for result in existing { byPreference[result.preference] = result }
        for result in updates { byPreference[result.preference] = result }
        return sortedResults(Array(byPreference.values))
    }

    static func sortedResults(_ results: [PlaybackCDNProbeResult]) -> [PlaybackCDNProbeResult] {
        func score(_ r: PlaybackCDNProbeResult) -> Double? {
            guard let elapsed = r.elapsedMilliseconds else { return nil }
            // Use one scale for latency-only and throughput probes. Pairwise tolerances
            // can produce cycles, so quantize each score independently.
            let kbps = r.downloadKilobytesPerSecond ?? 0
            return (Double(elapsed) - min(kbps / 64.0, 200.0)).rounded()
        }
        return results.sorted { lhs, rhs in
            if lhs.isActionableForPlaybackRecommendation != rhs.isActionableForPlaybackRecommendation {
                return lhs.isActionableForPlaybackRecommendation
            }
            if lhs.didSucceed != rhs.didSucceed { return lhs.didSucceed }
            if lhs.isActionableForPlaybackRecommendation && rhs.isActionableForPlaybackRecommendation {
                if lhs.isThrottledThroughput != rhs.isThrottledThroughput { return !lhs.isThrottledThroughput }
                if let ls = score(lhs), let rs = score(rhs), ls != rs { return ls < rs }
            }
            switch (lhs.elapsedMilliseconds, rhs.elapsedMilliseconds) {
            case (let left?, let right?):
                if left != right { return left < right }
                return lhs.preference.rawValue < rhs.preference.rawValue
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return lhs.preference.title < rhs.preference.title
            }
        }
    }
    static func runBoundedProbes(candidates: [PlaybackCDNPreference], maxConcurrency: Int,
        operation: @escaping @Sendable (PlaybackCDNPreference) async -> PlaybackCDNProbeResult,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil) async -> [PlaybackCDNProbeResult] {
        guard !Task.isCancelled, !candidates.isEmpty else { return [] }
        let limit = max(1, min(maxConcurrency, candidates.count))
        return await withTaskGroup(of: PlaybackCDNProbeResult.self) { group in
            var nextIndex = 0
            while nextIndex < limit {
                let candidate = candidates[nextIndex]
                nextIndex += 1
                _ = group.addTaskUnlessCancelled(priority: .utility) { await operation(candidate) }
            }
            var results = [PlaybackCDNProbeResult]()
            results.reserveCapacity(candidates.count)
            for await result in group {
                guard !Task.isCancelled else { break }
                results.append(result)
                if let onProgress { await onProgress(result) }
                if !Task.isCancelled, nextIndex < candidates.count {
                    let candidate = candidates[nextIndex]
                    nextIndex += 1
                    _ = group.addTaskUnlessCancelled(priority: .utility) { await operation(candidate) }
                }
            }
            return results
        }
    }
    private static func probe(_ preference: PlaybackCDNPreference,
        addressFamilyPreference: PlaybackNetworkAddressFamilyPreference, playbackURLs: [URL], rangeByteLength: Int = 1,
        timeout: TimeInterval = 2.2) async -> PlaybackCDNProbeResult {
        guard let host = preference.host else {
            return PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: nil, didSucceed: false,
                errorDescription: "没有可测速 Host", probeMode: .bareHostFallback)
        }
        let defaultMode: PlaybackCDNProbeMode = playbackURLs.isEmpty ? .bareHostFallback : .realPlaybackURL
        if let requiredFamily = addressFamilyPreference.requiredFamily {
            do {
                guard try await resolvedAddressFamilies(for: host).contains(requiredFamily) else {
                    return PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: nil, didSucceed: false,
                        errorDescription: "未解析到 \(requiredFamily.title) 地址", addressFamily: nil,
                        probeMode: defaultMode, probedHost: host)
                }
            } catch {
                let reason =
                    (error as? DNSResolutionError)?.reasonDescription ?? "DNS 解析失败：\(error.localizedDescription)"
                return PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: nil, didSucceed: false,
                    errorDescription: reason, addressFamily: nil, probeMode: defaultMode, probedHost: host)
            }
        }
        guard let target = probeTarget(preference: preference, host: host, playbackURLs: playbackURLs) else {
            let reason = playbackURLs.isEmpty ? "没有可测速 Host"
                : (preference.requiresIntactSignedHost ? "当前视频未下发 Akamai 签名地址" : "当前播放 URL 不能安全改写到该 CDN")
            return PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: nil, didSucceed: false,
                errorDescription: reason, addressFamily: addressFamilyPreference.requiredFamily,
                probeMode: defaultMode, isCandidateCompatible: playbackURLs.isEmpty, probedHost: host)
        }
        let effectiveRangeBytes = target.mode == .realPlaybackURL ? max(1, rangeByteLength) : 1
        let url = target.url
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeout
        request.networkServiceType = .responsiveData
        request.setValue("bytes=0-\(effectiveRangeBytes - 1)", forHTTPHeaderField: "Range")
        request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        request.setValue(BiliURLSessionFactory.mobileUserAgent, forHTTPHeaderField: "User-Agent")
        let start = Date()
        do {
            let (data, response) = try await BiliNetworkRetry.data(
                sessionProvider: { BiliPlaybackNetworkSessionPool.shared.playbackProbeSessionLease() },
                request: request, policy: .playbackProbe)
            let elapsedSeconds = Date().timeIntervalSince(start)
            let elapsed = Int(elapsedSeconds * 1000)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let didSucceed = statusCode == 206
                || (statusCode == 200 && data.count <= max(acceptedSmallBodyLimit, effectiveRangeBytes * 2))
                || (target.mode == .realPlaybackURL && (300..<400).contains(statusCode))
            let throughputKBps = (didSucceed && target.mode == .realPlaybackURL
                    && effectiveRangeBytes >= minimumBytesForThroughputEstimate
                    && data.count >= minimumBytesForThroughputEstimate)
                ? (Double(data.count) / 1024.0) / max(elapsedSeconds, 0.005) : nil
            return PlaybackCDNProbeResult(preference: preference, elapsedMilliseconds: elapsed, didSucceed: didSucceed,
                errorDescription: didSucceed ? nil : httpFailureDescription(statusCode: statusCode, mode: target.mode),
                addressFamily: addressFamilyPreference.requiredFamily, probeMode: target.mode,
                httpStatusCode: statusCode, hostWasRewritten: target.hostWasRewritten,
                isWeakReference: target.isWeakReference, probedHost: url.host,
                probePathDescription: pathDescription(for: url), measuredBytes: didSucceed ? data.count : nil,
                downloadKilobytesPerSecond: throughputKBps)
        } catch {
            return PlaybackCDNProbeResult(
                preference: preference, elapsedMilliseconds: Int(Date().timeIntervalSince(start) * 1000),
                didSucceed: false, errorDescription: networkFailureDescription(error),
                addressFamily: addressFamilyPreference.requiredFamily, probeMode: target.mode,
                hostWasRewritten: target.hostWasRewritten, isWeakReference: target.isWeakReference,
                probedHost: url.host, probePathDescription: pathDescription(for: url))
        }
    }
    private struct ProbeTarget: Sendable {
        let url: URL
        let mode: PlaybackCDNProbeMode
        let hostWasRewritten, isWeakReference: Bool
    }
    private static func probeTarget(preference: PlaybackCDNPreference, host: String, playbackURLs: [URL])
        -> ProbeTarget? {
        let playbackURLs = playbackURLs.removingDuplicates()
        if !playbackURLs.isEmpty {
            if let url = playbackURLs.first(where: { $0.host?.localizedCaseInsensitiveCompare(host) == .orderedSame }) {
                return ProbeTarget(url: url, mode: .realPlaybackURL, hostWasRewritten: false, isWeakReference: false)
            }
            if preference.requiresIntactSignedHost { return nil }
            let rewritten = preference.preferredURLs(
                primary: playbackURLs.first, backups: Array(playbackURLs.dropFirst()))
            let candidates = ([rewritten.primary].compactMap { $0 } + rewritten.backups).removingDuplicates()
            if let url = candidates.first(where: {
                $0.host?.localizedCaseInsensitiveCompare(host) == .orderedSame && !playbackURLs.contains($0)
            }) {
                return ProbeTarget(url: url, mode: .realPlaybackURL, hostWasRewritten: true, isWeakReference: false)
            }
            return nil
        }
        return URL(string: "https://\(host)\(probePath)").map {
            ProbeTarget(url: $0, mode: .bareHostFallback, hostWasRewritten: false, isWeakReference: true)
        }
    }
    private static func httpFailureDescription(statusCode: Int, mode: PlaybackCDNProbeMode) -> String {
        switch statusCode {
        case 0: return "未收到 HTTP 响应"
        case 400: return "请求参数异常（HTTP 400）"
        case 401: return "需要鉴权（HTTP 401）"
        case 403: return mode == .bareHostFallback ? "CDN 拒绝裸探测，仅代表 Host 可达性弱参考（HTTP 403）" : "播放地址被拒绝（HTTP 403）"
        case 404: return "探测资源不存在（HTTP 404）"
        case 408: return "CDN 响应超时（HTTP 408）"
        case 429: return "请求过于频繁（HTTP 429）"
        case 500...599: return "CDN 服务异常（HTTP \(statusCode)）"
        case 959: return mode == .bareHostFallback ? "CDN 拒绝裸探测，仅代表 Host 可达性弱参考（HTTP 959）" : "CDN 拒绝当前播放请求（HTTP 959）"
        default: return "HTTP 状态异常（\(statusCode)）"
        }
    }
    private static func networkFailureDescription(_ error: Error) -> String {
        if error is CancellationError { return "测速已取消" }
        guard let urlError = error as? URLError else { return "连接失败：\(error.localizedDescription)" }
        switch urlError.code {
        case .timedOut: return "连接超时"
        case .cannotFindHost, .dnsLookupFailed: return "DNS 解析失败"
        case .cannotConnectToHost: return "无法连接到 CDN Host"
        case .networkConnectionLost: return "连接中断"
        case .notConnectedToInternet: return "当前网络不可用"
        case .cannotLoadFromNetwork: return "系统禁止从网络加载"
        case .secureConnectionFailed: return "TLS 握手失败"
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
            .serverCertificateHasUnknownRoot:
            return "证书校验失败"
        case .appTransportSecurityRequiresSecureConnection: return "ATS 安全策略拦截"
        case .badServerResponse: return "服务器响应异常"
        case .resourceUnavailable: return "资源不可用"
        case .cancelled: return "测速被取消"
        default: return "连接失败（\(urlError.code.rawValue)）"
        }
    }
    private static func pathDescription(for url: URL) -> String {
        let path = url.path.lowercased()
        if path.contains("/upgcxcode/") { return "upgcxcode 媒体片段" }
        if URL.isMCDNResourcePath(path) { return "MCDN resource" }
        return url.pathExtension.isEmpty ? "媒体路径" : "\(url.pathExtension.lowercased()) 媒体路径"
    }
    private static func resolvedAddressFamilies(for host: String) async throws -> Set<PlaybackNetworkAddressFamily> {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: 0, ai_protocol: 0, ai_addrlen: 0,
                    ai_canonname: nil, ai_addr: nil, ai_next: nil)
                var result: UnsafeMutablePointer<addrinfo>?
                let status = getaddrinfo(host, nil, &hints, &result)
                guard status == 0 else {
                    continuation.resume(throwing: DNSResolutionError(code: status))
                    return
                }
                defer { if let result { freeaddrinfo(result) } }
                var families = Set<PlaybackNetworkAddressFamily>()
                var pointer = result
                while let current = pointer {
                    if current.pointee.ai_family == AF_INET { families.insert(.ipv4) }
                    else if current.pointee.ai_family == AF_INET6 { families.insert(.ipv6) }
                    pointer = current.pointee.ai_next
                }
                continuation.resume(returning: families)
            }
        }
    }
}

private nonisolated struct DNSResolutionError: LocalizedError {
    let code: Int32
    var errorDescription: String? { String(cString: gai_strerror(code)) }
    var reasonDescription: String {
        switch code {
        case EAI_NONAME: "DNS 未找到主机"
        case EAI_AGAIN: "DNS 临时失败"
        case EAI_FAIL: "DNS 查询失败"
        default: "DNS 解析失败：\(errorDescription ?? "code \(code)")"
        }
    }
}

nonisolated struct PlaybackCDNProbeVideo: Equatable, Sendable {
    let bvid: String
    let cid: Int
}

nonisolated enum PlaybackCDNSettingsProbe {
    static let fallbackSampleVideo = PlaybackCDNProbeVideo(bvid: "BV1fK4y1t7hj", cid: 196_018_899)
    struct ResolvedProbeVideo: Equatable, Sendable {
        let video: PlaybackCDNProbeVideo
        let isFallbackSample: Bool
    }
    enum Failure: LocalizedError {
        case noPlayableURL
        var errorDescription: String? { "测速样本暂无可用播放地址，请稍后或播放其他视频后重试。" }
    }
    static func latestVideo(in progress: [StoredPlaybackProgress]) -> PlaybackCDNProbeVideo? {
        progress.sorted { $0.updatedAt > $1.updatedAt }.compactMap { item -> PlaybackCDNProbeVideo? in
            guard let bvid = item.bvid.trimmedNil, let cid = item.cid, cid > 0 else { return nil }
            return PlaybackCDNProbeVideo(bvid: bvid, cid: cid)
        }.first
    }
    static func resolveProbeVideo(in progress: [StoredPlaybackProgress]) -> ResolvedProbeVideo {
        latestVideo(in: progress).map { ResolvedProbeVideo(video: $0, isFallbackSample: false) }
            ?? ResolvedProbeVideo(video: fallbackSampleVideo, isFallbackSample: true)
    }
    static func playbackURLs(in data: PlayURLData) -> [URL] {
        var addresses = [String]()
        for stream in [data.dash?.video?.first, data.dash?.audio?.first].compactMap({ $0 }) {
            addresses += [stream.baseURL] + (stream.backupURL ?? [])
        }
        if let progressive = data.durl?.first { addresses += [progressive.url] + (progressive.backupURL ?? []) }
        var seen = Set<URL>()
        return addresses.compactMap(URL.init(string:)).filter {
            ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil && seen.insert($0).inserted
        }
    }
    static func run(video: PlaybackCDNProbeVideo, addressFamilyPreference: PlaybackNetworkAddressFamilyPreference,
        scope: PlaybackCDNProbeScope = .all, depth: PlaybackCDNProbeDepth = .fullThroughput,
        onProgress: (@Sendable (PlaybackCDNProbeResult) async -> Void)? = nil,
        fetchPlayURL: @Sendable (PlaybackCDNProbeVideo) async throws -> PlayURLData,
        probe: (@Sendable (PlaybackNetworkAddressFamilyPreference, [URL]) async -> PlaybackCDNProbeSnapshot)? = nil
    ) async throws -> PlaybackCDNProbeSnapshot {
        try Task.checkCancellation()
        let data = try await fetchPlayURL(video)
        try Task.checkCancellation()
        let urls = playbackURLs(in: data)
        guard !urls.isEmpty else { throw Failure.noPlayableURL }
        let snapshot =
            if let probe {
                await probe(addressFamilyPreference, urls)
            } else {
                await PlaybackCDNProbeService.recommendedSnapshot(
                    addressFamilyPreference: addressFamilyPreference, playbackURLs: urls, scope: scope, depth: depth,
                    onProgress: onProgress)
            }
        try Task.checkCancellation()
        return snapshot
    }
}
