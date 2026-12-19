import Foundation

nonisolated struct AccountHistoryCursorDTO: Codable, Equatable, Sendable {
    let max: Int
    let viewAt: Int
}

nonisolated struct AccountVideoEntryDTO: Codable, Equatable, Sendable {
    let bvid: String
    let aid: Int?
    let title: String
    let pic: String?
    let duration: Int?
    let ownerMID: Int?
    let ownerName: String?
    let ownerFace: String?
    let viewCount: Int?
    let danmakuCount: Int?
    let replyCount: Int?
    let likeCount: Int?
    let coinCount: Int?
    let favoriteCount: Int?
    let cid: Int?
    let savedAt: TimeInterval
    let playbackTime: TimeInterval?
    let playbackDuration: TimeInterval?
    let pgcSeasonID: Int?
    let pgcEpisodeID: Int?
    let prefersPGCPlaceholder: Bool
    let historyBusiness: String?
    let historyOID: Int?
    let historyBadge: String?
    let historyRawKID: String?

    init(_ entry: AccountVideoEntry) {
        bvid = entry.bvid
        aid = entry.aid
        title = entry.title
        pic = entry.pic
        duration = entry.duration
        ownerMID = entry.owner?.mid
        ownerName = entry.owner?.name
        ownerFace = entry.owner?.face
        viewCount = entry.stat?.view
        danmakuCount = entry.stat?.danmaku
        replyCount = entry.stat?.reply
        likeCount = entry.stat?.like
        coinCount = entry.stat?.coin
        favoriteCount = entry.stat?.favorite
        cid = entry.cid
        savedAt = entry.savedAt.timeIntervalSince1970
        playbackTime = entry.playbackTime
        playbackDuration = entry.playbackDuration
        pgcSeasonID = entry.pgcSeasonID
        pgcEpisodeID = entry.pgcEpisodeID
        prefersPGCPlaceholder = entry.prefersPGCPlaceholder
        historyBusiness = entry.historyBusiness
        historyOID = entry.historyOID
        historyBadge = entry.historyBadge
        historyRawKID = entry.historyRawKID
    }

    func toEntry() -> AccountVideoEntry {
        let owner: VideoOwner? = (ownerMID != nil || ownerName != nil || ownerFace != nil)
            ? VideoOwner(mid: ownerMID ?? 0, name: ownerName ?? "", face: ownerFace) : nil
        let stat = VideoStat(
            view: viewCount, danmaku: danmakuCount, reply: replyCount,
            like: likeCount, coin: coinCount, favorite: favoriteCount)
        return AccountVideoEntry(
            bvid: bvid, aid: aid, title: title, pic: pic, duration: duration, owner: owner, stat: stat, cid: cid,
            savedAt: Date(timeIntervalSince1970: savedAt), playbackTime: playbackTime,
            playbackDuration: playbackDuration, pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID,
            prefersPGCPlaceholder: prefersPGCPlaceholder, historyBusiness: historyBusiness, historyOID: historyOID,
            historyBadge: historyBadge, historyRawKID: historyRawKID)
    }
}

nonisolated struct FavoriteFolderDTO: Codable, Equatable, Sendable {
    let id: Int
    let ownerMID: Int?
    let title: String?
    let favState: Int?
    let mediaCount: Int?
    let cover: String?
    let intro: String?
    let attr: Int?
    let state: Int?
    let ctime: Int?
    let mtime: Int?

    init(_ folder: FavoriteFolder) {
        id = folder.id
        ownerMID = folder.ownerMID
        title = folder.title
        favState = folder.favState
        mediaCount = folder.mediaCount
        cover = folder.cover
        intro = folder.intro
        attr = folder.attr
        state = folder.state
        ctime = folder.ctime
        mtime = folder.mtime
    }

    func toFolder() -> FavoriteFolder {
        FavoriteFolder(
            id: id, ownerMID: ownerMID, title: title, favState: favState, mediaCount: mediaCount,
            cover: cover, intro: intro, attr: attr, state: state, ctime: ctime, mtime: mtime)
    }
}

nonisolated struct AccountLibraryHistorySnapshot: Codable, Equatable, Sendable {
    let version: Int
    let userMID: Int
    let savedAt: Date
    let entries: [AccountVideoEntryDTO]
    let cursor: AccountHistoryCursorDTO?
    let hasMore: Bool
}

