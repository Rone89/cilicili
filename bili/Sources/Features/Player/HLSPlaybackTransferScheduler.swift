import Foundation
import QuartzCore
import os

/// Live playback telemetry forwarded from `AVPlayerHLSBridgeEngine` to its local HLS proxy
/// so range scheduling, deadline-aware hedging, and mid-stream stall rescue react immediately
/// to buffer depth, playback speed (e.g. 2x), and interactive seeking.
nonisolated struct HLSPlaybackTransferSnapshot: Equatable, Sendable {
    let bufferAheadSeconds: Double
    let playbackRate: Double
    let isSeeking: Bool
    let isStartupPending: Bool
    let updatedAt: CFTimeInterval

    static let startupDefault = HLSPlaybackTransferSnapshot(
        bufferAheadSeconds: 0,
        playbackRate: 1.0,
        isSeeking: false,
        isStartupPending: true,
        updatedAt: 0)

    /// Estimated wall-clock seconds remaining before playback reaches the buffered edge.
    /// Startup and active seeks are always treated as immediate (`0 s`).
    var effectiveDeadlineSeconds: Double {
        if isStartupPending || isSeeking { return 0 }
        let safeBuffer = bufferAheadSeconds.isFinite ? max(bufferAheadSeconds, 0) : 0
        let safeRate = playbackRate.isFinite ? min(max(playbackRate, 0.5), 4.0) : 1.0
        return safeBuffer / safeRate
    }
}

/// Pure invariant guards for proxy-layer transparent mid-stream HTTP Range continuation.
nonisolated enum HLSMidStreamResumePolicy {
    static let maxMidStreamResumes = 2
    static let totalResumeBudgetSeconds: TimeInterval = 12.0
    /// Minimum transfer size required to update rolling throughput estimates so short
    /// rescue tails never corrupt node speed scoring.
    static let minimumSpeedSampleBytes: Int64 = 48 * 1024
    /// Minimum remaining bytes required before proactively switching an active (still-flowing)
    /// connection due to severe slowdown; avoids paying a fresh RTT for a tiny tail.
    static let minimumSlowdownSwitchRemainingBytes: Int64 = 64 * 1024

    static func canResumeMidStream(
        didStartResponse: Bool,
        totalBodyBytesSent: Int64,
        expectedLength: Int64,
        transform: HLSMediaSegmentTransform?,
        didApplyTransform: Bool,
        resumeCount: Int,
        elapsedSinceStart: TimeInterval,
        hasAlternateSource: Bool,
        isLocalConnectionError: Bool,
        error: Error?
    ) -> Bool {
        guard didStartResponse,
            !isLocalConnectionError,
            totalBodyBytesSent > 0,
            totalBodyBytesSent < expectedLength,
            resumeCount < maxMidStreamResumes,
            elapsedSinceStart < totalResumeBudgetSeconds
        else { return false }

        // `HLSMediaSegmentTransform` patches `tfdt` in-place within the leading `moof` chunk
        // without changing byte length. Once applied and forwarded, all subsequent bytes are
        // byte-for-byte untouched payload safe for exact Range continuation.
        if transform != nil && !didApplyTransform { return false }

        if let error {
            if error is CancellationError { return false }
            if let urlError = error as? URLError, urlError.code == .cancelled { return false }
            if let remoteFailure = error as? HLSBridgeRemoteFailure {
                switch remoteFailure.category {
                case .cancelled:
                    return false
                case .authDenied, .urlExpired, .rangeUnsupported, .rateLimited:
                    // Permanent auth/expiry/range rejection on one node won't heal on the same URL,
                    // but an alternate CDN node may still serve the remaining byte range.
                    return hasAlternateSource
                case .serverUnavailable, .timeout, .network, .invalidResponse, .terminalStall, .unknown,
                    .codecUnsupported, .hardwareDecodeRejected, .decoderFailed:
                    break
                }
            }
        }
        return true
    }

    static func remainingRange(originalRange: HTTPByteRange, sentBytes: Int64) -> HTTPByteRange? {
        guard sentBytes > 0, sentBytes < originalRange.length else { return nil }
        return HTTPByteRange(start: originalRange.start + sentBytes, endInclusive: originalRange.endInclusive)
    }

    static func retryDelayNanoseconds(resumeAttempt: Int, switchedSource: Bool) -> UInt64 {
        if switchedSource { return 0 }
        // Brief exponential backoff when resuming against the same single CDN host.
        return resumeAttempt <= 1 ? 180_000_000 : 420_000_000
    }
}

