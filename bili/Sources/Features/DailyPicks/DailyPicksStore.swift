import Foundation
import UIKit
import os

nonisolated struct DailyPicksPersistedState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 6

    let schemaVersion: Int
    var snapshot: DailyPicksSnapshot?
    var poolCache: DailyPicksDailyPoolCache?
    var signalCache: DailyPicksSignalCache?
    var negativeFeedback: DailyPicksNegativeFeedback
    /// Active positive local preferences (e.g. user-pinned primary regions and custom boosted keywords).
    var userPreferences: DailyPicksUserPreferences
    /// Per-BVID point-in-time engagement snapshots retained up to 7 days for 24h growth measurement.
    var statSnapshots: [String: [DailyPicksStatSample]]
    /// Per-BVID real Bilibili video tags cached locally to minimize `/x/tag/archive/tags` traffic.
    var videoTagCache: [String: [String]]
    /// Rolling 90-day local history archive powering multi-week digest comparisons.
    var archivedHistorySignals: [DailyPicksSignalEntry]
    /// Archived completed natural-week reports (up to 12 most recent per account).
    var weeklyReports: [DailyPicksWeeklyReport]
    /// Most recently viewed completed weekKey (powers unread indicator when a new week finishes).
    var lastViewedWeeklyReportKey: String?
    /// Last 7 natural days of generated Daily Picks snapshots per account for revisit/archive browsing.
    var archivedDailySnapshots: [DailyPicksSnapshot]

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        snapshot: DailyPicksSnapshot? = nil,
        poolCache: DailyPicksDailyPoolCache? = nil,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback = .empty,
        userPreferences: DailyPicksUserPreferences = .empty,
        statSnapshots: [String: [DailyPicksStatSample]] = [:],
        videoTagCache: [String: [String]] = [:],
        archivedHistorySignals: [DailyPicksSignalEntry] = [],
        weeklyReports: [DailyPicksWeeklyReport] = [],
        lastViewedWeeklyReportKey: String? = nil,
        archivedDailySnapshots: [DailyPicksSnapshot] = []
    ) {
        self.schemaVersion = schemaVersion
        self.snapshot = snapshot
        self.poolCache = poolCache
        self.signalCache = signalCache
        self.negativeFeedback = negativeFeedback
        self.userPreferences = userPreferences
        self.statSnapshots = statSnapshots
        self.videoTagCache = videoTagCache
        self.archivedHistorySignals = archivedHistorySignals
        self.weeklyReports = weeklyReports
        self.lastViewedWeeklyReportKey = lastViewedWeeklyReportKey
        self.archivedDailySnapshots = archivedDailySnapshots
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        snapshot = try? c.decodeIfPresent(DailyPicksSnapshot.self, forKey: .snapshot)
        poolCache = try? c.decodeIfPresent(DailyPicksDailyPoolCache.self, forKey: .poolCache)
        signalCache = try? c.decodeIfPresent(DailyPicksSignalCache.self, forKey: .signalCache)
        negativeFeedback =
            (try? c.decodeIfPresent(DailyPicksNegativeFeedback.self, forKey: .negativeFeedback)) ?? .empty
        userPreferences =
            (try? c.decodeIfPresent(DailyPicksUserPreferences.self, forKey: .userPreferences)) ?? .empty
        statSnapshots =
            (try? c.decodeIfPresent([String: [DailyPicksStatSample]].self, forKey: .statSnapshots)) ?? [:]
        videoTagCache =
            (try? c.decodeIfPresent([String: [String]].self, forKey: .videoTagCache)) ?? [:]
        archivedHistorySignals =
            (try? c.decodeIfPresent([DailyPicksSignalEntry].self, forKey: .archivedHistorySignals)) ?? []
        weeklyReports =
            (try? c.decodeIfPresent([DailyPicksWeeklyReport].self, forKey: .weeklyReports)) ?? []
        lastViewedWeeklyReportKey =
            try? c.decodeIfPresent(String.self, forKey: .lastViewedWeeklyReportKey)
        archivedDailySnapshots =
            (try? c.decodeIfPresent([DailyPicksSnapshot].self, forKey: .archivedDailySnapshots)) ?? []
    }
}

