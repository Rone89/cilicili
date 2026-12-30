import Foundation

extension LibraryStore {
    nonisolated static func storedVideoDetailDefaultContentTab(in userDefaults: UserDefaults = .standard)
        -> VideoDetailContentTab
    {
        userDefaults.string(forKey: videoDetailDefaultContentTabKey).flatMap(VideoDetailContentTab.init(rawValue:))
            ?? defaultVideoDetailDefaultContentTab
    }

    static func storedPortraitFeedControlsPinned(userDefaults: UserDefaults = .standard) -> Bool {
        guard userDefaults.object(forKey: Self.portraitFeedControlsPinnedKey) != nil else {
            return Self.defaultPortraitFeedControlsPinned
        }
        return userDefaults.bool(forKey: Self.portraitFeedControlsPinnedKey)
    }

    static func storedVisibleRootTabs(userDefaults: UserDefaults = .standard) -> [AppTab] {
        normalizedVisibleRootTabs(userDefaults.stringArray(forKey: Self.visibleRootTabsKey))
    }

    static func storedVisibleHomePageOptions(userDefaults: UserDefaults = .standard) -> [HomePageOption] {
        HomePageOption.normalizedVisibleOptions(userDefaults.stringArray(forKey: Self.visibleHomePageOptionsKey))
    }

    static func storedDefaultHomePageOption(userDefaults: UserDefaults = .standard) -> HomePageOption {
        let visible = storedVisibleHomePageOptions(userDefaults: userDefaults)
        return HomePageOption.normalizedDefaultPage(
            userDefaults.string(forKey: Self.defaultHomePageOptionKey), visibleOptions: visible)
    }

    private nonisolated final class UncheckedUserDefaultsBox: @unchecked Sendable {
        let defaults: UserDefaults
        init(_ defaults: UserDefaults) { self.defaults = defaults }
    }

    static let coldLaunchMigrationTargetVersion = max(currentColdLaunchMigrationVersion, 2)