/// Rolling connection pace meter & playback-deadline transfer policy.
/// Adapts hedge delays, mid-stream stall timeouts, and proactive slowdown switches
/// based on recent completed transfers (`>= 48 KiB`), live buffer depth, and network class.
nonisolated final class HLSTransferPaceMeter: @unchecked Sendable {
    struct State: Sendable {
        var connectionBytesPerSecond: Double = 0
        var recentTransferMilliseconds: Double = 0
        var sampleCount: Int = 0
    }

    static let shared = HLSTransferPaceMeter()
    static let deadlineHedgeSlackSeconds: Double = 1.5
    static let slowdownPaceRatio: Double = 0.45
    static let unmeasuredSlowdownFloorBytesPerSecond: Double = 256 * 1024
    static let startupWifiProjectedRemainingLimitSeconds: TimeInterval = 2.0
    static let startupWifiSlowdownCeilingBytesPerSecond: Double = 1_024 * 1024
    static let startupCellularProjectedRemainingLimitSeconds: TimeInterval = 2.5
    static let startupCellularSlowdownCeilingBytesPerSecond: Double = 768 * 1024

    private let stateLock = OSAllocatedUnfairLock(initialState: State())

    init() {}

    func snapshot() -> State {
        stateLock.withLock { $0 }
    }

    func reset() {
        stateLock.withLock { $0 = State() }
    }

    /// Records a completed transfer sample when `bytes >= 48 KiB` so tiny metadata reads
    /// or short rescue tails do not skew connection pace estimates.
    func recordTransfer(bytes: Int64, elapsedMilliseconds: Double) {
        guard bytes >= HLSMidStreamResumePolicy.minimumSpeedSampleBytes,
            elapsedMilliseconds.isFinite, elapsedMilliseconds >= 20
        else { return }
        let bps = Double(bytes) / (elapsedMilliseconds / 1_000.0)
        guard bps.isFinite, bps > 0 else { return }
        stateLock.withLock { state in
            if state.sampleCount == 0 {
                state.connectionBytesPerSecond = bps
                state.recentTransferMilliseconds = elapsedMilliseconds
            } else {
                state.connectionBytesPerSecond = state.connectionBytesPerSecond * 0.72 + bps * 0.28
                state.recentTransferMilliseconds = state.recentTransferMilliseconds * 0.72 + elapsedMilliseconds * 0.28
            }
            state.sampleCount = min(state.sampleCount + 1, 10_000)
        }
    }

    /// Dynamically adapts hedge delay to observed transfer pace so healthy fast networks
    /// detect outlier slow requests sooner, while cellular/constrained networks keep a
    /// conservative floor to avoid unnecessary duplicate bytes.
    func adaptiveHedgeDelayNanoseconds(
        baseDelayNanoseconds: UInt64,
        environment: PlaybackEnvironment,
        snapshot: HLSPlaybackTransferSnapshot
    ) -> UInt64 {
        let state = self.snapshot()
        let floorMs: Double
        switch environment.networkClass {
        case .wifi: floorMs = (snapshot.isStartupPending || snapshot.isSeeking) ? 150 : 320
        case .unknown: floorMs = (snapshot.isStartupPending || snapshot.isSeeking) ? 200 : 340
        case .cellular:
            let isConstrainedCellular = environment.isLowPowerModeEnabled || environment.isThermallyConstrained
            floorMs = (!isConstrainedCellular && (snapshot.isStartupPending || snapshot.isSeeking)) ? 220 : 520
        case .constrained: floorMs = 640
        }
        let baseMs = max(Double(baseDelayNanoseconds) / 1_000_000.0, floorMs)
        guard state.recentTransferMilliseconds > 0, !environment.shouldPreferConservativePlayback else {
            return UInt64(baseMs * 1_000_000.0)
        }
        let paceDrivenMs = state.recentTransferMilliseconds * 1.5
        let clampedMs = min(max(paceDrivenMs, floorMs), baseMs)
        return UInt64(clampedMs.rounded()) * 1_000_000
    }

    /// Decides whether a steady-state (post-startup) media request should enable
    /// speculative multi-source hedging. Returns `false` when buffer is healthy so
    /// normal domestic playback incurs zero extra traffic.
    func shouldTriggerSteadyStateHedge(
        snapshot: HLSPlaybackTransferSnapshot,
        sourceURLCount: Int,
        environment: PlaybackEnvironment,
        isAudio: Bool
    ) -> Bool {
        guard sourceURLCount > 1 else { return false }
        if environment.isLowPowerModeEnabled || environment.isThermallyConstrained { return false }
        if snapshot.isStartupPending {
            return !environment.shouldPreferConservativePlayback || environment.networkClass == .cellular
        }
        if snapshot.isSeeking {
            return environment.networkClass != .constrained
        }
        let deadline = snapshot.effectiveDeadlineSeconds
        switch environment.networkClass {
        case .wifi, .unknown:
            return deadline <= (isAudio ? 8.0 : 6.0)
        case .cellular:
            return deadline <= (isAudio ? 4.5 : 3.5)
        case .constrained:
            return false
        }
    }

    /// Silent mid-stream stall window (seconds with zero new bytes received) before
    /// interrupting a half-dead upstream connection and transparently resuming.
    func midStreamStallTimeoutSeconds(
        rangeLength: Int64,
        hasAlternateSource: Bool,
        snapshot: HLSPlaybackTransferSnapshot,
        environment: PlaybackEnvironment
    ) -> TimeInterval {
        let isUrgent = snapshot.isStartupPending || snapshot.isSeeking || snapshot.effectiveDeadlineSeconds <= 4.0
        if isUrgent {
            let isCellularOrConstrained =
                environment.networkClass == .cellular || environment.networkClass == .constrained
            if hasAlternateSource {
                if snapshot.isStartupPending,
                    !environment.isLowPowerModeEnabled,
                    !environment.isThermallyConstrained
                {
                    switch environment.networkClass {
                    case .wifi, .unknown: return 0.85
                    case .cellular: return 1.35
                    case .constrained: return 2.2
                    }
                }
                return isCellularOrConstrained ? 2.2 : 1.5
            }
            return isCellularOrConstrained ? 2.8 : 2.0
        }
        let largeBoost: TimeInterval = rangeLength > 3_000_000 ? 0.3 : 0
        if hasAlternateSource {
            let base: TimeInterval = (environment.networkClass == .cellular || environment.networkClass == .constrained)
                ? 2.6 : 2.2
            return base + largeBoost
        }
        let base: TimeInterval = (environment.networkClass == .cellular || environment.networkClass == .constrained)
            ? 3.4 : 3.0
        return base + largeBoost
    }

    /// Evaluates whether an actively trickling connection is too slow to meet the live
    /// playback deadline and should transparently hand off the remaining byte range
    /// to an alternate CDN source.
    func shouldSwitchForMidStreamSlowdown(
        receivedBytes: Int64,
        totalBytes: Int64,
        elapsedSeconds: TimeInterval,
        snapshot: HLSPlaybackTransferSnapshot,
        hasAlternateSource: Bool,
        environment: PlaybackEnvironment
    ) -> Bool {
        let baselineRate = self.snapshot().connectionBytesPerSecond
        // Only abort early at 0.45s on Wi-Fi startup when we have proof the link is fast
        // (>= 1.5 MB/s) so high-RTT or transiently slow networks don't thrash across mirrors.
        let hasFastWiFiBaseline = baselineRate >= 1_500_000
        let minimumElapsed: TimeInterval
        if snapshot.isStartupPending && environment.networkClass == .wifi && hasFastWiFiBaseline {
            minimumElapsed = 0.45
        } else if environment.networkClass == .cellular {
            minimumElapsed = 1.5
        } else {
            minimumElapsed = 1.0
        }
        guard hasAlternateSource,
            !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained,
            environment.networkClass != .constrained,
            elapsedSeconds >= minimumElapsed,
            receivedBytes > 0
        else { return false }

        let remainingBytes = totalBytes - receivedBytes
        guard remainingBytes >= HLSMidStreamResumePolicy.minimumSlowdownSwitchRemainingBytes else { return false }

        let currentRate = Double(receivedBytes) / elapsedSeconds
        guard currentRate.isFinite, currentRate > 0 else { return false }

        let projectedRemainingSeconds = Double(remainingBytes) / currentRate
        let deadline = snapshot.effectiveDeadlineSeconds
        // If current stream will comfortably finish ahead of playback deadline, never switch.
        if deadline.isFinite && projectedRemainingSeconds <= max(deadline - Self.deadlineHedgeSlackSeconds, 0.25) {
            return false
        }

        if snapshot.isStartupPending {
            let projectedLimit =
                environment.networkClass == .cellular
                ? Self.startupCellularProjectedRemainingLimitSeconds
                : Self.startupWifiProjectedRemainingLimitSeconds
            let rateCeiling =
                environment.networkClass == .cellular
                ? Self.startupCellularSlowdownCeilingBytesPerSecond
                : Self.startupWifiSlowdownCeilingBytesPerSecond
            if projectedRemainingSeconds > projectedLimit && currentRate < rateCeiling {
                return true
            }
        }

        if baselineRate > 0 {
            return currentRate < baselineRate * Self.slowdownPaceRatio
        }
        return currentRate < Self.unmeasuredSlowdownFloorBytesPerSecond
    }
}

