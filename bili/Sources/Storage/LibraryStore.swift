import Combine
import Foundation
import Observation
import os

nonisolated struct StoredPlaybackProgress: Codable, Equatable, Sendable {
    let bvid: String
    let cid: Int?
    let playbackTime: TimeInterval
    let playbackDuration: TimeInterval?
    let updatedAt: Date
    var pgcSeasonID: Int? = nil
    var pgcEpisodeID: Int? = nil
}

nonisolated struct StoredPGCIdentity: Codable, Equatable, Sendable {
    let bvid: String
    let pgcSeasonID: Int?
    let pgcEpisodeID: Int?
    let updatedAt: Date
}

nonisolated final class PlaybackProgressStorage: @unchecked Sendable {
    static let defaultDebounceDelay: TimeInterval = 2.0
    private static let queue = DispatchQueue(label: "cc.bili.playback-progress", qos: .utility)
    private struct CoalesceKey: Hashable, Sendable {
        let defaultsID: ObjectIdentifier
        let key: String
    }
    private final class PendingWrite: @unchecked Sendable {
        let defaults: UserDefaults
        let key: String
        let progress: [String: StoredPlaybackProgress]
        let encode: @Sendable ([String: StoredPlaybackProgress]) throws -> Data
        let revision: UInt64
        init(
            defaults: UserDefaults, key: String, progress: [String: StoredPlaybackProgress],
            encode: @escaping @Sendable ([String: StoredPlaybackProgress]) throws -> Data, revision: UInt64
        ) {
            self.defaults = defaults
            self.key = key
            self.progress = progress
            self.encode = encode
            self.revision = revision
        }
    }
    private struct CoalesceState: Sendable {
        var revision: UInt64 = 0
        var pendingByKey: [CoalesceKey: PendingWrite] = [:]
        var scheduledRevisionByKey: [CoalesceKey: UInt64] = [:]
    }
    private static let coalesceState = OSAllocatedUnfairLock(initialState: CoalesceState())
    private let defaults: UserDefaults
    private let key: String
    private let debounceDelay: TimeInterval
    private let encode: @Sendable ([String: StoredPlaybackProgress]) throws -> Data
    private var coalesceKey: CoalesceKey { CoalesceKey(defaultsID: ObjectIdentifier(defaults), key: key) }
    init(
        defaults: UserDefaults, key: String, debounceDelay: TimeInterval = PlaybackProgressStorage.defaultDebounceDelay,
        encode: @escaping @Sendable ([String: StoredPlaybackProgress]) throws -> Data = {
            try JSONEncoder.bili.encode($0)
        }
    ) {
        self.defaults = defaults
        self.key = key
        self.debounceDelay = max(0, debounceDelay)
        self.encode = encode
    }
    func save(_ progress: [String: StoredPlaybackProgress]) {
        let targetKey = coalesceKey
        let delay = debounceDelay
        let scheduledRevision = Self.coalesceState.withLock { state -> UInt64 in
            state.revision &+= 1
            let rev = state.revision
            state.pendingByKey[targetKey] = PendingWrite(
                defaults: defaults, key: key, progress: progress, encode: encode, revision: rev)
            state.scheduledRevisionByKey[targetKey] = rev
            return rev
        }
        if delay <= 0 {
            Self.queue.async { Self.drain(for: targetKey, expectedRevision: scheduledRevision) }
        } else {
            Self.queue.asyncAfter(deadline: .now() + delay) {
                Self.drain(for: targetKey, expectedRevision: scheduledRevision)
            }
        }
    }
    func flushPendingSaves() {
        let targetKey = coalesceKey
        let hasPending = Self.coalesceState.withLock { state -> Bool in
            state.scheduledRevisionByKey.removeValue(forKey: targetKey)
            return state.pendingByKey[targetKey] != nil
        }
        guard hasPending else { return }
        Self.queue.async {
            Self.drain(for: targetKey, expectedRevision: nil)
        }
    }
    func waitForPendingOperations() async {
        flushPendingSaves()
        await withCheckedContinuation { continuation in Self.queue.async { continuation.resume() } }
    }
    private static func drain(for targetKey: CoalesceKey, expectedRevision: UInt64?) {
        let pending = coalesceState.withLock { state -> PendingWrite? in
            if let expectedRevision, state.scheduledRevisionByKey[targetKey] != expectedRevision {
                return nil
            }
            state.scheduledRevisionByKey.removeValue(forKey: targetKey)
            return state.pendingByKey.removeValue(forKey: targetKey)
        }
        guard let pending else { return }
        guard !pending.progress.isEmpty else {
            pending.defaults.removeObject(forKey: pending.key)
            return
        }
        if let data = try? pending.encode(pending.progress) {
            pending.defaults.set(data, forKey: pending.key)
        }
    }
}