nonisolated struct AccountLibraryVideoListSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let userMID: Int
    let savedAt: Date
    let entries: [AccountVideoEntryDTO]
    let hasMore: Bool
}

nonisolated struct AccountLibraryFavoritesSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let userMID: Int
    let savedAt: Date
    let folders: [FavoriteFolderDTO]
    let entries: [AccountVideoEntryDTO]
}

actor AccountLibrarySnapshotStore {
    static let shared = AccountLibrarySnapshotStore()
    static let schemaVersion = 1
    static let defaultTTL: TimeInterval = 24 * 60 * 60
    static let maximumEntriesPerList = 30
    static let maximumFoldersCount = 40

    private let directory: URL
    private let ttl: TimeInterval
    private let maximumFileCount: Int
    private let fileManager: FileManager
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        directory: URL = URL.cachesDirectory.appending(path: "AccountLibrarySnapshots", directoryHint: .isDirectory),
        ttl: TimeInterval = AccountLibrarySnapshotStore.defaultTTL,
        maximumFileCount: Int = 16,
        fileManager: FileManager = .default
    ) {
        self.directory = directory
        self.ttl = max(ttl, 0)
        self.maximumFileCount = max(maximumFileCount, 1)
        self.fileManager = fileManager
    }

    // MARK: - History

    func saveHistory(
        entries: [AccountVideoEntry],
        cursor: AccountHistoryCursor?,
        hasMore: Bool,
        userMID: Int,
        now: Date = Date()
    ) {
        guard userMID > 0, !entries.isEmpty else { return }
        let snapshot = AccountLibraryHistorySnapshot(
            version: Self.schemaVersion,
            userMID: userMID,
            savedAt: now,
            entries: entries.prefix(Self.maximumEntriesPerList).map(AccountVideoEntryDTO.init),
            cursor: cursor.map { AccountHistoryCursorDTO(max: $0.max, viewAt: $0.viewAt) },
            hasMore: hasMore)
        write(snapshot, key: "u\(userMID):history")
    }

    func loadHistory(userMID: Int, now: Date = Date()) -> AccountLibraryHistorySnapshot? {
        guard userMID > 0 else { return nil }
        guard let snapshot = read(AccountLibraryHistorySnapshot.self, key: "u\(userMID):history", now: now, surface: .history),
            snapshot.version == Self.schemaVersion, snapshot.userMID == userMID, !snapshot.entries.isEmpty
        else { return nil }
        guard now.timeIntervalSince(snapshot.savedAt) <= ttl else {
            try? fileManager.removeItem(at: fileURL(for: "u\(userMID):history"))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: .history)
            return nil
        }
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .history)
        return snapshot
    }

    // MARK: - Watch Later

    func saveWatchLater(entries: [AccountVideoEntry], userMID: Int, now: Date = Date()) {
        guard userMID > 0 else { return }
        let snapshot = AccountLibraryVideoListSnapshot(
            version: Self.schemaVersion,
            userMID: userMID,
            savedAt: now,
            entries: entries.prefix(Self.maximumEntriesPerList).map(AccountVideoEntryDTO.init),
            hasMore: false)
        write(snapshot, key: "u\(userMID):watchLater")
    }

    func loadWatchLater(userMID: Int, now: Date = Date()) -> AccountLibraryVideoListSnapshot? {
        guard userMID > 0 else { return nil }
        guard let snapshot = read(AccountLibraryVideoListSnapshot.self, key: "u\(userMID):watchLater", now: now, surface: .watchLater),
            snapshot.version == Self.schemaVersion, snapshot.userMID == userMID, !snapshot.entries.isEmpty
        else { return nil }
        guard now.timeIntervalSince(snapshot.savedAt) <= ttl else {
            try? fileManager.removeItem(at: fileURL(for: "u\(userMID):watchLater"))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: .watchLater)
            return nil
        }
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .watchLater)
        return snapshot
    }

    // MARK: - Favorites Root

    func saveFavorites(
        folders: [FavoriteFolder],
        entries: [AccountVideoEntry],
        userMID: Int,
        now: Date = Date()
    ) {
        guard userMID > 0 else { return }
        let snapshot = AccountLibraryFavoritesSnapshot(
            version: Self.schemaVersion,
            userMID: userMID,
            savedAt: now,
            folders: folders.prefix(Self.maximumFoldersCount).map(FavoriteFolderDTO.init),
            entries: entries.prefix(Self.maximumEntriesPerList).map(AccountVideoEntryDTO.init))
        write(snapshot, key: "u\(userMID):favorites")
    }

    func loadFavorites(userMID: Int, now: Date = Date()) -> AccountLibraryFavoritesSnapshot? {
        guard userMID > 0 else { return nil }
        guard let snapshot = read(AccountLibraryFavoritesSnapshot.self, key: "u\(userMID):favorites", now: now, surface: .favorites),
            snapshot.version == Self.schemaVersion, snapshot.userMID == userMID,
            (!snapshot.folders.isEmpty || !snapshot.entries.isEmpty)
        else { return nil }
        guard now.timeIntervalSince(snapshot.savedAt) <= ttl else {
            try? fileManager.removeItem(at: fileURL(for: "u\(userMID):favorites"))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: .favorites)
            return nil
        }
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .favorites)
        return snapshot
    }

    // MARK: - Favorite Folder Content

    func saveFavoriteFolder(
        folderID: Int,
        entries: [AccountVideoEntry],
        hasMore: Bool,
        userMID: Int,
        now: Date = Date()
    ) {
        guard userMID > 0, folderID > 0 else { return }
        let snapshot = AccountLibraryVideoListSnapshot(
            version: Self.schemaVersion,
            userMID: userMID,
            savedAt: now,
            entries: entries.prefix(Self.maximumEntriesPerList).map(AccountVideoEntryDTO.init),
            hasMore: hasMore)
        write(snapshot, key: "u\(userMID):folder:\(folderID)")
    }

    func loadFavoriteFolder(folderID: Int, userMID: Int, now: Date = Date()) -> AccountLibraryVideoListSnapshot? {
        guard userMID > 0, folderID > 0 else { return nil }
        guard let snapshot = read(
                AccountLibraryVideoListSnapshot.self, key: "u\(userMID):folder:\(folderID)", now: now,
                surface: .favoriteFolder),
            snapshot.version == Self.schemaVersion, snapshot.userMID == userMID, !snapshot.entries.isEmpty
        else { return nil }
        guard now.timeIntervalSince(snapshot.savedAt) <= ttl else {
            try? fileManager.removeItem(at: fileURL(for: "u\(userMID):folder:\(folderID)"))
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: .favoriteFolder)
            return nil
        }
        StartupAccelerationMetricsStore.shared.recordSnapshot(.hit, surface: .favoriteFolder)
        return snapshot
    }

    // MARK: - Cleanup

    func clearAll() {
        try? fileManager.removeItem(at: directory)
    }

    private func fileURL(for key: String) -> URL {
        let digest = BiliFastHexEncoder.sha256LowercaseHex(key)
        return directory.appending(path: "\(digest).json")
    }

    private func read<T: Decodable>(
        _ type: T.Type, key: String, now: Date, surface: SWRSnapshotSurface
    ) -> T? {
        let url = fileURL(for: key)
        guard let attrs = (try? url.resourceValues(forKeys: [.contentModificationDateKey])),
            let modifiedAt = attrs.contentModificationDate
        else {
            StartupAccelerationMetricsStore.shared.recordSnapshot(.miss, surface: surface)
            return nil
        }
        if now.timeIntervalSince(modifiedAt) > ttl {
            try? fileManager.removeItem(at: url)
            StartupAccelerationMetricsStore.shared.recordSnapshot(.expired, surface: surface)
            return nil
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let decoded = try? decoder.decode(type, from: data)
        else {
            StartupAccelerationMetricsStore.shared.recordSnapshot(.miss, surface: surface)
            return nil
        }
        return decoded
    }

    private func write<T: Encodable>(_ value: T, key: String) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(value)
            try data.write(to: fileURL(for: key), options: .atomic)
            trimIfNeeded()
        } catch {}
    }

    private func trimIfNeeded() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]),
            files.count > maximumFileCount
        else { return }
        let modDate: (URL) -> Date = {
            (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        files.sorted { modDate($0) > modDate($1) }.dropFirst(maximumFileCount).forEach {
            try? fileManager.removeItem(at: $0)
        }
    }
}
