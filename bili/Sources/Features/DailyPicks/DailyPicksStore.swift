import Foundation

nonisolated struct DailyPicksPersistedState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 3

    let schemaVersion: Int
    var snapshot: DailyPicksSnapshot?
    var poolCache: DailyPicksDailyPoolCache?
    var signalCache: DailyPicksSignalCache?
    var negativeFeedback: DailyPicksNegativeFeedback
    /// Per-BVID point-in-time engagement snapshots retained up to 7 days for 24h growth measurement.
    var statSnapshots: [String: [DailyPicksStatSample]]
    /// Per-BVID real Bilibili video tags cached locally to minimize `/x/tag/archive/tags` traffic.
    var videoTagCache: [String: [String]]

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        snapshot: DailyPicksSnapshot? = nil,
        poolCache: DailyPicksDailyPoolCache? = nil,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback = .empty,
        statSnapshots: [String: [DailyPicksStatSample]] = [:],
        videoTagCache: [String: [String]] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.snapshot = snapshot
        self.poolCache = poolCache
        self.signalCache = signalCache
        self.negativeFeedback = negativeFeedback
        self.statSnapshots = statSnapshots
        self.videoTagCache = videoTagCache
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        snapshot = try? c.decodeIfPresent(DailyPicksSnapshot.self, forKey: .snapshot)
        poolCache = try? c.decodeIfPresent(DailyPicksDailyPoolCache.self, forKey: .poolCache)
        signalCache = try? c.decodeIfPresent(DailyPicksSignalCache.self, forKey: .signalCache)
        negativeFeedback =
            (try? c.decodeIfPresent(DailyPicksNegativeFeedback.self, forKey: .negativeFeedback)) ?? .empty
        statSnapshots =
            (try? c.decodeIfPresent([String: [DailyPicksStatSample]].self, forKey: .statSnapshots)) ?? [:]
        videoTagCache =
            (try? c.decodeIfPresent([String: [String]].self, forKey: .videoTagCache)) ?? [:]
    }
}

/// Pure local JSON persistence for Daily Picks snapshots, same-day candidate pools, 6h personal signal cache,
/// 7-day engagement stat snapshots, real video tag cache, and on-device negative feedback.
nonisolated final class DailyPicksDiskStore: @unchecked Sendable {
    static let shared = DailyPicksDiskStore()
    static let maxTrackedStatBVIDs = 600
    static let maxCachedTagBVIDs = 400
    static let statSnapshotRetentionSeconds: TimeInterval = 7 * 86_400
    static let minimumSampleSpacingSeconds: TimeInterval = 30 * 60

    private let directoryURL: URL
    private let fileName = "daily-picks-state-v1.json"
    private let lock = NSLock()

    init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base =
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("DailyPicks", isDirectory: true)
        }
    }

    private var stateFileURL: URL {
        directoryURL.appendingPathComponent(fileName, isDirectory: false)
    }

    func loadState() -> DailyPicksPersistedState {
        lock.lock()
        defer { lock.unlock() }
        return loadStateUnlocked()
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

    func loadStatSnapshots() -> [String: [DailyPicksStatSample]] {
        loadState().statSnapshots
    }

    func loadVideoTagCache() -> [String: [String]] {
        loadState().videoTagCache
    }

    /// Merges newly fetched candidate engagement stats into the 7-day rolling snapshot table.
    /// Keeps the earliest retained baseline plus the most recent sample per BVID so 24h deltas stay accurate.
    @discardableResult
    func recordStatSnapshots(
        from candidates: [DailyPicksCandidate],
        now: Date = Date()
    ) -> [String: [DailyPicksStatSample]] {
        lock.lock()
        defer { lock.unlock() }
        var state = loadStateUnlocked()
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
                    // Keep the earliest timestamp untouched when there's only 1 recent baseline; refresh only higher stats.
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
                    // Preserve earliest baseline + last 3 points for accurate 12h–72h delta lookup.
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
        writeStateUnlocked(state)
        return updated
    }

    @discardableResult
    func mergeVideoTags(_ newEntries: [String: [String]]) -> [String: [String]] {
        lock.lock()
        defer { lock.unlock() }
        var state = loadStateUnlocked()
        guard !newEntries.isEmpty else { return state.videoTagCache }
        for (bvid, tags) in newEntries where !bvid.isEmpty && !tags.isEmpty {
            state.videoTagCache[bvid] = tags
        }
        if state.videoTagCache.count > Self.maxCachedTagBVIDs {
            let overflow = state.videoTagCache.count - Self.maxCachedTagBVIDs
            for key in state.videoTagCache.keys.sorted().prefix(overflow) {
                state.videoTagCache.removeValue(forKey: key)
            }
        }
        writeStateUnlocked(state)
        return state.videoTagCache
    }

    func save(
        snapshot: DailyPicksSnapshot?,
        poolCache: DailyPicksDailyPoolCache?,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback? = nil,
        statSnapshots: [String: [DailyPicksStatSample]]? = nil,
        videoTagCache: [String: [String]]? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        let existing = loadStateUnlocked()
        let next = DailyPicksPersistedState(
            snapshot: snapshot,
            poolCache: poolCache,
            signalCache: signalCache ?? existing.signalCache,
            negativeFeedback: negativeFeedback ?? existing.negativeFeedback,
            statSnapshots: statSnapshots ?? existing.statSnapshots,
            videoTagCache: videoTagCache ?? existing.videoTagCache)
        writeStateUnlocked(next)
    }

    func saveNegativeFeedback(_ feedback: DailyPicksNegativeFeedback) {
        lock.lock()
        defer { lock.unlock() }
        var existing = loadStateUnlocked()
        existing.negativeFeedback = feedback
        writeStateUnlocked(existing)
    }

    func clearDailyCachesPreservingFeedback() {
        lock.lock()
        defer { lock.unlock() }
        let existing = loadStateUnlocked()
        writeStateUnlocked(
            DailyPicksPersistedState(
                negativeFeedback: existing.negativeFeedback,
                statSnapshots: existing.statSnapshots,
                videoTagCache: existing.videoTagCache))
    }

    func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: stateFileURL)
    }

    private func loadStateUnlocked() -> DailyPicksPersistedState {
        guard let data = try? Data(contentsOf: stateFileURL) else {
            return DailyPicksPersistedState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let decoded = try? decoder.decode(DailyPicksPersistedState.self, from: data),
            decoded.schemaVersion >= 1,
            decoded.schemaVersion <= DailyPicksPersistedState.currentSchemaVersion
        else {
            return DailyPicksPersistedState()
        }
        return decoded
    }

    private func writeStateUnlocked(_ payload: DailyPicksPersistedState) {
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