nonisolated final class PGCIdentityStorage: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "cc.bili.pgc-identity", qos: .utility)
    private struct State: Sendable {
        var revision: UInt64 = 0
        var pending: [String: StoredPGCIdentity]?
        var scheduledRevision: UInt64?
    }
    private let defaults: UserDefaults
    private let key: String
    private let debounceDelay: TimeInterval
    private let state = OSAllocatedUnfairLock(initialState: State())
    init(defaults: UserDefaults, key: String, debounceDelay: TimeInterval = 1.5) {
        self.defaults = defaults
        self.key = key
        self.debounceDelay = max(0, debounceDelay)
    }
    func save(_ identities: [String: StoredPGCIdentity]) {
        let scheduledRevision = state.withLock { s -> UInt64 in
            s.revision &+= 1
            s.pending = identities
            s.scheduledRevision = s.revision
            return s.revision
        }
        if debounceDelay <= 0 {
            Self.queue.async { [weak self] in self?.drain(expectedRevision: scheduledRevision) }
        } else {
            Self.queue.asyncAfter(deadline: .now() + debounceDelay) { [weak self] in
                self?.drain(expectedRevision: scheduledRevision)
            }
        }
    }
    func flushPendingSaves() {
        let hasPending = state.withLock { s -> Bool in
            s.scheduledRevision = nil
            return s.pending != nil
        }
        guard hasPending else { return }
        Self.queue.async { [weak self] in self?.drain(expectedRevision: nil) }
    }
    private func drain(expectedRevision: UInt64?) {
        let payload = state.withLock { s -> [String: StoredPGCIdentity]? in
            if let expectedRevision, s.scheduledRevision != expectedRevision { return nil }
            s.scheduledRevision = nil
            let next = s.pending
            s.pending = nil
            return next
        }
        guard let payload else { return }
        if payload.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder.bili.encode(payload) {
            defaults.set(data, forKey: key)
        }
    }
}

nonisolated enum DynamicFeedLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case list, waterfall, uniformGrid
    static let defaultOrder: [Self] = [.list, .waterfall, .uniformGrid]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .list: "经典列表"
        case .waterfall: "瀑布流"
        case .uniformGrid: "等高网格"
        }
    }
    var systemImage: String {
        switch self {
        case .list: "list.bullet"
        case .waterfall: "rectangle.3.group"
        case .uniformGrid: "square.grid.2x2"
        }
    }
    var usesMultiColumnFeed: Bool { self == .waterfall || self == .uniformGrid }
    static func normalizedVisibleModes(_ rawValues: [String]?) -> [Self] {
        guard let rawValues, !rawValues.isEmpty else { return defaultOrder }
        let parsed = Set(rawValues.compactMap(Self.init(rawValue:)))
        let ordered = defaultOrder.filter { parsed.contains($0) }
        return ordered.isEmpty ? defaultOrder : ordered
    }
}

nonisolated enum CommentReplySheetViewMode: String, CaseIterable, Identifiable, Sendable {
    case tree, linear
    var id: String { rawValue }
    var title: String { self == .tree ? "树状" : "线性" }
    var systemImage: String { self == .tree ? "list.bullet.indent" : "list.bullet" }
}

