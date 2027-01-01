import Foundation

extension LibraryStore {
    static let appearanceModeKey = "cc.bili.appearance.mode.v1"
    static let appIconStyleKey = "cc.bili.appearance.appIconStyle.v1"
    static let legacyAppIconPreferenceKey = "cc.bili.appearance.appIconPreference.v1"
    static let appTintColorHexKey = "cc.bili.appearance.tintColorHex.v1"
    static let followsSystemFontSizeKey = "cc.bili.appearance.followsSystemFontSize.v1"
    static let manualFontSizeKey = "cc.bili.appearance.manualFontSize.v1"
    static let appTintColorDefaultMigrationKey = "cc.bili.appearance.tintColorDefaultPinkMigration.v1"
    static let appTintColorDefaultToneMigrationKey = "cc.bili.appearance.tintColorDefaultToneMigration.v2"
    static let appTintColorPreviousDefaultMigrationKey = "cc.bili.appearance.tintColorPreviousDefaultMigration.v3"
    static let defaultPlaybackRateKey = "cc.bili.playback.defaultPlaybackRate.v1"
    static let playbackHistorySyncThresholdSecondsKey = "cc.bili.playback.historySyncThresholdSeconds.v1"
    static let preferredVideoQualityKey = "cc.bili.playback.preferredVideoQuality.v1"
    static let cellularPreferredVideoQualityKey = "cc.bili.playback.cellularPreferredVideoQuality.v1"
    static let anonymous1080PEnabledKey = "cc.bili.playback.anonymous1080PEnabled.v1"
    static let preferredLiveQualityKey = "cc.bili.playback.preferredLiveQuality.v1"
    static let cellularPreferredLiveQualityKey = "cc.bili.playback.cellularPreferredLiveQuality.v1"
    static let playbackStreamSourcePreferenceKey = "cc.bili.playback.streamSourcePreference.v1"
    static let videoCodecPreferenceKey = VideoCodecPreference.storageKey
    static let forceHardwareDecodeKey = PlaybackHardwareDecodePolicy.storageKey
    static let playerThreeZoneVerticalGestureKey = "cc.bili.playback.threeZoneVerticalGesture.v1"
    static let playerPinchFullscreenGestureKey = "cc.bili.player.pinchFullscreenGesture.v1"
    nonisolated static let portraitNativeSwipeBackEnabledKey = "cc.bili.playback.portraitNativeSwipeBackEnabled.v1"
    nonisolated static let hidesLockedSpeedBoostIndicatorKey = "cc.bili.playback.hidesLockedSpeedBoostIndicator.v1"
    static let playbackCDNPreferenceKey = "cc.bili.playback.cdnPreference.v1"
    static let playbackCustomCDNHostKey = PlaybackCDNPreference.customHostStorageKey
    static let playbackCDNProbeRefreshPolicyKey = "cc.bili.playback.cdnProbeRefreshPolicy.v1"
    static let playbackCDNProbeRefreshIntervalMinutesKey = "cc.bili.playback.cdnProbeRefreshIntervalMinutes.v1"
    static let playbackNetworkAddressFamilyPreferenceKey = "cc.bili.playback.networkAddressFamilyPreference.v1"
    static let prefersBackupAudioURLKey = PlaybackAudioURLPolicy.storageKey
    static let playbackCDNProbeSnapshotKey = "cc.bili.playback.cdnProbeSnapshot.v1"
    static let playbackCDNProbeSnapshotsByContextKey = "cc.bili.playback.cdnProbeSnapshotsByContext.v1"
    static let playbackProgressByBVIDKey = "cc.bili.playback.progressByBVID.v1"
    static let pgcIdentityByBVIDKey = "cc.bili.playback.pgcIdentityByBVID.v1"
    static let blocksAdDynamicsKey = "cc.bili.content.blocksAdDynamics.v1"
    static let blocksGoodsDynamicsKey = "cc.bili.content.blocksGoodsDynamics.v1"
    static let blocksGoodsCommentsKey = "cc.bili.content.blocksGoodsComments.v1"
    static let blocksPinnedLotteryCommentsKey = "cc.bili.content.blocksPinnedLotteryComments.v1"
    static let blocksAtOnlyCommentsKey = "cc.bili.content.blocksAtOnlyComments.v1"
    static let blockedCommentAtLimitKey = "cc.bili.content.blockedCommentAtLimit.v1"
    static let blockedCommentKeywordsKey = "cc.bili.content.blockedCommentKeywords.v1"
    static let blockedCommentAuthorMIDsKey = "cc.bili.content.blockedCommentAuthorMIDs.v1"
    static let defaultCommentSortKey = "cc.bili.comments.defaultSort.v1"
    static let defaultCommentReplySortKey = "cc.bili.comments.defaultReplySort.v1"
    static let commentBodyCollapseLineLimitKey = "cc.bili.comments.bodyCollapseLineLimit.v1"
    static let commentInlineReplyExpandThresholdKey = "cc.bili.comments.inlineReplyExpandThreshold.v1"
    static let defaultCommentReplySheetViewModeKey = "cc.bili.comments.replySheetDefaultViewMode.v1"
    static let blocksChargingVideosKey = "cc.bili.content.blocksChargingVideos.v1"
    static let blockedDynamicKeywordsKey = "cc.bili.content.blockedDynamicKeywords.v1"
    static let recommendMinimumDurationSecondsKey = "cc.bili.content.recommendMinimumDurationSeconds.v1"
    static let recommendMinimumViewCountKey = "cc.bili.content.recommendMinimumViewCount.v1"
    static let recommendMinimumLikeRatioPercentKey = "cc.bili.content.recommendMinimumLikeRatioPercent.v1"
    static let blockedRecommendKeywordsKey = "cc.bili.content.blockedRecommendKeywords.v1"
    static let appliesRecommendFiltersToRelatedVideosKey = "cc.bili.content.appliesRecommendFiltersToRelatedVideos.v1"
    static let danmakuEnabledKey = "cc.bili.playback.danmakuEnabled.v1"
    static let danmakuSettingsKey = "cc.bili.playback.danmakuSettings.v1"
    static let danmakuSendStyleKey = "cc.bili.playback.danmakuSendStyle.v1"
    static let sponsorBlockEnabledKey = "cc.bili.playback.sponsorBlockEnabled.v1"
    static let sponsorBlockDataSourceModeKey = "cc.bili.playback.sponsorBlockDataSourceMode.v1"
    static let sponsorBlockServerURLKey = "cc.bili.playback.sponsorBlockServerURL.v1"
    static let sponsorBlockEnabledCategoriesKey = "cc.bili.playback.sponsorBlockEnabledCategories.v1"
    static let sponsorBlockLocalChaptersEnabledKey = "cc.bili.playback.sponsorBlockLocalChaptersEnabled.v1"
    static let sponsorBlockLocalCommentsEnabledKey = "cc.bili.playback.sponsorBlockLocalCommentsEnabled.v1"
    static let sponsorBlockLocalDanmakuEnabledKey = "cc.bili.playback.sponsorBlockLocalDanmakuEnabled.v1"
    static let sponsorBlockLocalSubtitlesEnabledKey = "cc.bili.playback.sponsorBlockLocalSubtitlesEnabled.v1"
    static let pictureInPictureEnabledKey = "cc.bili.playback.pictureInPictureEnabled.v1"
    static let autoPictureInPictureOnExitEnabledKey = "cc.bili.playback.autoPictureInPictureOnExitEnabled.v1"
    static let backgroundPlaybackEnabledKey = "cc.bili.playback.backgroundPlaybackEnabled.v1"
    static let resumesPlaybackOnAppReturnEnabledKey = "cc.bili.playback.resumesPlaybackOnAppReturnEnabled.v1"
    nonisolated static let playerPerformanceOverlayEnabledKey = "cc.bili.playback.performanceOverlayEnabled.v1"
    static let videoRotationFrameReportOverlayEnabledKey = "cc.bili.playback.rotationFrameReportOverlayEnabled.v1"
    static let videoDetailNavigationLatencyDiagnosticsEnabledKey =
        "cc.bili.videoDetail.navigationLatencyDiagnosticsEnabled.v1"
    nonisolated static let playerControlEdgeScrimEnabledKey = "cc.bili.playback.controlEdgeScrimEnabled.v1"
    static let showsVideoDetailNetworkDiagnosticsButtonKey = "cc.bili.videoDetail.showsNetworkDiagnosticsButton.v1"
    static let showsVideoDetailPinnedProgressBarKey = "cc.bili.videoDetail.showsPinnedProgressBar.v1"
    static let portraitFeedControlsPinnedKey = "cc.bili.videoDetail.portraitFeedControlsPinned.v1"
    static let legacyShowsPortraitInteractionCountsKey = "cc.bili.videoDetail.showsPortraitInteractionCounts.v1"
    static let portraitFeedAutoAdvanceEnabledKey = "cc.bili.videoDetail.portraitFeedAutoAdvanceEnabled.v1"
    static let portraitFeedVerticalOnlyEnabledKey = "cc.bili.videoDetail.portraitFeedVerticalOnlyEnabled.v1"
    static let videoDetailAutoplayEnabledKey = "cc.bili.videoDetail.autoplayEnabled.v1"
    static let videoDetailLandscapeRotationAutoFullscreenEnabledKey =
        "cc.bili.videoDetail.landscapeRotationAutoFullscreenEnabled.v1"
    static let videoDetailDefaultExpandDescriptionEnabledKey = "cc.bili.videoDetail.defaultExpandDescriptionEnabled.v1"
    static let videoDetailSwipeTabSwitchEnabledKey = "cc.bili.videoDetail.swipeTabSwitchEnabled.v1"
    static let videoDetailPortraitDefaultStandardAspectEnabledKey =
        "cc.bili.videoDetail.portraitDefaultStandardAspectEnabled.v1"
    static let liveRoomPortraitDefaultStandardAspectEnabledKey = "cc.bili.live.portraitDefaultStandardAspectEnabled.v1"
    nonisolated static let videoDetailDefaultContentTabKey = "cc.bili.videoDetail.defaultContentTab.v1"
    static let videoPlaybackOrderKey = "cc.bili.playback.videoPlaybackOrder.v1"
    static let videoListenPlaybackOrderKey = "cc.bili.playback.videoListenPlaybackOrder.v1"
    static let videoListenPlaylistSortOrderKey = "cc.bili.playback.videoListenPlaylistSortOrder.v1"
    static let videoSubtitlePreferenceKey = "cc.bili.playback.videoSubtitlePreference.v1"
    static let incognitoModeEnabledKey = "cc.bili.privacy.incognitoModeEnabled.v1"
    static let guestModeEnabledKey = "cc.bili.privacy.guestModeEnabled.v1"
    static let multiAccountExperimentEnabledKey = "cc.bili.account.multiAccountExperimentEnabled.v1"
    static let dynamicCommentHitAreaVisualizationExperimentEnabledKey =
        "cc.bili.experimental.dynamicCommentHitAreaVisualization.v1"
    static let blockedHomeRecommendationUPNamesKey = "cc.bili.home.blockedUPNames.v1"
    static let blockedHomeRecommendationUPMIDsKey = "cc.bili.home.blockedUPMIDs.v1"
    static let hiddenHomeRecommendationEntriesKey = "cc.bili.home.hiddenRecommendationEntries.v1"
    static let softHiddenHomeRecommendationFiltersKey = "cc.bili.home.softHiddenFilters.v1"
    static let videoDetailActionButtonStyleKey = "cc.bili.videoDetail.actionButtonStyle.v1"
    static let showsVideoDetailActionCountsKey = "cc.bili.videoDetail.showsActionCounts.v1"
    static let showsVideoDetailTagsKey = "cc.bili.videoDetail.showsTags.v1"
    static let showsTabBarLabelsKey = "cc.bili.display.showsTabBarLabels.v1"
    static let minimizesTabBarOnScrollKey = "cc.bili.display.minimizesTabBarOnScroll.v1"
    static let duoBarAxisKey = "cc.bili.display.duoBarAxis.v1"
    static let duoOuterBarAxisKey = "cc.bili.display.duoOuterBarAxis.v1"
    static let duoInnerBarAxisKey = "cc.bili.display.duoInnerBarAxis.v1"
    static let hidesDuoVerticalRailDanmakuButtonKey = "cc.bili.display.hidesDuoVerticalRailDanmakuButton.v1"
    static let liquidGlassStylePreferenceKey = AppLiquidGlassStylePreference.storageKey
    static let remoteImageClarityPresetKey = RemoteImageClarityPreset.storageKey
    static let videoCoverBadgeShadowOpacityKey = VideoCoverBadgeShadow.storageKey
    static let videoCoverBottomScrimEnabledKey = VideoCoverBottomScrimSettings.storageKey
    static let videoCoverDurationBadgesEnabledKey = VideoCoverDurationBadgeSettings.storageKey
    static let remoteImageDiagnosticsEnabledKey = RemoteImageDiagnosticsSettings.storageKey
    static let force120HzScrollingEnabledKey = RefreshRateManager.isEnabledKey
    static let visibleRootTabsKey = "cc.bili.display.visibleRootTabs.v1"
    static let visibleHomePageOptionsKey = "cc.bili.home.visiblePageOptions.v1"
    static let defaultHomePageOptionKey = "cc.bili.home.defaultPageOption.v1"
    static let dailyPicksPerRegionCountKey = "cc.bili.dailyPicks.itemsPerRegion.v1"
    static let dailyPicksRecommendationStyleKey = "cc.bili.dailyPicks.recommendationStyle.v1"
    static let visibleDynamicFeedKindsKey = "cc.bili.display.visibleDynamicFeedKinds.v1"
    static let visibleDynamicFeedLayoutModesKey = "cc.bili.display.visibleDynamicFeedLayoutModes.v1"
    static let dynamicFeedDefaultLayoutModeKey = "cc.bili.dynamic.feedLayoutMode.v1"
    static let homeFeedLayoutKey = "cc.bili.home.feedLayout.v1"
    static let homeVideoPlaybackModeKey = "cc.bili.home.videoPlaybackMode.v1"
    static let nativePullRefreshSensitivityKey = "cc.bili.feed.pullRefreshSensitivity.v1"
    static let homeRecommendFeedSourcePreferenceKey = "cc.bili.home.recommendFeedSourcePreference.v1"
    static let portraitFeedStreamSourcePreferenceKey = "cc.bili.home.portraitFeedStreamSourcePreference.v1"
    static let showsHotSearchesKey = "cc.bili.search.showsHotSearches.v1"
    static let coldLaunchMigrationVersionKey = "cc.bili.coldLaunchMigrationVersion.v1"
    static let currentColdLaunchMigrationVersion = 1

