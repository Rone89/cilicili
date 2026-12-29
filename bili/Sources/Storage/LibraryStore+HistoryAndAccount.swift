import Combine
import Foundation
import Observation

@Observable @MainActor final class LibraryAccountState {
    var incognitoModeEnabled = false
    var guestModeEnabled = false
    var multiAccountEnabled = true
    var accountLibraryChangeRevision = 0
    var accountFavoriteChangeRevision = 0
    var accountWatchLaterChangeRevision = 0

    @ObservationIgnored let guestModeEnabledSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let multiAccountEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let accountFavoriteChangeRevisionSubject = CurrentValueSubject<Int, Never>(0)
    @ObservationIgnored let accountWatchLaterChangeRevisionSubject = CurrentValueSubject<Int, Never>(0)
}

extension LibraryStore {
    var incognitoModeEnabled: Bool { accountState.incognitoModeEnabled }
    @available(*, deprecated, message: "Use multiAccountEnabled") var multiAccountExperimentEnabled: Bool {
        multiAccountEnabled
    }
    var accountLibraryChangeRevision: Int { accountState.accountLibraryChangeRevision }

    var hasDecodedPlaybackProgress: Bool { hasLoadedPlaybackProgress }

    func ensurePlaybackProgressLoaded() {
        guard !hasLoadedPlaybackProgress else { return }
        hasLoadedPlaybackProgress = true
        if let data = userDefaults.data(forKey: Self.playbackProgressByBVIDKey),
            let progress = try? JSONDecoder.bili.decode([String: StoredPlaybackProgress].self, from: data)
        {
            playbackProgressByBVID = progress
        }
    }

    func ensurePGCIdentitiesLoaded() {
        guard !hasLoadedPGCIdentities else { return }
        hasLoadedPGCIdentities = true
        if let data = userDefaults.data(forKey: Self.pgcIdentityByBVIDKey),
            let decoded = try? JSONDecoder.bili.decode([String: StoredPGCIdentity].self, from: data)
        {
            pgcIdentityByBVID = decoded
        }
    }

    func recordPGCIdentity(bvid: String, seasonID: Int?, episodeID: Int?) {
        let validSeasonID = (seasonID ?? 0) > 0 ? seasonID : nil
        let validEpisodeID = (episodeID ?? 0) > 0 ? episodeID : nil
        guard !incognitoModeEnabled, let normalizedBVID = bvid.trimmedNil,
            validSeasonID != nil || validEpisodeID != nil
        else { return }
        ensurePGCIdentitiesLoaded()
        let existing = pgcIdentityByBVID[normalizedBVID]
        let mergedSeasonID = validSeasonID ?? existing?.pgcSeasonID
        let mergedEpisodeID = validEpisodeID ?? existing?.pgcEpisodeID
        if let existing, existing.pgcSeasonID == mergedSeasonID, existing.pgcEpisodeID == mergedEpisodeID { return }
        pgcIdentityByBVID[normalizedBVID] = StoredPGCIdentity(
            bvid: normalizedBVID, pgcSeasonID: mergedSeasonID, pgcEpisodeID: mergedEpisodeID, updatedAt: Date())
        persistPGCIdentities()
    }

    func enrichedVideoWithLocalPGCIdentity(_ video: VideoItem) -> VideoItem {
        if (video.pgcSeasonID ?? 0) > 0 && (video.pgcEpisodeID ?? 0) > 0 { return video }
        guard let normalizedBVID = video.bvid.trimmedNil else { return video }
        ensurePGCIdentitiesLoaded()
        ensurePlaybackProgressLoaded()
        let cachedPGC = pgcIdentityByBVID[normalizedBVID]
        let cachedProgress = playbackProgressByBVID[normalizedBVID]
        let resolvedSeasonID = video.pgcSeasonID ?? cachedPGC?.pgcSeasonID ?? cachedProgress?.pgcSeasonID
        let resolvedEpisodeID = video.pgcEpisodeID ?? cachedPGC?.pgcEpisodeID ?? cachedProgress?.pgcEpisodeID
        guard resolvedSeasonID != video.pgcSeasonID || resolvedEpisodeID != video.pgcEpisodeID else { return video }
        return VideoItem(
            bvid: video.bvid, aid: video.aid, title: video.title, pic: video.pic, desc: video.desc,
            duration: video.duration, pubdate: video.pubdate, owner: video.owner, stat: video.stat, cid: video.cid,
            pages: video.pages, dimension: video.dimension, historyResumeTime: video.historyResumeTime,
            historyCID: video.historyCID, recommendReason: video.recommendReason,
            recommendationFeedback: video.recommendationFeedback, pgcSeasonID: resolvedSeasonID,
            pgcEpisodeID: resolvedEpisodeID, ugcSeason: video.ugcSeason,
            isChargingExclusive: video.isChargingExclusive, contentNotice: video.contentNotice,
            prefersPGCPlaceholder: video.prefersPGCPlaceholder)
    }