/// Three-tier strict priority concurrency scheduler for local HLS proxy and prefetch requests.
/// Guarantees:
/// 1. `.critical` (`init`/`sidx`) always preempts `.urgent` (active playback/Seek), which always preempts `.prefetch`.
/// 2. `.urgent` audio requests retain dedicated lane headroom so large video segments never starve audio.
/// 3. `.prefetch` (`warmRanges`) is strictly capped and never consumes reserved slots needed by active playback/rescue.
/// 4. Waiting tasks respect Swift `Task` cancellation immediately without leaking permits.
nonisolated final class HLSRequestPriorityScheduler: @unchecked Sendable {
    enum PriorityClass: Int, Comparable, Sendable {
        case critical = 0
        case urgent = 1
        case prefetch = 2

        static func < (lhs: PriorityClass, rhs: PriorityClass) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct Configuration: Equatable, Sendable {
        let maxTotalConcurrency: Int
        let maxPrefetchConcurrency: Int
        let reservedAudioSlots: Int

        static func forEnvironment(_ environment: PlaybackEnvironment) -> Configuration {
            switch environment.networkClass {
            case .wifi, .unknown:
                return Configuration(maxTotalConcurrency: 6, maxPrefetchConcurrency: 2, reservedAudioSlots: 1)
            case .cellular:
                return Configuration(maxTotalConcurrency: 4, maxPrefetchConcurrency: 1, reservedAudioSlots: 1)
            case .constrained:
                return Configuration(maxTotalConcurrency: 3, maxPrefetchConcurrency: 1, reservedAudioSlots: 1)
            }
        }
    }

    struct MetricsSnapshot: Equatable, Sendable {
        let activeTotal: Int
        let activePrefetch: Int
        let activeAudio: Int
        let queuedCount: Int
    }

    private struct Waiter {
        let id: UUID
        let priority: PriorityClass
        let isAudio: Bool
        let deadlineSeconds: Double
        let enqueuedAt: CFTimeInterval
        let sequence: UInt64
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct State {
        var configuration: Configuration
        var activeTotal = 0
        var activePrefetch = 0
        var activeAudio = 0
        var nextSequence: UInt64 = 0
        var waiters: [Waiter] = []
        var pendingAcquireIDs = Set<UUID>()
        var cancelledBeforeEnqueue = Set<UUID>()
    }

    static let shared = HLSRequestPriorityScheduler(
        configuration: Configuration(maxTotalConcurrency: 6, maxPrefetchConcurrency: 2, reservedAudioSlots: 1))

    private let lock: OSAllocatedUnfairLock<State>
    private static let agingSecondsPerPriorityUnit: Double = 0.9

    init(configuration: Configuration) {
        self.lock = OSAllocatedUnfairLock(initialState: State(configuration: configuration))
    }

    func updateConfiguration(_ configuration: Configuration) {
        let granted = lock.withLock { state -> [CheckedContinuation<Void, Error>] in
            state.configuration = configuration
            return drainLocked(&state)
        }
        for continuation in granted {
            continuation.resume()
        }
    }

    func metricsSnapshot() -> MetricsSnapshot {
        lock.withLock { state in
            MetricsSnapshot(
                activeTotal: state.activeTotal,
                activePrefetch: state.activePrefetch,
                activeAudio: state.activeAudio,
                queuedCount: state.waiters.count)
        }
    }

    func withPermit<T: Sendable>(
        priority: PriorityClass,
        isAudio: Bool = false,
        deadlineSeconds: Double = .infinity,
        operation: () async throws -> T
    ) async throws -> T {
        try await acquire(priority: priority, isAudio: isAudio, deadlineSeconds: deadlineSeconds)
        defer { release(priority: priority, isAudio: isAudio) }
        return try await operation()
    }

    private func acquire(priority: PriorityClass, isAudio: Bool, deadlineSeconds: Double) async throws {
        try Task.checkCancellation()
        let waiterID = UUID()
        _ = lock.withLock { state in
            state.pendingAcquireIDs.insert(waiterID)
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                enum Decision { case granted, cancelled, queued }
                let decision = lock.withLock { state -> Decision in
                    state.pendingAcquireIDs.remove(waiterID)
                    if state.cancelledBeforeEnqueue.remove(waiterID) != nil || Task.isCancelled {
                        return .cancelled
                    }
                    let hasHigherPriorityWaiter = state.waiters.contains { $0.priority < priority }
                    if !hasHigherPriorityWaiter && canStartLocked(priority: priority, isAudio: isAudio, state: state) {
                        recordStartLocked(priority: priority, isAudio: isAudio, state: &state)
                        return .granted
                    }
                    state.nextSequence &+= 1
                    state.waiters.append(
                        Waiter(
                            id: waiterID,
                            priority: priority,
                            isAudio: isAudio,
                            deadlineSeconds: deadlineSeconds,
                            enqueuedAt: CACurrentMediaTime(),
                            sequence: state.nextSequence,
                            continuation: continuation))
                    return .queued
                }
                switch decision {
                case .granted:
                    continuation.resume()
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                case .queued:
                    break
                }
            }
        } onCancel: {
            let cancelled = lock.withLock { state -> (CheckedContinuation<Void, Error>?, [CheckedContinuation<Void, Error>]) in
                if let index = state.waiters.firstIndex(where: { $0.id == waiterID }) {
                    let waiter = state.waiters.remove(at: index)
                    let granted = drainLocked(&state)
                    return (waiter.continuation, granted)
                }
                if state.pendingAcquireIDs.contains(waiterID) {
                    state.cancelledBeforeEnqueue.insert(waiterID)
                }
                return (nil, [])
            }
            cancelled.0?.resume(throwing: CancellationError())
            for continuation in cancelled.1 {
                continuation.resume()
            }
        }
    }

    private func release(priority: PriorityClass, isAudio: Bool) {
        let granted = lock.withLock { state -> [CheckedContinuation<Void, Error>] in
            state.activeTotal = max(0, state.activeTotal - 1)
            if priority == .prefetch { state.activePrefetch = max(0, state.activePrefetch - 1) }
            if isAudio { state.activeAudio = max(0, state.activeAudio - 1) }
            return drainLocked(&state)
        }
        for continuation in granted {
            continuation.resume()
        }
    }

    private func canStartLocked(priority: PriorityClass, isAudio: Bool, state: State) -> Bool {
        let config = state.configuration
        let totalLimit = max(config.maxTotalConcurrency, 1)
        if state.activeTotal >= totalLimit { return false }

        // Keep at least `reservedAudioSlots` free for urgent/critical audio requests unless
        // this request itself is audio or `.critical`.
        let audioReserve = (priority == .critical || isAudio) ? 0 : min(config.reservedAudioSlots, totalLimit - 1)
        let activeNonAudio = max(0, state.activeTotal - state.activeAudio)
        let nonAudioLimit = max(1, totalLimit - audioReserve)

        switch priority {
        case .critical:
            return true
        case .urgent:
            return isAudio ? true : (activeNonAudio < nonAudioLimit)
        case .prefetch:
            // Prefetch yields immediately if any higher-priority waiter is queued.
            let hasHigherWaiter = state.waiters.contains { $0.priority < .prefetch }
            if hasHigherWaiter { return false }
            let prefetchCap = max(1, min(config.maxPrefetchConcurrency, nonAudioLimit))
            return state.activePrefetch < prefetchCap && activeNonAudio < nonAudioLimit
        }
    }

    private func recordStartLocked(priority: PriorityClass, isAudio: Bool, state: inout State) {
        state.activeTotal += 1
        if priority == .prefetch { state.activePrefetch += 1 }
        if isAudio { state.activeAudio += 1 }
    }

    private func drainLocked(_ state: inout State) -> [CheckedContinuation<Void, Error>] {
        var granted: [CheckedContinuation<Void, Error>] = []
        let now = CACurrentMediaTime()
        while !state.waiters.isEmpty {
            let bestIndex = selectNextWaiterIndexLocked(state: state, now: now)
            guard let bestIndex else { break }
            let waiter = state.waiters.remove(at: bestIndex)
            recordStartLocked(priority: waiter.priority, isAudio: waiter.isAudio, state: &state)
            granted.append(waiter.continuation)
        }
        return granted
    }

    private func selectNextWaiterIndexLocked(state: State, now: CFTimeInterval) -> Int? {
        var bestIndex: Int?
        for index in state.waiters.indices {
            let candidate = state.waiters[index]
            guard canStartLocked(priority: candidate.priority, isAudio: candidate.isAudio, state: state) else {
                continue
            }
            guard let currentBest = bestIndex else {
                bestIndex = index
                continue
            }
            if isHigherPriority(candidate, than: state.waiters[currentBest], now: now) {
                bestIndex = index
            }
        }
        return bestIndex
    }

    private func isHigherPriority(_ lhs: Waiter, than rhs: Waiter, now: CFTimeInterval) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
        if lhs.priority == .urgent && lhs.isAudio != rhs.isAudio { return lhs.isAudio }
        // Effective deadline minus bounded waiting-time aging so long-queued work cannot starve.
        let lhsScore = effectiveDeadlineScore(lhs, now: now)
        let rhsScore = effectiveDeadlineScore(rhs, now: now)
        if abs(lhsScore - rhsScore) > 0.05 { return lhsScore < rhsScore }
        return lhs.sequence < rhs.sequence
    }

    private func effectiveDeadlineScore(_ waiter: Waiter, now: CFTimeInterval) -> Double {
        let waited = max(now - waiter.enqueuedAt, 0)
        let aging = min(waited / Self.agingSecondsPerPriorityUnit, 4.0)
        if waiter.deadlineSeconds.isFinite {
            return waiter.deadlineSeconds - aging
        }
        return 1_000_000 - aging
    }
}

