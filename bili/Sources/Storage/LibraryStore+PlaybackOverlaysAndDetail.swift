import Combine
import Foundation
import Observation

@Observable @MainActor final class LibraryPlaybackOverlayState {
    var danmakuEnabled = true
    var danmakuSettings: DanmakuSettings = .default
    var danmakuSendStyle: DanmakuSendStylePreference = .default
    var sponsorBlockEnabled = LibraryStore.defaultSponsorBlockEnabled
    var sponsorBlockDataSourceMode: SponsorBlockDataSourceMode = .hybrid
    var sponsorBlockServerURL = ""
    var sponsorBlockEnabledCategories: Set<SponsorBlockCategory> = SponsorBlockCategory.defaultEnabledCategories
    var sponsorBlockLocalChaptersEnabled = true
    var sponsorBlockLocalCommentsEnabled = true
    var sponsorBlockLocalDanmakuEnabled = true
    var sponsorBlockLocalSubtitlesEnabled = true
    var pictureInPictureEnabled = false
    var autoPictureInPictureOnExitEnabled = false
    var backgroundPlaybackEnabled = false
    var resumesPlaybackOnAppReturnEnabled = false
    var playerPerformanceOverlayEnabled = false
    var resourceLoadingResumePacketWarmupEnabled = true
    var playbackPlayableFallbackDeadlineExperimentEnabled = PlayableFallbackDeadlineExperiment.defaultIsEnabled
    var videoRotationFrameReportOverlayEnabled = false
    var videoDetailNavigationLatencyDiagnosticsEnabled = false
    var playerControlEdgeScrimEnabled = true
    var showsVideoDetailNetworkDiagnosticsButton = false
    var showsVideoDetailPinnedProgressBar = false
    var portraitFeedControlsPinned = LibraryStore.defaultPortraitFeedControlsPinned
    var portraitFeedAutoAdvanceEnabled = LibraryStore.defaultPortraitFeedAutoAdvanceEnabled
    var portraitFeedVerticalOnlyEnabled = LibraryStore.defaultPortraitFeedVerticalOnlyEnabled
    var videoDetailAutoplayEnabled = true
    var videoDetailLandscapeRotationAutoFullscreenEnabled =
        LibraryStore.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled
    var videoDetailDefaultExpandDescriptionEnabled = LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled
    var videoDetailSwipeTabSwitchEnabled = LibraryStore.defaultVideoDetailSwipeTabSwitchEnabled
    var videoDetailPortraitDefaultStandardAspectEnabled =
        LibraryStore.defaultVideoDetailPortraitDefaultStandardAspectEnabled
    var liveRoomPortraitDefaultStandardAspectEnabled =
        LibraryStore.defaultLiveRoomPortraitDefaultStandardAspectEnabled
    var videoDetailDefaultContentTab: VideoDetailContentTab = LibraryStore.defaultVideoDetailDefaultContentTab
    var videoPlaybackOrder: VideoPlaybackOrder = .pause
    var videoListenPlaybackOrder: VideoListenPlaybackOrder = .sequential
    var videoListenPlaylistSortOrder: VideoListenPlaylistSortOrder = .normal
    var videoSubtitlePreference: VideoSubtitlePreference = .off

    @ObservationIgnored let danmakuEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let danmakuSettingsSubject = CurrentValueSubject<DanmakuSettings, Never>(.default)
    @ObservationIgnored let sponsorBlockEnabledSubject = CurrentValueSubject<Bool, Never>(
        LibraryStore.defaultSponsorBlockEnabled)
    @ObservationIgnored let sponsorBlockDataSourceModeSubject = CurrentValueSubject<SponsorBlockDataSourceMode, Never>(
        .hybrid)
    @ObservationIgnored let sponsorBlockServerURLSubject = CurrentValueSubject<String, Never>("")
    @ObservationIgnored let sponsorBlockEnabledCategoriesSubject =
        CurrentValueSubject<Set<SponsorBlockCategory>, Never>(SponsorBlockCategory.defaultEnabledCategories)
    @ObservationIgnored let sponsorBlockLocalChaptersEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let sponsorBlockLocalCommentsEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let sponsorBlockLocalDanmakuEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let sponsorBlockLocalSubtitlesEnabledSubject = CurrentValueSubject<Bool, Never>(true)
    @ObservationIgnored let pictureInPictureEnabledSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let autoPictureInPictureOnExitEnabledSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored let liveRoomPortraitDefaultStandardAspectEnabledSubject = CurrentValueSubject<Bool, Never>(
        LibraryStore.defaultLiveRoomPortraitDefaultStandardAspectEnabled)
}