    func recordPlaybackProgress(video: VideoItem, cid: Int?, progress: TimeInterval, duration: TimeInterval?) {
        guard let bvid = video.bvid.trimmedNil, progress.isFinite,
            progress >= TimeInterval(playbackHistorySyncThresholdSeconds)
        else { return }
        ensurePlaybackProgressLoaded()
        let resolvedSeasonID = video.pgcSeasonID ?? playbackProgressByBVID[bvid]?.pgcSeasonID
        let resolvedEpisodeID = video.pgcEpisodeID ?? playbackProgressByBVID[bvid]?.pgcEpisodeID
        playbackProgressByBVID[bvid] = StoredPlaybackProgress(
            bvid: bvid, cid: cid ?? video.cid, playbackTime: progress, playbackDuration: duration, updatedAt: Date(),
            pgcSeasonID: resolvedSeasonID, pgcEpisodeID: resolvedEpisodeID)
        persistPlaybackProgress()
        if (resolvedSeasonID ?? 0) > 0 || (resolvedEpisodeID ?? 0) > 0 {
            recordPGCIdentity(bvid: bvid, seasonID: resolvedSeasonID, episodeID: resolvedEpisodeID)
        }
    }

    func localPlaybackResumeTime(for video: VideoItem, cid: Int?, duration: TimeInterval?) -> TimeInterval? {
        guard let progress = localPlaybackProgress(for: video, duration: duration) else { return nil }
        if let progressCID = progress.cid, let cid, progressCID != cid { return nil }
        return progress.playbackTime
    }

    func localPlaybackProgress(for video: VideoItem, duration: TimeInterval?) -> StoredPlaybackProgress? {
        guard !incognitoModeEnabled, let bvid = video.bvid.trimmedNil else { return nil }
        ensurePlaybackProgressLoaded()
        guard let progress = playbackProgressByBVID[bvid], progress.playbackTime.isFinite,
            progress.playbackTime >= TimeInterval(playbackHistorySyncThresholdSeconds)
        else { return nil }
        if let d = duration ?? progress.playbackDuration, d > 0,
            d - progress.playbackTime <= 15 || progress.playbackTime / d >= 0.96
        {
            return nil
        }
        return progress
    }

    func recordSessionWatchedVideo(bvid: String) {
        if !incognitoModeEnabled, let normalized = bvid.trimmedNil { sessionWatchedBVIDs.insert(normalized) }
    }

    func watchedVideoBVIDs() -> Set<String> {
        guard !incognitoModeEnabled else { return [] }
        ensurePlaybackProgressLoaded()
        return sessionWatchedBVIDs.union(playbackProgressByBVID.keys)
    }

    func localCompletionRatio(for bvid: String, fallbackDuration: Int? = nil) -> Double? {
        guard !incognitoModeEnabled, let normalized = bvid.trimmedNil else { return nil }
        ensurePlaybackProgressLoaded()
        guard let entry = playbackProgressByBVID[normalized], entry.playbackTime.isFinite, entry.playbackTime >= 0 else {
            return nil
        }
        let total = entry.playbackDuration ?? fallbackDuration.map(TimeInterval.init)
        guard let total, total > 0 else { return nil }
        return min(max(entry.playbackTime / total, 0), 1)
    }

    private func persistPlaybackProgress() {
        if playbackProgressByBVID.count > Self.maxStoredPlaybackProgressCount {
            playbackProgressByBVID = Dictionary(
                uniqueKeysWithValues: playbackProgressByBVID.values.sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(Self.maxStoredPlaybackProgressCount).map { ($0.bvid, $0) })
        }
        playbackProgressStorage.save(playbackProgressByBVID)
    }

    private func persistPGCIdentities() {
        if pgcIdentityByBVID.count > Self.maxStoredPGCIdentityCount {
            pgcIdentityByBVID = Dictionary(
                uniqueKeysWithValues: pgcIdentityByBVID.values.sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(Self.maxStoredPGCIdentityCount).map { ($0.bvid, $0) })
        }
        pgcIdentityStorage.save(pgcIdentityByBVID)
    }