    static let retiredExperimentKeys = [
        "cc.bili.experimental.dynamicFeedCategories.v1", "cc.bili.dynamic.videoFilterExperimentEnabled.v1",
        "cc.bili.videoDetail.nativeToolbarPickerExperimentEnabled.v1",
        "cc.bili.appearance.bottomScrollEdgeBlurExperimentEnabled.v1",
        "cc.bili.home.avatarNavigationExperimentEnabled.v1", "cc.bili.home.toolbarPickerStyle.v1",
        "cc.bili.experimental.videoDetailSponsoredBadge.v1", "cc.bili.experimental.videoDetailOwnerMenu.v1",
        "cc.bili.playback.danmakuStageTransitionExperimentEnabled.v1",
        "cc.bili.playback.metalDanmakuStageTransitionExperimentEnabled.v1",
        "cc.bili.display.mineSettingsGroupingExperimentEnabled.v1",
        "cc.bili.playback.cellularBiliTrafficCompatibilityExperimentEnabled.v1",
        "cc.bili.playback.autoOptimizationMode.v1",
        "cc.bili.playback.bilibiliResourceLoaderManifestExperimentEnabled.v1",
        "cc.bili.videoDetail.bottomHistoryBackButtonExperimentEnabled.v1",
        "cc.bili.experimental.videoDetailToolbarCommentComposer.v1",
        "cc.bili.experimental.commentSheetPrimaryAuthorName.v1",
        "cc.bili.experimental.scrollableTabHeaders.v1",
        "cc.bili.display.rootNavigationContainerExperimentEnabled.v1",
        "cc.bili.display.rootTabBarTransitionCoordinationExperimentEnabled.v1",
        "cc.bili.display.officialDestinationTabBarVisibilityExperimentEnabled.v1",
        "cc.bili.videoDetail.sharedSystemTabBarExperimentEnabled.v1",
        "cc.bili.display.singleOwnerTabBarExperimentEnabled.v1",
        "cc.bili.videoDetail.systemBottomBarExperimentEnabled.v1",
        "cc.bili.display.softPrimaryPageTopEdgeEffectExperimentEnabled.v1",
        "cc.bili.display.scrollEdgeEffectPreference.v1",
        "cc.bili.display.nativeTypographyRefinementExperimentEnabled.v1",
        "cc.bili.experimental.dynamicBodySystemStyle.v1",
        "cc.bili.experimental.dynamicFeedLargeTypography.v1",
        "cc.bili.experimental.systemTextStyle.v1",
        "cc.bili.experimental.dynamicFeedAccurateExpansion.v1",
        "cc.bili.experimental.dynamicFeedPiliPlusLineSpacing.v1",
        "cc.bili.experimental.dynamicDetailCommentSpacing.v1",
        "cc.bili.experimental.dynamicDetailHorizontalInset.v1",
        "cc.bili.experimental.videoDetailInlineActionsPlainStyle.v1",
        "cc.bili.experimental.dynamicDetailBottomInteractionBarExperimentEnabled.v1",
        "cc.bili.experimental.dynamicDetailComposer.v1",
        "cc.bili.display.richCommentComposerExperimentEnabled.v1",
        "cc.bili.experimental.dynamicDetailTelegramInputStyle.v1",
        "cc.bili.experimental.keyboardAnchoredCommentPhotoPickerExperimentEnabled.v1",
        "cc.bili.experimental.keyboardAnchoredCommentEmotePickerExperimentEnabled.v1",
        "cc.bili.experimental.scrollMinimizingTabBar.v1",
        "cc.bili.experimental.videoDetailInteractiveScrollCollapse.v1",
        "cc.bili.experimental.videoDetailInitialAspectRatio.v1",
        "cc.bili.videoDetail.segmentedPickerExperimentEnabled.v1",
        "cc.bili.videoDetail.segmentedPickerSelectionFill.v1",
        "cc.bili.experimental.videoDetailToolbarSegmentedPicker.v1",
        "cc.bili.home.navigationModeSwitcherExperimentEnabled.v1",
        "cc.bili.home.navigationToolbarScrollVisibilityExperimentEnabled.v1",
        "cc.bili.home.navigationChromeDelayedReturnExperimentEnabled.v1",
        "cc.bili.home.navigationChromeUnifiedScrollVisibilityExperimentEnabled.v1",
        "cc.bili.home.navigationModeTitleTransitionExperimentEnabled.v1",
        "cc.bili.home.feedWarmupExperimentEnabled.v1", "cc.bili.dynamic.feedWarmupExperimentEnabled.v1",
        "cc.bili.network.pathStabilizationExperimentEnabled.v1",
        "cc.bili.dynamic.detailKeepsTabBarVisibleExperimentEnabled.v1",
        "cc.bili.dynamic.nativeNavigationTitleExperimentEnabled.v1",
        "cc.bili.playback.startupRequestSchedulingExperimentEnabled.v1",
        "cc.bili.live.videoDetailLayoutExperimentEnabled.v1",
        "cc.bili.live.piliPodLayoutExperimentEnabled.v1",
        "cc.bili.live.parallelStartupExperimentEnabled.v1",
        "cc.bili.live.adaptiveCDNStartupExperimentEnabled.v1",
        "cc.bili.live.slowStartupRouteSwitchExperimentEnabled.v1",
        "cc.bili.live.hlsFastStartExperimentEnabled.v1",
        "cc.bili.live.danmakuRenderBatchingExperimentEnabled.v1",
        "cc.bili.live.rotationSurfaceAlignmentExperimentEnabled.v1",
        "cc.bili.display.mineSingleStackNavigationExperimentEnabled.v1",
        "cc.bili.experimental.mineSettingsSearch.v1",
        "cc.bili.display.fixedVideoTitleTypographyExperimentEnabled.v1",
        "cc.bili.display.unifiedAppTypographyExperimentEnabled.v1",
        "cc.bili.display.highQualityImageViewerExperimentEnabled.v1",
        "cc.bili.display.imageViewerGestureUpgradeExperimentEnabled.v1",
        "cc.bili.account.messageCenterExperimentEnabled.v1",
        "cc.bili.display.telegramTopEdgeBlurExperimentEnabled.v1",
        "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v1",
        "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v2",
        "cc.bili.videoDetail.directUIKitSurfaceExperimentEnabled.v1",
        "cc.bili.live.simpleLiveRoomLayoutExperimentEnabled.v1",
        "cc.bili.playback.videoListenModeExperimentEnabled.v1",
        "cc.bili.playback.officialListenerPlaylistExperimentEnabled.v1",
        "cc.bili.videoDetail.moreControlsSwiftUISheetExperimentEnabled.v1",
        "cc.bili.playback.nativePlayerProgressSliderExperimentEnabled.v1",
        "cc.bili.playback.iosNativePlaybackControlsExperimentEnabled.v1",
        NativePlaybackControlsExperiment.storageKey,
        NativePlaybackControlsExperiment.primaryDefaultMigrationKey,
        NativePlaybackControlsExperiment.overlayModeStorageKey,
        NativePlaybackControlsExperiment.customOverlayDefaultMigrationKey,
        NativePlaybackControlsExperiment.speedsStorageKey,
        NativePlaybackControlsExperiment.showsPlaybackControlsStorageKey,
        NativePlaybackControlsExperiment.allowsPictureInPicturePlaybackStorageKey,
        "cc.bili.playback.metalDanmakuRendererExperimentEnabled.v1",
        "cc.bili.playback.danmakuSynchronizedLayerRenderer.v1",
        "cc.bili.display.unifiedVideoCoverBorderExperimentEnabled.v1",
        "cc.bili.display.thumbnailLongPressPreviewExperimentEnabled.v1",
        "cc.bili.display.fastScrollImageLoadSuppressionExperimentEnabled.v1",
        "cc.bili.display.remoteImageCDNFailoverExperimentEnabled.v1",
        "cc.bili.home.nativePullRefreshIndicatorExperimentEnabled.v1",
        "cc.bili.videoDetail.rotationOptimizationExperimentEnabled.v1",
        "cc.bili.playback.diagnosticsBackgroundProcessingExperimentEnabled.v1",
        "cc.bili.playback.avPlayerStartupPathOptimizationExperimentEnabled.v1",
        "cc.bili.playback.piliPlusStylePlayURLSelectionExperimentEnabled.v1",
        "cc.bili.resourceLoading.experimentEnabled.v1",
        "cc.bili.resourceLoading.firstScreenPriorityExperimentEnabled.v1",
        "cc.bili.resourceLoading.visibleImagePriorityExperimentEnabled.v1",
        "cc.bili.resourceLoading.readRequestCoalescingExperimentEnabled.v1",
        "cc.bili.resourceLoading.dynamicDiskSnapshotExperimentEnabled.v1",
        "cc.bili.playback.immediatePlayerCreationExperimentEnabled.v1",
        "cc.bili.videoDetail.transitionStabilityExperimentEnabled.v1",
        "cc.bili.videoDetail.backgroundRenderFreezeExperimentEnabled.v1",
        "cc.bili.videoDetail.deferredSecondaryContentExperimentEnabled.v1",
        "cc.bili.videoDetail.fastNavigationExperimentEnabled.v1",
        "cc.bili.videoDetail.shortNavigationTransitionExperimentEnabled.v1",
        "cc.bili.dynamic.commentReadingExperimentEnabled.v1",
        "cc.bili.dynamic.commentSortPreference.v1",
        "cc.bili.dynamic.commentPublishExperimentEnabled.v1",
        "cc.bili.dynamic.commentReplyPublishExperimentEnabled.v1",
        "cc.bili.dynamic.realLikeExperimentEnabled.v1",
        "cc.bili.comment.likeExperimentEnabled.v1",
        "cc.bili.dynamic.imageTextDetailExperimentEnabled.v1",
        "cc.bili.home.navigationBarScrollVisibilityExperimentEnabled.v2",
        "cc.bili.home.navigationTitleHideDistanceExperimentEnabled.v1",
        "cc.bili.home.navigationTitleHideDistance.v1",
        "cc.bili.search.tabExpansionExperimentEnabled.v1",
        "cc.bili.playback.relatedEarlyPlayURLPrefetchExperimentEnabled.v1",
        "cc.bili.playback.relatedStartupPackageWarmupExperimentEnabled.v1",
        "cc.bili.home.nativePullRefreshEnabled.v1",
        "cc.bili.home.refreshTriggerDistance.v1",
        "cc.bili.pullRefresh.unifiedDetailStyleExperimentEnabled.v1",
        "cc.bili.videoDetail.fixedBottomBarExperimentEnabled.v1",
        "cc.bili.experimental.personalSpaceEnhancement.v1",
        "cc.bili.dynamic.pgcCardExperimentEnabled.v1",
        "cc.bili.videoDetail.compactPageSelectorExperimentEnabled.v1",
        "cc.bili.experimental.aiSubtitle.v1",
        "cc.bili.playback.iconOnlyControlsExperimentEnabled.v1",
        "cc.bili.playback.fullscreenStatusExperimentEnabled.v1",
        "cc.bili.dailyPicks.reminderEnabled.v1",
        "cc.bili.dailyPicks.reminderHour.v1",
        "cc.bili.dailyPicks.reminderMinute.v1",
        "cc.bili.resourceLoading.resumePacketWarmupExperimentEnabled.v1",
        "cc.bili.playback.playableFallbackDeadlineExperimentEnabled.v1",
        CommentInteractionSettings.limitsSheetMaxHeightKey,
    ]