extension LibraryStore {
    var danmakuSendStyle: DanmakuSendStylePreference { overlayState.danmakuSendStyle }
    var backgroundPlaybackEnabled: Bool { overlayState.backgroundPlaybackEnabled }
    var resumesPlaybackOnAppReturnEnabled: Bool { overlayState.resumesPlaybackOnAppReturnEnabled }
    var playerPerformanceOverlayEnabled: Bool { overlayState.playerPerformanceOverlayEnabled }
    var resourceLoadingResumePacketWarmupEnabled: Bool { overlayState.resourceLoadingResumePacketWarmupEnabled }
    var playbackPlayableFallbackDeadlineExperimentEnabled: Bool {
        overlayState.playbackPlayableFallbackDeadlineExperimentEnabled
    }
    var videoRotationFrameReportOverlayEnabled: Bool { overlayState.videoRotationFrameReportOverlayEnabled }
    var videoDetailNavigationLatencyDiagnosticsEnabled: Bool {
        overlayState.videoDetailNavigationLatencyDiagnosticsEnabled
    }
    var playerControlEdgeScrimEnabled: Bool { overlayState.playerControlEdgeScrimEnabled }
    var showsVideoDetailNetworkDiagnosticsButton: Bool { overlayState.showsVideoDetailNetworkDiagnosticsButton }
    var showsVideoDetailPinnedProgressBar: Bool { overlayState.showsVideoDetailPinnedProgressBar }
    var portraitFeedControlsPinned: Bool { overlayState.portraitFeedControlsPinned }
    var portraitFeedAutoAdvanceEnabled: Bool { overlayState.portraitFeedAutoAdvanceEnabled }
    var portraitFeedVerticalOnlyEnabled: Bool { overlayState.portraitFeedVerticalOnlyEnabled }
    var videoDetailAutoplayEnabled: Bool { overlayState.videoDetailAutoplayEnabled }
    var videoDetailLandscapeRotationAutoFullscreenEnabled: Bool {
        overlayState.videoDetailLandscapeRotationAutoFullscreenEnabled
    }
    var videoDetailDefaultExpandDescriptionEnabled: Bool { overlayState.videoDetailDefaultExpandDescriptionEnabled }
    var videoDetailSwipeTabSwitchEnabled: Bool { overlayState.videoDetailSwipeTabSwitchEnabled }
    var videoDetailPortraitDefaultStandardAspectEnabled: Bool {
        overlayState.videoDetailPortraitDefaultStandardAspectEnabled
    }
    var videoDetailDefaultContentTab: VideoDetailContentTab { overlayState.videoDetailDefaultContentTab }
    var videoPlaybackOrder: VideoPlaybackOrder { overlayState.videoPlaybackOrder }
    var videoListenPlaybackOrder: VideoListenPlaybackOrder { overlayState.videoListenPlaybackOrder }
    var videoListenPlaylistSortOrder: VideoListenPlaylistSortOrder { overlayState.videoListenPlaylistSortOrder }
    var videoSubtitlePreference: VideoSubtitlePreference { overlayState.videoSubtitlePreference }

    var sponsorBlockConfig: SponsorBlockConfig {
        SponsorBlockConfig(
            isEnabled: sponsorBlockEnabled, dataSourceMode: sponsorBlockDataSourceMode,
            customServerURL: sponsorBlockServerURL, enabledCategories: sponsorBlockEnabledCategories,
            localChaptersEnabled: sponsorBlockLocalChaptersEnabled,
            localCommentsEnabled: sponsorBlockLocalCommentsEnabled,
            localDanmakuEnabled: sponsorBlockLocalDanmakuEnabled,
            localSubtitlesEnabled: sponsorBlockLocalSubtitlesEnabled)
    }
    var allowsPictureInPictureController: Bool { pictureInPictureEnabled || autoPictureInPictureOnExitEnabled }
    var usesNativePlaybackSurface: Bool { true }
    var usesSystemNativePlaybackControlsUI: Bool { false }
    var usesCustomPlaybackControlsOverlay: Bool { true }

