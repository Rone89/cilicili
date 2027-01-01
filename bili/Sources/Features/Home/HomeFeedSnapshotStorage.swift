import Foundation
import OSLog

nonisolated struct HomeFeedSnapshot: Codable, Sendable {
    let savedAt: Date
    let lastSeenMarkerIndex: Int?
    let videos: [HomeFeedCachedVideo]
}

nonisolated struct HomeFeedSnapshotRestore: Sendable {
    let videos: [VideoItem]
    let lastSeenMarkerIndex: Int?
}

nonisolated struct HomeFeedCachedOwner: Codable, Sendable {
    let mid: Int
    let name: String
    let face: String?
    init(owner: VideoOwner) {
        mid = owner.mid
        name = owner.name
        face = owner.face
    }
    var videoOwner: VideoOwner { VideoOwner(mid: mid, name: name, face: face) }
}

nonisolated struct HomeFeedCachedStat: Codable, Sendable {
    let view, danmaku, reply, like, coin, favorite: Int?
    init(stat: VideoStat) {
        view = stat.view
        danmaku = stat.danmaku
        reply = stat.reply
        like = stat.like
        coin = stat.coin
        favorite = stat.favorite
    }
    var videoStat: VideoStat {
        VideoStat(view: view, danmaku: danmaku, reply: reply, like: like, coin: coin, favorite: favorite)
    }
}

nonisolated struct HomeFeedCachedVideo: Codable, Sendable {
    let bvid: String
    let aid: Int?
    let title: String
    let pic, desc: String?
    let duration, pubdate: Int?
    let owner: HomeFeedCachedOwner?
    let stat: HomeFeedCachedStat?
    let cid: Int?
    let recommendReason: String?
    let recommendationFeedback: HomeRecommendationFeedbackMetadata?
    init(video: VideoItem) {
        bvid = video.bvid
        aid = video.aid
        title = video.title
        pic = video.pic
        desc = video.desc
        duration = video.duration
        pubdate = video.pubdate
        owner = video.owner.map(HomeFeedCachedOwner.init(owner:))
        stat = video.stat.map(HomeFeedCachedStat.init(stat:))
        cid = video.cid
        recommendReason = video.recommendReason
        recommendationFeedback = video.recommendationFeedback
    }
    var videoItem: VideoItem {
        VideoItem(
            bvid: bvid, aid: aid, title: title, pic: pic, desc: desc, duration: duration, pubdate: pubdate,
            owner: owner?.videoOwner, stat: stat?.videoStat, cid: cid, pages: nil, dimension: nil,
            recommendReason: recommendReason, recommendationFeedback: recommendationFeedback)
    }
}