    func migrateColdLaunchDefaultsIfNeeded() {
        if userDefaults.integer(forKey: Self.coldLaunchMigrationVersionKey) >= Self.coldLaunchMigrationTargetVersion {
            didSkipColdLaunchMigrationOnInit = true
            return
        }
        for key in Self.retiredExperimentKeys where userDefaults.object(forKey: key) != nil {
            userDefaults.removeObject(forKey: key)
        }
        let storedTint = AppThemeTintColor.normalizedHex(userDefaults.string(forKey: Self.appTintColorHexKey))
        let migratedTone = userDefaults.bool(forKey: Self.appTintColorDefaultToneMigrationKey)
        let migratedPrev = userDefaults.bool(forKey: Self.appTintColorPreviousDefaultMigrationKey)
        if let storedTint, (!migratedTone && AppThemeTintColor.legacyDefaultHexes.contains(storedTint))
            || (!migratedPrev && storedTint == AppThemeTintColor.previousDefaultHex)
        {
            userDefaults.set(Self.defaultAppTintColorHex, forKey: Self.appTintColorHexKey)
        }
        for key in [
            Self.appTintColorDefaultToneMigrationKey, Self.appTintColorPreviousDefaultMigrationKey,
            Self.appTintColorDefaultMigrationKey,
        ] where !userDefaults.bool(forKey: key) {
            userDefaults.set(true, forKey: key)
        }
        if userDefaults.object(forKey: Self.multiAccountExperimentEnabledKey) as? Bool != true {
            userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey)
        }
        userDefaults.set(Self.coldLaunchMigrationTargetVersion, forKey: Self.coldLaunchMigrationVersionKey)
    }

    func loadProbeSnapshotsOnInit() {
        let initialContextKey = currentPlaybackCDNProbeContextKey
        let byContextKey = Self.playbackCDNProbeSnapshotsByContextKey
        let legacyKey = Self.playbackCDNProbeSnapshotKey
        let defaultsBox = UncheckedUserDefaultsBox(userDefaults)
        probeSnapshotLoadTask?.cancel()
        probeSnapshotLoadTask = Task { @MainActor [weak self] in
            let decoded: [String: PlaybackCDNProbeSnapshot]? = await Task.detached(priority: .utility) {
                let decoder = JSONDecoder()
                if let data = defaultsBox.defaults.data(forKey: byContextKey),
                    let snapshots = try? decoder.decode([String: PlaybackCDNProbeSnapshot].self, from: data)
                {
                    return snapshots
                }
                if let data = defaultsBox.defaults.data(forKey: legacyKey),
                    let snapshot = try? decoder.decode(PlaybackCDNProbeSnapshot.self, from: data)
                {
                    return [initialContextKey: snapshot]
                }
                return nil
            }.value
            guard !Task.isCancelled, let self else { return }
            self.probeSnapshotLoadTask = nil
            self.hasLoadedProbeSnapshots = true
            guard let decoded, !decoded.isEmpty else { return }
            guard self.playbackState.playbackCDNProbeSnapshotsByContext.isEmpty,
                self.playbackState.playbackCDNProbeSnapshot == nil,
                self.userDefaults.object(forKey: byContextKey) != nil
                    || self.userDefaults.object(forKey: legacyKey) != nil
            else { return }
            self.playbackState.playbackCDNProbeSnapshotsByContext = decoded
            let activeSnapshot = decoded[self.currentPlaybackCDNProbeContextKey]
            self.updateValue(
                self.playbackState, \.playbackCDNProbeSnapshot, activeSnapshot,
                notifyObjectWillChange: activeSnapshot != nil)
        }
    }

    func loadPreferencesFromDefaults(
        settleClarityMigration: Bool, skipCodecPreferenceRead: Bool = false, notifyObjectWillChange: Bool = true
    ) {
        loadAppearanceThemePreferences(notifyObjectWillChange: notifyObjectWillChange)
        loadAppearanceChromeAndCoverPreferences(
            settleClarityMigration: settleClarityMigration, notifyObjectWillChange: notifyObjectWillChange)
        loadPlaybackCorePreferences(
            skipCodecPreferenceRead: skipCodecPreferenceRead, notifyObjectWillChange: notifyObjectWillChange)
        loadDanmakuAndSponsorBlockPreferences(notifyObjectWillChange: notifyObjectWillChange)
        loadPlaybackBehaviorAndDetailPreferences(notifyObjectWillChange: notifyObjectWillChange)
        loadContentFilterPreferences(notifyObjectWillChange: notifyObjectWillChange)
        loadNavigationAndLayoutPreferences(notifyObjectWillChange: notifyObjectWillChange)
        loadAccountAndPrivacyPreferences(notifyObjectWillChange: notifyObjectWillChange)
    }

    private func loadAppearanceThemePreferences(notifyObjectWillChange n: Bool) {
        let s = appearanceState
        updateValue(s, \.appearanceMode, readRaw(Self.appearanceModeKey, default: .system),
            subject: s.appearanceModeSubject, notifyObjectWillChange: n)
        updateValue(s, \.appIconStyle,
            AppIconStyle.resolved(fromStoredRawValue: userDefaults.string(forKey: Self.appIconStyleKey)),
            notifyObjectWillChange: n)
        if let legacy = userDefaults.string(forKey: Self.legacyAppIconPreferenceKey), legacy != "system" {
            userDefaults.set("system", forKey: Self.legacyAppIconPreferenceKey)
        }
        updateValue(s, \.followsSystemFontSize, readBool(Self.followsSystemFontSizeKey, default: true),
            notifyObjectWillChange: n)
        let manualFont = (userDefaults.object(forKey: Self.manualFontSizeKey) as? Int)
            .flatMap(AppManualFontSize.init(rawValue:)) ?? .defaultValue
        updateValue(s, \.manualFontSize, manualFont, notifyObjectWillChange: n)
        let tintHex = AppThemeTintColor.normalizedHex(userDefaults.string(forKey: Self.appTintColorHexKey))
            ?? Self.defaultAppTintColorHex
        updateValue(s, \.appTintColorHex, tintHex, notifyObjectWillChange: n)
        updateValue(s, \.liquidGlassStylePreference,
            AppLiquidGlassStylePreference(storedRawValue: userDefaults.string(forKey: Self.liquidGlassStylePreferenceKey)),
            notifyObjectWillChange: n)
    }

    private func loadAppearanceChromeAndCoverPreferences(settleClarityMigration: Bool, notifyObjectWillChange n: Bool) {
        let s = appearanceState
        updateValue(s, \.videoDetailActionButtonStyle,
            readRaw(Self.videoDetailActionButtonStyleKey, default: .plain), notifyObjectWillChange: n)
        let actionCounts = userDefaults.object(forKey: Self.showsVideoDetailActionCountsKey) != nil
            ? readBool(Self.showsVideoDetailActionCountsKey, default: Self.defaultShowsVideoDetailActionCounts)
            : readBool(Self.legacyShowsPortraitInteractionCountsKey, default: Self.defaultShowsVideoDetailActionCounts)
        updateValue(s, \.showsVideoDetailActionCounts, actionCounts, notifyObjectWillChange: n)
        updateValue(s, \.showsTabBarLabels,
            readBool(Self.showsTabBarLabelsKey, default: Self.defaultShowsTabBarLabels), notifyObjectWillChange: n)
        updateValue(s, \.bottomScrollEdgeBlurEnabled,
            readBool(BottomScrollEdgeBlurPolicy.storageKey, default: BottomScrollEdgeBlurPolicy.defaultIsEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.minimizesTabBarOnScroll,
            readBool(Self.minimizesTabBarOnScrollKey, default: true), notifyObjectWillChange: n)
        let resolvedAxis: DuoBarAxisPreference
        if let raw = userDefaults.string(forKey: Self.duoBarAxisKey), let axis = DuoBarAxisPreference(rawValue: raw) {
            resolvedAxis = axis
        } else {
            let legacyOuter: DuoBarAxisPreference = readRaw(Self.duoOuterBarAxisKey, default: .horizontal)
            let legacyInner: DuoBarAxisPreference = readRaw(Self.duoInnerBarAxisKey, default: .horizontal)
            resolvedAxis = (legacyOuter == .vertical || legacyInner == .vertical) ? .vertical : .horizontal
        }
        updateValue(s, \.duoBarAxis, resolvedAxis, subject: s.duoBarAxisSubject, notifyObjectWillChange: n)
        updateValue(s, \.hidesDuoVerticalRailDanmakuButton,
            readBool(Self.hidesDuoVerticalRailDanmakuButtonKey, default: false), notifyObjectWillChange: n)
        let clarityPreset = RemoteImageClarityPreset.stored(in: userDefaults)
        updateValue(s, \.remoteImageClarityPreset, clarityPreset, notifyObjectWillChange: n)
        if settleClarityMigration, userDefaults.string(forKey: Self.remoteImageClarityPresetKey) != clarityPreset.rawValue {
            userDefaults.set(clarityPreset.rawValue, forKey: Self.remoteImageClarityPresetKey)
        }
        updateValue(s, \.videoCoverBadgeShadowOpacity, VideoCoverBadgeShadow.normalized(
            userDefaults.object(forKey: Self.videoCoverBadgeShadowOpacityKey) as? Double
                ?? VideoCoverBadgeShadow.defaultOpacity), notifyObjectWillChange: n)
        updateValue(s, \.videoCoverBottomScrimEnabled,
            readBool(Self.videoCoverBottomScrimEnabledKey, default: VideoCoverBottomScrimSettings.defaultIsEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.showsVideoCoverDurationBadges,
            readBool(Self.videoCoverDurationBadgesEnabledKey, default: VideoCoverDurationBadgeSettings.defaultIsEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.showsVideoCoverStats,
            userDefaults.bool(forKey: VideoCoverStatsSettings.storageKey), notifyObjectWillChange: n)
        updateValue(s, \.videoCoverAspectRatio,
            VideoCoverAspectRatio.normalized(userDefaults.string(forKey: VideoCoverAspectRatio.storageKey)),
            notifyObjectWillChange: n)
        updateValue(s, \.padGridColumnDensity,
            PadGridColumnDensity.normalized(userDefaults.string(forKey: PadGridColumnDensity.storageKey)),
            notifyObjectWillChange: n)
        updateValue(s, \.remoteImageDiagnosticsEnabled,
            readBool(Self.remoteImageDiagnosticsEnabledKey, default: RemoteImageDiagnosticsSettings.defaultIsEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.force120HzScrollingEnabled,
            readBool(Self.force120HzScrollingEnabledKey, default: false), notifyObjectWillChange: n)
    }

    private func loadPlaybackCorePreferences(skipCodecPreferenceRead: Bool, notifyObjectWillChange n: Bool) {
        let s = playbackState
        updateValue(s, \.defaultPlaybackRate,
            Self.normalizedPlaybackRate(userDefaults.object(forKey: Self.defaultPlaybackRateKey) as? Double ?? 1.0),
            notifyObjectWillChange: n)
        updateValue(s, \.playbackHistorySyncThresholdSeconds,
            Self.normalizedPlaybackHistorySyncThresholdSeconds(
                userDefaults.object(forKey: Self.playbackHistorySyncThresholdSecondsKey) as? Int
                    ?? Self.defaultPlaybackHistorySyncThresholdSeconds), notifyObjectWillChange: n)
        updateValue(s, \.preferredVideoQuality,
            readVideoQuality(Self.preferredVideoQualityKey, default: Self.defaultPreferredVideoQuality),
            notifyObjectWillChange: n)
        updateValue(s, \.cellularPreferredVideoQuality,
            readVideoQuality(Self.cellularPreferredVideoQualityKey, default: Self.defaultCellularPreferredVideoQuality),
            notifyObjectWillChange: n)
        updateValue(s, \.anonymous1080PEnabled, readBool(Self.anonymous1080PEnabledKey, default: true),
            subject: s.anonymous1080PEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.preferredLiveQuality,
            readLiveQuality(Self.preferredLiveQualityKey, default: Self.defaultPreferredLiveQuality),
            notifyObjectWillChange: n)
        updateValue(s, \.cellularPreferredLiveQuality,
            readLiveQuality(Self.cellularPreferredLiveQualityKey, default: Self.defaultCellularPreferredLiveQuality),
            notifyObjectWillChange: n)
        updateValue(s, \.playbackStreamSourcePreference,
            readRaw(Self.playbackStreamSourcePreferenceKey, default: Self.defaultPlaybackStreamSourcePreference),
            subject: s.playbackStreamSourcePreferenceSubject, notifyObjectWillChange: n)
        if !skipCodecPreferenceRead {
            updateValue(s, \.videoCodecPreference, VideoCodecPreference.stored(in: userDefaults),
                notifyObjectWillChange: n)
        }
        updateValue(s, \.forceHardwareDecodeEnabled, PlaybackHardwareDecodePolicy.stored(in: userDefaults),
            notifyObjectWillChange: n)
        updateValue(s, \.playerThreeZoneVerticalGestureEnabled,
            userDefaults.bool(forKey: Self.playerThreeZoneVerticalGestureKey),
            subject: s.playerThreeZoneVerticalGestureEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.playerPinchFullscreenGestureEnabled,
            userDefaults.bool(forKey: Self.playerPinchFullscreenGestureKey),
            subject: s.playerPinchFullscreenGestureEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.portraitNativeSwipeBackEnabled,
            readBool(Self.portraitNativeSwipeBackEnabledKey, default: true),
            subject: s.portraitNativeSwipeBackEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.hidesLockedSpeedBoostIndicator,
            userDefaults.bool(forKey: Self.hidesLockedSpeedBoostIndicatorKey),
            notifyObjectWillChange: n)
        updateValue(s, \.playbackCDNPreference,
            readRaw(Self.playbackCDNPreferenceKey, default: .automatic), notifyObjectWillChange: n)
        updateValue(s, \.playbackCustomCDNHost,
            PlaybackCDNPreference.normalizedCustomHost(userDefaults.string(forKey: Self.playbackCustomCDNHostKey)),
            notifyObjectWillChange: n)
        updateValue(s, \.playbackCDNProbeRefreshPolicy,
            readRaw(Self.playbackCDNProbeRefreshPolicyKey, default: .interval), notifyObjectWillChange: n)
        updateValue(s, \.playbackCDNProbeRefreshIntervalMinutes,
            Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(
                userDefaults.object(forKey: Self.playbackCDNProbeRefreshIntervalMinutesKey) as? Int
                    ?? Self.defaultPlaybackCDNProbeRefreshIntervalMinutes), notifyObjectWillChange: n)
        updateValue(s, \.playbackNetworkAddressFamilyPreference,
            readRaw(Self.playbackNetworkAddressFamilyPreferenceKey, default: .automatic), notifyObjectWillChange: n)
        updateValue(s, \.prefersBackupAudioURL, PlaybackAudioURLPolicy.stored(in: userDefaults),
            notifyObjectWillChange: n)
    }

    private func loadDanmakuAndSponsorBlockPreferences(notifyObjectWillChange n: Bool) {
        let s = overlayState
        updateValue(s, \.danmakuEnabled, readBool(Self.danmakuEnabledKey, default: true),
            subject: s.danmakuEnabledSubject, notifyObjectWillChange: n)
        let danmaku = userDefaults.data(forKey: Self.danmakuSettingsKey)
            .flatMap { try? JSONDecoder.bili.decode(DanmakuSettings.self, from: $0).normalized } ?? .default
        updateValue(s, \.danmakuSettings, danmaku, subject: s.danmakuSettingsSubject, notifyObjectWillChange: n)
        let sendStyle = userDefaults.data(forKey: Self.danmakuSendStyleKey)
            .flatMap { try? JSONDecoder.bili.decode(DanmakuSendStylePreference.self, from: $0).normalized } ?? .default
        updateValue(s, \.danmakuSendStyle, sendStyle, notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockEnabled,
            readBool(Self.sponsorBlockEnabledKey, default: Self.defaultSponsorBlockEnabled),
            subject: s.sponsorBlockEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockDataSourceMode,
            readRaw(Self.sponsorBlockDataSourceModeKey, default: .hybrid),
            subject: s.sponsorBlockDataSourceModeSubject, notifyObjectWillChange: n)
        let storedURL = userDefaults.string(forKey: Self.sponsorBlockServerURLKey) ?? ""
        let resolvedURL: String
        if SponsorBlockServerPolicy.isCustomServerURL(storedURL),
            let normalized = SponsorBlockServerPolicy.normalizeServerURL(storedURL)
        {
            resolvedURL = normalized.absoluteString
        } else {
            resolvedURL = ""
            if !storedURL.isEmpty { userDefaults.removeObject(forKey: Self.sponsorBlockServerURLKey) }
        }
        updateValue(s, \.sponsorBlockServerURL, resolvedURL, subject: s.sponsorBlockServerURLSubject,
            notifyObjectWillChange: n)
        let categories: Set<SponsorBlockCategory> =
            userDefaults.stringArray(forKey: Self.sponsorBlockEnabledCategoriesKey).map {
                Set($0.compactMap(SponsorBlockCategory.init(rawValue:)))
            } ?? SponsorBlockCategory.defaultEnabledCategories
        updateValue(s, \.sponsorBlockEnabledCategories, categories, subject: s.sponsorBlockEnabledCategoriesSubject,
            notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockLocalChaptersEnabled,
            readBool(Self.sponsorBlockLocalChaptersEnabledKey, default: true),
            subject: s.sponsorBlockLocalChaptersEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockLocalCommentsEnabled,
            readBool(Self.sponsorBlockLocalCommentsEnabledKey, default: true),
            subject: s.sponsorBlockLocalCommentsEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockLocalDanmakuEnabled,
            readBool(Self.sponsorBlockLocalDanmakuEnabledKey, default: true),
            subject: s.sponsorBlockLocalDanmakuEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.sponsorBlockLocalSubtitlesEnabled,
            readBool(Self.sponsorBlockLocalSubtitlesEnabledKey, default: true),
            subject: s.sponsorBlockLocalSubtitlesEnabledSubject, notifyObjectWillChange: n)
    }

    private func loadPlaybackBehaviorAndDetailPreferences(notifyObjectWillChange n: Bool) {
        let s = overlayState
        updateValue(s, \.pictureInPictureEnabled, readBool(Self.pictureInPictureEnabledKey, default: false),
            subject: s.pictureInPictureEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.autoPictureInPictureOnExitEnabled,
            readBool(Self.autoPictureInPictureOnExitEnabledKey, default: false),
            subject: s.autoPictureInPictureOnExitEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.backgroundPlaybackEnabled, readBool(Self.backgroundPlaybackEnabledKey, default: false),
            notifyObjectWillChange: n)
        updateValue(s, \.resumesPlaybackOnAppReturnEnabled,
            readBool(Self.resumesPlaybackOnAppReturnEnabledKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.playerPerformanceOverlayEnabled,
            readBool(Self.playerPerformanceOverlayEnabledKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.resourceLoadingResumePacketWarmupEnabled,
            readBool(Self.resourceLoadingResumePacketWarmupEnabledKey, default: true), notifyObjectWillChange: n)
        updateValue(s, \.playbackPlayableFallbackDeadlineExperimentEnabled,
            readBool(Self.playbackPlayableFallbackDeadlineExperimentEnabledKey,
                default: PlayableFallbackDeadlineExperiment.defaultIsEnabled), notifyObjectWillChange: n)
        updateValue(s, \.videoRotationFrameReportOverlayEnabled,
            readBool(Self.videoRotationFrameReportOverlayEnabledKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.videoDetailNavigationLatencyDiagnosticsEnabled,
            readBool(Self.videoDetailNavigationLatencyDiagnosticsEnabledKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.playerControlEdgeScrimEnabled,
            readBool(Self.playerControlEdgeScrimEnabledKey, default: true), notifyObjectWillChange: n)
        updateValue(s, \.showsVideoDetailNetworkDiagnosticsButton,
            readBool(Self.showsVideoDetailNetworkDiagnosticsButtonKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.showsVideoDetailPinnedProgressBar,
            readBool(Self.showsVideoDetailPinnedProgressBarKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.portraitFeedControlsPinned,
            readBool(Self.portraitFeedControlsPinnedKey, default: Self.defaultPortraitFeedControlsPinned),
            notifyObjectWillChange: n)
        updateValue(s, \.portraitFeedAutoAdvanceEnabled,
            readBool(Self.portraitFeedAutoAdvanceEnabledKey, default: Self.defaultPortraitFeedAutoAdvanceEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.portraitFeedVerticalOnlyEnabled,
            readBool(Self.portraitFeedVerticalOnlyEnabledKey, default: Self.defaultPortraitFeedVerticalOnlyEnabled),
            notifyObjectWillChange: n)
        updateValue(s, \.videoDetailAutoplayEnabled,
            Self.boolValue(forKey: Self.videoDetailAutoplayEnabledKey, in: userDefaults) ?? true,
            notifyObjectWillChange: n)
        updateValue(s, \.videoDetailLandscapeRotationAutoFullscreenEnabled,
            Self.boolValue(forKey: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled, notifyObjectWillChange: n)
        updateValue(s, \.videoDetailDefaultExpandDescriptionEnabled,
            Self.boolValue(forKey: Self.videoDetailDefaultExpandDescriptionEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailDefaultExpandDescriptionEnabled, notifyObjectWillChange: n)
        updateValue(s, \.videoDetailSwipeTabSwitchEnabled,
            Self.boolValue(forKey: Self.videoDetailSwipeTabSwitchEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailSwipeTabSwitchEnabled, notifyObjectWillChange: n)
        updateValue(s, \.videoDetailPortraitDefaultStandardAspectEnabled,
            Self.boolValue(forKey: Self.videoDetailPortraitDefaultStandardAspectEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailPortraitDefaultStandardAspectEnabled, notifyObjectWillChange: n)
        updateValue(s, \.liveRoomPortraitDefaultStandardAspectEnabled,
            Self.boolValue(forKey: Self.liveRoomPortraitDefaultStandardAspectEnabledKey, in: userDefaults)
                ?? Self.defaultLiveRoomPortraitDefaultStandardAspectEnabled,
            subject: s.liveRoomPortraitDefaultStandardAspectEnabledSubject, notifyObjectWillChange: n)
        updateValue(s, \.videoDetailDefaultContentTab,
            Self.storedVideoDetailDefaultContentTab(in: userDefaults), notifyObjectWillChange: n)
        updateValue(s, \.videoPlaybackOrder, readRaw(Self.videoPlaybackOrderKey, default: .pause),
            notifyObjectWillChange: n)
        updateValue(s, \.videoListenPlaybackOrder,
            readRaw(Self.videoListenPlaybackOrderKey, default: .sequential), notifyObjectWillChange: n)
        updateValue(s, \.videoListenPlaylistSortOrder,
            readRaw(Self.videoListenPlaylistSortOrderKey, default: .normal), notifyObjectWillChange: n)
        updateValue(s, \.videoSubtitlePreference, readRaw(Self.videoSubtitlePreferenceKey, default: .off),
            notifyObjectWillChange: n)
    }

    private func loadContentFilterPreferences(notifyObjectWillChange n: Bool) {
        let s = contentFilterState
        updateValue(s, \.blocksAdDynamics, readBool(Self.blocksAdDynamicsKey, default: true),
            subject: s.blocksAdDynamicsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blocksGoodsDynamics, readBool(Self.blocksGoodsDynamicsKey, default: true),
            subject: s.blocksGoodsDynamicsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blocksGoodsComments, readBool(Self.blocksGoodsCommentsKey, default: true),
            subject: s.blocksGoodsCommentsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blocksPinnedLotteryComments, readBool(Self.blocksPinnedLotteryCommentsKey, default: false),
            subject: s.blocksPinnedLotteryCommentsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blocksAtOnlyComments, readBool(Self.blocksAtOnlyCommentsKey, default: false),
            subject: s.blocksAtOnlyCommentsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blockedCommentAtLimit, Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.blockedCommentAtLimitKey) as? Int,
            supportedValues: Self.supportedBlockedCommentAtLimits),
            subject: s.blockedCommentAtLimitSubject, notifyObjectWillChange: n)
        updateValue(s, \.blockedCommentKeywords,
            Self.normalizedKeywords(userDefaults.stringArray(forKey: Self.blockedCommentKeywordsKey) ?? []),
            subject: s.blockedCommentKeywordsSubject, notifyObjectWillChange: n)
        updateValue(s, \.blockedCommentAuthorMIDs, readMIDSet(Self.blockedCommentAuthorMIDsKey),
            subject: s.blockedCommentAuthorMIDsSubject, notifyObjectWillChange: n)
        updateValue(s, \.defaultCommentSort, readRaw(Self.defaultCommentSortKey, default: .hot),
            notifyObjectWillChange: n)
        updateValue(s, \.defaultCommentReplySort, readRaw(Self.defaultCommentReplySortKey, default: .hot),
            notifyObjectWillChange: n)
        updateValue(s, \.commentBodyCollapseLineLimit,
            Self.normalizedCommentCollapseLineLimit(userDefaults.object(forKey: Self.commentBodyCollapseLineLimitKey) as? Int),
            notifyObjectWillChange: n)
        updateValue(s, \.commentInlineReplyExpandThreshold,
            CommentInlineReplyExpandPolicy.normalizedThreshold(
                userDefaults.object(forKey: Self.commentInlineReplyExpandThresholdKey) as? Int),
            notifyObjectWillChange: n)
        updateValue(s, \.defaultCommentReplySheetViewMode,
            readRaw(Self.defaultCommentReplySheetViewModeKey, default: Self.defaultCommentReplySheetViewMode),
            notifyObjectWillChange: n)
        updateValue(s, \.blocksChargingVideos, readBool(Self.blocksChargingVideosKey, default: false),
            subject: s.blocksChargingVideosSubject, notifyObjectWillChange: n)
        updateValue(s, \.blockedDynamicKeywords,
            Self.normalizedKeywords(userDefaults.stringArray(forKey: Self.blockedDynamicKeywordsKey) ?? []),
            subject: s.blockedDynamicKeywordsSubject, notifyObjectWillChange: n)
        updateValue(s, \.recommendMinimumDurationSeconds, Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumDurationSecondsKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumDurations), notifyObjectWillChange: n)
        updateValue(s, \.recommendMinimumViewCount, Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumViewCountKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumViews), notifyObjectWillChange: n)
        updateValue(s, \.recommendMinimumLikeRatioPercent, Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumLikeRatioPercentKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumLikeRatios), notifyObjectWillChange: n)
        updateValue(s, \.blockedRecommendKeywords,
            Self.normalizedKeywords(userDefaults.stringArray(forKey: Self.blockedRecommendKeywordsKey) ?? []),
            notifyObjectWillChange: n)
        updateValue(s, \.appliesRecommendFiltersToRelatedVideos,
            readBool(Self.appliesRecommendFiltersToRelatedVideosKey, default: false), notifyObjectWillChange: n)
        updateValue(s, \.blockedHomeRecommendationUPNames,
            userDefaults.dictionary(forKey: Self.blockedHomeRecommendationUPNamesKey) as? [String: String] ?? [:],
            notifyObjectWillChange: n)
        updateValue(s, \.blockedHomeRecommendationUPMIDs, readMIDSet(Self.blockedHomeRecommendationUPMIDsKey),
            subject: s.blockedHomeRecommendationUPMIDsSubject, notifyObjectWillChange: n)
    }

    private func loadNavigationAndLayoutPreferences(notifyObjectWillChange n: Bool) {
        let s = navigationState
        updateValue(s, \.dynamicCommentHitAreaVisualizationExperimentEnabled,
            readBool(Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey, default: false),
            notifyObjectWillChange: n)
        updateValue(s, \.visibleRootTabs,
            Self.normalizedVisibleRootTabs(userDefaults.stringArray(forKey: Self.visibleRootTabsKey)),
            notifyObjectWillChange: n)
        let loadedHomeOptions = HomePageOption.normalizedVisibleOptions(
            userDefaults.stringArray(forKey: Self.visibleHomePageOptionsKey))
        updateValue(s, \.visibleHomePageOptions, loadedHomeOptions, notifyObjectWillChange: n)
        updateValue(s, \.defaultHomePageOption,
            HomePageOption.normalizedDefaultPage(
                userDefaults.string(forKey: Self.defaultHomePageOptionKey), visibleOptions: loadedHomeOptions),
            notifyObjectWillChange: n)
        let clampedCount = DailyPicksScoringConfiguration.clampedItemsPerRegion(
            userDefaults.object(forKey: Self.dailyPicksPerRegionCountKey) as? Int
                ?? DailyPicksScoringConfiguration.defaultItemsPerRegion)
        updateValue(s, \.dailyPicksPerRegionCount, clampedCount, subject: s.dailyPicksPerRegionCountSubject,
            notifyObjectWillChange: n)
        let style = userDefaults.string(forKey: Self.dailyPicksRecommendationStyleKey)
            .flatMap(DailyPicksRecommendationStyle.init(rawValue:)) ?? .balanced
        updateValue(s, \.dailyPicksRecommendationStyle, style, subject: s.dailyPicksRecommendationStyleSubject,
            notifyObjectWillChange: n)
        updateValue(s, \.visibleDynamicFeedKinds,
            DynamicFeedKind.normalizedVisibleKinds(userDefaults.stringArray(forKey: Self.visibleDynamicFeedKindsKey)),
            notifyObjectWillChange: n)
        let loadedModes = DynamicFeedLayoutMode.normalizedVisibleModes(
            userDefaults.stringArray(forKey: Self.visibleDynamicFeedLayoutModesKey))
        updateValue(s, \.visibleDynamicFeedLayoutModes, loadedModes, notifyObjectWillChange: n)
        let storedDefaultMode = readRaw(Self.dynamicFeedDefaultLayoutModeKey, default: Self.defaultDynamicFeedLayoutMode)
        let defaultMode = loadedModes.contains(storedDefaultMode)
            ? storedDefaultMode : (loadedModes.first ?? Self.defaultDynamicFeedLayoutMode)
        updateValue(s, \.dynamicFeedDefaultLayoutMode, defaultMode, notifyObjectWillChange: n)
        updateValue(s, \.dynamicFeedLayoutMode, defaultMode, notifyObjectWillChange: n)
        updateValue(s, \.homeFeedLayout, readRaw(Self.homeFeedLayoutKey, default: Self.defaultHomeFeedLayout),
            notifyObjectWillChange: n)
        updateValue(s, \.homeVideoPlaybackMode,
            readRaw(Self.homeVideoPlaybackModeKey, default: Self.defaultHomeVideoPlaybackMode), notifyObjectWillChange: n)
        updateValue(s, \.nativePullRefreshSensitivity,
            readRaw(Self.nativePullRefreshSensitivityKey, default: Self.defaultNativePullRefreshSensitivity),
            notifyObjectWillChange: n)
        updateValue(s, \.homeRecommendFeedSourcePreference,
            readRaw(Self.homeRecommendFeedSourcePreferenceKey, default: Self.defaultHomeRecommendFeedSourcePreference),
            subject: s.homeRecommendFeedSourcePreferenceSubject, notifyObjectWillChange: n)
        updateValue(s, \.portraitFeedStreamSourcePreference,
            readRaw(Self.portraitFeedStreamSourcePreferenceKey, default: Self.defaultPortraitFeedStreamSourcePreference),
            notifyObjectWillChange: n)
        updateValue(s, \.showsHotSearches, readBool(Self.showsHotSearchesKey, default: true),
            subject: s.showsHotSearchesSubject, notifyObjectWillChange: n)
    }

    private func loadAccountAndPrivacyPreferences(notifyObjectWillChange n: Bool) {
        let s = accountState
        updateValue(s, \.incognitoModeEnabled, readBool(Self.incognitoModeEnabledKey, default: false),
            notifyObjectWillChange: n)
        updateValue(s, \.guestModeEnabled, readBool(Self.guestModeEnabledKey, default: false),
            subject: s.guestModeEnabledSubject, notifyObjectWillChange: n)
    }

    static func normalizedPlaybackRate(_ rate: Double) -> Double { supportedPlaybackRates.contains(rate) ? rate : 1.0 }
    static func normalizedPlaybackHistorySyncThresholdSeconds(_ seconds: Int) -> Int {
        supportedPlaybackHistorySyncThresholdSeconds.contains(seconds)
            ? seconds : defaultPlaybackHistorySyncThresholdSeconds
    }
    static func normalizedVideoQuality(_ quality: Int?) -> Int? {
        guard let quality, supportedVideoQualities.contains(quality) else { return nil }
        return quality
    }
    static func normalizedLiveQuality(_ quality: Int?) -> Int? {
        guard let quality, supportedLiveQualities.contains(quality) else { return nil }
        return quality
    }
    static func normalizedPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) -> Int {
        min(max(minutes, playbackCDNProbeRefreshIntervalRange.lowerBound),
            playbackCDNProbeRefreshIntervalRange.upperBound)
    }
    static func normalizedVisibleRootTabs(_ rawValues: [String]?) -> [AppTab] {
        guard let rawValues, !rawValues.isEmpty else { return AppTab.defaultVisibleTabs }
        return AppTab.normalizedVisibleTabs(rawValues.compactMap(AppTab.init(rawValue:)))
    }
    static func videoQualityTitle(_ quality: Int?) -> String { BiliVideoQuality.title(for: quality) }
    static func liveQualityTitle(_ quality: Int?) -> String { LiveStreamQuality.preferenceTitle(for: quality) }
    static func normalizedCommentCollapseLineLimit(_ value: Int?) -> Int {
        guard let value, supportedCommentCollapseLineLimits.contains(value) else {
            return defaultCommentBodyCollapseLineLimit
        }
        return value
    }
    static func normalizedRecommendFilterValue(_ value: Int?, supportedValues: [Int]) -> Int {
        guard let value, supportedValues.contains(value) else { return supportedValues.first ?? 0 }
        return value
    }
}