    func setDanmakuEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.danmakuEnabled, isEnabled, key: Self.danmakuEnabledKey,
            subject: overlayState.danmakuEnabledSubject)
    }
    func setDanmakuSettings(_ settings: DanmakuSettings) {
        let normalized = settings.normalized
        updateValue(overlayState, \.danmakuSettings, normalized, subject: overlayState.danmakuSettingsSubject)
        if let data = try? JSONEncoder.bili.encode(normalized) {
            userDefaults.set(data, forKey: Self.danmakuSettingsKey)
        }
    }
    func setDanmakuSendStyle(_ style: DanmakuSendStylePreference) {
        let normalized = style.normalized
        guard danmakuSendStyle != normalized else { return }
        updateValue(overlayState, \.danmakuSendStyle, normalized)
        if let data = try? JSONEncoder.bili.encode(normalized) {
            userDefaults.set(data, forKey: Self.danmakuSendStyleKey)
        }
    }
    func setSponsorBlockEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.sponsorBlockEnabled, isEnabled, key: Self.sponsorBlockEnabledKey,
            subject: overlayState.sponsorBlockEnabledSubject)
    }
    func setSponsorBlockDataSourceMode(_ mode: SponsorBlockDataSourceMode) {
        guard sponsorBlockDataSourceMode != mode else { return }
        updateValue(
            overlayState, \.sponsorBlockDataSourceMode, mode, subject: overlayState.sponsorBlockDataSourceModeSubject)
        userDefaults.set(mode.rawValue, forKey: Self.sponsorBlockDataSourceModeKey)
    }
    func setSponsorBlockServerURL(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextValue: String
        if trimmed.isEmpty {
            nextValue = ""
        } else if SponsorBlockServerPolicy.isCustomServerURL(trimmed),
            let normalized = SponsorBlockServerPolicy.normalizeServerURL(trimmed)
        {
            nextValue = normalized.absoluteString
        } else {
            nextValue = ""
        }
        guard sponsorBlockServerURL != nextValue else { return }
        updateValue(overlayState, \.sponsorBlockServerURL, nextValue, subject: overlayState.sponsorBlockServerURLSubject)
        if nextValue.isEmpty {
            userDefaults.removeObject(forKey: Self.sponsorBlockServerURLKey)
        } else {
            userDefaults.set(nextValue, forKey: Self.sponsorBlockServerURLKey)
        }
        SponsorBlockService.shared.clearCache()
    }
    func setSponsorBlockCategory(_ category: SponsorBlockCategory, isEnabled: Bool) {
        var next = sponsorBlockEnabledCategories
        if isEnabled { next.insert(category) } else { next.remove(category) }
        guard next != sponsorBlockEnabledCategories else { return }
        updateValue(
            overlayState, \.sponsorBlockEnabledCategories, next,
            subject: overlayState.sponsorBlockEnabledCategoriesSubject)
        userDefaults.set(next.map(\.rawValue).sorted(), forKey: Self.sponsorBlockEnabledCategoriesKey)
    }
    func setSponsorBlockLocalChaptersEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.sponsorBlockLocalChaptersEnabled, isEnabled,
            key: Self.sponsorBlockLocalChaptersEnabledKey,
            subject: overlayState.sponsorBlockLocalChaptersEnabledSubject)
    }
    func setSponsorBlockLocalCommentsEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.sponsorBlockLocalCommentsEnabled, isEnabled,
            key: Self.sponsorBlockLocalCommentsEnabledKey,
            subject: overlayState.sponsorBlockLocalCommentsEnabledSubject)
    }
    func setSponsorBlockLocalDanmakuEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.sponsorBlockLocalDanmakuEnabled, isEnabled,
            key: Self.sponsorBlockLocalDanmakuEnabledKey,
            subject: overlayState.sponsorBlockLocalDanmakuEnabledSubject)
    }
    func setSponsorBlockLocalSubtitlesEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.sponsorBlockLocalSubtitlesEnabled, isEnabled,
            key: Self.sponsorBlockLocalSubtitlesEnabledKey,
            subject: overlayState.sponsorBlockLocalSubtitlesEnabledSubject)
    }
    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.pictureInPictureEnabled, isEnabled, key: Self.pictureInPictureEnabledKey,
            subject: overlayState.pictureInPictureEnabledSubject)
    }
    func setAutoPictureInPictureOnExitEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.autoPictureInPictureOnExitEnabled, isEnabled,
            key: Self.autoPictureInPictureOnExitEnabledKey,
            subject: overlayState.autoPictureInPictureOnExitEnabledSubject)
    }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        store(overlayState, \.backgroundPlaybackEnabled, isEnabled, key: Self.backgroundPlaybackEnabledKey)
    }
    func setResumesPlaybackOnAppReturnEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.resumesPlaybackOnAppReturnEnabled, isEnabled,
            key: Self.resumesPlaybackOnAppReturnEnabledKey)
    }
    func setPlayerPerformanceOverlayEnabled(_ isEnabled: Bool) {
        store(overlayState, \.playerPerformanceOverlayEnabled, isEnabled, key: Self.playerPerformanceOverlayEnabledKey)
        if !isEnabled, userDefaults === UserDefaults.standard {
            PlaybackHitchMonitor.shared.stopIfMonitoringDisabled(userDefaults: userDefaults)
        }
    }
    func setResourceLoadingResumePacketWarmupEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.resourceLoadingResumePacketWarmupEnabled, isEnabled,
            key: Self.resourceLoadingResumePacketWarmupEnabledKey)
    }
    func setPlaybackPlayableFallbackDeadlineExperimentEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.playbackPlayableFallbackDeadlineExperimentEnabled, isEnabled,
            key: Self.playbackPlayableFallbackDeadlineExperimentEnabledKey, syncsRequestSettings: true)
    }
    func setVideoRotationFrameReportOverlayEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoRotationFrameReportOverlayEnabled, isEnabled,
            key: Self.videoRotationFrameReportOverlayEnabledKey)
    }
    func setVideoDetailNavigationLatencyDiagnosticsEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoDetailNavigationLatencyDiagnosticsEnabled, isEnabled,
            key: Self.videoDetailNavigationLatencyDiagnosticsEnabledKey)
    }
    func setPlayerControlEdgeScrimEnabled(_ isEnabled: Bool) {
        store(overlayState, \.playerControlEdgeScrimEnabled, isEnabled, key: Self.playerControlEdgeScrimEnabledKey)
    }
    func setShowsVideoDetailNetworkDiagnosticsButton(_ isEnabled: Bool) {
        store(
            overlayState, \.showsVideoDetailNetworkDiagnosticsButton, isEnabled,
            key: Self.showsVideoDetailNetworkDiagnosticsButtonKey)
    }
    func setShowsVideoDetailPinnedProgressBar(_ isEnabled: Bool) {
        store(
            overlayState, \.showsVideoDetailPinnedProgressBar, isEnabled,
            key: Self.showsVideoDetailPinnedProgressBarKey)
    }
    func setPortraitFeedControlsPinned(_ isPinned: Bool) {
        store(overlayState, \.portraitFeedControlsPinned, isPinned, key: Self.portraitFeedControlsPinnedKey)
    }
    func setPortraitFeedAutoAdvanceEnabled(_ isEnabled: Bool) {
        store(overlayState, \.portraitFeedAutoAdvanceEnabled, isEnabled, key: Self.portraitFeedAutoAdvanceEnabledKey)
    }
    func setPortraitFeedVerticalOnlyEnabled(_ isEnabled: Bool) {
        store(overlayState, \.portraitFeedVerticalOnlyEnabled, isEnabled, key: Self.portraitFeedVerticalOnlyEnabledKey)
    }
    func setVideoDetailAutoplayEnabled(_ isEnabled: Bool) {
        store(overlayState, \.videoDetailAutoplayEnabled, isEnabled, key: Self.videoDetailAutoplayEnabledKey)
    }
    func setVideoDetailLandscapeRotationAutoFullscreenEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoDetailLandscapeRotationAutoFullscreenEnabled, isEnabled,
            key: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey)
    }
    func setVideoDetailDefaultExpandDescriptionEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoDetailDefaultExpandDescriptionEnabled, isEnabled,
            key: Self.videoDetailDefaultExpandDescriptionEnabledKey)
    }
    func setVideoDetailSwipeTabSwitchEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoDetailSwipeTabSwitchEnabled, isEnabled,
            key: Self.videoDetailSwipeTabSwitchEnabledKey)
    }
    func setVideoDetailPortraitDefaultStandardAspectEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.videoDetailPortraitDefaultStandardAspectEnabled, isEnabled,
            key: Self.videoDetailPortraitDefaultStandardAspectEnabledKey)
    }
    func setLiveRoomPortraitDefaultStandardAspectEnabled(_ isEnabled: Bool) {
        store(
            overlayState, \.liveRoomPortraitDefaultStandardAspectEnabled, isEnabled,
            key: Self.liveRoomPortraitDefaultStandardAspectEnabledKey,
            subject: overlayState.liveRoomPortraitDefaultStandardAspectEnabledSubject)
    }
    func setVideoDetailDefaultContentTab(_ tab: VideoDetailContentTab) {
        storeRaw(overlayState, \.videoDetailDefaultContentTab, tab, key: Self.videoDetailDefaultContentTabKey)
    }
    func setVideoPlaybackOrder(_ order: VideoPlaybackOrder) {
        storeRaw(overlayState, \.videoPlaybackOrder, order, key: Self.videoPlaybackOrderKey)
    }
    func setVideoListenPlaybackOrder(_ order: VideoListenPlaybackOrder) {
        storeRaw(overlayState, \.videoListenPlaybackOrder, order, key: Self.videoListenPlaybackOrderKey)
    }
    func setVideoSubtitlePreference(_ preference: VideoSubtitlePreference) {
        storeRaw(overlayState, \.videoSubtitlePreference, preference, key: Self.videoSubtitlePreferenceKey)
    }
    func setVideoListenPlaylistSortOrder(_ order: VideoListenPlaylistSortOrder) {
        storeRaw(overlayState, \.videoListenPlaylistSortOrder, order, key: Self.videoListenPlaylistSortOrderKey)
    }
}
