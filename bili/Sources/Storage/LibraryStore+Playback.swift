import Combine
import Foundation
import Observation

@Observable @MainActor final class LibraryPlaybackState {
    var defaultPlaybackRate = 1.0
    var playbackHistorySyncThresholdSeconds = LibraryStore.defaultPlaybackHistorySyncThresholdSeconds
    var preferredVideoQuality: Int? = LibraryStore.defaultPreferredVideoQuality
    var cellularPreferredVideoQuality: Int? = LibraryStore.defaultCellularPreferredVideoQuality
    var anonymous1080PEnabled = true
    var preferredLiveQuality: Int? = LibraryStore.defaultPreferredLiveQuality
    var cellularPreferredLiveQuality: Int? = LibraryStore.defaultCellularPreferredLiveQuality
    var playbackStreamSourcePreference: PlaybackStreamSourcePreference =
        LibraryStore.defaultPlaybackStreamSourcePreference
    var videoCodecPreference: VideoCodecPreference = .defaultValue
    var forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.defaultValue
    var playerThreeZoneVerticalGestureEnabled = false
    var playerPinchFullscreenGestureEnabled = false
    var portraitNativeSwipeBackEnabled = true
    var hidesLockedSpeedBoostIndicator = false
    var playbackCDNPreference: PlaybackCDNPreference = .automatic
    var playbackCustomCDNHost: String?
    var playbackCDNProbeRefreshPolicy: PlaybackCDNProbeRefreshPolicy = .interval
    var playbackCDNProbeRefreshIntervalMinutes = LibraryStore.defaultPlaybackCDNProbeRefreshIntervalMinutes
    var playbackNetworkAddressFamilyPreference: PlaybackNetworkAddressFamilyPreference = .automatic
    var prefersBackupAudioURL = false
    var playbackCDNProbeSnapshot: PlaybackCDNProbeSnapshot?
    var playbackCDNProbeSnapshotsByContext: [String: PlaybackCDNProbeSnapshot] = [:]
    var temporarilyAvoidedPlaybackCDNPreferences: [PlaybackCDNPreference: Date] = [:]

    @ObservationIgnored let playbackStreamSourcePreferenceSubject =
        CurrentValueSubject<PlaybackStreamSourcePreference, Never>(LibraryStore.defaultPlaybackStreamSourcePreference)
    @ObservationIgnored let anonymous1080PEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let playerThreeZoneVerticalGestureEnabledSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let playerPinchFullscreenGestureEnabledSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let portraitNativeSwipeBackEnabledSubject = CurrentValueSubject<Bool, Never>(true)
}

extension LibraryStore {
    var defaultPlaybackRate: Double { playbackState.defaultPlaybackRate }
    var playbackHistorySyncThresholdSeconds: Int { playbackState.playbackHistorySyncThresholdSeconds }
    var preferredVideoQuality: Int? { playbackState.preferredVideoQuality }
    var cellularPreferredVideoQuality: Int? { playbackState.cellularPreferredVideoQuality }
    var preferredLiveQuality: Int? { playbackState.preferredLiveQuality }
    var cellularPreferredLiveQuality: Int? { playbackState.cellularPreferredLiveQuality }
    var videoCodecPreference: VideoCodecPreference { playbackState.videoCodecPreference }
    var forceHardwareDecodeEnabled: Bool { playbackState.forceHardwareDecodeEnabled }
    var hidesLockedSpeedBoostIndicator: Bool { playbackState.hidesLockedSpeedBoostIndicator }
    var playbackCDNPreference: PlaybackCDNPreference { playbackState.playbackCDNPreference }
    var playbackCustomCDNHost: String? { playbackState.playbackCustomCDNHost }
    var playbackCDNProbeRefreshPolicy: PlaybackCDNProbeRefreshPolicy { playbackState.playbackCDNProbeRefreshPolicy }
    var playbackCDNProbeRefreshIntervalMinutes: Int { playbackState.playbackCDNProbeRefreshIntervalMinutes }
    var playbackNetworkAddressFamilyPreference: PlaybackNetworkAddressFamilyPreference {
        playbackState.playbackNetworkAddressFamilyPreference
    }
    var prefersBackupAudioURL: Bool { playbackState.prefersBackupAudioURL }
    var playbackCDNProbeSnapshot: PlaybackCDNProbeSnapshot? { playbackState.playbackCDNProbeSnapshot }