/// Bridges an `@Observable` domain property to a synthesized Combine `$property` publisher
/// without re-introducing whole-store `ObservableObject` invalidation in SwiftUI.
@propertyWrapper @MainActor final class TrackedPublished<Value: Equatable> {
    private let read: () -> Value
    private let write: (Value) -> Void
    private let subject: CurrentValueSubject<Value, Never>

    init(
        _ read: @escaping () -> Value, _ write: @escaping (Value) -> Void,
        subject: CurrentValueSubject<Value, Never>
    ) {
        self.read = read
        self.write = write
        self.subject = subject
    }

    convenience init<State: AnyObject>(
        _ state: State, _ keyPath: ReferenceWritableKeyPath<State, Value>,
        subject: CurrentValueSubject<Value, Never>
    ) {
        self.init({ state[keyPath: keyPath] }, { state[keyPath: keyPath] = $0 }, subject: subject)
    }

    var wrappedValue: Value {
        get { read() }
        set {
            guard read() != newValue else { return }
            write(newValue)
            subject.send(newValue)
        }
    }

    var projectedValue: AnyPublisher<Value, Never> {
        subject.eraseToAnyPublisher()
    }
}

@MainActor final class LibraryStore: ObservableObject, Observation.Observable {
    nonisolated struct ThreadSafeRequestSettings: Sendable {
        var preferredVideoQuality: Int? = LibraryStore.defaultPreferredVideoQuality
        var cellularPreferredVideoQuality: Int? = LibraryStore.defaultCellularPreferredVideoQuality
        var anonymous1080PEnabled = true
        var preferredLiveQuality: Int? = LibraryStore.defaultPreferredLiveQuality
        var cellularPreferredLiveQuality: Int? = LibraryStore.defaultCellularPreferredLiveQuality
        var playbackStreamSourcePreference: PlaybackStreamSourcePreference =
            LibraryStore.defaultPlaybackStreamSourcePreference
        var homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference =
            LibraryStore.defaultHomeRecommendFeedSourcePreference
        var guestModeEnabled = false
        var multiAccountEnabled = true
        var playbackPlayableFallbackDeadlineExperimentEnabled = PlayableFallbackDeadlineExperiment.defaultIsEnabled
    }

    struct WatchLaterMembershipCache {
        let accountMID: Int?
        let credentialVersion: Int
        let cookieHeader: String
        var aids: Set<Int>
        var bvidsByAID: [Int: String]
        var aidlessBVIDs: Set<String>
    }

    let objectWillChange = ObservableObjectPublisher()

    let appearanceState: LibraryAppearanceState
    let navigationState: LibraryNavigationState
    let playbackState: LibraryPlaybackState
    let overlayState: LibraryPlaybackOverlayState
    let contentFilterState: LibraryContentFilterState
    let accountState: LibraryAccountState