nonisolated enum HomeFeedSnapshotCache {
    static let maxAge: TimeInterval = 8 * 60 * 60
    static let directoryURL = URL.cachesDirectory.appending(path: "HomeFeedSnapshots", directoryHint: .isDirectory)
    private static let logger = Logger(subsystem: "cc.bili", category: "HomeRecommend")
    static func load(
        mode: HomeFeedMode, guestModeEnabled: Bool, recommendSource: HomeRecommendFeedSourcePreference,
        accountIdentityKey: String
    ) -> HomeFeedSnapshotRestore? {
        if let snapshot = loadDiskSnapshot(
            mode: mode, guestModeEnabled: guestModeEnabled, recommendSource: recommendSource,
            accountIdentityKey: accountIdentityKey)
        {
            logHit(
                storage: "disk", mode: mode, source: recommendSource, guest: guestModeEnabled,
                identity: accountIdentityKey, snapshot: snapshot)
            return HomeFeedSnapshotRestore(
                videos: snapshot.videos.map(\.videoItem), lastSeenMarkerIndex: snapshot.lastSeenMarkerIndex)
        }
        let legacy = legacyKey(mode: mode, guestModeEnabled: guestModeEnabled)
        guard let data = UserDefaults.standard.data(forKey: legacy),
            let snapshot = try? JSONDecoder.bili.decode(HomeFeedSnapshot.self, from: data),
            Date().timeIntervalSince(snapshot.savedAt) < maxAge
        else {
            logger.info(
                "snapshot hit=0 mode=\(mode.rawValue, privacy: .public) source=\(recommendSource.rawValue, privacy: .public) guest=\(guestModeEnabled, privacy: .public) identity=\(accountIdentityKey, privacy: .public)"
            )
            return nil
        }
        logHit(
            storage: "legacy", mode: mode, source: recommendSource, guest: guestModeEnabled,
            identity: accountIdentityKey, snapshot: snapshot)
        save(
            snapshot: snapshot, mode: mode, guestModeEnabled: guestModeEnabled, recommendSource: recommendSource,
            accountIdentityKey: accountIdentityKey)
        UserDefaults.standard.removeObject(forKey: legacy)
        return HomeFeedSnapshotRestore(
            videos: snapshot.videos.map(\.videoItem), lastSeenMarkerIndex: snapshot.lastSeenMarkerIndex)
    }
    static func save(
        videos: [VideoItem], mode: HomeFeedMode, guestModeEnabled: Bool,
        recommendSource: HomeRecommendFeedSourcePreference, accountIdentityKey: String, lastSeenMarkerIndex: Int?
    ) {
        let cached = Array(videos.prefix(48))
        let normalizedMarker =
            (lastSeenMarkerIndex != nil && lastSeenMarkerIndex! > 0 && lastSeenMarkerIndex! < cached.count)
            ? lastSeenMarkerIndex : nil
        let snapshot = HomeFeedSnapshot(
            savedAt: Date(), lastSeenMarkerIndex: normalizedMarker, videos: cached.map(HomeFeedCachedVideo.init(video:))
        )
        save(
            snapshot: snapshot, mode: mode, guestModeEnabled: guestModeEnabled, recommendSource: recommendSource,
            accountIdentityKey: accountIdentityKey)
    }
    static func loadDiskSnapshot(
        mode: HomeFeedMode, guestModeEnabled: Bool, recommendSource: HomeRecommendFeedSourcePreference,
        accountIdentityKey: String
    ) -> HomeFeedSnapshot? {
        let url = snapshotURL(
            mode: mode, guestModeEnabled: guestModeEnabled, recommendSource: recommendSource,
            accountIdentityKey: accountIdentityKey)
        guard let data = try? Data(contentsOf: url),
            let snapshot = try? JSONDecoder.bili.decode(HomeFeedSnapshot.self, from: data)
        else { return nil }
        guard Date().timeIntervalSince(snapshot.savedAt) < maxAge else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return snapshot
    }
    static func save(
        snapshot: HomeFeedSnapshot, mode: HomeFeedMode, guestModeEnabled: Bool,
        recommendSource: HomeRecommendFeedSourcePreference, accountIdentityKey: String
    ) {
        guard let data = try? JSONEncoder.bili.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try? data.write(
            to: snapshotURL(
                mode: mode, guestModeEnabled: guestModeEnabled, recommendSource: recommendSource,
                accountIdentityKey: accountIdentityKey), options: [.atomic])
        pruneExpiredSnapshots()
    }
    static func snapshotURL(
        mode: HomeFeedMode, guestModeEnabled: Bool, recommendSource: HomeRecommendFeedSourcePreference,
        accountIdentityKey: String
    ) -> URL {
        let source = mode == .recommend ? recommendSource.rawValue : "default"
        let identity = mode == .recommend ? safePathComponent(accountIdentityKey) : "default"
        return directoryURL.appending(
            path: "\(mode.rawValue)-source-\(source)-guest-\(guestModeEnabled ? "1" : "0")-identity-\(identity).json")
    }
    static func legacyKey(mode: HomeFeedMode, guestModeEnabled: Bool) -> String {
        "cc.bili.home.snapshot.\(mode.rawValue).guest-\(guestModeEnabled ? "1" : "0")"
    }
    static func clearAll() { try? FileManager.default.removeItem(at: directoryURL) }
    static func pruneExpiredSnapshots(now: Date = Date()) {
        guard
            let urls = try? FileManager.default.contentsOfDirectory(
                at: directoryURL, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])
        else { return }
        for url in urls {
            let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modifiedAt, now.timeIntervalSince(modifiedAt) > maxAge * 2 {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    private static func safePathComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(scalars).trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        return result.isEmpty ? "default" : result
    }
    private static func logHit(
        storage: String, mode: HomeFeedMode, source: HomeRecommendFeedSourcePreference, guest: Bool, identity: String,
        snapshot: HomeFeedSnapshot
    ) {
        let age = Int(Date().timeIntervalSince(snapshot.savedAt))
        logger.info(
            "snapshot hit=1 storage=\(storage, privacy: .public) mode=\(mode.rawValue, privacy: .public) source=\(source.rawValue, privacy: .public) guest=\(guest, privacy: .public) identity=\(identity, privacy: .public) count=\(snapshot.videos.count, privacy: .public) ageSeconds=\(age, privacy: .public)"
        )
    }
}

nonisolated struct HomeFeedSnapshotContext: Hashable, Sendable {
    let mode: HomeFeedMode
    let guestModeEnabled: Bool
    let recommendSource: HomeRecommendFeedSourcePreference
    let accountIdentityKey: String
}

nonisolated protocol HomeFeedSnapshotStoring: Sendable {
    func save(videos: [VideoItem], context: HomeFeedSnapshotContext, lastSeenMarkerIndex: Int?)
    func load(context: HomeFeedSnapshotContext) async -> HomeFeedSnapshotRestore?
}

nonisolated final class HomeFeedSnapshotStorage: HomeFeedSnapshotStoring, @unchecked Sendable {
    static let shared = HomeFeedSnapshotStorage()
    private struct PendingSave {
        let revision: UInt64
        let videos: [VideoItem]
        let marker: Int?
    }
    private let queue = DispatchQueue(label: "cc.bili.home-snapshots", qos: .utility)
    private let delay: TimeInterval
    private let read: @Sendable (HomeFeedSnapshotContext) -> HomeFeedSnapshotRestore?
    private let write: @Sendable ([VideoItem], HomeFeedSnapshotContext, Int?) -> Void
    private let removeAll: @Sendable () -> Void
    private var revision: UInt64 = 0
    private var pending: [HomeFeedSnapshotContext: PendingSave] = [:]
    init(
        delay: TimeInterval = 0.3,
        read: @escaping @Sendable (HomeFeedSnapshotContext) -> HomeFeedSnapshotRestore? = { context in
            HomeFeedSnapshotCache.load(
                mode: context.mode, guestModeEnabled: context.guestModeEnabled,
                recommendSource: context.recommendSource, accountIdentityKey: context.accountIdentityKey)
        },
        write: @escaping @Sendable ([VideoItem], HomeFeedSnapshotContext, Int?) -> Void = { videos, context, marker in
            HomeFeedSnapshotCache.save(
                videos: videos, mode: context.mode, guestModeEnabled: context.guestModeEnabled,
                recommendSource: context.recommendSource, accountIdentityKey: context.accountIdentityKey,
                lastSeenMarkerIndex: marker)
        }, removeAll: @escaping @Sendable () -> Void = { HomeFeedSnapshotCache.clearAll() }
    ) {
        self.delay = max(0, delay)
        self.read = read
        self.write = write
        self.removeAll = removeAll
    }
    func save(videos: [VideoItem], context: HomeFeedSnapshotContext, lastSeenMarkerIndex: Int?) {
        let boundedVideos = Array(videos.prefix(48))
        queue.async { [self] in
            revision &+= 1
            let savedRevision = revision
            pending[context] = PendingSave(revision: savedRevision, videos: boundedVideos, marker: lastSeenMarkerIndex)
            queue.asyncAfter(deadline: .now() + delay) { [self] in
                if pending[context]?.revision == savedRevision { flush(context: context) }
            }
        }
    }
    func load(context: HomeFeedSnapshotContext) async -> HomeFeedSnapshotRestore? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                flush(context: context)
                continuation.resume(returning: read(context))
            }
        }
    }
    func clear() {
        queue.async { [self] in
            pending.removeAll()
            removeAll()
        }
    }
    func flushPendingSaves() {
        queue.async { [self] in for context in Array(pending.keys) { flush(context: context) } }
    }
    func waitForPendingOperations() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }
    private func flush(context: HomeFeedSnapshotContext) {
        if let save = pending.removeValue(forKey: context) { write(save.videos, context, save.marker) }
    }
}