    static let defaultShowsVideoDetailActionCounts = true
    static let defaultShowsVideoDetailTags = true
    static let defaultShowsTabBarLabels = false
    static let supportedBlockedCommentAtLimits = [0, 1, 2, 3, 5, 10]
    static let defaultCommentBodyCollapseLineLimit = 6
    static let supportedCommentCollapseLineLimits = [0, 3, 4, 6, 8, 12]
    static let defaultCommentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.defaultThreshold
    static let supportedCommentInlineReplyExpandThresholds = CommentInlineReplyExpandPolicy.supportedThresholds
    nonisolated static let defaultCommentReplySheetViewMode: CommentReplySheetViewMode = .tree
    static let supportedPlaybackRates = [0.75, 1.0, 1.25, 1.5, 2.0]
    nonisolated static let defaultPreferredVideoQuality = 112
    nonisolated static let defaultCellularPreferredVideoQuality = 64
    nonisolated static let defaultPreferredLiveQuality = LiveStreamQuality.defaultPreferredQN
    nonisolated static let defaultCellularPreferredLiveQuality = LiveStreamQuality.defaultCellularPreferredQN
    nonisolated static let defaultAppTintColorHex = AppThemeTintColor.defaultHex
    nonisolated static let defaultPlaybackStreamSourcePreference: PlaybackStreamSourcePreference = .app
    nonisolated static let defaultHomeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference = .app
    nonisolated static let defaultPortraitFeedStreamSourcePreference: PortraitFeedStreamSourcePreference = .story
    nonisolated static let defaultDynamicFeedLayoutMode: DynamicFeedLayoutMode = .uniformGrid
    nonisolated static let defaultHomeFeedLayout: HomeFeedLayout = .doubleColumn
    nonisolated static let defaultHomeVideoPlaybackMode: HomeVideoPlaybackMode = .automatic
    nonisolated static let defaultNativePullRefreshSensitivity: NativePullRefreshSensitivity = .defaultValue
    nonisolated static let defaultPortraitFeedControlsPinned = true
    nonisolated static let defaultPortraitFeedAutoAdvanceEnabled = false
    nonisolated static let defaultPortraitFeedVerticalOnlyEnabled = false
    nonisolated static let defaultSponsorBlockEnabled = true
    nonisolated static let defaultVideoDetailLandscapeRotationAutoFullscreenEnabled = true
    nonisolated static let defaultVideoDetailDefaultExpandDescriptionEnabled = false
    nonisolated static let defaultVideoDetailSwipeTabSwitchEnabled = true
    nonisolated static let defaultVideoDetailPortraitDefaultStandardAspectEnabled = true
    nonisolated static let defaultLiveRoomPortraitDefaultStandardAspectEnabled = true
    nonisolated static let defaultVideoDetailDefaultContentTab: VideoDetailContentTab = .detail
    nonisolated static let defaultPlaybackHistorySyncThresholdSeconds = 5
    nonisolated static let supportedPlaybackHistorySyncThresholdSeconds = [5, 10, 30]
    nonisolated static let supportedVideoQualities = BiliVideoQuality.supportedQualities
    nonisolated static let supportedLiveQualities = LiveStreamQuality.supportedQualities
    nonisolated static let playbackCDNProbeRefreshIntervalRange: ClosedRange<Int> = 15...1440
    nonisolated static let defaultPlaybackCDNProbeRefreshIntervalMinutes = 1440
    nonisolated static let supportedRecommendMinimumDurations = [0, 30, 60, 90, 120]
    nonisolated static let supportedRecommendMinimumViews = [0, 50, 100, 500, 1000]
    nonisolated static let supportedRecommendMinimumLikeRatios = [0, 1, 2, 3, 4]
    static let maxStoredPlaybackProgressCount = 240
    static let maxStoredPGCIdentityCount = 400
}