    // Properties with Combine `$property` subscribers use `@TrackedPublished` so Swift synthesizes
    // `$<name>` legally while reading/writing directly through the fine-grained `@Observable` state.
    @TrackedPublished private(set) var appearanceMode: AppAppearanceMode
    @TrackedPublished private(set) var duoBarAxis: DuoBarAxisPreference
    @TrackedPublished private(set) var dailyPicksPerRegionCount: Int
    @TrackedPublished private(set) var dailyPicksRecommendationStyle: DailyPicksRecommendationStyle
    @TrackedPublished private(set) var homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference
    @TrackedPublished private(set) var showsHotSearches: Bool
    @TrackedPublished private(set) var playbackStreamSourcePreference: PlaybackStreamSourcePreference
    @TrackedPublished private(set) var anonymous1080PEnabled: Bool
    @TrackedPublished private(set) var playerThreeZoneVerticalGestureEnabled: Bool
    @TrackedPublished private(set) var playerPinchFullscreenGestureEnabled: Bool
    @TrackedPublished private(set) var portraitNativeSwipeBackEnabled: Bool
    @TrackedPublished private(set) var danmakuEnabled: Bool
    @TrackedPublished private(set) var danmakuSettings: DanmakuSettings
    @TrackedPublished private(set) var sponsorBlockEnabled: Bool
    @TrackedPublished private(set) var sponsorBlockDataSourceMode: SponsorBlockDataSourceMode
    @TrackedPublished private(set) var sponsorBlockServerURL: String
    @TrackedPublished private(set) var sponsorBlockEnabledCategories: Set<SponsorBlockCategory>
    @TrackedPublished private(set) var sponsorBlockLocalChaptersEnabled: Bool
    @TrackedPublished private(set) var sponsorBlockLocalCommentsEnabled: Bool
    @TrackedPublished private(set) var sponsorBlockLocalDanmakuEnabled: Bool
    @TrackedPublished private(set) var sponsorBlockLocalSubtitlesEnabled: Bool
    @TrackedPublished private(set) var pictureInPictureEnabled: Bool
    @TrackedPublished private(set) var autoPictureInPictureOnExitEnabled: Bool
    @TrackedPublished private(set) var liveRoomPortraitDefaultStandardAspectEnabled: Bool
    @TrackedPublished private(set) var blocksAdDynamics: Bool
    @TrackedPublished private(set) var blocksGoodsDynamics: Bool
    @TrackedPublished private(set) var blocksChargingVideos: Bool
    @TrackedPublished private(set) var blockedDynamicKeywords: [String]
    @TrackedPublished private(set) var blocksGoodsComments: Bool
    @TrackedPublished private(set) var blocksPinnedLotteryComments: Bool
    @TrackedPublished private(set) var blocksAtOnlyComments: Bool
    @TrackedPublished private(set) var blockedCommentAtLimit: Int
    @TrackedPublished private(set) var blockedCommentKeywords: [String]
    @TrackedPublished private(set) var blockedCommentAuthorMIDs: Set<Int64>
    @TrackedPublished private(set) var blockedHomeRecommendationUPMIDs: Set<Int64>
    @TrackedPublished private(set) var guestModeEnabled: Bool
    @TrackedPublished private(set) var multiAccountEnabled: Bool
    @TrackedPublished private(set) var accountFavoriteChangeRevision: Int
    @TrackedPublished private(set) var accountWatchLaterChangeRevision: Int

    private let threadSafeRequestSettingsLock = OSAllocatedUnfairLock(initialState: ThreadSafeRequestSettings())
    let userDefaults: UserDefaults
    let playbackProgressStorage: PlaybackProgressStorage
    let pgcIdentityStorage: PGCIdentityStorage

    var watchLaterMembershipCache: WatchLaterMembershipCache?
    var playbackProgressByBVID: [String: StoredPlaybackProgress] = [:]
    var pgcIdentityByBVID: [String: StoredPGCIdentity] = [:]
    var sessionWatchedBVIDs = Set<String>()
    var hasLoadedPlaybackProgress = false
    var hasLoadedPGCIdentities = false
    var hasLoadedProbeSnapshots = false
    var probeSnapshotLoadTask: Task<Void, Never>?
    var didSkipColdLaunchMigrationOnInit = false