@MainActor struct HomeFeedSnapshotCoordinator {
    let libraryStore: LibraryStore
    let sessionStore: SessionStore
    let storage: any HomeFeedSnapshotStoring
    func context(mode: HomeFeedMode) -> HomeFeedSnapshotContext {
        HomeFeedSnapshotContext(
            mode: mode, guestModeEnabled: libraryStore.guestModeEnabled,
            recommendSource: libraryStore.homeRecommendFeedSourcePreference,
            accountIdentityKey: sessionStore.recommendCacheIdentityKey(
                guestModeEnabled: libraryStore.guestModeEnabled,
                multiAccountEnabled: libraryStore.multiAccountEnabled))
    }
    func load(mode: HomeFeedMode) async -> HomeFeedSnapshotRestore? {
        let requestedContext = context(mode: mode)
        let credentialVersion = sessionStore.playbackCredentialVersion
        let recommendVersion = sessionStore.recommendAccountCredentialVersion
        let snapshot = await storage.load(context: requestedContext)
        guard !Task.isCancelled, credentialVersion == sessionStore.playbackCredentialVersion,
            recommendVersion == sessionStore.recommendAccountCredentialVersion,
            requestedContext == context(mode: mode)
        else { return nil }
        return snapshot
    }
    func save(videos: [VideoItem], mode: HomeFeedMode, lastSeenMarkerIndex: Int? = nil) {
        storage.save(videos: videos, context: context(mode: mode), lastSeenMarkerIndex: lastSeenMarkerIndex)
    }
}