    func flushPendingPersistenceForBackground() {
        playbackProgressStorage.flushPendingSaves()
        pgcIdentityStorage.flushPendingSaves()
    }

    func setIncognitoModeEnabled(_ isEnabled: Bool) {
        store(accountState, \.incognitoModeEnabled, isEnabled, key: Self.incognitoModeEnabledKey)
    }

    func setGuestModeEnabled(_ isEnabled: Bool) {
        store(
            accountState, \.guestModeEnabled, isEnabled, key: Self.guestModeEnabledKey,
            subject: accountState.guestModeEnabledSubject, syncsRequestSettings: true)
    }

    @available(*, deprecated, message: "Multi-account routing is always enabled")
    func setMultiAccountExperimentEnabled(_ isEnabled: Bool) {
        if isEnabled { userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey) }
    }

    func recordAccountLibraryChange(purpose: BiliAccountPurpose = .interaction) {
        let nextLibrary = accountState.accountLibraryChangeRevision &+ 1
        updateValue(accountState, \.accountLibraryChangeRevision, nextLibrary)
        if purpose == .historyRead {
            let nextWatchLater = accountState.accountWatchLaterChangeRevision &+ 1
            updateValue(
                accountState, \.accountWatchLaterChangeRevision, nextWatchLater,
                subject: accountState.accountWatchLaterChangeRevisionSubject)
        } else {
            let nextFavorite = accountState.accountFavoriteChangeRevision &+ 1
            updateValue(
                accountState, \.accountFavoriteChangeRevision, nextFavorite,
                subject: accountState.accountFavoriteChangeRevisionSubject)
        }
    }

    func accountLibraryRevision(for purpose: BiliAccountPurpose) -> Int {
        purpose == .historyRead ? accountWatchLaterChangeRevision : accountFavoriteChangeRevision
    }

    func cachedWatchLaterContains(
        aid: Int?, bvid: String?, accountMID: Int?, credentialVersion: Int, cookieHeader: String
    ) -> Bool? {
        guard let cache = watchLaterMembershipCache, cache.accountMID == accountMID,
            cache.credentialVersion == credentialVersion, cache.cookieHeader == cookieHeader
        else { return nil }
        if let aid, aid > 0 { return cache.aids.contains(aid) }
        guard let normalizedBVID = bvid?.trimmedNil?.lowercased() else { return nil }
        return cache.aidlessBVIDs.contains(normalizedBVID) || cache.bvidsByAID.values.contains(normalizedBVID)
    }

    func updateWatchLaterMembership(
        entries: [AccountVideoEntry], accountMID: Int?, credentialVersion: Int, cookieHeader: String
    ) {
        var aids = Set<Int>()
        var bvidsByAID = [Int: String]()
        var aidlessBVIDs = Set<String>()
        for entry in entries {
            let normalizedBVID = entry.bvid.trimmedNil?.lowercased() ?? ""
            if let aid = entry.aid, aid > 0 {
                aids.insert(aid)
                if !normalizedBVID.isEmpty { bvidsByAID[aid] = normalizedBVID }
            } else if !normalizedBVID.isEmpty {
                aidlessBVIDs.insert(normalizedBVID)
            }
        }
        watchLaterMembershipCache = WatchLaterMembershipCache(
            accountMID: accountMID, credentialVersion: credentialVersion, cookieHeader: cookieHeader,
            aids: aids, bvidsByAID: bvidsByAID, aidlessBVIDs: aidlessBVIDs)
    }

    func applyWatchLaterMutation(
        addedAIDs: [Int], removedAIDs: [Int], accountMID: Int?, credentialVersion: Int, cookieHeader: String
    ) {
        guard var cache = watchLaterMembershipCache, cache.accountMID == accountMID,
            cache.credentialVersion == credentialVersion, cache.cookieHeader == cookieHeader
        else { return }
        for aid in addedAIDs where aid > 0 { cache.aids.insert(aid) }
        for aid in removedAIDs where aid > 0 {
            cache.aids.remove(aid)
            cache.bvidsByAID.removeValue(forKey: aid)
        }
        watchLaterMembershipCache = cache
    }

    func clearWatchLaterMembership(accountMID: Int?, credentialVersion: Int, cookieHeader: String) {
        watchLaterMembershipCache = WatchLaterMembershipCache(
            accountMID: accountMID, credentialVersion: credentialVersion, cookieHeader: cookieHeader,
            aids: [], bvidsByAID: [:], aidlessBVIDs: [])
    }
}