    init(userDefaults: UserDefaults = .standard) {
        let appearance = LibraryAppearanceState()
        let navigation = LibraryNavigationState()
        let playback = LibraryPlaybackState()
        let overlay = LibraryPlaybackOverlayState()
        let filter = LibraryContentFilterState()
        let account = LibraryAccountState()

        self.appearanceState = appearance
        self.navigationState = navigation
        self.playbackState = playback
        self.overlayState = overlay
        self.contentFilterState = filter
        self.accountState = account

        self._appearanceMode = TrackedPublished(appearance, \.appearanceMode, subject: appearance.appearanceModeSubject)
        self._duoBarAxis = TrackedPublished(appearance, \.duoBarAxis, subject: appearance.duoBarAxisSubject)
        self._dailyPicksPerRegionCount = TrackedPublished(
            navigation, \.dailyPicksPerRegionCount, subject: navigation.dailyPicksPerRegionCountSubject)
        self._dailyPicksRecommendationStyle = TrackedPublished(
            navigation, \.dailyPicksRecommendationStyle, subject: navigation.dailyPicksRecommendationStyleSubject)
        self._homeRecommendFeedSourcePreference = TrackedPublished(
            navigation, \.homeRecommendFeedSourcePreference,
            subject: navigation.homeRecommendFeedSourcePreferenceSubject)
        self._showsHotSearches = TrackedPublished(
            navigation, \.showsHotSearches, subject: navigation.showsHotSearchesSubject)
        self._playbackStreamSourcePreference = TrackedPublished(
            playback, \.playbackStreamSourcePreference, subject: playback.playbackStreamSourcePreferenceSubject)
        self._anonymous1080PEnabled = TrackedPublished(
            playback, \.anonymous1080PEnabled, subject: playback.anonymous1080PEnabledSubject)
        self._playerThreeZoneVerticalGestureEnabled = TrackedPublished(
            playback, \.playerThreeZoneVerticalGestureEnabled,
            subject: playback.playerThreeZoneVerticalGestureEnabledSubject)
        self._playerPinchFullscreenGestureEnabled = TrackedPublished(
            playback, \.playerPinchFullscreenGestureEnabled,
            subject: playback.playerPinchFullscreenGestureEnabledSubject)
        self._portraitNativeSwipeBackEnabled = TrackedPublished(
            playback, \.portraitNativeSwipeBackEnabled,
            subject: playback.portraitNativeSwipeBackEnabledSubject)
        self._danmakuEnabled = TrackedPublished(overlay, \.danmakuEnabled, subject: overlay.danmakuEnabledSubject)
        self._danmakuSettings = TrackedPublished(overlay, \.danmakuSettings, subject: overlay.danmakuSettingsSubject)
        self._sponsorBlockEnabled = TrackedPublished(
            overlay, \.sponsorBlockEnabled, subject: overlay.sponsorBlockEnabledSubject)
        self._sponsorBlockDataSourceMode = TrackedPublished(
            overlay, \.sponsorBlockDataSourceMode, subject: overlay.sponsorBlockDataSourceModeSubject)
        self._sponsorBlockServerURL = TrackedPublished(
            overlay, \.sponsorBlockServerURL, subject: overlay.sponsorBlockServerURLSubject)
        self._sponsorBlockEnabledCategories = TrackedPublished(
            overlay, \.sponsorBlockEnabledCategories, subject: overlay.sponsorBlockEnabledCategoriesSubject)
        self._sponsorBlockLocalChaptersEnabled = TrackedPublished(
            overlay, \.sponsorBlockLocalChaptersEnabled, subject: overlay.sponsorBlockLocalChaptersEnabledSubject)
        self._sponsorBlockLocalCommentsEnabled = TrackedPublished(
            overlay, \.sponsorBlockLocalCommentsEnabled, subject: overlay.sponsorBlockLocalCommentsEnabledSubject)
        self._sponsorBlockLocalDanmakuEnabled = TrackedPublished(
            overlay, \.sponsorBlockLocalDanmakuEnabled, subject: overlay.sponsorBlockLocalDanmakuEnabledSubject)
        self._sponsorBlockLocalSubtitlesEnabled = TrackedPublished(
            overlay, \.sponsorBlockLocalSubtitlesEnabled, subject: overlay.sponsorBlockLocalSubtitlesEnabledSubject)
        self._pictureInPictureEnabled = TrackedPublished(
            overlay, \.pictureInPictureEnabled, subject: overlay.pictureInPictureEnabledSubject)
        self._autoPictureInPictureOnExitEnabled = TrackedPublished(
            overlay, \.autoPictureInPictureOnExitEnabled, subject: overlay.autoPictureInPictureOnExitEnabledSubject)
        self._liveRoomPortraitDefaultStandardAspectEnabled = TrackedPublished(
            overlay, \.liveRoomPortraitDefaultStandardAspectEnabled,
            subject: overlay.liveRoomPortraitDefaultStandardAspectEnabledSubject)
        self._blocksAdDynamics = TrackedPublished(filter, \.blocksAdDynamics, subject: filter.blocksAdDynamicsSubject)
        self._blocksGoodsDynamics = TrackedPublished(
            filter, \.blocksGoodsDynamics, subject: filter.blocksGoodsDynamicsSubject)
        self._blocksChargingVideos = TrackedPublished(
            filter, \.blocksChargingVideos, subject: filter.blocksChargingVideosSubject)
        self._blockedDynamicKeywords = TrackedPublished(
            filter, \.blockedDynamicKeywords, subject: filter.blockedDynamicKeywordsSubject)
        self._blocksGoodsComments = TrackedPublished(
            filter, \.blocksGoodsComments, subject: filter.blocksGoodsCommentsSubject)
        self._blocksPinnedLotteryComments = TrackedPublished(
            filter, \.blocksPinnedLotteryComments, subject: filter.blocksPinnedLotteryCommentsSubject)
        self._blocksAtOnlyComments = TrackedPublished(
            filter, \.blocksAtOnlyComments, subject: filter.blocksAtOnlyCommentsSubject)
        self._blockedCommentAtLimit = TrackedPublished(
            filter, \.blockedCommentAtLimit, subject: filter.blockedCommentAtLimitSubject)
        self._blockedCommentKeywords = TrackedPublished(
            filter, \.blockedCommentKeywords, subject: filter.blockedCommentKeywordsSubject)
        self._blockedCommentAuthorMIDs = TrackedPublished(
            filter, \.blockedCommentAuthorMIDs, subject: filter.blockedCommentAuthorMIDsSubject)
        self._blockedHomeRecommendationUPMIDs = TrackedPublished(
            filter, \.blockedHomeRecommendationUPMIDs, subject: filter.blockedHomeRecommendationUPMIDsSubject)
        self._guestModeEnabled = TrackedPublished(account, \.guestModeEnabled, subject: account.guestModeEnabledSubject)
        self._multiAccountEnabled = TrackedPublished(
            account, \.multiAccountEnabled, subject: account.multiAccountEnabledSubject)
        self._accountFavoriteChangeRevision = TrackedPublished(
            account, \.accountFavoriteChangeRevision, subject: account.accountFavoriteChangeRevisionSubject)
        self._accountWatchLaterChangeRevision = TrackedPublished(
            account, \.accountWatchLaterChangeRevision, subject: account.accountWatchLaterChangeRevisionSubject)

        self.userDefaults = userDefaults
        self.playbackProgressStorage = PlaybackProgressStorage(
            defaults: userDefaults, key: Self.playbackProgressByBVIDKey)
        self.pgcIdentityStorage = PGCIdentityStorage(
            defaults: userDefaults, key: Self.pgcIdentityByBVIDKey)
        updateValue(
            playbackState, \.videoCodecPreference, VideoCodecPreference.stored(in: userDefaults),
            notifyObjectWillChange: false)
        migrateColdLaunchDefaultsIfNeeded()
        loadPreferencesFromDefaults(
            settleClarityMigration: true, skipCodecPreferenceRead: true, notifyObjectWillChange: false)
        loadProbeSnapshotsOnInit()
        syncThreadSafeRequestSettings()
    }

