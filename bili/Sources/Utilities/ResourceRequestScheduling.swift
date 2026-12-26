import CoreFoundation
import Foundation

actor BiliNetworkPreconnectCoordinator {
    static let shared = BiliNetworkPreconnectCoordinator()
    private let cooldown: TimeInterval
    private var lastPreconnectAtByOrigin: [String: TimeInterval] = [:]
    init(cooldown: TimeInterval = 45) { self.cooldown = cooldown }
    @discardableResult func preconnect(
        urls: [URL], using session: URLSession, assumesHTTP3: Bool = true, force: Bool = false
    ) async -> Int {
        let now = CFAbsoluteTimeGetCurrent()
        var targets: [URL] = []
        var seenOrigins = Set<String>()
        for url in urls {
            guard let host = url.host?.lowercased(), !host.isEmpty else { continue }
            let scheme = (url.scheme ?? "https").lowercased()
            let origin = "\(scheme)://\(host)"
            guard seenOrigins.insert(origin).inserted else { continue }
            if !force, let lastAt = lastPreconnectAtByOrigin[origin], now - lastAt < cooldown { continue }
            lastPreconnectAtByOrigin[origin] = now
            targets.append(url)
        }
        guard !targets.isEmpty else { return 0 }
        await withTaskGroup(of: Void.self) { group in
            for url in targets {
                group.addTask(priority: .utility) {
                    var request = URLRequest(url: url)
                    request.httpMethod = "HEAD"
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    request.timeoutInterval = 3.0
                    request.networkServiceType = .responsiveData
                    request.assumesHTTP3Capable = assumesHTTP3
                    _ = try? await session.data(for: request)
                }
            }
        }
        return targets.count
    }
    func reset() { lastPreconnectAtByOrigin.removeAll() }
}

actor ResourceRequestLimiter {
    static let shared = ResourceRequestLimiter()
    private let maxConcurrentDanmakuLoads = 3
    private var activeDanmakuLoads = 0
    private struct DanmakuWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var danmakuWaiters: [DanmakuWaiter] = []
    var danmakuLoadCounts: (active: Int, waiting: Int) { (activeDanmakuLoads, danmakuWaiters.count) }

    func runDanmaku<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            if activeDanmakuLoads < maxConcurrentDanmakuLoads {
                activeDanmakuLoads += 1
            } else {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    danmakuWaiters.append(DanmakuWaiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelDanmakuWaiter(id: id) }
        }
        defer { releaseDanmakuLoad() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func cancelDanmakuWaiter(id: UUID) {
        guard let index = danmakuWaiters.firstIndex(where: { $0.id == id }) else { return }
        danmakuWaiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func releaseDanmakuLoad() {
        if !danmakuWaiters.isEmpty {
            // Transfer the occupied slot before resuming the oldest waiter.
            danmakuWaiters.removeFirst().continuation.resume()
        } else {
            activeDanmakuLoads -= 1
        }
    }
}

nonisolated enum RelatedPlaybackPrefetchPolicy {
    static func candidateLimit(environment: PlaybackEnvironment, backgroundPreloadLimit: Int, isPlaying: Bool,
        isBuffering: Bool) -> Int {
        guard backgroundPreloadLimit >= 3, environment.networkClass == .wifi, !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained, isPlaying, !isBuffering
        else { return 0 }
        return min(2, max(1, backgroundPreloadLimit - 1))
    }
}

nonisolated enum ResourceLoadingExperiment {
    enum Feature: CaseIterable {
        case resumePacketWarmup
        var storageKey: String { "cc.bili.resourceLoading.resumePacketWarmupExperimentEnabled.v1" }
    }
    static let firstScreenPriorityWindow: TimeInterval = 0.95
    static let resumePacketWarmupAdditionalWait: TimeInterval = 0.10
    static func isFeatureEnabled(_ feature: Feature, in userDefaults: UserDefaults = .standard) -> Bool {
        userDefaults.object(forKey: feature.storageKey) as? Bool ?? true
    }
    static func resumeWarmupWait(normalBudget: TimeInterval, userDefaults: UserDefaults = .standard) -> TimeInterval {
        isFeatureEnabled(.resumePacketWarmup, in: userDefaults)
            ? normalBudget + resumePacketWarmupAdditionalWait : normalBudget
    }
}

nonisolated enum ResourceLoadingForegroundScope: String, Sendable {
    case home, dynamic
}

actor ResourceLoadingForegroundPriorityGate {
    static let shared = ResourceLoadingForegroundPriorityGate()
    private var foregroundUntilByScope: [ResourceLoadingForegroundScope: Date] = [:]
    func beginFirstScreenPriorityWindow(for scope: ResourceLoadingForegroundScope,
        duration: TimeInterval = ResourceLoadingExperiment.firstScreenPriorityWindow) {
        let deadline = Date().addingTimeInterval(max(duration, 0))
        if let existing = foregroundUntilByScope[scope], existing > deadline { return }
        foregroundUntilByScope[scope] = deadline
        ResourceLoadingDiagnostics.shared.record(.firstScreenWindow,
            durationMilliseconds: Int((max(duration, 0) * 1_000).rounded()), details: ["scope": scope.rawValue])
    }
    func backgroundDelayNanoseconds(for scope: ResourceLoadingForegroundScope) -> UInt64 {
        let now = Date()
        guard let deadline = foregroundUntilByScope[scope], deadline > now else {
            foregroundUntilByScope[scope] = nil
            return 0
        }
        let delay = deadline.timeIntervalSince(now)
        ResourceLoadingDiagnostics.shared.record(.backgroundPreloadDeferred,
            durationMilliseconds: Int((delay * 1_000).rounded()), details: ["scope": scope.rawValue])
        return UInt64((delay * 1_000_000_000).rounded(.up))
    }
}