/// Pure, mobile-friendly demand-driven splitting policy for large video byte ranges.
/// Keeps healthy fast domestic single-stream playback at 1 connection (zero overhead),
/// and automatically activates 2–3 head-first parallel sub-range pieces when a single TCP
/// connection is throttled relative to track bitrate or when large 4K/HDR/Dolby Vision
/// segments face a tight playback deadline across multiple CDNs.
nonisolated struct HLSParallelChunkPlan: Equatable, Sendable {
    let pieces: [HTTPByteRange]
    let maxConcurrency: Int
}

nonisolated enum HLSParallelChunkPolicy {
    static let minimumParallelRangeBytes: Int64 = 1_536 * 1024  // 1.5 MiB
    static let highBitrateSegmentThresholdBytes: Int64 = 3 * 1024 * 1024  // 3 MiB (4K/HDR/DV)
    static let urgentHeadPieceBytes: Int64 = 128 * 1024
    static let minimumPieceBytes: Int64 = 256 * 1024
    static let maximumPieceBytes: Int64 = 1_024 * 1024
    static let mergeTrailingSliverThresholdBytes: Int64 = 128 * 1024
    static let wifiMaxConcurrency = 3
    static let cellularMaxConcurrency = 2

    static func plan(
        range: HTTPByteRange,
        sourceURLCount: Int,
        trackBitrateBps: Int,
        paceState: HLSTransferPaceMeter.State,
        snapshot: HLSPlaybackTransferSnapshot,
        environment: PlaybackEnvironment,
        isAudio: Bool
    ) -> HLSParallelChunkPlan? {
        guard !isAudio,
            sourceURLCount >= 1,
            range.length >= minimumParallelRangeBytes,
            !environment.isLowPowerModeEnabled,
            !environment.isThermallyConstrained,
            environment.networkClass != .constrained
        else { return nil }

        let requiredBytesPerSecond: Double =
            trackBitrateBps > 0 ? max(Double(trackBitrateBps) / 8.0, 750_000.0) : 1_500_000.0
        let measuredRate = paceState.sampleCount > 0 ? paceState.connectionBytesPerSecond : 0

        let maxConcurrency: Int
        switch environment.networkClass {
        case .cellular:
            // On cellular, only split when single-connection throughput is demonstrably throttled
            // below track bitrate headroom, and cap strictly at 2 concurrent connections.
            guard measuredRate > 0, measuredRate < requiredBytesPerSecond * 1.15 else { return nil }
            maxConcurrency = cellularMaxConcurrency
        case .wifi, .unknown:
            let isSingleStreamThrottled =
                measuredRate > 0 && measuredRate < max(requiredBytesPerSecond * 1.8, 2_500_000.0)
            let startupParallelThreshold =
                snapshot.isStartupPending ? minimumParallelRangeBytes : highBitrateSegmentThresholdBytes
            let isHighBitrateUnderTightDeadline =
                range.length >= startupParallelThreshold
                && sourceURLCount >= 2
                && snapshot.effectiveDeadlineSeconds <= 10.0
                && (measuredRate == 0 || measuredRate < 6_000_000.0)
            guard isSingleStreamThrottled || isHighBitrateUnderTightDeadline else { return nil }
            maxConcurrency = min(wifiMaxConcurrency, max(2, sourceURLCount))
        case .constrained:
            return nil
        }

        let targetChunkBytes = adaptiveChunkBytes(connectionBytesPerSecond: measuredRate)
        let isUrgentHead = snapshot.isStartupPending || snapshot.isSeeking
        let headBytes: Int64 =
            isUrgentHead ? urgentHeadPieceBytes : min(targetChunkBytes, range.length / 2)

        guard headBytes > 0, headBytes < range.length else { return nil }
        var pieces: [HTTPByteRange] = [
            HTTPByteRange(start: range.start, endInclusive: range.start + headBytes - 1)
        ]

        let tailStart = range.start + headBytes
        let tailLength = range.endInclusive - tailStart + 1
        let maxTailPieces = max(1, min(5, maxConcurrency * 2 - 1))
        let alignedTailChunk = max(
            targetChunkBytes,
            alignUpTo64KiB(Int64(ceil(Double(tailLength) / Double(maxTailPieces)))))

        var cursor = tailStart
        while cursor <= range.endInclusive {
            let remaining = range.endInclusive - cursor + 1
            if remaining <= alignedTailChunk + mergeTrailingSliverThresholdBytes {
                pieces.append(HTTPByteRange(start: cursor, endInclusive: range.endInclusive))
                break
            }
            let end = min(cursor + alignedTailChunk - 1, range.endInclusive)
            pieces.append(HTTPByteRange(start: cursor, endInclusive: end))
            cursor = end + 1
        }

        guard pieces.count >= 2 else { return nil }
        return HLSParallelChunkPlan(pieces: pieces, maxConcurrency: min(maxConcurrency, pieces.count))
    }

    static func adaptiveChunkBytes(connectionBytesPerSecond: Double) -> Int64 {
        guard connectionBytesPerSecond.isFinite, connectionBytesPerSecond > 0 else {
            return 512 * 1024
        }
        let target = Int64((connectionBytesPerSecond * 0.6).rounded(.down))
        let aligned = (target / (64 * 1024)) * (64 * 1024)
        return min(max(aligned, minimumPieceBytes), maximumPieceBytes)
    }

    private static func alignUpTo64KiB(_ bytes: Int64) -> Int64 {
        let unit: Int64 = 64 * 1024
        guard bytes > 0 else { return unit }
        return ((bytes + unit - 1) / unit) * unit
    }
}