    nonisolated func threadSafeRequestSettings() -> ThreadSafeRequestSettings {
        threadSafeRequestSettingsLock.withLock { $0 }
    }

    func syncThreadSafeRequestSettings() {
        let next = ThreadSafeRequestSettings(
            preferredVideoQuality: playbackState.preferredVideoQuality,
            cellularPreferredVideoQuality: playbackState.cellularPreferredVideoQuality,
            anonymous1080PEnabled: playbackState.anonymous1080PEnabled,
            preferredLiveQuality: playbackState.preferredLiveQuality,
            cellularPreferredLiveQuality: playbackState.cellularPreferredLiveQuality,
            playbackStreamSourcePreference: playbackState.playbackStreamSourcePreference,
            homeRecommendFeedSourcePreference: navigationState.homeRecommendFeedSourcePreference,
            guestModeEnabled: accountState.guestModeEnabled,
            multiAccountEnabled: accountState.multiAccountEnabled,
            playbackPlayableFallbackDeadlineExperimentEnabled:
                overlayState.playbackPlayableFallbackDeadlineExperimentEnabled)
        threadSafeRequestSettingsLock.withLock { $0 = next }
    }

    func reloadPreferencesFromUserDefaults() {
        loadPreferencesFromDefaults(
            settleClarityMigration: false, skipCodecPreferenceRead: false, notifyObjectWillChange: true)
        syncThreadSafeRequestSettings()
        PlayerSettings.shared.reload()
    }