    var effectivePlaybackCDNPreference: PlaybackCDNPreference {
        effectivePlaybackCDNPreference(for: playbackCDNPreference)
    }
    var effectivePreferredVideoQuality: Int? {
        effectivePreferredVideoQuality(for: PlaybackEnvironment.current.networkClass)
    }
    var effectivePreferredLiveQuality: Int? {
        effectivePreferredLiveQuality(for: PlaybackEnvironment.current.networkClass)
    }
    var automaticPlaybackCDNRecommendation: PlaybackCDNPreference? { playbackCDNRecommendation(allowExpired: true) }
    var activePlaybackCDNAvoidanceDescription: String? {
        let now = Date()
        let active = playbackState.temporarilyAvoidedPlaybackCDNPreferences.filter { $0.value > now }.sorted {
            $0.value != $1.value ? $0.value < $1.value : $0.key.title < $1.key.title
        }
        guard !active.isEmpty else { return nil }
        return active.map { "\($0.key.title) 至 \($0.value.formatted(date: .omitted, time: .shortened))" }
            .joined(separator: "、")
    }
    var playbackCDNProbeSnapshotForCurrentContext: PlaybackCDNProbeSnapshot? {
        playbackState.playbackCDNProbeSnapshotsByContext[currentPlaybackCDNProbeContextKey]
    }
    var recentPlaybackCDNProbeVideo: PlaybackCDNProbeVideo? {
        ensurePlaybackProgressLoaded()
        return PlaybackCDNSettingsProbe.latestVideo(in: Array(playbackProgressByBVID.values))
    }
    var resolvedPlaybackCDNProbeVideo: PlaybackCDNSettingsProbe.ResolvedProbeVideo {
        ensurePlaybackProgressLoaded()
        return PlaybackCDNSettingsProbe.resolveProbeVideo(in: Array(playbackProgressByBVID.values))
    }
    var needsPlaybackCDNProbeRefresh: Bool {
        guard playbackCDNPreference == .automatic else { return false }
        guard let snapshot = playbackCDNProbeSnapshotForCurrentContext else { return true }
        return snapshot.isExpired(freshnessInterval: playbackCDNProbeRefreshInterval)
            || (snapshot.recommendedPreference == nil && snapshot.isExpired(freshnessInterval: 15 * 60))
    }
    var playbackCDNProbeRefreshInterval: TimeInterval { TimeInterval(playbackCDNProbeRefreshIntervalMinutes * 60) }
    // Keep the persisted context key stable. In-flight probes also depend on the custom host.
    var playbackCDNProbeRunKey: String {
        "\(currentPlaybackCDNProbeContextKey)|\(playbackCustomCDNHost ?? "")"
    }
    var currentPlaybackCDNProbeContextKey: String {
        "\(PlaybackEnvironment.current.networkClass.rawValue)|\(playbackNetworkAddressFamilyPreference.rawValue)"
    }