/// Pure local JSON persistence for Daily Picks snapshots, same-day candidate pools, 6h personal signal cache,
/// 7-day engagement stat snapshots, real video tag cache, 90-day local history, 12-week digests, and negative feedback.
nonisolated final class DailyPicksDiskStore: @unchecked Sendable {
    static let shared = DailyPicksDiskStore(directoryURL: nil, writesSynchronously: false)
    static let maxTrackedStatBVIDs = 600
    static let maxCachedTagBVIDs = 400
    static let maxArchivedHistorySignals = 600
    static let maxArchivedDailySnapshotsPerAccount = 7
    static let statSnapshotRetentionSeconds: TimeInterval = 7 * 86_400
    static let historyArchiveRetentionSeconds: TimeInterval = 90 * 86_400
    static let minimumSampleSpacingSeconds: TimeInterval = 30 * 60
    static let standardFlushDelaySeconds: TimeInterval = 0.25
    static let globalPlaybackFlushDelaySeconds: TimeInterval = 5.0

    private struct GlobalPlaybackRecord: Sendable {
        let recordedAt: Date
        let completionRatio: Double
    }
    private struct State: Sendable {
        var lastGlobalPlaybackByBVID: [String: GlobalPlaybackRecord] = [:]
        var cachedState: DailyPicksPersistedState?
        var hasLoadedFromDisk = false
        var pendingDiskPayload: DailyPicksPersistedState?
        var isFlushScheduled = false
        var flushScheduleGeneration: UInt64 = 0
        var needsWeeklyReportReconcile = false
        var pendingWeeklyReconcileAccountMIDs: Set<Int?> = []
        var pendingWeeklyReconcileNow: Date?
        var stateRevision: UInt64 = 0
        var diskDecodeCount = 0
    }
    private let directoryURL: URL
    private let fileName = "daily-picks-state-v1.json"
    private let writesSynchronously: Bool
    private let loadQueue = DispatchQueue(label: "cc.bili.dailyPicks.diskStore.load", qos: .userInitiated)
    private let writeQueue = DispatchQueue(label: "cc.bili.dailyPicks.diskStore.write", qos: .utility)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private var lifecycleObserverTokens: [NSObjectProtocol] = []

    init(directoryURL: URL? = nil, writesSynchronously: Bool? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base =
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("DailyPicks", isDirectory: true)
        }
        let syncWrites = writesSynchronously ?? (directoryURL != nil)
        self.writesSynchronously = syncWrites
        if !syncWrites {
            let center = NotificationCenter.default
            let resignToken = center.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPendingWritesAsyncFromMain() }
            }
            let bgToken = center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPendingWritesAsyncFromMain() }
            }
            lifecycleObserverTokens = [resignToken, bgToken]
        }
    }

    deinit {
        for token in lifecycleObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    var currentRevision: UInt64 {
        state.withLock { $0.stateRevision }
    }

    var diskDecodeCount: Int {
        state.withLock { $0.diskDecodeCount }
    }

    func flushPendingWrites() {
        state.withLock { s in
            s.flushScheduleGeneration &+= 1
            s.isFlushScheduled = false
        }
        reconcilePendingWeeklyReportsIfNeeded()
        writeQueue.sync {
            drainPendingDiskWrite()
        }
    }

    @MainActor private func flushPendingWritesAsyncFromMain() {
        let hasPendingWork = state.withLock { s -> Bool in
            let dirty = s.pendingDiskPayload != nil || s.needsWeeklyReportReconcile
            if dirty {
                s.flushScheduleGeneration &+= 1
                s.isFlushScheduled = false
            }
            return dirty
        }
        guard hasPendingWork else { return }
        let taskIDBox = OSAllocatedUnfairLock<UIBackgroundTaskIdentifier>(initialState: .invalid)
        let bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "cc.bili.dailyPicks.flush") {
            let expiredID = taskIDBox.withLock { id -> UIBackgroundTaskIdentifier in
                let current = id
                id = .invalid
                return current
            }
            if expiredID != .invalid {
                Task { @MainActor in UIApplication.shared.endBackgroundTask(expiredID) }
            }
        }
        taskIDBox.withLock { $0 = bgTaskID }
        writeQueue.async { [weak self] in
            self?.reconcilePendingWeeklyReportsIfNeeded()
            self?.drainPendingDiskWrite()
            let finishedID = taskIDBox.withLock { id -> UIBackgroundTaskIdentifier in
                let current = id
                id = .invalid
                return current
            }
            if finishedID != .invalid {
                Task { @MainActor in UIApplication.shared.endBackgroundTask(finishedID) }
            }
        }
    }

    private var stateFileURL: URL {
        directoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    func loadState() -> DailyPicksPersistedState {
        if let cached = state.withLock({ $0.hasLoadedFromDisk ? ($0.cachedState ?? DailyPicksPersistedState()) : nil }) {
            return cached
        }
        return loadQueue.sync {
            let check: (cached: DailyPicksPersistedState?, revisionAtStart: UInt64) = state.withLock { s in
                if s.hasLoadedFromDisk {
                    return (s.cachedState ?? DailyPicksPersistedState(), s.stateRevision)
                }
                return (nil, s.stateRevision)
            }
            if let cached = check.cached {
                return cached
            }
            let data = try? Data(contentsOf: stateFileURL)
            let didAttemptDecode = data != nil
            let decoded: DailyPicksPersistedState
            if let data {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                if let value = try? decoder.decode(DailyPicksPersistedState.self, from: data),
                    value.schemaVersion >= 1,
                    value.schemaVersion <= DailyPicksPersistedState.currentSchemaVersion
                {
                    decoded = value
                } else {
                    decoded = DailyPicksPersistedState()
                }
            } else {
                decoded = DailyPicksPersistedState()
            }
            return state.withLock { s in
                if didAttemptDecode {
                    s.diskDecodeCount += 1
                }
                if s.hasLoadedFromDisk || s.stateRevision != check.revisionAtStart {
                    return s.cachedState ?? decoded
                }
                s.cachedState = decoded
                s.hasLoadedFromDisk = true
                return decoded
            }
        }
    }

    func loadSnapshot(forDayKey dayKey: String, accountMID: Int?, isSignedIn: Bool) -> DailyPicksSnapshot? {
        let state = loadState()
        guard let snapshot = state.snapshot,
            snapshot.dayKey == dayKey,
            snapshot.isSignedIn == isSignedIn,
            snapshot.accountMID == accountMID
        else {
            return nil
        }
        return snapshot
    }

    func loadPoolCache(forDayKey dayKey: String, accountMID: Int?, isSignedIn: Bool) -> DailyPicksDailyPoolCache? {
        let state = loadState()
        guard let cache = state.poolCache,
            cache.dayKey == dayKey,
            cache.isSignedIn == isSignedIn,
            cache.accountMID == accountMID
        else {
            return nil
        }
        return cache
    }

    func loadFreshSignalCache(
        accountMID: Int?,
        isSignedIn: Bool,
        now: Date = Date(),
        ttl: TimeInterval = DailyPicksSignalCache.defaultTTLSeconds
    ) -> DailyPicksSignalCache? {
        let state = loadState()
        guard let cache = state.signalCache,
            cache.isSignedIn == isSignedIn,
            cache.accountMID == accountMID,
            cache.isFresh(now: now, ttl: ttl)
        else {
            return nil
        }
        return cache
    }

    func loadNegativeFeedback() -> DailyPicksNegativeFeedback {
        loadState().negativeFeedback
    }

    func loadUserPreferences() -> DailyPicksUserPreferences {
        loadState().userPreferences
    }

    func loadStatSnapshots() -> [String: [DailyPicksStatSample]] {
        loadState().statSnapshots
    }

    func loadVideoTagCache() -> [String: [String]] {
        loadState().videoTagCache
    }

    func loadArchivedHistorySignals() -> [DailyPicksSignalEntry] {
        loadState().archivedHistorySignals
    }

    func loadArchivedDailySnapshots(accountMID: Int?, isSignedIn: Bool) -> [DailyPicksSnapshot] {
        loadState().archivedDailySnapshots
            .filter { $0.accountMID == accountMID && $0.isSignedIn == isSignedIn && !$0.isEmpty }
            .sorted { $0.dayKey > $1.dayKey }
    }

    @discardableResult
    func recordLocalWatchSignals(
        _ entries: [DailyPicksSignalEntry],
        accountMID: Int?,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [DailyPicksWeeklyReport] {
        guard !entries.isEmpty else { return loadWeeklyReports(accountMID: accountMID) }
        return mergeHistoryAndReconcileWeeklyReports(
            incomingSignals: entries, accountMID: accountMID, calendar: calendar, now: now)
    }

    /// Throttled global playback reflow called whenever any video plays in the app (outside incognito mode),
    /// keeping local 90-day history, weekly viewing digests, and profile insights fresh in real time.
    func recordGlobalPlaybackProgress(
        video: DailyPicksStoredVideo,
        progress: TimeInterval,
        duration: TimeInterval?,
        accountMID: Int?,
        calendar: Calendar = .current,
        now: Date = Date()
    ) {
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bvid.isEmpty, progress.isFinite, progress >= 3 else { return }
        let effectiveDuration = duration ?? video.duration.map(TimeInterval.init)
        let completionRatio: Double? = {
            guard let total = effectiveDuration, total > 0 else { return nil }
            return min(max(progress / total, 0), 1)
        }()
        let trackedRatio = completionRatio ?? 0.35

        let shouldRecord = state.withLock { s -> Bool in
            if let prev = s.lastGlobalPlaybackByBVID[bvid],
                now.timeIntervalSince(prev.recordedAt) < 20,
                trackedRatio - prev.completionRatio < 0.15
            {
                return false
            }
            s.lastGlobalPlaybackByBVID[bvid] = GlobalPlaybackRecord(
                recordedAt: now, completionRatio: trackedRatio)
            if s.lastGlobalPlaybackByBVID.count > 200 {
                let cutoff = now.addingTimeInterval(-3600)
                s.lastGlobalPlaybackByBVID = s.lastGlobalPlaybackByBVID.filter { $0.value.recordedAt >= cutoff }
            }
            return true
        }
        guard shouldRecord else { return }

        let inferredRegion = DailyPicksRegion.resolve(tid: nil, tname: video.title)
        let entry = DailyPicksSignalEntry(
            bvid: bvid,
            aid: video.aid,
            title: video.title,
            ownerMID: video.ownerMID,
            ownerName: video.ownerName,
            tid: inferredRegion.id > 0 ? inferredRegion.id : nil,
            tname: inferredRegion.id > 0 ? inferredRegion.title : nil,
            duration: effectiveDuration.map { Int($0.rounded()) } ?? video.duration,
            timestamp: now,
            completionRatio: completionRatio,
            kind: .history)
        // Incremental history append + deferred weekly-report reconciliation avoids O(N log N)
        // sort and 12-week digest rebuild every 20s during active playback.
        mutateState(flushDelay: Self.globalPlaybackFlushDelaySeconds) { state in
            state.archivedHistorySignals = Self.upsertSingleHistorySignal(
                entry,
                into: state.archivedHistorySignals,
                tagCache: state.videoTagCache,
                now: now)
            return ((), true)
        }
        state.withLock { s in
            s.needsWeeklyReportReconcile = true
            s.pendingWeeklyReconcileAccountMIDs.insert(accountMID)
            s.pendingWeeklyReconcileNow = now
        }
        if writesSynchronously {
            reconcilePendingWeeklyReportsIfNeeded(calendar: calendar, now: now)
        }
    }

    func loadWeeklyReports(accountMID: Int?) -> [DailyPicksWeeklyReport] {
        reconcilePendingWeeklyReportsIfNeeded(ensuringAccountMID: accountMID)
        return loadState().weeklyReports
            .filter { !$0.isInProgressPreview && $0.accountMID == accountMID }
            .sorted { $0.startDate > $1.startDate }
    }

    func hasUnreadWeeklyReport(accountMID: Int?) -> Bool {
        reconcilePendingWeeklyReportsIfNeeded(ensuringAccountMID: accountMID)
        let state = loadState()
        guard let latest = state.weeklyReports
            .filter({ !$0.isInProgressPreview && $0.accountMID == accountMID })
            .sorted(by: { $0.startDate > $1.startDate })
            .first
        else {
            return false
        }
        return state.lastViewedWeeklyReportKey != latest.weekKey
    }

    func markWeeklyReportViewed(weekKey: String) {
        mutateState { state in
            guard state.lastViewedWeeklyReportKey != weekKey else { return ((), false) }
            state.lastViewedWeeklyReportKey = weekKey
            return ((), true)
        }
    }

    @discardableResult
    func mergeHistoryAndReconcileWeeklyReports(
        incomingSignals: [DailyPicksSignalEntry],
        accountMID: Int?,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [DailyPicksWeeklyReport] {
        mutateState { state in
            let mergedHistory = Self.mergeHistorySignals(
                existing: state.archivedHistorySignals,
                incoming: incomingSignals.filter { $0.kind == .history },
                tagCache: state.videoTagCache,
                now: now)
            state.archivedHistorySignals = mergedHistory

            let combinedForWeekly = mergedHistory + incomingSignals.filter { $0.kind == .following }
            let reconciled = DailyPicksWeeklyReportBuilder.reconcileArchivedReports(
                existingReports: state.weeklyReports,
                signals: combinedForWeekly,
                accountMID: accountMID,
                calendar: calendar,
                now: now)
            state.weeklyReports = reconciled
            let result = reconciled
                .filter { !$0.isInProgressPreview && $0.accountMID == accountMID }
                .sorted { $0.startDate > $1.startDate }
            return (result, true)
        }
    }

    /// Merges newly fetched candidate engagement stats into the 7-day rolling snapshot table.
    /// Keeps the earliest retained baseline plus the most recent sample per BVID so 24h deltas stay accurate.
    @discardableResult
    func recordStatSnapshots(
        from candidates: [DailyPicksCandidate],
        now: Date = Date()
    ) -> [String: [DailyPicksStatSample]] {
        mutateState { state in
            let cutoff = now.addingTimeInterval(-Self.statSnapshotRetentionSeconds)

            var updated: [String: [DailyPicksStatSample]] = [:]
            for (bvid, samples) in state.statSnapshots {
                let valid = samples.filter { $0.capturedAt >= cutoff }.sorted { $0.capturedAt < $1.capturedAt }
                if !valid.isEmpty {
                    updated[bvid] = valid
                }
            }

            for candidate in candidates {
                let bvid = candidate.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !bvid.isEmpty, let view = candidate.video.view, view > 0 else { continue }
                let sample = DailyPicksStatSample(
                    bvid: bvid,
                    capturedAt: now,
                    view: view,
                    favorite: max(candidate.video.favorite ?? 0, 0),
                    reply: max(candidate.video.reply ?? 0, 0),
                    coin: max(candidate.video.coin ?? 0, 0),
                    like: max(candidate.video.like ?? 0, 0))
                var existing = updated[bvid] ?? []
                if let last = existing.last, now.timeIntervalSince(last.capturedAt) < Self.minimumSampleSpacingSeconds {
                    if existing.count == 1 {
                        if sample.view > last.view || sample.favorite > last.favorite {
                            existing[0] = DailyPicksStatSample(
                                bvid: bvid, capturedAt: last.capturedAt,
                                view: max(last.view, sample.view), favorite: max(last.favorite, sample.favorite),
                                reply: max(last.reply, sample.reply), coin: max(last.coin, sample.coin),
                                like: max(last.like, sample.like))
                        }
                    } else {
                        existing[existing.count - 1] = sample
                    }
                } else {
                    existing.append(sample)
                    if existing.count > 4 {
                        existing = [existing[0]] + Array(existing.suffix(3))
                    }
                }
                updated[bvid] = existing
            }

            if updated.count > Self.maxTrackedStatBVIDs {
                let kept = updated
                    .sorted { lhs, rhs in
                        let lDate = lhs.value.last?.capturedAt ?? .distantPast
                        let rDate = rhs.value.last?.capturedAt ?? .distantPast
                        return lDate > rDate
                    }
                    .prefix(Self.maxTrackedStatBVIDs)
                updated = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }

            state.statSnapshots = updated
            return (updated, true)
        }
    }

    @discardableResult
    func mergeVideoTags(_ newEntries: [String: [String]]) -> [String: [String]] {
        mutateState { state in
            guard !newEntries.isEmpty else { return (state.videoTagCache, false) }
            for (bvid, tags) in newEntries where !bvid.isEmpty && !tags.isEmpty {
                state.videoTagCache[bvid] = tags
            }
            if state.videoTagCache.count > Self.maxCachedTagBVIDs {
                let overflow = state.videoTagCache.count - Self.maxCachedTagBVIDs
                for key in state.videoTagCache.keys.sorted().prefix(overflow) {
                    state.videoTagCache.removeValue(forKey: key)
                }
            }
            return (state.videoTagCache, true)
        }
    }

    func exportBackupArchive(appVersion: String, now: Date = Date()) -> DailyPicksBackupArchive {
        reconcilePendingWeeklyReportsIfNeeded(now: now)
        let state = loadState()
        return DailyPicksBackupArchive(
            exportedAt: now,
            appVersion: appVersion,
            negativeFeedback: state.negativeFeedback,
            userPreferences: state.userPreferences,
            statSnapshots: state.statSnapshots,
            videoTagCache: state.videoTagCache,
            archivedHistorySignals: state.archivedHistorySignals,
            weeklyReports: state.weeklyReports,
            lastViewedWeeklyReportKey: state.lastViewedWeeklyReportKey)
    }

    @discardableResult
    func importBackupArchive(_ archive: DailyPicksBackupArchive, now: Date = Date()) -> DailyPicksBackupImportSummary {
        mutateState { state in
            // Merge negative feedback (dislikes + max weights).
            var mergedFeedback = state.negativeFeedback
            var seenDislikes = Set(mergedFeedback.dislikedBVIDs)
            for bvid in archive.negativeFeedback.dislikedBVIDs where seenDislikes.insert(bvid).inserted {
                mergedFeedback.dislikedBVIDs.append(bvid)
            }
            if mergedFeedback.dislikedBVIDs.count > DailyPicksNegativeFeedback.maxDislikedBVIDs {
                mergedFeedback.dislikedBVIDs = Array(
                    mergedFeedback.dislikedBVIDs.prefix(DailyPicksNegativeFeedback.maxDislikedBVIDs))
            }
            for (rid, weight) in archive.negativeFeedback.penalizedRegionWeights {
                mergedFeedback.penalizedRegionWeights[rid] = max(
                    mergedFeedback.penalizedRegionWeights[rid] ?? 0, weight)
            }
            for (mid, weight) in archive.negativeFeedback.penalizedOwnerWeights {
                mergedFeedback.penalizedOwnerWeights[mid] = max(
                    mergedFeedback.penalizedOwnerWeights[mid] ?? 0, weight)
            }
            for (kw, weight) in archive.negativeFeedback.penalizedKeywordWeights {
                mergedFeedback.penalizedKeywordWeights[kw] = max(
                    mergedFeedback.penalizedKeywordWeights[kw] ?? 0, weight)
            }
            state.negativeFeedback = mergedFeedback

            // Merge pinned regions and custom boosted keywords preserving existing order up to caps.
            var mergedPins = state.userPreferences.pinnedRegionIDs
            for regionID in archive.userPreferences.pinnedRegionIDs where !mergedPins.contains(regionID) {
                mergedPins.append(regionID)
            }
            var mergedKeywords = state.userPreferences.boostedKeywords
            for keyword in archive.userPreferences.boostedKeywords
            where !mergedKeywords.contains(where: { $0.lowercased() == keyword.lowercased() })
            {
                mergedKeywords.append(keyword)
            }
            state.userPreferences = DailyPicksUserPreferences(
                pinnedRegionIDs: mergedPins, boostedKeywords: mergedKeywords)

            // Merge video tags.
            for (bvid, tags) in archive.videoTagCache where !bvid.isEmpty && !tags.isEmpty {
                state.videoTagCache[bvid] = tags
            }
            if state.videoTagCache.count > Self.maxCachedTagBVIDs {
                let overflow = state.videoTagCache.count - Self.maxCachedTagBVIDs
                for key in state.videoTagCache.keys.sorted().prefix(overflow) {
                    state.videoTagCache.removeValue(forKey: key)
                }
            }

            // Merge stat snapshots retaining recent 7 days.
            let statCutoff = now.addingTimeInterval(-Self.statSnapshotRetentionSeconds)
            for (bvid, incomingSamples) in archive.statSnapshots {
                let combined = ((state.statSnapshots[bvid] ?? []) + incomingSamples)
                    .filter { $0.capturedAt >= statCutoff }
                    .sorted { $0.capturedAt < $1.capturedAt }
                if !combined.isEmpty {
                    state.statSnapshots[bvid] =
                        combined.count > 4 ? ([combined[0]] + Array(combined.suffix(3))) : combined
                }
            }

            // Merge 90-day history archive.
            state.archivedHistorySignals = Self.mergeHistorySignals(
                existing: state.archivedHistorySignals,
                incoming: archive.archivedHistorySignals,
                tagCache: state.videoTagCache,
                now: now)

            // Merge weekly reports keyed by (accountMID, weekKey).
            var reportMap: [String: DailyPicksWeeklyReport] = [:]
            for report in state.weeklyReports where !report.isInProgressPreview {
                reportMap["\(report.accountMID ?? 0)|\(report.weekKey)"] = report
            }
            for report in archive.weeklyReports where !report.isInProgressPreview {
                let key = "\(report.accountMID ?? 0)|\(report.weekKey)"
                if let existing = reportMap[key] {
                    if report.generatedAt > existing.generatedAt
                        || report.watchedVideoCount > existing.watchedVideoCount
                    {
                        reportMap[key] = report
                    }
                } else {
                    reportMap[key] = report
                }
            }
            state.weeklyReports = reportMap.values.sorted { $0.startDate > $1.startDate }
            if state.lastViewedWeeklyReportKey == nil {
                state.lastViewedWeeklyReportKey = archive.lastViewedWeeklyReportKey
            }

            let summary = DailyPicksBackupImportSummary(
                weeklyReportCount: state.weeklyReports.count,
                historySignalCount: state.archivedHistorySignals.count,
                snapshotBVIDCount: state.statSnapshots.count,
                tagBVIDCount: state.videoTagCache.count,
                negativeAdjustmentCount: state.negativeFeedback.totalAdjustmentCount)
            return (summary, true)
        }
    }

    func save(
        snapshot: DailyPicksSnapshot?,
        poolCache: DailyPicksDailyPoolCache?,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback? = nil,
        userPreferences: DailyPicksUserPreferences? = nil,
        statSnapshots: [String: [DailyPicksStatSample]]? = nil,
        videoTagCache: [String: [String]]? = nil
    ) {
        mutateState { existing in
            var updatedDailyArchives = existing.archivedDailySnapshots
            if let snapshot, !snapshot.isEmpty {
                updatedDailyArchives = Self.upsertArchivedDailySnapshot(snapshot, into: updatedDailyArchives)
            }
            existing = DailyPicksPersistedState(
                snapshot: snapshot,
                poolCache: poolCache,
                signalCache: signalCache ?? existing.signalCache,
                negativeFeedback: negativeFeedback ?? existing.negativeFeedback,
                userPreferences: userPreferences ?? existing.userPreferences,
                statSnapshots: statSnapshots ?? existing.statSnapshots,
                videoTagCache: videoTagCache ?? existing.videoTagCache,
                archivedHistorySignals: existing.archivedHistorySignals,
                weeklyReports: existing.weeklyReports,
                lastViewedWeeklyReportKey: existing.lastViewedWeeklyReportKey,
                archivedDailySnapshots: updatedDailyArchives)
            return ((), true)
        }
    }

    func saveNegativeFeedback(_ feedback: DailyPicksNegativeFeedback) {
        mutateState { existing in
            existing.negativeFeedback = feedback
            return ((), true)
        }
    }

    func saveUserPreferences(_ preferences: DailyPicksUserPreferences) {
        mutateState { existing in
            existing.userPreferences = preferences
            return ((), true)
        }
    }

    func clearDailyCachesPreservingFeedback() {
        mutateState { existing in
            existing = DailyPicksPersistedState(
                negativeFeedback: existing.negativeFeedback,
                userPreferences: existing.userPreferences,
                statSnapshots: existing.statSnapshots,
                videoTagCache: existing.videoTagCache,
                archivedHistorySignals: existing.archivedHistorySignals,
                weeklyReports: existing.weeklyReports,
                lastViewedWeeklyReportKey: existing.lastViewedWeeklyReportKey,
                archivedDailySnapshots: existing.archivedDailySnapshots)
            return ((), true)
        }
    }

    func clearAll() {
        let revisionAtClear = state.withLock { s -> UInt64 in
            s.flushScheduleGeneration &+= 1
            s.isFlushScheduled = false
            s.needsWeeklyReportReconcile = false
            s.pendingWeeklyReconcileAccountMIDs.removeAll()
            s.pendingWeeklyReconcileNow = nil
            s.cachedState = DailyPicksPersistedState()
            s.hasLoadedFromDisk = true
            s.pendingDiskPayload = nil
            s.stateRevision &+= 1
            return s.stateRevision
        }
        let url = stateFileURL

        if writesSynchronously {
            writeQueue.sync { [weak self] in
                guard let self, self.currentRevision == revisionAtClear else { return }
                try? FileManager.default.removeItem(at: url)
            }
        } else {
            writeQueue.async { [weak self] in
                guard let self, self.currentRevision == revisionAtClear else { return }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func mergeHistorySignals(
        existing: [DailyPicksSignalEntry],
        incoming: [DailyPicksSignalEntry],
        tagCache: [String: [String]],
        now: Date
    ) -> [DailyPicksSignalEntry] {
        let cutoff = now.addingTimeInterval(-historyArchiveRetentionSeconds)
        var byKey: [String: DailyPicksSignalEntry] = [:]
        for item in (existing + incoming) where item.kind == .history && item.timestamp >= cutoff {
            let dayKey = DailyPicksDayKey.string(for: item.timestamp)
            let bvid = item.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let dedupKey = bvid.isEmpty ? "\(dayKey)|\(item.title)" : "\(dayKey)|\(bvid)"
            let enrichedTags =
                !item.tags.isEmpty ? item.tags : (!bvid.isEmpty ? (tagCache[bvid] ?? []) : [])
            let candidate = enrichedTags.isEmpty ? item : item.withTags(enrichedTags)
            if let prev = byKey[dedupKey] {
                let mergedCompletion: Double? = switch (prev.completionRatio, candidate.completionRatio) {
                case (let lhs?, let rhs?): max(lhs, rhs)
                case (let lhs?, nil): lhs
                case (nil, let rhs?): rhs
                case (nil, nil): nil
                }
                let mergedTags = !candidate.tags.isEmpty ? candidate.tags : prev.tags
                let newer = candidate.timestamp >= prev.timestamp ? candidate : prev
                let resolvedTID = (newer.tid ?? 0) > 0 ? newer.tid : (prev.tid ?? candidate.tid)
                let resolvedTName =
                    (newer.tname?.isEmpty == false) ? newer.tname : (prev.tname ?? candidate.tname)
                byKey[dedupKey] = DailyPicksSignalEntry(
                    bvid: newer.bvid, aid: newer.aid ?? prev.aid ?? candidate.aid, title: newer.title,
                    ownerMID: newer.ownerMID ?? prev.ownerMID ?? candidate.ownerMID,
                    ownerName: newer.ownerName ?? prev.ownerName ?? candidate.ownerName,
                    tid: resolvedTID, tname: resolvedTName,
                    duration: newer.duration ?? prev.duration ?? candidate.duration,
                    timestamp: max(prev.timestamp, candidate.timestamp),
                    completionRatio: mergedCompletion,
                    kind: .history,
                    tags: mergedTags)
            } else {
                byKey[dedupKey] = candidate
            }
        }
        return Array(
            byKey.values
                .sorted { $0.timestamp > $1.timestamp }
                .prefix(maxArchivedHistorySignals))
    }

    private static func upsertArchivedDailySnapshot(
        _ snapshot: DailyPicksSnapshot,
        into existing: [DailyPicksSnapshot]
    ) -> [DailyPicksSnapshot] {
        let sameAccount: (DailyPicksSnapshot) -> Bool = {
            $0.accountMID == snapshot.accountMID && $0.isSignedIn == snapshot.isSignedIn
        }
        var currentAccount = existing.filter { sameAccount($0) && $0.dayKey != snapshot.dayKey }
        currentAccount.append(snapshot)
        let keptCurrent = Array(
            currentAccount
                .sorted { $0.dayKey > $1.dayKey }
                .prefix(maxArchivedDailySnapshotsPerAccount))
        let others = existing.filter { !sameAccount($0) }
        return keptCurrent + others
    }

    private static func upsertSingleHistorySignal(
        _ item: DailyPicksSignalEntry,
        into existing: [DailyPicksSignalEntry],
        tagCache: [String: [String]],
        now: Date
    ) -> [DailyPicksSignalEntry] {
        let cutoff = now.addingTimeInterval(-historyArchiveRetentionSeconds)
        guard item.kind == .history, item.timestamp >= cutoff else { return existing }
        let dayKey = DailyPicksDayKey.string(for: item.timestamp)
        let bvid = item.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetKey = bvid.isEmpty ? "\(dayKey)|\(item.title)" : "\(dayKey)|\(bvid)"
        let enrichedTags = !item.tags.isEmpty ? item.tags : (!bvid.isEmpty ? (tagCache[bvid] ?? []) : [])
        let candidate = enrichedTags.isEmpty ? item : item.withTags(enrichedTags)

        var result = existing
        var matchedIndex: Int?
        for idx in result.indices {
            let entry = result[idx]
            let entryDay = DailyPicksDayKey.string(for: entry.timestamp)
            let entryBVID = entry.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let entryKey = entryBVID.isEmpty ? "\(entryDay)|\(entry.title)" : "\(entryDay)|\(entryBVID)"
            if entryKey == targetKey {
                matchedIndex = idx
                break
            }
        }
        if let matchedIndex {
            let prev = result[matchedIndex]
            let mergedCompletion: Double? = switch (prev.completionRatio, candidate.completionRatio) {
            case (let lhs?, let rhs?): max(lhs, rhs)
            case (let lhs?, nil): lhs
            case (nil, let rhs?): rhs
            case (nil, nil): nil
            }
            let mergedTags = !candidate.tags.isEmpty ? candidate.tags : prev.tags
            let newer = candidate.timestamp >= prev.timestamp ? candidate : prev
            let resolvedTID = (newer.tid ?? 0) > 0 ? newer.tid : (prev.tid ?? candidate.tid)
            let resolvedTName =
                (newer.tname?.isEmpty == false) ? newer.tname : (prev.tname ?? candidate.tname)
            let merged = DailyPicksSignalEntry(
                bvid: newer.bvid, aid: newer.aid ?? prev.aid ?? candidate.aid, title: newer.title,
                ownerMID: newer.ownerMID ?? prev.ownerMID ?? candidate.ownerMID,
                ownerName: newer.ownerName ?? prev.ownerName ?? candidate.ownerName,
                tid: resolvedTID, tname: resolvedTName,
                duration: newer.duration ?? prev.duration ?? candidate.duration,
                timestamp: max(prev.timestamp, candidate.timestamp),
                completionRatio: mergedCompletion,
                kind: .history,
                tags: mergedTags)
            result.remove(at: matchedIndex)
            let insertIdx = result.firstIndex(where: { $0.timestamp <= merged.timestamp }) ?? result.endIndex
            result.insert(merged, at: insertIdx)
        } else {
            let insertIdx = result.firstIndex(where: { $0.timestamp <= candidate.timestamp }) ?? result.endIndex
            result.insert(candidate, at: insertIdx)
        }
        if result.last.map({ $0.timestamp < cutoff }) == true {
            result.removeAll { $0.timestamp < cutoff }
        }
        if result.count > maxArchivedHistorySignals {
            result.removeLast(result.count - maxArchivedHistorySignals)
        }
        return result
    }

    private func reconcilePendingWeeklyReportsIfNeeded(
        ensuringAccountMID: Int? = nil,
        calendar: Calendar = .current,
        now: Date = Date()
    ) {
        let snapshot: (history: [DailyPicksSignalEntry], reports: [DailyPicksWeeklyReport], accounts: [Int?], effectiveNow: Date, baseRevision: UInt64)? =
            state.withLock { s in
                guard s.needsWeeklyReportReconcile, let current = s.cachedState else { return nil }
                var accounts = s.pendingWeeklyReconcileAccountMIDs
                if let ensuringAccountMID { accounts.insert(ensuringAccountMID) }
                if accounts.isEmpty { accounts.insert(nil) }
                return (
                    current.archivedHistorySignals,
                    current.weeklyReports,
                    Array(accounts),
                    s.pendingWeeklyReconcileNow ?? now,
                    s.stateRevision
                )
            }
        guard let snapshot else { return }
        // Reconcile off the unfair lock so concurrent readers are never stalled.
        var reconciled = snapshot.reports
        for accountMID in snapshot.accounts {
            reconciled = DailyPicksWeeklyReportBuilder.reconcileArchivedReports(
                existingReports: reconciled,
                signals: snapshot.history,
                accountMID: accountMID,
                calendar: calendar,
                now: snapshot.effectiveNow)
        }
        let updatedReports = reconciled
        state.withLock { s in
            guard var current = s.cachedState else { return }
            current.weeklyReports = updatedReports
            s.cachedState = current
            if s.pendingDiskPayload != nil {
                s.pendingDiskPayload = current
            }
            if s.stateRevision == snapshot.baseRevision {
                s.needsWeeklyReportReconcile = false
                s.pendingWeeklyReconcileAccountMIDs.removeAll()
                s.pendingWeeklyReconcileNow = nil
            }
        }
    }

    private func mutateState<T: Sendable>(
        flushDelay: TimeInterval = DailyPicksDiskStore.standardFlushDelaySeconds,
        _ transform: @Sendable (inout DailyPicksPersistedState) -> (value: T, shouldWrite: Bool)
    ) -> T {
        _ = loadState()
        let effectiveDelay = max(0, flushDelay)
        let (value, shouldWrite, scheduledGeneration) = state.withLock { s -> (T, Bool, UInt64?) in
            var working = s.cachedState ?? DailyPicksPersistedState()
            let (result, dirty) = transform(&working)
            guard dirty else { return (result, false, nil) }
            s.cachedState = working
            s.hasLoadedFromDisk = true
            s.stateRevision &+= 1
            s.pendingDiskPayload = working
            if writesSynchronously {
                return (result, true, nil)
            }
            if s.isFlushScheduled, effectiveDelay >= Self.globalPlaybackFlushDelaySeconds {
                // Keep an already-scheduled faster or existing flush window rather than starving it.
                return (result, true, nil)
            }
            s.flushScheduleGeneration &+= 1
            s.isFlushScheduled = true
            return (result, true, s.flushScheduleGeneration)
        }
        if shouldWrite {
            if writesSynchronously {
                writeQueue.sync {
                    drainPendingDiskWrite()
                }
            } else if let scheduledGeneration {
                writeQueue.asyncAfter(deadline: .now() + effectiveDelay) { [weak self] in
                    self?.drainScheduledDiskWrite(expectedGeneration: scheduledGeneration)
                }
            }
        }
        return value
    }

    private func drainScheduledDiskWrite(expectedGeneration: UInt64) {
        let shouldRun = state.withLock { $0.flushScheduleGeneration == expectedGeneration }
        guard shouldRun else { return }
        reconcilePendingWeeklyReportsIfNeeded()
        drainPendingDiskWrite()
    }

    private func drainPendingDiskWrite() {
        let payload = state.withLock { s -> DailyPicksPersistedState? in
            let next = s.pendingDiskPayload
            s.pendingDiskPayload = nil
            s.isFlushScheduled = false
            return next
        }
        if let payload {
            persistPayloadToDisk(payload)
        }
    }

    private func persistPayloadToDisk(_ payload: DailyPicksPersistedState) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let data = try encoder.encode(payload)
            try data.write(to: stateFileURL, options: [.atomic])
        } catch {
            // Best-effort local cache write; never crash UI on disk errors.
        }
    }
}