    func updateValue<State: AnyObject, T: Equatable>(
        _ state: State, _ keyPath: ReferenceWritableKeyPath<State, T>, _ value: T,
        subject: CurrentValueSubject<T, Never>? = nil, syncsRequestSettings: Bool = false,
        notifyObjectWillChange: Bool = true
    ) {
        guard state[keyPath: keyPath] != value else { return }
        if notifyObjectWillChange { objectWillChange.send() }
        state[keyPath: keyPath] = value
        if syncsRequestSettings { syncThreadSafeRequestSettings() }
        subject?.send(value)
    }

    func store<State: AnyObject, T: Equatable>(
        _ state: State, _ keyPath: ReferenceWritableKeyPath<State, T>, _ value: T, key: String,
        subject: CurrentValueSubject<T, Never>? = nil, syncsRequestSettings: Bool = false
    ) {
        updateValue(state, keyPath, value, subject: subject, syncsRequestSettings: syncsRequestSettings)
        userDefaults.set(value, forKey: key)
    }

    func storeRaw<State: AnyObject, T: RawRepresentable & Equatable>(
        _ state: State, _ keyPath: ReferenceWritableKeyPath<State, T>, _ value: T, key: String,
        subject: CurrentValueSubject<T, Never>? = nil, syncsRequestSettings: Bool = false
    ) {
        updateValue(state, keyPath, value, subject: subject, syncsRequestSettings: syncsRequestSettings)
        userDefaults.set(value.rawValue, forKey: key)
    }

    func readBool(_ key: String, default fallback: Bool) -> Bool {
        userDefaults.object(forKey: key) as? Bool ?? fallback
    }

    func readRaw<T: RawRepresentable>(_ key: String, default fallback: T) -> T where T.RawValue == String {
        guard let rawValue = userDefaults.string(forKey: key) else { return fallback }
        return T(rawValue: rawValue) ?? fallback
    }

    func readVideoQuality(_ key: String, default fallback: Int?) -> Int? {
        guard let stored = userDefaults.object(forKey: key) as? Int else { return fallback }
        return stored == 0 ? nil : Self.normalizedVideoQuality(stored)
    }

    func readLiveQuality(_ key: String, default fallback: Int?) -> Int? {
        guard let stored = userDefaults.object(forKey: key) as? Int else { return fallback }
        return stored == 0 ? nil : Self.normalizedLiveQuality(stored)
    }

    func readMIDSet(_ key: String) -> Set<Int64> {
        Set((userDefaults.stringArray(forKey: key) ?? []).compactMap(Int64.init).filter { $0 > 0 })
    }

    static func boolValue(forKey key: String, in userDefaults: UserDefaults) -> Bool? {
        if let value = userDefaults.object(forKey: key) as? Bool { return value }
        switch (userDefaults.object(forKey: key) as? String)?.trimmedNil?.lowercased() {
        case "1", "true", "yes", "y": return true
        case "0", "false", "no", "n": return false
        default: return nil
        }
    }

    static func persistStringArray(_ values: [String], forKey key: String, in userDefaults: UserDefaults) {
        if values.isEmpty { userDefaults.removeObject(forKey: key) } else { userDefaults.set(values, forKey: key) }
    }

    static func foldedKeywordKey(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    static func normalizedKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { keyword in
            guard let normalized = keyword.trimmedNil,
                seen.insert(foldedKeywordKey(normalized)).inserted else { return nil }
            return normalized
        }
    }
}