    func setDefaultPlaybackRate(_ rate: Double) {
        store(playbackState, \.defaultPlaybackRate, Self.normalizedPlaybackRate(rate), key: Self.defaultPlaybackRateKey)
    }
    func setPlaybackHistorySyncThresholdSeconds(_ seconds: Int) {
        store(
            playbackState, \.playbackHistorySyncThresholdSeconds,
            Self.normalizedPlaybackHistorySyncThresholdSeconds(seconds),
            key: Self.playbackHistorySyncThresholdSecondsKey)
    }
    func setPreferredVideoQuality(_ quality: Int?) {
        let normalized = Self.normalizedVideoQuality(quality)
        updateValue(playbackState, \.preferredVideoQuality, normalized, syncsRequestSettings: true)
        userDefaults.set(normalized ?? 0, forKey: Self.preferredVideoQualityKey)
    }
    func setCellularPreferredVideoQuality(_ quality: Int?) {
        let normalized = Self.normalizedVideoQuality(quality)
        updateValue(playbackState, \.cellularPreferredVideoQuality, normalized, syncsRequestSettings: true)
        userDefaults.set(normalized ?? 0, forKey: Self.cellularPreferredVideoQualityKey)
    }
    func setAnonymous1080PEnabled(_ isEnabled: Bool) {
        store(
            playbackState, \.anonymous1080PEnabled, isEnabled, key: Self.anonymous1080PEnabledKey,
            subject: playbackState.anonymous1080PEnabledSubject, syncsRequestSettings: true)
    }
    func setPreferredLiveQuality(_ quality: Int?) {
        let normalized = Self.normalizedLiveQuality(quality)
        updateValue(playbackState, \.preferredLiveQuality, normalized, syncsRequestSettings: true)
        userDefaults.set(normalized ?? 0, forKey: Self.preferredLiveQualityKey)
    }
    func setCellularPreferredLiveQuality(_ quality: Int?) {
        let normalized = Self.normalizedLiveQuality(quality)
        updateValue(playbackState, \.cellularPreferredLiveQuality, normalized, syncsRequestSettings: true)
        userDefaults.set(normalized ?? 0, forKey: Self.cellularPreferredLiveQualityKey)
    }
    func setPlaybackStreamSourcePreference(_ preference: PlaybackStreamSourcePreference) {
        storeRaw(
            playbackState, \.playbackStreamSourcePreference, preference,
            key: Self.playbackStreamSourcePreferenceKey,
            subject: playbackState.playbackStreamSourcePreferenceSubject, syncsRequestSettings: true)
    }
    func setVideoCodecPreference(_ preference: VideoCodecPreference) {
        let resolved = preference.resolvedForCurrentDevice
        updateValue(playbackState, \.videoCodecPreference, resolved)
        userDefaults.set(resolved.rawValue, forKey: Self.videoCodecPreferenceKey)
        if userDefaults === UserDefaults.standard { VideoCodecPreference.invalidateStandardCache() }
        PlayerSettings.shared.reload()
    }
    func setForceHardwareDecodeEnabled(_ isEnabled: Bool) {
        store(playbackState, \.forceHardwareDecodeEnabled, isEnabled, key: Self.forceHardwareDecodeKey)
        if userDefaults === UserDefaults.standard { PlaybackHardwareDecodePolicy.invalidateStandardCache() }
        PlayerSettings.shared.reload()
    }
    func setPlayerThreeZoneVerticalGestureEnabled(_ isEnabled: Bool) {
        store(
            playbackState, \.playerThreeZoneVerticalGestureEnabled, isEnabled,
            key: Self.playerThreeZoneVerticalGestureKey,
            subject: playbackState.playerThreeZoneVerticalGestureEnabledSubject)
    }
    func setPlayerPinchFullscreenGestureEnabled(_ isEnabled: Bool) {
        store(
            playbackState, \.playerPinchFullscreenGestureEnabled, isEnabled,
            key: Self.playerPinchFullscreenGestureKey,
            subject: playbackState.playerPinchFullscreenGestureEnabledSubject)
    }
    func setPortraitNativeSwipeBackEnabled(_ isEnabled: Bool) {
        store(
            playbackState, \.portraitNativeSwipeBackEnabled, isEnabled,
            key: Self.portraitNativeSwipeBackEnabledKey,
            subject: playbackState.portraitNativeSwipeBackEnabledSubject)
    }
    func setHidesLockedSpeedBoostIndicator(_ isEnabled: Bool) {
        store(
            playbackState, \.hidesLockedSpeedBoostIndicator, isEnabled,
            key: Self.hidesLockedSpeedBoostIndicatorKey)
    }
    func setPlaybackCDNPreference(_ preference: PlaybackCDNPreference) {
        updateValue(playbackState, \.playbackCDNPreference, preference)
        clearTemporaryPlaybackCDNAvoidance()
        userDefaults.set(preference.rawValue, forKey: Self.playbackCDNPreferenceKey)
    }
    /// Invalid drafts stay editable. Clearing the host keeps the current selection.
    func applyPlaybackCustomCDNHostDraft(_ draft: String) -> String? {
        let normalized = PlaybackCDNPreference.normalizedCustomHost(draft)
        guard normalized != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        storePlaybackCustomCDNHost(normalized)
        if normalized != nil { setPlaybackCDNPreference(.custom) }
        return normalized ?? ""
    }
    private func storePlaybackCustomCDNHost(_ normalizedHost: String?) {
        guard playbackCustomCDNHost != normalizedHost else { return }
        updateValue(playbackState, \.playbackCustomCDNHost, normalizedHost)
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
        if let normalizedHost {
            userDefaults.set(normalizedHost, forKey: Self.playbackCustomCDNHostKey)
        } else {
            userDefaults.removeObject(forKey: Self.playbackCustomCDNHostKey)
        }
    }
    func setPlaybackCDNProbeRefreshPolicy(_ policy: PlaybackCDNProbeRefreshPolicy) {
        storeRaw(playbackState, \.playbackCDNProbeRefreshPolicy, policy, key: Self.playbackCDNProbeRefreshPolicyKey)
    }
    func setPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) {
        store(
            playbackState, \.playbackCDNProbeRefreshIntervalMinutes,
            Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(minutes),
            key: Self.playbackCDNProbeRefreshIntervalMinutesKey)
    }
    func setPlaybackNetworkAddressFamilyPreference(_ preference: PlaybackNetworkAddressFamilyPreference) {
        storeRaw(
            playbackState, \.playbackNetworkAddressFamilyPreference, preference,
            key: Self.playbackNetworkAddressFamilyPreferenceKey)
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
    }
    func setPrefersBackupAudioURL(_ isEnabled: Bool) {
        store(playbackState, \.prefersBackupAudioURL, isEnabled, key: Self.prefersBackupAudioURLKey)
        if userDefaults === UserDefaults.standard { PlaybackAudioURLPolicy.invalidateStandardCache() }
    }
    func effectivePreferredVideoQuality(for networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
        Self.effectivePreferredVideoQuality(
            preferred: preferredVideoQuality, cellular: cellularPreferredVideoQuality, networkClass: networkClass)
    }
    nonisolated static func effectivePreferredVideoQuality(
        preferred: Int?, cellular: Int?, networkClass: PlaybackEnvironment.NetworkClass
    ) -> Int? {
        switch networkClass {
        case .cellular, .constrained: cellular ?? preferred
        case .wifi, .unknown: preferred
        }
    }
    func effectivePreferredLiveQuality(for networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
        Self.effectivePreferredLiveQuality(
            preferred: preferredLiveQuality, cellular: cellularPreferredLiveQuality, networkClass: networkClass)
    }
    nonisolated static func effectivePreferredLiveQuality(
        preferred: Int?, cellular: Int?, networkClass: PlaybackEnvironment.NetworkClass
    ) -> Int? {
        switch networkClass {
        case .cellular, .constrained: cellular
        case .wifi, .unknown: preferred
        }
    }
    func effectivePlaybackCDNPreference(for preference: PlaybackCDNPreference) -> PlaybackCDNPreference {
        preference == .automatic ? (playbackCDNRecommendation(allowExpired: true) ?? .automatic) : preference
    }
    @discardableResult func temporarilyAvoidAutomaticPlaybackCDN(
        _ preference: PlaybackCDNPreference, duration: TimeInterval = 10 * 60
    ) -> Bool {
        guard playbackCDNPreference == .automatic, preference.isManualHost else { return false }
        playbackState.temporarilyAvoidedPlaybackCDNPreferences[preference] = Date().addingTimeInterval(max(30, duration))
        objectWillChange.send()
        return true
    }
    func setPlaybackCDNProbeSnapshot(_ snapshot: PlaybackCDNProbeSnapshot?) {
        let contextKey = currentPlaybackCDNProbeContextKey
        let previousSnapshot = playbackState.playbackCDNProbeSnapshotsByContext[contextKey]
        let currentPreference = previousSnapshot?.recommendedPreference
            ?? previousSnapshot?.actionableResults.first?.preference
        let keepsCurrentRecommendation = playbackCDNPreference == .automatic
            && currentPreference.map { !isPlaybackCDNTemporarilyAvoided($0) } != false
        let stabilized = playbackCDNPreference == .automatic
            ? snapshot?.stabilizedRecommendation(
                previous: previousSnapshot, keepsCurrentRecommendation: keepsCurrentRecommendation)
            : snapshot
        updateValue(playbackState, \.playbackCDNProbeSnapshot, stabilized)
        playbackState.playbackCDNProbeSnapshotsByContext[contextKey] = stabilized
        if let stabilized, let data = try? JSONEncoder.bili.encode(stabilized) {
            userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotKey)
        } else if stabilized == nil {
            userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey)
        }
        if !playbackState.playbackCDNProbeSnapshotsByContext.isEmpty,
            let data = try? JSONEncoder.bili.encode(playbackState.playbackCDNProbeSnapshotsByContext)
        {
            userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotsByContextKey)
        } else {
            userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey)
        }
    }
    func syncPlaybackCDNProbeSnapshotForCurrentContext() {
        let currentSnapshot = playbackState.playbackCDNProbeSnapshotsByContext[currentPlaybackCDNProbeContextKey]
        updateValue(playbackState, \.playbackCDNProbeSnapshot, currentSnapshot)
    }
    private func playbackCDNRecommendation(allowExpired: Bool) -> PlaybackCDNPreference? {
        guard let snapshot = playbackCDNProbeSnapshotForCurrentContext,
            allowExpired || !snapshot.isExpired(freshnessInterval: playbackCDNProbeRefreshInterval)
        else { return nil }
        var seen = Set<PlaybackCDNPreference>()
        let all = ([snapshot.recommendedPreference] + snapshot.actionableResults.map(\.preference)).compactMap { $0 }
        return all.filter {
            snapshot.result(for: $0)?.isActionableForPlaybackRecommendation == true && seen.insert($0).inserted
        }.first { !isPlaybackCDNTemporarilyAvoided($0) }
    }
    private func isPlaybackCDNTemporarilyAvoided(_ preference: PlaybackCDNPreference, now: Date = Date()) -> Bool {
        (playbackState.temporarilyAvoidedPlaybackCDNPreferences[preference] ?? .distantPast) > now
    }
    private func clearTemporaryPlaybackCDNAvoidance() {
        guard !playbackState.temporarilyAvoidedPlaybackCDNPreferences.isEmpty else { return }
        playbackState.temporarilyAvoidedPlaybackCDNPreferences.removeAll()
        objectWillChange.send()
    }
    private func clearPlaybackCDNProbeSnapshots() {
        updateValue(playbackState, \.playbackCDNProbeSnapshot, nil)
        playbackState.playbackCDNProbeSnapshotsByContext.removeAll()
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey)
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey)
    }
}
