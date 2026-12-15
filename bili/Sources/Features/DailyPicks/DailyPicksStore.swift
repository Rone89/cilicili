import Foundation

nonisolated struct DailyPicksPersistedState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2

    let schemaVersion: Int
    var snapshot: DailyPicksSnapshot?
    var poolCache: DailyPicksDailyPoolCache?
    var signalCache: DailyPicksSignalCache?
    var negativeFeedback: DailyPicksNegativeFeedback

    init(
        schemaVersion: Int = Self.currentSchemaVersion,
        snapshot: DailyPicksSnapshot? = nil,
        poolCache: DailyPicksDailyPoolCache? = nil,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback = .empty
    ) {
        self.schemaVersion = schemaVersion
        self.snapshot = snapshot
        self.poolCache = poolCache
        self.signalCache = signalCache
        self.negativeFeedback = negativeFeedback
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
        snapshot = try? c.decodeIfPresent(DailyPicksSnapshot.self, forKey: .snapshot)
        poolCache = try? c.decodeIfPresent(DailyPicksDailyPoolCache.self, forKey: .poolCache)
        signalCache = try? c.decodeIfPresent(DailyPicksSignalCache.self, forKey: .signalCache)
        negativeFeedback =
            (try? c.decodeIfPresent(DailyPicksNegativeFeedback.self, forKey: .negativeFeedback)) ?? .empty
    }
}

/// Pure local JSON persistence for Daily Picks snapshots, same-day candidate pools, 6h personal signal cache,
/// and on-device negative feedback. Stored under Application Support and never leaves the device.
nonisolated final class DailyPicksDiskStore: @unchecked Sendable {
    static let shared = DailyPicksDiskStore()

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

    func save(
        snapshot: DailyPicksSnapshot?,
        poolCache: DailyPicksDailyPoolCache?,
        signalCache: DailyPicksSignalCache? = nil,
        negativeFeedback: DailyPicksNegativeFeedback? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        let existing = loadStateUnlocked()
        let next = DailyPicksPersistedState(
            snapshot: snapshot,
            poolCache: poolCache,
            signalCache: signalCache ?? existing.signalCache,
            negativeFeedback: negativeFeedback ?? existing.negativeFeedback)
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
        let feedback = loadStateUnlocked().negativeFeedback
        writeStateUnlocked(DailyPicksPersistedState(negativeFeedback: feedback))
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
