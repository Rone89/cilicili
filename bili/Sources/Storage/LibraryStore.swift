import Combine
import Foundation
import SwiftUI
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
    private static let queue = DispatchQueue(label: "cc.bili.playback-progress", qos: .utility)
    private let defaults: UserDefaults
    private let key: String
    private let encode: @Sendable ([String: StoredPlaybackProgress]) throws -> Data
    init(
        defaults: UserDefaults, key: String,
        encode: @escaping @Sendable ([String: StoredPlaybackProgress]) throws -> Data = {
            try JSONEncoder.bili.encode($0)
        }
    ) {
        self.defaults = defaults
        self.key = key
        self.encode = encode
    }
    func save(_ progress: [String: StoredPlaybackProgress]) {
        Self.queue.async { [self] in
            guard !progress.isEmpty else {
                defaults.removeObject(forKey: key)
                return
            }
            if let data = try? encode(progress) { defaults.set(data, forKey: key) }
        }
    }
    func waitForPendingOperations() async {
        await withCheckedContinuation { continuation in Self.queue.async { continuation.resume() } }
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

@MainActor final class LibraryStore: ObservableObject {
    @Published private(set) var appearanceMode: AppAppearanceMode = .system
    @Published private(set) var appIconStyle: AppIconStyle = .defaultStyle
    @Published private(set) var appTintColorHex: String = defaultAppTintColorHex
    @Published private(set) var followsSystemFontSize = true
    @Published private(set) var manualFontSize: AppManualFontSize = .defaultValue
    @Published private(set) var defaultPlaybackRate = 1.0
    @Published private(set) var playbackHistorySyncThresholdSeconds = defaultPlaybackHistorySyncThresholdSeconds
    nonisolated struct ThreadSafeRequestSettings: Sendable {
        var preferredVideoQuality: Int? = LibraryStore.defaultPreferredVideoQuality
        var cellularPreferredVideoQuality: Int? = LibraryStore.defaultCellularPreferredVideoQuality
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
    private let threadSafeRequestSettingsLock = OSAllocatedUnfairLock(initialState: ThreadSafeRequestSettings())
    nonisolated func threadSafeRequestSettings() -> ThreadSafeRequestSettings {
        threadSafeRequestSettingsLock.withLock { $0 }
    }
    private func syncThreadSafeRequestSettings() {
        let next = ThreadSafeRequestSettings(
            preferredVideoQuality: preferredVideoQuality,
            cellularPreferredVideoQuality: cellularPreferredVideoQuality,
            preferredLiveQuality: preferredLiveQuality,
            cellularPreferredLiveQuality: cellularPreferredLiveQuality,
            playbackStreamSourcePreference: playbackStreamSourcePreference,
            homeRecommendFeedSourcePreference: homeRecommendFeedSourcePreference,
            guestModeEnabled: guestModeEnabled, multiAccountEnabled: multiAccountEnabled,
            playbackPlayableFallbackDeadlineExperimentEnabled: playbackPlayableFallbackDeadlineExperimentEnabled)
        threadSafeRequestSettingsLock.withLock { $0 = next }
    }
    @Published private(set) var preferredVideoQuality: Int? = defaultPreferredVideoQuality {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var cellularPreferredVideoQuality: Int? = defaultCellularPreferredVideoQuality {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var preferredLiveQuality: Int? = defaultPreferredLiveQuality {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var cellularPreferredLiveQuality: Int? = defaultCellularPreferredLiveQuality {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var playbackStreamSourcePreference: PlaybackStreamSourcePreference =
        defaultPlaybackStreamSourcePreference
    {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var videoCodecPreference: VideoCodecPreference
    @Published private(set) var forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.defaultValue
    @Published private(set) var playerThreeZoneVerticalGestureEnabled = false
    @Published private(set) var playerPinchFullscreenGestureEnabled = false
    @Published private(set) var playbackCDNPreference: PlaybackCDNPreference = .automatic
    @Published private(set) var playbackCustomCDNHost: String?
    @Published private(set) var playbackCDNProbeRefreshPolicy: PlaybackCDNProbeRefreshPolicy = .interval
    @Published private(set) var playbackCDNProbeRefreshIntervalMinutes = defaultPlaybackCDNProbeRefreshIntervalMinutes
    @Published private(set) var playbackNetworkAddressFamilyPreference: PlaybackNetworkAddressFamilyPreference =
        .automatic
    @Published private(set) var prefersBackupAudioURL = false
    @Published private(set) var playbackCDNProbeSnapshot: PlaybackCDNProbeSnapshot?
    @Published private(set) var blocksAdDynamics = true
    @Published private(set) var blocksGoodsDynamics = true
    @Published private(set) var blocksGoodsComments = true
    @Published private(set) var blocksPinnedLotteryComments = false
    @Published private(set) var blocksAtOnlyComments = false
    @Published private(set) var blockedCommentAtLimit = 0
    @Published private(set) var blockedCommentKeywords: [String] = []
    @Published private(set) var blockedCommentAuthorMIDs: Set<Int64> = []
    @Published private(set) var defaultCommentSort: CommentSort = .hot
    @Published private(set) var defaultCommentReplySort: CommentSort = .hot
    @Published private(set) var commentBodyCollapseLineLimit = defaultCommentBodyCollapseLineLimit
    @Published private(set) var commentInlineReplyExpandThreshold = defaultCommentInlineReplyExpandThreshold
    @Published private(set) var defaultCommentReplySheetViewMode: CommentReplySheetViewMode =
        defaultCommentReplySheetViewMode
    @Published private(set) var blocksChargingVideos = false
    @Published private(set) var blockedDynamicKeywords: [String] = []
    @Published private(set) var recommendMinimumDurationSeconds = 0
    @Published private(set) var recommendMinimumViewCount = 0
    @Published private(set) var recommendMinimumLikeRatioPercent = 0
    @Published private(set) var blockedRecommendKeywords: [String] = []
    @Published private(set) var appliesRecommendFiltersToRelatedVideos = false
    @Published private(set) var danmakuEnabled = true
    @Published private(set) var danmakuSettings: DanmakuSettings = .default
    @Published private(set) var danmakuSendStyle: DanmakuSendStylePreference = .default
    @Published private(set) var sponsorBlockEnabled = defaultSponsorBlockEnabled
    @Published private(set) var sponsorBlockDataSourceMode: SponsorBlockDataSourceMode = .hybrid
    @Published private(set) var sponsorBlockServerURL = ""
    @Published private(set) var sponsorBlockEnabledCategories: Set<SponsorBlockCategory> =
        SponsorBlockCategory.defaultEnabledCategories
    @Published private(set) var sponsorBlockLocalChaptersEnabled = true
    @Published private(set) var sponsorBlockLocalCommentsEnabled = true
    @Published private(set) var sponsorBlockLocalDanmakuEnabled = true
    @Published private(set) var sponsorBlockLocalSubtitlesEnabled = true
    @Published private(set) var pictureInPictureEnabled = false
    @Published private(set) var autoPictureInPictureOnExitEnabled = false
    @Published private(set) var backgroundPlaybackEnabled = false
    @Published private(set) var playerPerformanceOverlayEnabled = false
    @Published private(set) var resourceLoadingResumePacketWarmupEnabled = true
    @Published private(set) var playbackPlayableFallbackDeadlineExperimentEnabled =
        PlayableFallbackDeadlineExperiment.defaultIsEnabled
    {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var videoRotationFrameReportOverlayEnabled = false
    @Published private(set) var videoDetailNavigationLatencyDiagnosticsEnabled = false
    @Published private(set) var playerControlEdgeScrimEnabled = true
    @Published private(set) var showsVideoDetailNetworkDiagnosticsButton = false
    @Published private(set) var showsVideoDetailPinnedProgressBar = false
    @Published private(set) var portraitFeedControlsPinned = defaultPortraitFeedControlsPinned
    @Published private(set) var portraitFeedAutoAdvanceEnabled = defaultPortraitFeedAutoAdvanceEnabled
    @Published private(set) var portraitFeedVerticalOnlyEnabled = defaultPortraitFeedVerticalOnlyEnabled
    @Published private(set) var videoDetailAutoplayEnabled = true
    @Published private(set) var videoDetailLandscapeRotationAutoFullscreenEnabled =
        defaultVideoDetailLandscapeRotationAutoFullscreenEnabled
    @Published private(set) var videoDetailDefaultExpandDescriptionEnabled =
        defaultVideoDetailDefaultExpandDescriptionEnabled
    @Published private(set) var videoDetailSwipeTabSwitchEnabled = defaultVideoDetailSwipeTabSwitchEnabled
    @Published private(set) var videoDetailPortraitDefaultStandardAspectEnabled =
        defaultVideoDetailPortraitDefaultStandardAspectEnabled
    @Published private(set) var liveRoomPortraitDefaultStandardAspectEnabled =
        defaultLiveRoomPortraitDefaultStandardAspectEnabled
    @Published private(set) var videoDetailDefaultContentTab: VideoDetailContentTab =
        defaultVideoDetailDefaultContentTab
    @Published private(set) var videoPlaybackOrder: VideoPlaybackOrder = .pause
    @Published private(set) var videoListenPlaybackOrder: VideoListenPlaybackOrder = .sequential
    @Published private(set) var videoListenPlaylistSortOrder: VideoListenPlaylistSortOrder = .normal
    @Published private(set) var videoSubtitlePreference: VideoSubtitlePreference = .off
    @Published private(set) var incognitoModeEnabled = false
    @Published private(set) var guestModeEnabled = false { didSet { syncThreadSafeRequestSettings() } }
    @Published private(set) var multiAccountEnabled = true { didSet { syncThreadSafeRequestSettings() } }
    @available(*, deprecated, message: "Use multiAccountEnabled") var multiAccountExperimentEnabled: Bool { multiAccountEnabled }
    @Published private(set) var blockedHomeRecommendationUPMIDs: Set<Int64> = []
    @Published private(set) var blockedHomeRecommendationUPNames: [String: String] = [:]
    @Published private(set) var accountLibraryChangeRevision = 0
    @Published private(set) var accountFavoriteChangeRevision = 0
    @Published private(set) var accountWatchLaterChangeRevision = 0
    @Published private(set) var dynamicCommentHitAreaVisualizationExperimentEnabled = false
    static let defaultShowsVideoDetailActionCounts = true
    static let defaultShowsTabBarLabels = false
    @Published private(set) var videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain
    @Published private(set) var showsVideoDetailActionCounts: Bool = defaultShowsVideoDetailActionCounts
    @Published private(set) var showsTabBarLabels: Bool = defaultShowsTabBarLabels
    @Published private(set) var bottomScrollEdgeBlurEnabled: Bool = BottomScrollEdgeBlurPolicy.defaultIsEnabled
    @Published private(set) var minimizesTabBarOnScroll = true
    @Published private(set) var duoBarAxis: DuoBarAxisPreference = .horizontal
    @Published private(set) var hidesDuoVerticalRailDanmakuButton = false
    var duoOuterBarAxis: DuoBarAxisPreference { duoBarAxis }
    var duoInnerBarAxis: DuoBarAxisPreference { duoBarAxis }
    @Published private(set) var liquidGlassStylePreference = AppLiquidGlassStylePreference(storedRawValue: nil)
    @Published private(set) var remoteImageClarityPreset: RemoteImageClarityPreset = .defaultValue
    @Published private(set) var videoCoverBadgeShadowOpacity = VideoCoverBadgeShadow.defaultOpacity
    @Published private(set) var videoCoverBottomScrimEnabled = VideoCoverBottomScrimSettings.defaultIsEnabled
    @Published private(set) var showsVideoCoverDurationBadges = VideoCoverDurationBadgeSettings.defaultIsEnabled
    @Published private(set) var showsVideoCoverStats = false
    @Published private(set) var videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    @Published private(set) var padGridColumnDensity: PadGridColumnDensity = .defaultValue
    @Published private(set) var remoteImageDiagnosticsEnabled = RemoteImageDiagnosticsSettings.defaultIsEnabled
    @Published private(set) var force120HzScrollingEnabled = false
    @Published private(set) var visibleRootTabs: [AppTab] = AppTab.defaultVisibleTabs
    @Published private(set) var visibleHomePageOptions: [HomePageOption] = HomePageOption.defaultOrder
    @Published private(set) var defaultHomePageOption: HomePageOption = HomePageOption.defaultDefaultPage
    @Published private(set) var dailyPicksPerRegionCount: Int = DailyPicksScoringConfiguration.defaultItemsPerRegion
    @Published private(set) var dailyPicksRecommendationStyle: DailyPicksRecommendationStyle = .balanced
    @Published private(set) var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    @Published private(set) var visibleDynamicFeedLayoutModes: [DynamicFeedLayoutMode] =
        DynamicFeedLayoutMode.defaultOrder
    @Published private(set) var dynamicFeedDefaultLayoutMode: DynamicFeedLayoutMode = defaultDynamicFeedLayoutMode
    @Published private(set) var dynamicFeedLayoutMode: DynamicFeedLayoutMode = defaultDynamicFeedLayoutMode
    @Published private(set) var homeFeedLayout: HomeFeedLayout = defaultHomeFeedLayout
    @Published private(set) var homeVideoPlaybackMode: HomeVideoPlaybackMode = defaultHomeVideoPlaybackMode
    @Published private(set) var homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference =
        defaultHomeRecommendFeedSourcePreference
    {
        didSet { syncThreadSafeRequestSettings() }
    }
    @Published private(set) var portraitFeedStreamSourcePreference: PortraitFeedStreamSourcePreference =
        defaultPortraitFeedStreamSourcePreference
    @Published private(set) var showsHotSearches = true
    private struct WatchLaterMembershipCache {
        let accountMID: Int?
        let credentialVersion: Int
        let cookieHeader: String
        var aids: Set<Int>
        var bvidsByAID: [Int: String]
        var aidlessBVIDs: Set<String>
    }
    private var watchLaterMembershipCache: WatchLaterMembershipCache?
    private let userDefaults: UserDefaults
    let playbackProgressStorage: PlaybackProgressStorage
    private static let appearanceModeKey = "cc.bili.appearance.mode.v1"
    private static let appIconStyleKey = "cc.bili.appearance.appIconStyle.v1"
    private static let legacyAppIconPreferenceKey = "cc.bili.appearance.appIconPreference.v1"
    private static let appTintColorHexKey = "cc.bili.appearance.tintColorHex.v1"
    private static let followsSystemFontSizeKey = "cc.bili.appearance.followsSystemFontSize.v1"
    private static let manualFontSizeKey = "cc.bili.appearance.manualFontSize.v1"
    private static let appTintColorDefaultMigrationKey = "cc.bili.appearance.tintColorDefaultPinkMigration.v1"
    private static let appTintColorDefaultToneMigrationKey = "cc.bili.appearance.tintColorDefaultToneMigration.v2"
    private static let appTintColorPreviousDefaultMigrationKey = "cc.bili.appearance.tintColorPreviousDefaultMigration.v3"
    private static let defaultPlaybackRateKey = "cc.bili.playback.defaultPlaybackRate.v1"
    private static let playbackHistorySyncThresholdSecondsKey = "cc.bili.playback.historySyncThresholdSeconds.v1"
    private static let preferredVideoQualityKey = "cc.bili.playback.preferredVideoQuality.v1"
    private static let cellularPreferredVideoQualityKey = "cc.bili.playback.cellularPreferredVideoQuality.v1"
    private static let preferredLiveQualityKey = "cc.bili.playback.preferredLiveQuality.v1"
    private static let cellularPreferredLiveQualityKey = "cc.bili.playback.cellularPreferredLiveQuality.v1"
    private static let playbackStreamSourcePreferenceKey = "cc.bili.playback.streamSourcePreference.v1"
    private static let videoCodecPreferenceKey = VideoCodecPreference.storageKey
    private static let forceHardwareDecodeKey = PlaybackHardwareDecodePolicy.storageKey
    private static let playerThreeZoneVerticalGestureKey = "cc.bili.playback.threeZoneVerticalGesture.v1"
    private static let playerPinchFullscreenGestureKey = "cc.bili.player.pinchFullscreenGesture.v1"
    private static let playbackCDNPreferenceKey = "cc.bili.playback.cdnPreference.v1"
    private static let playbackCustomCDNHostKey = PlaybackCDNPreference.customHostStorageKey
    private static let playbackCDNProbeRefreshPolicyKey = "cc.bili.playback.cdnProbeRefreshPolicy.v1"
    private static let playbackCDNProbeRefreshIntervalMinutesKey = "cc.bili.playback.cdnProbeRefreshIntervalMinutes.v1"
    private static let playbackNetworkAddressFamilyPreferenceKey = "cc.bili.playback.networkAddressFamilyPreference.v1"
    private static let prefersBackupAudioURLKey = PlaybackAudioURLPolicy.storageKey
    private static let playbackCDNProbeSnapshotKey = "cc.bili.playback.cdnProbeSnapshot.v1"
    private static let playbackCDNProbeSnapshotsByContextKey = "cc.bili.playback.cdnProbeSnapshotsByContext.v1"
    private static let playbackProgressByBVIDKey = "cc.bili.playback.progressByBVID.v1"
    private static let pgcIdentityByBVIDKey = "cc.bili.playback.pgcIdentityByBVID.v1"
    private static let blocksAdDynamicsKey = "cc.bili.content.blocksAdDynamics.v1"
    private static let blocksGoodsDynamicsKey = "cc.bili.content.blocksGoodsDynamics.v1"
    private static let blocksGoodsCommentsKey = "cc.bili.content.blocksGoodsComments.v1"
    private static let blocksPinnedLotteryCommentsKey = "cc.bili.content.blocksPinnedLotteryComments.v1"
    private static let blocksAtOnlyCommentsKey = "cc.bili.content.blocksAtOnlyComments.v1"
    private static let blockedCommentAtLimitKey = "cc.bili.content.blockedCommentAtLimit.v1"
    private static let blockedCommentKeywordsKey = "cc.bili.content.blockedCommentKeywords.v1"
    private static let blockedCommentAuthorMIDsKey = "cc.bili.content.blockedCommentAuthorMIDs.v1"
    private static let defaultCommentSortKey = "cc.bili.comments.defaultSort.v1"
    private static let defaultCommentReplySortKey = "cc.bili.comments.defaultReplySort.v1"
    private static let commentBodyCollapseLineLimitKey = "cc.bili.comments.bodyCollapseLineLimit.v1"
    private static let commentInlineReplyExpandThresholdKey = "cc.bili.comments.inlineReplyExpandThreshold.v1"
    private static let defaultCommentReplySheetViewModeKey = "cc.bili.comments.replySheetDefaultViewMode.v1"
    private static let blocksChargingVideosKey = "cc.bili.content.blocksChargingVideos.v1"
    private static let blockedDynamicKeywordsKey = "cc.bili.content.blockedDynamicKeywords.v1"
    private static let recommendMinimumDurationSecondsKey = "cc.bili.content.recommendMinimumDurationSeconds.v1"
    private static let recommendMinimumViewCountKey = "cc.bili.content.recommendMinimumViewCount.v1"
    private static let recommendMinimumLikeRatioPercentKey = "cc.bili.content.recommendMinimumLikeRatioPercent.v1"
    private static let blockedRecommendKeywordsKey = "cc.bili.content.blockedRecommendKeywords.v1"
    private static let appliesRecommendFiltersToRelatedVideosKey = "cc.bili.content.appliesRecommendFiltersToRelatedVideos.v1"
    private static let danmakuEnabledKey = "cc.bili.playback.danmakuEnabled.v1"
    private static let danmakuSettingsKey = "cc.bili.playback.danmakuSettings.v1"
    private static let danmakuSendStyleKey = "cc.bili.playback.danmakuSendStyle.v1"
    private static let sponsorBlockEnabledKey = "cc.bili.playback.sponsorBlockEnabled.v1"
    private static let sponsorBlockDataSourceModeKey = "cc.bili.playback.sponsorBlockDataSourceMode.v1"
    private static let sponsorBlockServerURLKey = "cc.bili.playback.sponsorBlockServerURL.v1"
    private static let sponsorBlockEnabledCategoriesKey = "cc.bili.playback.sponsorBlockEnabledCategories.v1"
    private static let sponsorBlockLocalChaptersEnabledKey = "cc.bili.playback.sponsorBlockLocalChaptersEnabled.v1"
    private static let sponsorBlockLocalCommentsEnabledKey = "cc.bili.playback.sponsorBlockLocalCommentsEnabled.v1"
    private static let sponsorBlockLocalDanmakuEnabledKey = "cc.bili.playback.sponsorBlockLocalDanmakuEnabled.v1"
    private static let sponsorBlockLocalSubtitlesEnabledKey = "cc.bili.playback.sponsorBlockLocalSubtitlesEnabled.v1"
    private static let pictureInPictureEnabledKey = "cc.bili.playback.pictureInPictureEnabled.v1"
    private static let autoPictureInPictureOnExitEnabledKey = "cc.bili.playback.autoPictureInPictureOnExitEnabled.v1"
    private static let backgroundPlaybackEnabledKey = "cc.bili.playback.backgroundPlaybackEnabled.v1"
    nonisolated static let playerPerformanceOverlayEnabledKey = "cc.bili.playback.performanceOverlayEnabled.v1"
    private static let resourceLoadingResumePacketWarmupEnabledKey =
        ResourceLoadingExperiment.Feature.resumePacketWarmup.storageKey
    private static let playbackPlayableFallbackDeadlineExperimentEnabledKey =
        PlayableFallbackDeadlineExperiment.storageKey
    private static let videoRotationFrameReportOverlayEnabledKey = "cc.bili.playback.rotationFrameReportOverlayEnabled.v1"
    private static let videoDetailNavigationLatencyDiagnosticsEnabledKey = "cc.bili.videoDetail.navigationLatencyDiagnosticsEnabled.v1"
    nonisolated static let playerControlEdgeScrimEnabledKey = "cc.bili.playback.controlEdgeScrimEnabled.v1"
    private static let showsVideoDetailNetworkDiagnosticsButtonKey = "cc.bili.videoDetail.showsNetworkDiagnosticsButton.v1"
    private static let showsVideoDetailPinnedProgressBarKey = "cc.bili.videoDetail.showsPinnedProgressBar.v1"
    private static let portraitFeedControlsPinnedKey = "cc.bili.videoDetail.portraitFeedControlsPinned.v1"
    private static let legacyShowsPortraitInteractionCountsKey = "cc.bili.videoDetail.showsPortraitInteractionCounts.v1"
    private static let portraitFeedAutoAdvanceEnabledKey = "cc.bili.videoDetail.portraitFeedAutoAdvanceEnabled.v1"
    private static let portraitFeedVerticalOnlyEnabledKey = "cc.bili.videoDetail.portraitFeedVerticalOnlyEnabled.v1"
    private static let videoDetailAutoplayEnabledKey = "cc.bili.videoDetail.autoplayEnabled.v1"
    private static let videoDetailLandscapeRotationAutoFullscreenEnabledKey = "cc.bili.videoDetail.landscapeRotationAutoFullscreenEnabled.v1"
    private static let videoDetailDefaultExpandDescriptionEnabledKey = "cc.bili.videoDetail.defaultExpandDescriptionEnabled.v1"
    private static let videoDetailSwipeTabSwitchEnabledKey = "cc.bili.videoDetail.swipeTabSwitchEnabled.v1"
    private static let videoDetailPortraitDefaultStandardAspectEnabledKey =
        "cc.bili.videoDetail.portraitDefaultStandardAspectEnabled.v1"
    private static let liveRoomPortraitDefaultStandardAspectEnabledKey =
        "cc.bili.live.portraitDefaultStandardAspectEnabled.v1"
    private nonisolated static let videoDetailDefaultContentTabKey = "cc.bili.videoDetail.defaultContentTab.v1"
    private static let videoPlaybackOrderKey = "cc.bili.playback.videoPlaybackOrder.v1"
    private static let videoListenPlaybackOrderKey = "cc.bili.playback.videoListenPlaybackOrder.v1"
    private static let videoListenPlaylistSortOrderKey = "cc.bili.playback.videoListenPlaylistSortOrder.v1"
    private static let videoSubtitlePreferenceKey = "cc.bili.playback.videoSubtitlePreference.v1"
    private static let incognitoModeEnabledKey = "cc.bili.privacy.incognitoModeEnabled.v1"
    private static let guestModeEnabledKey = "cc.bili.privacy.guestModeEnabled.v1"
    private static let multiAccountExperimentEnabledKey = "cc.bili.account.multiAccountExperimentEnabled.v1"
    private static let dynamicCommentHitAreaVisualizationExperimentEnabledKey = "cc.bili.experimental.dynamicCommentHitAreaVisualization.v1"
    private static let blockedHomeRecommendationUPNamesKey = "cc.bili.home.blockedUPNames.v1"
    private static let blockedHomeRecommendationUPMIDsKey = "cc.bili.home.blockedUPMIDs.v1"
    private static let videoDetailActionButtonStyleKey = "cc.bili.videoDetail.actionButtonStyle.v1"
    private static let showsVideoDetailActionCountsKey = "cc.bili.videoDetail.showsActionCounts.v1"
    private static let showsTabBarLabelsKey = "cc.bili.display.showsTabBarLabels.v1"
    private static let minimizesTabBarOnScrollKey = "cc.bili.display.minimizesTabBarOnScroll.v1"
    static let duoBarAxisKey = "cc.bili.display.duoBarAxis.v1"
    static let duoOuterBarAxisKey = "cc.bili.display.duoOuterBarAxis.v1"
    static let duoInnerBarAxisKey = "cc.bili.display.duoInnerBarAxis.v1"
    static let hidesDuoVerticalRailDanmakuButtonKey = "cc.bili.display.hidesDuoVerticalRailDanmakuButton.v1"
    private static let liquidGlassStylePreferenceKey = AppLiquidGlassStylePreference.storageKey
    private static let remoteImageClarityPresetKey = RemoteImageClarityPreset.storageKey
    private static let videoCoverBadgeShadowOpacityKey = VideoCoverBadgeShadow.storageKey
    private static let videoCoverBottomScrimEnabledKey = VideoCoverBottomScrimSettings.storageKey
    private static let videoCoverDurationBadgesEnabledKey = VideoCoverDurationBadgeSettings.storageKey
    private static let remoteImageDiagnosticsEnabledKey = RemoteImageDiagnosticsSettings.storageKey
    private static let force120HzScrollingEnabledKey = RefreshRateManager.isEnabledKey
    private static let visibleRootTabsKey = "cc.bili.display.visibleRootTabs.v1"
    private static let visibleHomePageOptionsKey = "cc.bili.home.visiblePageOptions.v1"
    private static let defaultHomePageOptionKey = "cc.bili.home.defaultPageOption.v1"
    private static let dailyPicksPerRegionCountKey = "cc.bili.dailyPicks.itemsPerRegion.v1"
    private static let dailyPicksRecommendationStyleKey = "cc.bili.dailyPicks.recommendationStyle.v1"
    private static let visibleDynamicFeedKindsKey = "cc.bili.display.visibleDynamicFeedKinds.v1"
    private static let visibleDynamicFeedLayoutModesKey = "cc.bili.display.visibleDynamicFeedLayoutModes.v1"
    private static let dynamicFeedDefaultLayoutModeKey = "cc.bili.dynamic.feedLayoutMode.v1"
    private static let homeFeedLayoutKey = "cc.bili.home.feedLayout.v1"
    private static let homeVideoPlaybackModeKey = "cc.bili.home.videoPlaybackMode.v1"
    private static let homeRecommendFeedSourcePreferenceKey = "cc.bili.home.recommendFeedSourcePreference.v1"
    private static let portraitFeedStreamSourcePreferenceKey = "cc.bili.home.portraitFeedStreamSourcePreference.v1"
    private static let showsHotSearchesKey = "cc.bili.search.showsHotSearches.v1"
    private static let retiredExperimentKeys = [
        "cc.bili.experimental.dynamicFeedCategories.v1", "cc.bili.dynamic.videoFilterExperimentEnabled.v1",
        "cc.bili.videoDetail.nativeToolbarPickerExperimentEnabled.v1", "cc.bili.appearance.bottomScrollEdgeBlurExperimentEnabled.v1",
        "cc.bili.home.avatarNavigationExperimentEnabled.v1", "cc.bili.home.toolbarPickerStyle.v1",
        "cc.bili.experimental.videoDetailSponsoredBadge.v1", "cc.bili.experimental.videoDetailOwnerMenu.v1",
        "cc.bili.playback.danmakuStageTransitionExperimentEnabled.v1", "cc.bili.playback.metalDanmakuStageTransitionExperimentEnabled.v1",
        "cc.bili.display.mineSettingsGroupingExperimentEnabled.v1", "cc.bili.playback.cellularBiliTrafficCompatibilityExperimentEnabled.v1",
        "cc.bili.playback.autoOptimizationMode.v1", "cc.bili.playback.bilibiliResourceLoaderManifestExperimentEnabled.v1",
        "cc.bili.videoDetail.bottomHistoryBackButtonExperimentEnabled.v1", "cc.bili.experimental.videoDetailToolbarCommentComposer.v1",
        "cc.bili.experimental.commentSheetPrimaryAuthorName.v1", "cc.bili.experimental.scrollableTabHeaders.v1",
        "cc.bili.display.rootNavigationContainerExperimentEnabled.v1", "cc.bili.display.rootTabBarTransitionCoordinationExperimentEnabled.v1",
        "cc.bili.display.officialDestinationTabBarVisibilityExperimentEnabled.v1", "cc.bili.videoDetail.sharedSystemTabBarExperimentEnabled.v1",
        "cc.bili.display.singleOwnerTabBarExperimentEnabled.v1", "cc.bili.videoDetail.systemBottomBarExperimentEnabled.v1",
        "cc.bili.display.softPrimaryPageTopEdgeEffectExperimentEnabled.v1", "cc.bili.display.scrollEdgeEffectPreference.v1",
        "cc.bili.display.nativeTypographyRefinementExperimentEnabled.v1", "cc.bili.experimental.dynamicBodySystemStyle.v1",
        "cc.bili.experimental.dynamicFeedLargeTypography.v1", "cc.bili.experimental.systemTextStyle.v1",
        "cc.bili.experimental.dynamicFeedAccurateExpansion.v1", "cc.bili.experimental.dynamicFeedPiliPlusLineSpacing.v1",
        "cc.bili.experimental.dynamicDetailCommentSpacing.v1", "cc.bili.experimental.dynamicDetailHorizontalInset.v1",
        "cc.bili.experimental.videoDetailInlineActionsPlainStyle.v1", "cc.bili.experimental.dynamicDetailBottomInteractionBarExperimentEnabled.v1",
        "cc.bili.experimental.dynamicDetailComposer.v1", "cc.bili.display.richCommentComposerExperimentEnabled.v1",
        "cc.bili.experimental.dynamicDetailTelegramInputStyle.v1", "cc.bili.experimental.keyboardAnchoredCommentPhotoPickerExperimentEnabled.v1",
        "cc.bili.experimental.keyboardAnchoredCommentEmotePickerExperimentEnabled.v1", "cc.bili.experimental.scrollMinimizingTabBar.v1",
        "cc.bili.experimental.videoDetailInteractiveScrollCollapse.v1", "cc.bili.experimental.videoDetailInitialAspectRatio.v1",
        "cc.bili.videoDetail.segmentedPickerExperimentEnabled.v1", "cc.bili.videoDetail.segmentedPickerSelectionFill.v1",
        "cc.bili.experimental.videoDetailToolbarSegmentedPicker.v1", "cc.bili.home.navigationModeSwitcherExperimentEnabled.v1",
        "cc.bili.home.navigationToolbarScrollVisibilityExperimentEnabled.v1", "cc.bili.home.navigationChromeDelayedReturnExperimentEnabled.v1",
        "cc.bili.home.navigationChromeUnifiedScrollVisibilityExperimentEnabled.v1", "cc.bili.home.navigationModeTitleTransitionExperimentEnabled.v1",
        "cc.bili.home.feedWarmupExperimentEnabled.v1", "cc.bili.dynamic.feedWarmupExperimentEnabled.v1",
        "cc.bili.network.pathStabilizationExperimentEnabled.v1", "cc.bili.dynamic.detailKeepsTabBarVisibleExperimentEnabled.v1",
        "cc.bili.dynamic.nativeNavigationTitleExperimentEnabled.v1", "cc.bili.playback.startupRequestSchedulingExperimentEnabled.v1",
        "cc.bili.live.videoDetailLayoutExperimentEnabled.v1", "cc.bili.live.piliPodLayoutExperimentEnabled.v1",
        "cc.bili.live.parallelStartupExperimentEnabled.v1", "cc.bili.live.adaptiveCDNStartupExperimentEnabled.v1",
        "cc.bili.live.slowStartupRouteSwitchExperimentEnabled.v1", "cc.bili.live.hlsFastStartExperimentEnabled.v1",
        "cc.bili.live.danmakuRenderBatchingExperimentEnabled.v1", "cc.bili.live.rotationSurfaceAlignmentExperimentEnabled.v1",
        "cc.bili.display.mineSingleStackNavigationExperimentEnabled.v1", "cc.bili.experimental.mineSettingsSearch.v1",
        "cc.bili.display.fixedVideoTitleTypographyExperimentEnabled.v1", "cc.bili.display.unifiedAppTypographyExperimentEnabled.v1",
        "cc.bili.display.highQualityImageViewerExperimentEnabled.v1", "cc.bili.display.imageViewerGestureUpgradeExperimentEnabled.v1",
        "cc.bili.account.messageCenterExperimentEnabled.v1", "cc.bili.display.telegramTopEdgeBlurExperimentEnabled.v1",
        "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v1", "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v2",
        "cc.bili.videoDetail.directUIKitSurfaceExperimentEnabled.v1", "cc.bili.live.simpleLiveRoomLayoutExperimentEnabled.v1",
        "cc.bili.playback.videoListenModeExperimentEnabled.v1", "cc.bili.playback.officialListenerPlaylistExperimentEnabled.v1",
        "cc.bili.videoDetail.moreControlsSwiftUISheetExperimentEnabled.v1", "cc.bili.playback.nativePlayerProgressSliderExperimentEnabled.v1",
        "cc.bili.playback.iosNativePlaybackControlsExperimentEnabled.v1", NativePlaybackControlsExperiment.storageKey,
        NativePlaybackControlsExperiment.primaryDefaultMigrationKey,
            NativePlaybackControlsExperiment.overlayModeStorageKey,
        NativePlaybackControlsExperiment.customOverlayDefaultMigrationKey,
            NativePlaybackControlsExperiment.speedsStorageKey,
        NativePlaybackControlsExperiment.showsPlaybackControlsStorageKey,
            NativePlaybackControlsExperiment.allowsPictureInPicturePlaybackStorageKey,
        "cc.bili.playback.metalDanmakuRendererExperimentEnabled.v1", "cc.bili.playback.danmakuSynchronizedLayerRenderer.v1",
        "cc.bili.display.unifiedVideoCoverBorderExperimentEnabled.v1", "cc.bili.display.thumbnailLongPressPreviewExperimentEnabled.v1",
        "cc.bili.display.fastScrollImageLoadSuppressionExperimentEnabled.v1", "cc.bili.display.remoteImageCDNFailoverExperimentEnabled.v1",
        "cc.bili.home.nativePullRefreshIndicatorExperimentEnabled.v1", "cc.bili.videoDetail.rotationOptimizationExperimentEnabled.v1",
        "cc.bili.playback.diagnosticsBackgroundProcessingExperimentEnabled.v1", "cc.bili.playback.avPlayerStartupPathOptimizationExperimentEnabled.v1",
        "cc.bili.playback.piliPlusStylePlayURLSelectionExperimentEnabled.v1", "cc.bili.resourceLoading.experimentEnabled.v1",
        "cc.bili.resourceLoading.firstScreenPriorityExperimentEnabled.v1", "cc.bili.resourceLoading.visibleImagePriorityExperimentEnabled.v1",
        "cc.bili.resourceLoading.readRequestCoalescingExperimentEnabled.v1", "cc.bili.resourceLoading.dynamicDiskSnapshotExperimentEnabled.v1",
        "cc.bili.playback.immediatePlayerCreationExperimentEnabled.v1", "cc.bili.videoDetail.transitionStabilityExperimentEnabled.v1",
        "cc.bili.videoDetail.backgroundRenderFreezeExperimentEnabled.v1", "cc.bili.videoDetail.deferredSecondaryContentExperimentEnabled.v1",
        "cc.bili.videoDetail.fastNavigationExperimentEnabled.v1", "cc.bili.videoDetail.shortNavigationTransitionExperimentEnabled.v1",
        "cc.bili.dynamic.commentReadingExperimentEnabled.v1", "cc.bili.dynamic.commentSortPreference.v1",
        "cc.bili.dynamic.commentPublishExperimentEnabled.v1", "cc.bili.dynamic.commentReplyPublishExperimentEnabled.v1",
        "cc.bili.dynamic.realLikeExperimentEnabled.v1", "cc.bili.comment.likeExperimentEnabled.v1",
        "cc.bili.dynamic.imageTextDetailExperimentEnabled.v1", "cc.bili.home.navigationBarScrollVisibilityExperimentEnabled.v2",
        "cc.bili.home.navigationTitleHideDistanceExperimentEnabled.v1", "cc.bili.home.navigationTitleHideDistance.v1",
        "cc.bili.search.tabExpansionExperimentEnabled.v1", "cc.bili.playback.relatedEarlyPlayURLPrefetchExperimentEnabled.v1",
        "cc.bili.playback.relatedStartupPackageWarmupExperimentEnabled.v1", "cc.bili.home.nativePullRefreshEnabled.v1",
        "cc.bili.home.refreshTriggerDistance.v1", "cc.bili.pullRefresh.unifiedDetailStyleExperimentEnabled.v1",
        "cc.bili.videoDetail.fixedBottomBarExperimentEnabled.v1", "cc.bili.experimental.personalSpaceEnhancement.v1",
        "cc.bili.dynamic.pgcCardExperimentEnabled.v1", "cc.bili.videoDetail.compactPageSelectorExperimentEnabled.v1",
        "cc.bili.experimental.aiSubtitle.v1",
        "cc.bili.playback.iconOnlyControlsExperimentEnabled.v1", "cc.bili.playback.fullscreenStatusExperimentEnabled.v1",
        "cc.bili.dailyPicks.reminderEnabled.v1", "cc.bili.dailyPicks.reminderHour.v1",
        "cc.bili.dailyPicks.reminderMinute.v1",
        CommentInteractionSettings.limitsSheetMaxHeightKey,
    ]
    static let supportedBlockedCommentAtLimits = [0, 1, 2, 3, 5, 10]
    static let defaultCommentBodyCollapseLineLimit = 6
    static let supportedCommentCollapseLineLimits = [0, 3, 4, 6, 8, 12]
    static let defaultCommentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.defaultThreshold
    static let supportedCommentInlineReplyExpandThresholds = CommentInlineReplyExpandPolicy.supportedThresholds
    nonisolated static let defaultCommentReplySheetViewMode: CommentReplySheetViewMode = .tree
    private static let supportedPlaybackRates = [0.75, 1.0, 1.25, 1.5, 2.0]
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
    nonisolated static func storedVideoDetailDefaultContentTab(in userDefaults: UserDefaults = .standard)
        -> VideoDetailContentTab {
        userDefaults.string(forKey: videoDetailDefaultContentTabKey).flatMap(VideoDetailContentTab.init(rawValue:))
            ?? defaultVideoDetailDefaultContentTab
    }
    nonisolated static let defaultPlaybackHistorySyncThresholdSeconds = 5
    nonisolated static let supportedPlaybackHistorySyncThresholdSeconds = [5, 10, 30]
    nonisolated static let supportedVideoQualities = BiliVideoQuality.supportedQualities
    nonisolated static let supportedLiveQualities = LiveStreamQuality.supportedQualities
    nonisolated static let playbackCDNProbeRefreshIntervalRange: ClosedRange<Int> = 15...1440
    nonisolated static let defaultPlaybackCDNProbeRefreshIntervalMinutes = 1440
    nonisolated static let supportedRecommendMinimumDurations = [0, 30, 60, 90, 120]
    nonisolated static let supportedRecommendMinimumViews = [0, 50, 100, 500, 1000]
    nonisolated static let supportedRecommendMinimumLikeRatios = [0, 1, 2, 3, 4]
    private static let maxStoredPlaybackProgressCount = 240
    private static let maxStoredPGCIdentityCount = 400
    private var playbackCDNProbeSnapshotsByContext: [String: PlaybackCDNProbeSnapshot] = [:]
    private var temporarilyAvoidedPlaybackCDNPreferences: [PlaybackCDNPreference: Date] = [:]
    private var playbackProgressByBVID: [String: StoredPlaybackProgress] = [:]
    private var pgcIdentityByBVID: [String: StoredPGCIdentity] = [:]
    private var sessionWatchedBVIDs = Set<String>()
    private var hasLoadedPlaybackProgress = false
    private var hasLoadedPGCIdentities = false
    var hasDecodedPlaybackProgress: Bool { hasLoadedPlaybackProgress }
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
        let active = temporarilyAvoidedPlaybackCDNPreferences.filter { $0.value > now }.sorted {
            $0.value != $1.value ? $0.value < $1.value : $0.key.title < $1.key.title
        }
        guard !active.isEmpty else { return nil }
        return active.map { "\($0.key.title) 至 \($0.value.formatted(date: .omitted, time: .shortened))" }.joined(separator: "、")
    }
    var playbackCDNProbeSnapshotForCurrentContext: PlaybackCDNProbeSnapshot? {
        playbackCDNProbeSnapshotsByContext[currentPlaybackCDNProbeContextKey]
    }
    var recentPlaybackCDNProbeVideo: PlaybackCDNProbeVideo? {
        ensurePlaybackProgressLoaded()
        return PlaybackCDNSettingsProbe.latestVideo(in: Array(playbackProgressByBVID.values))
    }
    var resolvedPlaybackCDNProbeVideo: PlaybackCDNSettingsProbe.ResolvedProbeVideo {
        ensurePlaybackProgressLoaded()
        return PlaybackCDNSettingsProbe.resolveProbeVideo(in: Array(playbackProgressByBVID.values))
    }
    var appTintColor: Color { AppThemeTintColor.color(for: appTintColorHex) }
    nonisolated static let compactPageHorizontalInset: CGFloat = 16
    nonisolated static let regularPageHorizontalInset: CGFloat = 16
    nonisolated static let largeScreenHorizontalInsetBreakpoint: CGFloat = 414
    nonisolated static func standardPageHorizontalInset(forWidth width: CGFloat) -> CGFloat {
        (width.isFinite && width > 0 && width < largeScreenHorizontalInsetBreakpoint)
            ? compactPageHorizontalInset : regularPageHorizontalInset
    }
    @MainActor static var standardPageHorizontalInset: CGFloat {
        standardPageHorizontalInset(forWidth: activeReferenceScreenWidth)
    }
    var standardPageHorizontalInset: CGFloat { Self.standardPageHorizontalInset }
    @MainActor private static var activeReferenceScreenWidth: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive } ?? scenes.first
        if let win = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
            win.bounds.width > 0, win.bounds.height > 0 {
            return win.traitCollection.userInterfaceIdiom == .phone
                ? min(win.bounds.width, win.bounds.height) : win.bounds.width
        }
        if let bounds = scene?.screen.bounds, bounds.width > 0, bounds.height > 0 {
            return UIDevice.current.userInterfaceIdiom == .phone ? min(bounds.width, bounds.height) : bounds.width
        }
        return largeScreenHorizontalInsetBreakpoint
    }
    var needsPlaybackCDNProbeRefresh: Bool {
        guard playbackCDNPreference == .automatic else { return false }
        guard let snapshot = playbackCDNProbeSnapshotForCurrentContext else { return true }
        return snapshot.isExpired(freshnessInterval: playbackCDNProbeRefreshInterval)
            || (snapshot.recommendedPreference == nil && snapshot.isExpired(freshnessInterval: 15 * 60))
    }
    var playbackCDNProbeRefreshInterval: TimeInterval { TimeInterval(playbackCDNProbeRefreshIntervalMinutes * 60) }
    private static let coldLaunchMigrationVersionKey = "cc.bili.coldLaunchMigrationVersion.v1"
    private static let currentColdLaunchMigrationVersion = 1
    private(set) var didSkipColdLaunchMigrationOnInit = false
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.playbackProgressStorage = PlaybackProgressStorage(defaults: userDefaults,
            key: Self.playbackProgressByBVIDKey)
        self.videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        migrateColdLaunchDefaultsIfNeeded()
        loadPreferencesFromDefaults(settleClarityMigration: true, skipCodecPreferenceRead: true)
        loadProbeSnapshotsOnInit()
        syncThreadSafeRequestSettings()
    }
    func reloadPreferencesFromUserDefaults() {
        loadPreferencesFromDefaults(settleClarityMigration: false, skipCodecPreferenceRead: false)
        syncThreadSafeRequestSettings()
        PlayerSettings.shared.reload()
    }
    private func migrateColdLaunchDefaultsIfNeeded() {
        for key in Self.retiredExperimentKeys where userDefaults.object(forKey: key) != nil {
            userDefaults.removeObject(forKey: key)
        }
        if userDefaults.integer(forKey: Self.coldLaunchMigrationVersionKey) >= Self.currentColdLaunchMigrationVersion {
            didSkipColdLaunchMigrationOnInit = true
            return
        }
        let storedTint = AppThemeTintColor.normalizedHex(userDefaults.string(forKey: Self.appTintColorHexKey))
        let migratedTone = userDefaults.bool(forKey: Self.appTintColorDefaultToneMigrationKey)
        let migratedPrev = userDefaults.bool(forKey: Self.appTintColorPreviousDefaultMigrationKey)
        if let storedTint, (!migratedTone && AppThemeTintColor.legacyDefaultHexes.contains(storedTint))
                || (!migratedPrev && storedTint == AppThemeTintColor.previousDefaultHex) {
            userDefaults.set(Self.defaultAppTintColorHex, forKey: Self.appTintColorHexKey)
        }
        for key in [Self.appTintColorDefaultToneMigrationKey, Self.appTintColorPreviousDefaultMigrationKey,
            Self.appTintColorDefaultMigrationKey] where !userDefaults.bool(forKey: key) {
            userDefaults.set(true, forKey: key)
        }
        if userDefaults.object(forKey: Self.multiAccountExperimentEnabledKey) as? Bool != true {
            userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey)
        }
        userDefaults.set(Self.currentColdLaunchMigrationVersion, forKey: Self.coldLaunchMigrationVersionKey)
    }
    private func loadProbeSnapshotsOnInit() {
        let contextKey = currentPlaybackCDNProbeContextKey
        if let data = userDefaults.data(forKey: Self.playbackCDNProbeSnapshotsByContextKey),
            let snapshots = try? JSONDecoder.bili.decode([String: PlaybackCDNProbeSnapshot].self, from: data) {
            playbackCDNProbeSnapshotsByContext = snapshots
            playbackCDNProbeSnapshot = snapshots[contextKey]
        } else if let data = userDefaults.data(forKey: Self.playbackCDNProbeSnapshotKey),
            let snapshot = try? JSONDecoder.bili.decode(PlaybackCDNProbeSnapshot.self, from: data) {
            playbackCDNProbeSnapshotsByContext = [contextKey: snapshot]
            playbackCDNProbeSnapshot = snapshot
        } else { playbackCDNProbeSnapshot = nil }
    }
    private func readBool(_ key: String, default fallback: Bool) -> Bool {
        userDefaults.object(forKey: key) as? Bool ?? fallback
    }
    private func readRaw<T: RawRepresentable>(_ key: String, default fallback: T) -> T where T.RawValue == String {
        guard let rawValue = userDefaults.string(forKey: key) else { return fallback }
        return T(rawValue: rawValue) ?? fallback
    }
    private func readVideoQuality(_ key: String, default fallback: Int?) -> Int? {
        guard let stored = userDefaults.object(forKey: key) as? Int else { return fallback }
        return stored == 0 ? nil : Self.normalizedVideoQuality(stored)
    }
    private func readLiveQuality(_ key: String, default fallback: Int?) -> Int? {
        guard let stored = userDefaults.object(forKey: key) as? Int else { return fallback }
        return stored == 0 ? nil : Self.normalizedLiveQuality(stored)
    }
    private func readMIDSet(_ key: String) -> Set<Int64> {
        Set((userDefaults.stringArray(forKey: key) ?? []).compactMap(Int64.init).filter { $0 > 0 })
    }
    private func loadPreferencesFromDefaults(settleClarityMigration: Bool, skipCodecPreferenceRead: Bool = false) {
        appearanceMode = readRaw(Self.appearanceModeKey, default: .system)
        appIconStyle = AppIconStyle.resolved(fromStoredRawValue: userDefaults.string(forKey: Self.appIconStyleKey))
        if let legacyPreference = userDefaults.string(forKey: Self.legacyAppIconPreferenceKey),
            legacyPreference != "system"
        {
            userDefaults.set("system", forKey: Self.legacyAppIconPreferenceKey)
        }
        followsSystemFontSize = readBool(Self.followsSystemFontSizeKey, default: true)
        manualFontSize = (userDefaults.object(forKey: Self.manualFontSizeKey) as? Int)
            .flatMap(AppManualFontSize.init(rawValue:)) ?? .defaultValue
        appTintColorHex = AppThemeTintColor.normalizedHex(userDefaults.string(forKey: Self.appTintColorHexKey))
            ?? Self.defaultAppTintColorHex
        defaultPlaybackRate = Self.normalizedPlaybackRate(
            userDefaults.object(forKey: Self.defaultPlaybackRateKey) as? Double ?? 1.0)
        playbackHistorySyncThresholdSeconds = Self.normalizedPlaybackHistorySyncThresholdSeconds(
            userDefaults.object(forKey: Self.playbackHistorySyncThresholdSecondsKey) as? Int
                ?? Self.defaultPlaybackHistorySyncThresholdSeconds)
        preferredVideoQuality = readVideoQuality(Self.preferredVideoQualityKey,
            default: Self.defaultPreferredVideoQuality)
        cellularPreferredVideoQuality = readVideoQuality(
            Self.cellularPreferredVideoQualityKey, default: Self.defaultCellularPreferredVideoQuality)
        preferredLiveQuality = readLiveQuality(Self.preferredLiveQualityKey,
            default: Self.defaultPreferredLiveQuality)
        cellularPreferredLiveQuality = readLiveQuality(
            Self.cellularPreferredLiveQualityKey, default: Self.defaultCellularPreferredLiveQuality)
        playbackStreamSourcePreference = readRaw(
            Self.playbackStreamSourcePreferenceKey, default: Self.defaultPlaybackStreamSourcePreference)
        if !skipCodecPreferenceRead {
            videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        }
        forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.stored(in: userDefaults)
        playerThreeZoneVerticalGestureEnabled = userDefaults.bool(forKey: Self.playerThreeZoneVerticalGestureKey)
        playerPinchFullscreenGestureEnabled = userDefaults.bool(forKey: Self.playerPinchFullscreenGestureKey)
        playbackCDNPreference = readRaw(Self.playbackCDNPreferenceKey, default: .automatic)
        playbackCustomCDNHost = PlaybackCDNPreference.normalizedCustomHost(
            userDefaults.string(forKey: Self.playbackCustomCDNHostKey))
        playbackCDNProbeRefreshPolicy = readRaw(Self.playbackCDNProbeRefreshPolicyKey, default: .interval)
        playbackCDNProbeRefreshIntervalMinutes = Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(
            userDefaults.object(forKey: Self.playbackCDNProbeRefreshIntervalMinutesKey) as? Int
                ?? Self.defaultPlaybackCDNProbeRefreshIntervalMinutes)
        playbackNetworkAddressFamilyPreference = readRaw(Self.playbackNetworkAddressFamilyPreferenceKey,
            default: .automatic)
        prefersBackupAudioURL = PlaybackAudioURLPolicy.stored(in: userDefaults)
        blocksAdDynamics = readBool(Self.blocksAdDynamicsKey, default: true)
        blocksGoodsDynamics = readBool(Self.blocksGoodsDynamicsKey, default: true)
        blocksGoodsComments = readBool(Self.blocksGoodsCommentsKey, default: true)
        blocksPinnedLotteryComments = readBool(Self.blocksPinnedLotteryCommentsKey, default: false)
        blocksAtOnlyComments = readBool(Self.blocksAtOnlyCommentsKey, default: false)
        blockedCommentAtLimit = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.blockedCommentAtLimitKey) as? Int,
            supportedValues: Self.supportedBlockedCommentAtLimits)
        blockedCommentKeywords = Self.normalizedKeywords(
            userDefaults.stringArray(forKey: Self.blockedCommentKeywordsKey) ?? [])
        blockedCommentAuthorMIDs = readMIDSet(Self.blockedCommentAuthorMIDsKey)
        defaultCommentSort = readRaw(Self.defaultCommentSortKey, default: .hot)
        defaultCommentReplySort = readRaw(Self.defaultCommentReplySortKey, default: .hot)
        commentBodyCollapseLineLimit = Self.normalizedCommentCollapseLineLimit(
            userDefaults.object(forKey: Self.commentBodyCollapseLineLimitKey) as? Int)
        commentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.normalizedThreshold(
            userDefaults.object(forKey: Self.commentInlineReplyExpandThresholdKey) as? Int)
        defaultCommentReplySheetViewMode = readRaw(
            Self.defaultCommentReplySheetViewModeKey, default: Self.defaultCommentReplySheetViewMode)
        blocksChargingVideos = readBool(Self.blocksChargingVideosKey, default: false)
        blockedDynamicKeywords = Self.normalizedKeywords(
            userDefaults.stringArray(forKey: Self.blockedDynamicKeywordsKey) ?? [])
        recommendMinimumDurationSeconds = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumDurationSecondsKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumDurations)
        recommendMinimumViewCount = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumViewCountKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumViews)
        recommendMinimumLikeRatioPercent = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumLikeRatioPercentKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumLikeRatios)
        blockedRecommendKeywords = Self.normalizedKeywords(
            userDefaults.stringArray(forKey: Self.blockedRecommendKeywordsKey) ?? [])
        appliesRecommendFiltersToRelatedVideos = readBool(Self.appliesRecommendFiltersToRelatedVideosKey,
            default: false)
        danmakuEnabled = readBool(Self.danmakuEnabledKey, default: true)
        danmakuSettings = userDefaults.data(forKey: Self.danmakuSettingsKey)
            .flatMap { try? JSONDecoder.bili.decode(DanmakuSettings.self, from: $0).normalized } ?? .default
        danmakuSendStyle = userDefaults.data(forKey: Self.danmakuSendStyleKey)
            .flatMap { try? JSONDecoder.bili.decode(DanmakuSendStylePreference.self, from: $0).normalized } ?? .default
        sponsorBlockEnabled = readBool(Self.sponsorBlockEnabledKey, default: Self.defaultSponsorBlockEnabled)
        sponsorBlockDataSourceMode = readRaw(Self.sponsorBlockDataSourceModeKey, default: .hybrid)
        let storedServerURL = userDefaults.string(forKey: Self.sponsorBlockServerURLKey) ?? ""
        if SponsorBlockServerPolicy.isCustomServerURL(storedServerURL),
            let normalized = SponsorBlockServerPolicy.normalizeServerURL(storedServerURL)
        {
            sponsorBlockServerURL = normalized.absoluteString
        } else {
            sponsorBlockServerURL = ""
            if !storedServerURL.isEmpty { userDefaults.removeObject(forKey: Self.sponsorBlockServerURLKey) }
        }
        if let rawCategories = userDefaults.stringArray(forKey: Self.sponsorBlockEnabledCategoriesKey) {
            sponsorBlockEnabledCategories = Set(rawCategories.compactMap(SponsorBlockCategory.init(rawValue:)))
        } else {
            sponsorBlockEnabledCategories = SponsorBlockCategory.defaultEnabledCategories
        }
        sponsorBlockLocalChaptersEnabled = readBool(Self.sponsorBlockLocalChaptersEnabledKey, default: true)
        sponsorBlockLocalCommentsEnabled = readBool(Self.sponsorBlockLocalCommentsEnabledKey, default: true)
        sponsorBlockLocalDanmakuEnabled = readBool(Self.sponsorBlockLocalDanmakuEnabledKey, default: true)
        sponsorBlockLocalSubtitlesEnabled = readBool(Self.sponsorBlockLocalSubtitlesEnabledKey, default: true)
        pictureInPictureEnabled = readBool(Self.pictureInPictureEnabledKey, default: false)
        autoPictureInPictureOnExitEnabled = readBool(Self.autoPictureInPictureOnExitEnabledKey, default: false)
        backgroundPlaybackEnabled = readBool(Self.backgroundPlaybackEnabledKey, default: false)
        playerPerformanceOverlayEnabled = readBool(Self.playerPerformanceOverlayEnabledKey, default: false)
        resourceLoadingResumePacketWarmupEnabled = readBool(Self.resourceLoadingResumePacketWarmupEnabledKey,
            default: true)
        playbackPlayableFallbackDeadlineExperimentEnabled = readBool(
            Self.playbackPlayableFallbackDeadlineExperimentEnabledKey,
            default: PlayableFallbackDeadlineExperiment.defaultIsEnabled)
        videoRotationFrameReportOverlayEnabled = readBool(Self.videoRotationFrameReportOverlayEnabledKey,
            default: false)
        videoDetailNavigationLatencyDiagnosticsEnabled = readBool(
            Self.videoDetailNavigationLatencyDiagnosticsEnabledKey, default: false)
        playerControlEdgeScrimEnabled = readBool(Self.playerControlEdgeScrimEnabledKey, default: true)
        showsVideoDetailNetworkDiagnosticsButton = readBool(
            Self.showsVideoDetailNetworkDiagnosticsButtonKey, default: false)
        showsVideoDetailPinnedProgressBar = readBool(Self.showsVideoDetailPinnedProgressBarKey, default: false)
        portraitFeedControlsPinned = readBool(
            Self.portraitFeedControlsPinnedKey, default: Self.defaultPortraitFeedControlsPinned)
        portraitFeedAutoAdvanceEnabled = readBool(
            Self.portraitFeedAutoAdvanceEnabledKey, default: Self.defaultPortraitFeedAutoAdvanceEnabled)
        portraitFeedVerticalOnlyEnabled = readBool(
            Self.portraitFeedVerticalOnlyEnabledKey, default: Self.defaultPortraitFeedVerticalOnlyEnabled)
        videoDetailAutoplayEnabled = Self.boolValue(forKey: Self.videoDetailAutoplayEnabledKey,
            in: userDefaults) ?? true
        videoDetailLandscapeRotationAutoFullscreenEnabled = Self.boolValue(
            forKey: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey, in: userDefaults)
            ?? Self.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled
        videoDetailDefaultExpandDescriptionEnabled = Self.boolValue(
            forKey: Self.videoDetailDefaultExpandDescriptionEnabledKey, in: userDefaults)
            ?? Self.defaultVideoDetailDefaultExpandDescriptionEnabled
        videoDetailSwipeTabSwitchEnabled = Self.boolValue(
            forKey: Self.videoDetailSwipeTabSwitchEnabledKey, in: userDefaults)
            ?? Self.defaultVideoDetailSwipeTabSwitchEnabled
        videoDetailPortraitDefaultStandardAspectEnabled = Self.boolValue(
            forKey: Self.videoDetailPortraitDefaultStandardAspectEnabledKey, in: userDefaults)
            ?? Self.defaultVideoDetailPortraitDefaultStandardAspectEnabled
        liveRoomPortraitDefaultStandardAspectEnabled = Self.boolValue(
            forKey: Self.liveRoomPortraitDefaultStandardAspectEnabledKey, in: userDefaults)
            ?? Self.defaultLiveRoomPortraitDefaultStandardAspectEnabled
        videoDetailDefaultContentTab = Self.storedVideoDetailDefaultContentTab(in: userDefaults)
        videoPlaybackOrder = readRaw(Self.videoPlaybackOrderKey, default: .pause)
        videoListenPlaybackOrder = readRaw(Self.videoListenPlaybackOrderKey, default: .sequential)
        videoListenPlaylistSortOrder = readRaw(Self.videoListenPlaylistSortOrderKey, default: .normal)
        videoSubtitlePreference = readRaw(Self.videoSubtitlePreferenceKey, default: .off)
        incognitoModeEnabled = readBool(Self.incognitoModeEnabledKey, default: false)
        guestModeEnabled = readBool(Self.guestModeEnabledKey, default: false)
        dynamicCommentHitAreaVisualizationExperimentEnabled = readBool(
            Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey, default: false)
        blockedHomeRecommendationUPNames =
            userDefaults.dictionary(forKey: Self.blockedHomeRecommendationUPNamesKey) as? [String: String] ?? [:]
        blockedHomeRecommendationUPMIDs = readMIDSet(Self.blockedHomeRecommendationUPMIDsKey)
        videoDetailActionButtonStyle = readRaw(Self.videoDetailActionButtonStyleKey, default: .plain)
        if userDefaults.object(forKey: Self.showsVideoDetailActionCountsKey) != nil {
            showsVideoDetailActionCounts = readBool(
                Self.showsVideoDetailActionCountsKey, default: Self.defaultShowsVideoDetailActionCounts)
        } else {
            showsVideoDetailActionCounts = readBool(
                Self.legacyShowsPortraitInteractionCountsKey, default: Self.defaultShowsVideoDetailActionCounts)
        }
        showsTabBarLabels = readBool(Self.showsTabBarLabelsKey, default: Self.defaultShowsTabBarLabels)
        bottomScrollEdgeBlurEnabled = readBool(
            BottomScrollEdgeBlurPolicy.storageKey, default: BottomScrollEdgeBlurPolicy.defaultIsEnabled)
        minimizesTabBarOnScroll = readBool(Self.minimizesTabBarOnScrollKey, default: true)
        if let storedAxisRaw = userDefaults.string(forKey: Self.duoBarAxisKey),
           let unifiedAxis = DuoBarAxisPreference(rawValue: storedAxisRaw)
        {
            duoBarAxis = unifiedAxis
        } else {
            let legacyOuter: DuoBarAxisPreference = readRaw(Self.duoOuterBarAxisKey, default: .horizontal)
            let legacyInner: DuoBarAxisPreference = readRaw(Self.duoInnerBarAxisKey, default: .horizontal)
            duoBarAxis = (legacyOuter == .vertical || legacyInner == .vertical) ? .vertical : .horizontal
        }
        hidesDuoVerticalRailDanmakuButton = readBool(Self.hidesDuoVerticalRailDanmakuButtonKey, default: false)
        liquidGlassStylePreference = AppLiquidGlassStylePreference(
            storedRawValue: userDefaults.string(forKey: Self.liquidGlassStylePreferenceKey))
        let clarityPreset = RemoteImageClarityPreset.stored(in: userDefaults)
        remoteImageClarityPreset = clarityPreset
        if settleClarityMigration,
            userDefaults.string(forKey: Self.remoteImageClarityPresetKey) != clarityPreset.rawValue {
            userDefaults.set(clarityPreset.rawValue, forKey: Self.remoteImageClarityPresetKey)
        }
        videoCoverBadgeShadowOpacity = VideoCoverBadgeShadow.normalized(
            userDefaults.object(forKey: Self.videoCoverBadgeShadowOpacityKey) as? Double
                ?? VideoCoverBadgeShadow.defaultOpacity)
        videoCoverBottomScrimEnabled = readBool(
            Self.videoCoverBottomScrimEnabledKey, default: VideoCoverBottomScrimSettings.defaultIsEnabled)
        showsVideoCoverDurationBadges = readBool(
            Self.videoCoverDurationBadgesEnabledKey, default: VideoCoverDurationBadgeSettings.defaultIsEnabled)
        showsVideoCoverStats = userDefaults.bool(forKey: VideoCoverStatsSettings.storageKey)
        videoCoverAspectRatio = VideoCoverAspectRatio.normalized(
            userDefaults.string(forKey: VideoCoverAspectRatio.storageKey))
        padGridColumnDensity = PadGridColumnDensity.normalized(
            userDefaults.string(forKey: PadGridColumnDensity.storageKey))
        remoteImageDiagnosticsEnabled = readBool(
            Self.remoteImageDiagnosticsEnabledKey, default: RemoteImageDiagnosticsSettings.defaultIsEnabled)
        force120HzScrollingEnabled = readBool(Self.force120HzScrollingEnabledKey, default: false)
        visibleRootTabs = Self.normalizedVisibleRootTabs(userDefaults.stringArray(forKey: Self.visibleRootTabsKey))
        let loadedHomeOptions = HomePageOption.normalizedVisibleOptions(
            userDefaults.stringArray(forKey: Self.visibleHomePageOptionsKey))
        visibleHomePageOptions = loadedHomeOptions
        defaultHomePageOption = HomePageOption.normalizedDefaultPage(
            userDefaults.string(forKey: Self.defaultHomePageOptionKey), visibleOptions: loadedHomeOptions)
        let storedDailyPicksCount = userDefaults.object(forKey: Self.dailyPicksPerRegionCountKey) as? Int
        dailyPicksPerRegionCount = DailyPicksScoringConfiguration.clampedItemsPerRegion(
            storedDailyPicksCount ?? DailyPicksScoringConfiguration.defaultItemsPerRegion)
        dailyPicksRecommendationStyle =
            userDefaults.string(forKey: Self.dailyPicksRecommendationStyleKey)
            .flatMap(DailyPicksRecommendationStyle.init(rawValue:)) ?? .balanced
        visibleDynamicFeedKinds = DynamicFeedKind.normalizedVisibleKinds(
            userDefaults.stringArray(forKey: Self.visibleDynamicFeedKindsKey))
        let loadedVisibleLayoutModes = DynamicFeedLayoutMode.normalizedVisibleModes(
            userDefaults.stringArray(forKey: Self.visibleDynamicFeedLayoutModesKey))
        visibleDynamicFeedLayoutModes = loadedVisibleLayoutModes
        let storedDefaultDynamicLayoutMode = readRaw(
            Self.dynamicFeedDefaultLayoutModeKey, default: Self.defaultDynamicFeedLayoutMode)
        let defaultDynamicLayoutMode =
            loadedVisibleLayoutModes.contains(storedDefaultDynamicLayoutMode)
            ? storedDefaultDynamicLayoutMode
            : (loadedVisibleLayoutModes.first ?? Self.defaultDynamicFeedLayoutMode)
        dynamicFeedDefaultLayoutMode = defaultDynamicLayoutMode
        dynamicFeedLayoutMode = defaultDynamicLayoutMode
        homeFeedLayout = readRaw(Self.homeFeedLayoutKey, default: Self.defaultHomeFeedLayout)
        homeVideoPlaybackMode = readRaw(Self.homeVideoPlaybackModeKey, default: Self.defaultHomeVideoPlaybackMode)
        homeRecommendFeedSourcePreference = readRaw(
            Self.homeRecommendFeedSourcePreferenceKey, default: Self.defaultHomeRecommendFeedSourcePreference)
        portraitFeedStreamSourcePreference = readRaw(
            Self.portraitFeedStreamSourcePreferenceKey, default: Self.defaultPortraitFeedStreamSourcePreference)
        showsHotSearches = readBool(Self.showsHotSearchesKey, default: true)
    }
    private func store<T>(_ keyPath: ReferenceWritableKeyPath<LibraryStore, T>, _ value: T, key: String) {
        self[keyPath: keyPath] = value
        userDefaults.set(value, forKey: key)
    }
    private func storeRaw<T: RawRepresentable>(_ keyPath: ReferenceWritableKeyPath<LibraryStore, T>, _ value: T,
        key: String) {
        self[keyPath: keyPath] = value
        userDefaults.set(value.rawValue, forKey: key)
    }
    func setAppearanceMode(_ mode: AppAppearanceMode) { storeRaw(\.appearanceMode, mode, key: Self.appearanceModeKey) }
    func setAppIconStyle(_ style: AppIconStyle) { storeRaw(\.appIconStyle, style, key: Self.appIconStyleKey) }
    func setFollowsSystemFontSize(_ v: Bool) { store(\.followsSystemFontSize, v, key: Self.followsSystemFontSizeKey) }
    func setManualFontSize(_ size: AppManualFontSize) { storeRaw(\.manualFontSize, size, key: Self.manualFontSizeKey) }
    @discardableResult func setAppTintColorHex(_ hex: String) -> Bool {
        guard let normalized = AppThemeTintColor.normalizedHex(hex) else { return false }
        store(\.appTintColorHex, normalized, key: Self.appTintColorHexKey)
        return true
    }
    func setAppTintColor(_ color: Color) {
        if let hex = AppThemeTintColor.hexString(from: color) { setAppTintColorHex(hex) }
    }
    func resetAppTintColor() { setAppTintColorHex(Self.defaultAppTintColorHex) }
    func setDefaultPlaybackRate(_ rate: Double) {
        store(\.defaultPlaybackRate, Self.normalizedPlaybackRate(rate), key: Self.defaultPlaybackRateKey)
    }
    func setPlaybackHistorySyncThresholdSeconds(_ seconds: Int) {
        store(\.playbackHistorySyncThresholdSeconds, Self.normalizedPlaybackHistorySyncThresholdSeconds(seconds),
            key: Self.playbackHistorySyncThresholdSecondsKey)
    }
    private func ensurePlaybackProgressLoaded() {
        guard !hasLoadedPlaybackProgress else { return }
        hasLoadedPlaybackProgress = true
        if let data = userDefaults.data(forKey: Self.playbackProgressByBVIDKey),
            let progress = try? JSONDecoder.bili.decode([String: StoredPlaybackProgress].self, from: data)
        { playbackProgressByBVID = progress }
    }
    private func ensurePGCIdentitiesLoaded() {
        guard !hasLoadedPGCIdentities else { return }
        hasLoadedPGCIdentities = true
        if let data = userDefaults.data(forKey: Self.pgcIdentityByBVIDKey),
            let decoded = try? JSONDecoder.bili.decode([String: StoredPGCIdentity].self, from: data)
        { pgcIdentityByBVID = decoded }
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
        if let existing, existing.pgcSeasonID == mergedSeasonID, existing.pgcEpisodeID == mergedEpisodeID {
            return
        }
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
        { return nil }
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
        guard let entry = playbackProgressByBVID[normalized], entry.playbackTime.isFinite, entry.playbackTime >= 0
        else { return nil }
        let total = entry.playbackDuration ?? fallbackDuration.map(TimeInterval.init)
        guard let total, total > 0 else { return nil }
        return min(max(entry.playbackTime / total, 0), 1)
    }
    func setPreferredVideoQuality(_ quality: Int?) {
        let normalized = Self.normalizedVideoQuality(quality)
        preferredVideoQuality = normalized
        userDefaults.set(normalized ?? 0, forKey: Self.preferredVideoQualityKey)
    }
    func setCellularPreferredVideoQuality(_ quality: Int?) {
        let normalized = Self.normalizedVideoQuality(quality)
        cellularPreferredVideoQuality = normalized
        userDefaults.set(normalized ?? 0, forKey: Self.cellularPreferredVideoQualityKey)
    }
    func setPreferredLiveQuality(_ quality: Int?) {
        let normalized = Self.normalizedLiveQuality(quality)
        preferredLiveQuality = normalized
        userDefaults.set(normalized ?? 0, forKey: Self.preferredLiveQualityKey)
    }
    func setCellularPreferredLiveQuality(_ quality: Int?) {
        let normalized = Self.normalizedLiveQuality(quality)
        cellularPreferredLiveQuality = normalized
        userDefaults.set(normalized ?? 0, forKey: Self.cellularPreferredLiveQualityKey)
    }
    func setPlaybackStreamSourcePreference(_ preference: PlaybackStreamSourcePreference) {
        storeRaw(\.playbackStreamSourcePreference, preference, key: Self.playbackStreamSourcePreferenceKey)
    }
    func setVideoCodecPreference(_ preference: VideoCodecPreference) {
        let resolved = preference.resolvedForCurrentDevice
        videoCodecPreference = resolved
        userDefaults.set(resolved.rawValue, forKey: Self.videoCodecPreferenceKey)
        PlayerSettings.shared.reload()
    }
    func setForceHardwareDecodeEnabled(_ isEnabled: Bool) {
        store(\.forceHardwareDecodeEnabled, isEnabled, key: Self.forceHardwareDecodeKey)
        PlayerSettings.shared.reload()
    }
    func setPlayerThreeZoneVerticalGestureEnabled(_ isEnabled: Bool) {
        store(\.playerThreeZoneVerticalGestureEnabled, isEnabled, key: Self.playerThreeZoneVerticalGestureKey)
    }
    func setPlayerPinchFullscreenGestureEnabled(_ isEnabled: Bool) {
        store(\.playerPinchFullscreenGestureEnabled, isEnabled, key: Self.playerPinchFullscreenGestureKey)
    }
    func setHomeRecommendFeedSourcePreference(_ preference: HomeRecommendFeedSourcePreference) {
        storeRaw(\.homeRecommendFeedSourcePreference, preference, key: Self.homeRecommendFeedSourcePreferenceKey)
    }
    func setPlaybackCDNPreference(_ preference: PlaybackCDNPreference) {
        playbackCDNPreference = preference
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
        playbackCustomCDNHost = normalizedHost
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
        if let normalizedHost {
            userDefaults.set(normalizedHost, forKey: Self.playbackCustomCDNHostKey)
        } else { userDefaults.removeObject(forKey: Self.playbackCustomCDNHostKey) }
    }
    func setPlaybackCDNProbeRefreshPolicy(_ policy: PlaybackCDNProbeRefreshPolicy) {
        storeRaw(\.playbackCDNProbeRefreshPolicy, policy, key: Self.playbackCDNProbeRefreshPolicyKey)
    }
    func setPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) {
        store(\.playbackCDNProbeRefreshIntervalMinutes, Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(minutes),
            key: Self.playbackCDNProbeRefreshIntervalMinutesKey)
    }
    func setPlaybackNetworkAddressFamilyPreference(_ preference: PlaybackNetworkAddressFamilyPreference) {
        storeRaw(\.playbackNetworkAddressFamilyPreference, preference,
            key: Self.playbackNetworkAddressFamilyPreferenceKey)
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
    }
    func setPrefersBackupAudioURL(_ isEnabled: Bool) {
        store(\.prefersBackupAudioURL, isEnabled, key: Self.prefersBackupAudioURLKey)
    }
    func effectivePreferredVideoQuality(for networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
        Self.effectivePreferredVideoQuality(
            preferred: preferredVideoQuality, cellular: cellularPreferredVideoQuality, networkClass: networkClass)
    }
    nonisolated static func effectivePreferredVideoQuality(
        preferred: Int?, cellular: Int?, networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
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
        preferred: Int?, cellular: Int?, networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
        switch networkClass {
        case .cellular, .constrained: cellular
        case .wifi, .unknown: preferred
        }
    }
    func effectivePlaybackCDNPreference(for preference: PlaybackCDNPreference) -> PlaybackCDNPreference {
        preference == .automatic ? (playbackCDNRecommendation(allowExpired: true) ?? .automatic) : preference
    }
    @discardableResult func temporarilyAvoidAutomaticPlaybackCDN(
        _ preference: PlaybackCDNPreference, duration: TimeInterval = 10 * 60) -> Bool {
        guard playbackCDNPreference == .automatic, preference.isManualHost else { return false }
        temporarilyAvoidedPlaybackCDNPreferences[preference] = Date().addingTimeInterval(max(30, duration))
        objectWillChange.send()
        return true
    }
    func setPlaybackCDNProbeSnapshot(_ snapshot: PlaybackCDNProbeSnapshot?) {
        let contextKey = currentPlaybackCDNProbeContextKey
        let previousSnapshot = playbackCDNProbeSnapshotsByContext[contextKey]
        let currentPreference = previousSnapshot?.recommendedPreference
            ?? previousSnapshot?.actionableResults.first?.preference
        let keepsCurrentRecommendation = playbackCDNPreference == .automatic
            && currentPreference.map { !isPlaybackCDNTemporarilyAvoided($0) } != false
        let stabilized = playbackCDNPreference == .automatic
            ? snapshot?.stabilizedRecommendation(previous: previousSnapshot,
                keepsCurrentRecommendation: keepsCurrentRecommendation)
            : snapshot
        playbackCDNProbeSnapshot = stabilized
        playbackCDNProbeSnapshotsByContext[contextKey] = stabilized
        if let stabilized, let data = try? JSONEncoder.bili.encode(stabilized) {
            userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotKey)
        } else if stabilized == nil { userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey) }
        if !playbackCDNProbeSnapshotsByContext.isEmpty,
            let data = try? JSONEncoder.bili.encode(playbackCDNProbeSnapshotsByContext) {
            userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotsByContextKey)
        } else { userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey) }
    }
    func syncPlaybackCDNProbeSnapshotForCurrentContext() {
        let currentSnapshot = playbackCDNProbeSnapshotsByContext[currentPlaybackCDNProbeContextKey]
        if playbackCDNProbeSnapshot != currentSnapshot { playbackCDNProbeSnapshot = currentSnapshot }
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
        (temporarilyAvoidedPlaybackCDNPreferences[preference] ?? .distantPast) > now
    }
    private func clearTemporaryPlaybackCDNAvoidance() {
        guard !temporarilyAvoidedPlaybackCDNPreferences.isEmpty else { return }
        temporarilyAvoidedPlaybackCDNPreferences.removeAll()
        objectWillChange.send()
    }
    // Keep the persisted context key stable. In-flight probes also depend on the custom host.
    var playbackCDNProbeRunKey: String {
        "\(currentPlaybackCDNProbeContextKey)|\(playbackCustomCDNHost ?? "")"
    }
    var currentPlaybackCDNProbeContextKey: String {
        "\(PlaybackEnvironment.current.networkClass.rawValue)|\(playbackNetworkAddressFamilyPreference.rawValue)"
    }
    private func clearPlaybackCDNProbeSnapshots() {
        playbackCDNProbeSnapshot = nil
        playbackCDNProbeSnapshotsByContext.removeAll()
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey)
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey)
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
        if let data = try? JSONEncoder.bili.encode(pgcIdentityByBVID) {
            userDefaults.set(data, forKey: Self.pgcIdentityByBVIDKey)
        }
    }
    func setBlocksAdDynamics(_ isEnabled: Bool) { store(\.blocksAdDynamics, isEnabled, key: Self.blocksAdDynamicsKey) }
    func setBlocksGoodsDynamics(_ isEnabled: Bool) { store(\.blocksGoodsDynamics, isEnabled,
        key: Self.blocksGoodsDynamicsKey) }
    func setBlocksGoodsComments(_ isEnabled: Bool) { store(\.blocksGoodsComments, isEnabled,
        key: Self.blocksGoodsCommentsKey) }
    func setBlocksPinnedLotteryComments(_ isEnabled: Bool) {
        store(\.blocksPinnedLotteryComments, isEnabled, key: Self.blocksPinnedLotteryCommentsKey)
    }
    var commentFilterPolicy: BiliCommentFilterPolicy {
        BiliCommentFilterPolicy(blocksGoodsComments: blocksGoodsComments,
            blocksPinnedLotteryComments: blocksPinnedLotteryComments, blocksAtOnlyComments: blocksAtOnlyComments,
            blockedAtMentionLimit: blockedCommentAtLimit, blockedKeywords: blockedCommentKeywords,
            blockedAuthorMIDs: blockedCommentAuthorMIDs)
    }
    func setBlocksAtOnlyComments(_ isEnabled: Bool) { store(\.blocksAtOnlyComments, isEnabled,
        key: Self.blocksAtOnlyCommentsKey) }
    func setBlockedCommentAtLimit(_ limit: Int) {
        store(\.blockedCommentAtLimit,
            Self.normalizedRecommendFilterValue(limit, supportedValues: Self.supportedBlockedCommentAtLimits),
            key: Self.blockedCommentAtLimitKey)
    }
    private func addKeyword(_ keyword: String, to keyPath: ReferenceWritableKeyPath<LibraryStore, [String]>,
        key: String) {
        guard let normalized = keyword.trimmedNil else { return }
        let folded = Self.foldedKeywordKey(normalized)
        guard !self[keyPath: keyPath].contains(where: { Self.foldedKeywordKey($0) == folded }) else { return }
        self[keyPath: keyPath].append(normalized)
        Self.persistStringArray(self[keyPath: keyPath], forKey: key, in: userDefaults)
    }
    private func removeKeyword(_ keyword: String, from keyPath: ReferenceWritableKeyPath<LibraryStore, [String]>,
        key: String) {
        let folded = Self.foldedKeywordKey(keyword)
        let updated = self[keyPath: keyPath].filter { Self.foldedKeywordKey($0) != folded }
        guard updated.count != self[keyPath: keyPath].count else { return }
        self[keyPath: keyPath] = updated
        Self.persistStringArray(updated, forKey: key, in: userDefaults)
    }
    private func clearKeywords(_ keyPath: ReferenceWritableKeyPath<LibraryStore, [String]>, key: String) {
        guard !self[keyPath: keyPath].isEmpty else { return }
        self[keyPath: keyPath] = []
        userDefaults.removeObject(forKey: key)
    }
    func addBlockedCommentKeyword(_ keyword: String) {
        addKeyword(keyword, to: \.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey)
    }
    func removeBlockedCommentKeyword(_ keyword: String) {
        removeKeyword(keyword, from: \.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey)
    }
    func clearBlockedCommentKeywords() {
        clearKeywords(\.blockedCommentKeywords, key: Self.blockedCommentKeywordsKey)
    }
    func addBlockedCommentAuthorMID(_ mid: Int64) {
        guard mid > 0, blockedCommentAuthorMIDs.insert(mid).inserted else { return }
        Self.persistStringArray(blockedCommentAuthorMIDs.sorted().map(String.init),
            forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }
    func removeBlockedCommentAuthorMID(_ mid: Int64) {
        guard blockedCommentAuthorMIDs.remove(mid) != nil else { return }
        Self.persistStringArray(blockedCommentAuthorMIDs.sorted().map(String.init),
            forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }
    func syncBlockedCommentAuthorMIDs(_ mids: Set<Int64>) {
        let valid = Set(mids.filter { $0 > 0 })
        guard valid != blockedCommentAuthorMIDs else { return }
        blockedCommentAuthorMIDs = valid
        Self.persistStringArray(valid.sorted().map(String.init), forKey: Self.blockedCommentAuthorMIDsKey,
            in: userDefaults)
    }
    func setDefaultCommentSort(_ sort: CommentSort) { storeRaw(\.defaultCommentSort, sort,
        key: Self.defaultCommentSortKey) }
    func setDefaultCommentReplySort(_ sort: CommentSort) { storeRaw(\.defaultCommentReplySort, sort,
        key: Self.defaultCommentReplySortKey) }
    func setCommentBodyCollapseLineLimit(_ lineLimit: Int) {
        store(\.commentBodyCollapseLineLimit, Self.normalizedCommentCollapseLineLimit(lineLimit),
            key: Self.commentBodyCollapseLineLimitKey)
    }
    func setCommentInlineReplyExpandThreshold(_ threshold: Int) {
        store(\.commentInlineReplyExpandThreshold, CommentInlineReplyExpandPolicy.normalizedThreshold(threshold),
            key: Self.commentInlineReplyExpandThresholdKey)
    }
    func setDefaultCommentReplySheetViewMode(_ mode: CommentReplySheetViewMode) {
        storeRaw(\.defaultCommentReplySheetViewMode, mode, key: Self.defaultCommentReplySheetViewModeKey)
    }
    func setBlocksChargingVideos(_ isEnabled: Bool) { store(\.blocksChargingVideos, isEnabled,
        key: Self.blocksChargingVideosKey) }
    func addBlockedDynamicKeyword(_ keyword: String) {
        addKeyword(keyword, to: \.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey)
    }
    func removeBlockedDynamicKeyword(_ keyword: String) {
        removeKeyword(keyword, from: \.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey)
    }
    func clearBlockedDynamicKeywords() {
        clearKeywords(\.blockedDynamicKeywords, key: Self.blockedDynamicKeywordsKey)
    }
    func setRecommendMinimumDurationSeconds(_ seconds: Int) {
        store(\.recommendMinimumDurationSeconds,
            Self.normalizedRecommendFilterValue(seconds, supportedValues: Self.supportedRecommendMinimumDurations),
            key: Self.recommendMinimumDurationSecondsKey)
    }
    func setRecommendMinimumViewCount(_ count: Int) {
        store(\.recommendMinimumViewCount,
            Self.normalizedRecommendFilterValue(count, supportedValues: Self.supportedRecommendMinimumViews),
            key: Self.recommendMinimumViewCountKey)
    }
    func setRecommendMinimumLikeRatioPercent(_ percent: Int) {
        store(\.recommendMinimumLikeRatioPercent,
            Self.normalizedRecommendFilterValue(percent, supportedValues: Self.supportedRecommendMinimumLikeRatios),
            key: Self.recommendMinimumLikeRatioPercentKey)
    }
    func setAppliesRecommendFiltersToRelatedVideos(_ isEnabled: Bool) {
        store(\.appliesRecommendFiltersToRelatedVideos, isEnabled, key: Self.appliesRecommendFiltersToRelatedVideosKey)
    }
    func addBlockedRecommendKeyword(_ keyword: String) {
        addKeyword(keyword, to: \.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func removeBlockedRecommendKeyword(_ keyword: String) {
        removeKeyword(keyword, from: \.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func clearBlockedRecommendKeywords() {
        clearKeywords(\.blockedRecommendKeywords, key: Self.blockedRecommendKeywordsKey)
    }
    func setDanmakuEnabled(_ isEnabled: Bool) { store(\.danmakuEnabled, isEnabled, key: Self.danmakuEnabledKey) }
    func setDanmakuSettings(_ settings: DanmakuSettings) {
        let normalized = settings.normalized
        danmakuSettings = normalized
        if let data = try? JSONEncoder.bili.encode(normalized) { userDefaults.set(data, forKey: Self.danmakuSettingsKey) }
    }
    func setDanmakuSendStyle(_ style: DanmakuSendStylePreference) {
        let normalized = style.normalized
        guard danmakuSendStyle != normalized else { return }
        danmakuSendStyle = normalized
        if let data = try? JSONEncoder.bili.encode(normalized) { userDefaults.set(data, forKey: Self.danmakuSendStyleKey) }
    }
    func setSponsorBlockEnabled(_ isEnabled: Bool) { store(\.sponsorBlockEnabled, isEnabled,
        key: Self.sponsorBlockEnabledKey) }
    var sponsorBlockConfig: SponsorBlockConfig {
        SponsorBlockConfig(
            isEnabled: sponsorBlockEnabled, dataSourceMode: sponsorBlockDataSourceMode,
            customServerURL: sponsorBlockServerURL, enabledCategories: sponsorBlockEnabledCategories,
            localChaptersEnabled: sponsorBlockLocalChaptersEnabled,
            localCommentsEnabled: sponsorBlockLocalCommentsEnabled,
            localDanmakuEnabled: sponsorBlockLocalDanmakuEnabled,
            localSubtitlesEnabled: sponsorBlockLocalSubtitlesEnabled)
    }
    func setSponsorBlockDataSourceMode(_ mode: SponsorBlockDataSourceMode) {
        guard sponsorBlockDataSourceMode != mode else { return }
        sponsorBlockDataSourceMode = mode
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
        sponsorBlockServerURL = nextValue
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
        sponsorBlockEnabledCategories = next
        userDefaults.set(next.map(\.rawValue).sorted(), forKey: Self.sponsorBlockEnabledCategoriesKey)
    }
    func setSponsorBlockLocalChaptersEnabled(_ isEnabled: Bool) {
        store(\.sponsorBlockLocalChaptersEnabled, isEnabled, key: Self.sponsorBlockLocalChaptersEnabledKey)
    }
    func setSponsorBlockLocalCommentsEnabled(_ isEnabled: Bool) {
        store(\.sponsorBlockLocalCommentsEnabled, isEnabled, key: Self.sponsorBlockLocalCommentsEnabledKey)
    }
    func setSponsorBlockLocalDanmakuEnabled(_ isEnabled: Bool) {
        store(\.sponsorBlockLocalDanmakuEnabled, isEnabled, key: Self.sponsorBlockLocalDanmakuEnabledKey)
    }
    func setSponsorBlockLocalSubtitlesEnabled(_ isEnabled: Bool) {
        store(\.sponsorBlockLocalSubtitlesEnabled, isEnabled, key: Self.sponsorBlockLocalSubtitlesEnabledKey)
    }
    var allowsPictureInPictureController: Bool { pictureInPictureEnabled || autoPictureInPictureOnExitEnabled }
    func setPictureInPictureEnabled(_ isEnabled: Bool) { store(\.pictureInPictureEnabled, isEnabled,
        key: Self.pictureInPictureEnabledKey) }
    func setAutoPictureInPictureOnExitEnabled(_ isEnabled: Bool) {
        store(\.autoPictureInPictureOnExitEnabled, isEnabled, key: Self.autoPictureInPictureOnExitEnabledKey)
    }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        store(\.backgroundPlaybackEnabled, isEnabled, key: Self.backgroundPlaybackEnabledKey)
    }
    func setPlayerPerformanceOverlayEnabled(_ isEnabled: Bool) {
        store(\.playerPerformanceOverlayEnabled, isEnabled, key: Self.playerPerformanceOverlayEnabledKey)
        if !isEnabled, userDefaults === UserDefaults.standard {
            PlaybackHitchMonitor.shared.stopIfMonitoringDisabled(userDefaults: userDefaults)
        }
    }
    func setResourceLoadingResumePacketWarmupEnabled(_ isEnabled: Bool) {
        store(\.resourceLoadingResumePacketWarmupEnabled, isEnabled,
            key: Self.resourceLoadingResumePacketWarmupEnabledKey)
    }
    func setPlaybackPlayableFallbackDeadlineExperimentEnabled(_ isEnabled: Bool) {
        store(\.playbackPlayableFallbackDeadlineExperimentEnabled, isEnabled,
            key: Self.playbackPlayableFallbackDeadlineExperimentEnabledKey)
    }
    var usesNativePlaybackSurface: Bool { true }
    var usesSystemNativePlaybackControlsUI: Bool { false }
    var usesCustomPlaybackControlsOverlay: Bool { true }
    func setVideoRotationFrameReportOverlayEnabled(_ isEnabled: Bool) {
        store(\.videoRotationFrameReportOverlayEnabled, isEnabled, key: Self.videoRotationFrameReportOverlayEnabledKey)
    }
    func setVideoDetailNavigationLatencyDiagnosticsEnabled(_ isEnabled: Bool) {
        store(\.videoDetailNavigationLatencyDiagnosticsEnabled, isEnabled,
            key: Self.videoDetailNavigationLatencyDiagnosticsEnabledKey)
    }
    func setPlayerControlEdgeScrimEnabled(_ isEnabled: Bool) {
        store(\.playerControlEdgeScrimEnabled, isEnabled, key: Self.playerControlEdgeScrimEnabledKey)
    }
    func setShowsVideoDetailNetworkDiagnosticsButton(_ isEnabled: Bool) {
        store(\.showsVideoDetailNetworkDiagnosticsButton, isEnabled,
            key: Self.showsVideoDetailNetworkDiagnosticsButtonKey)
    }
    func setShowsVideoDetailPinnedProgressBar(_ isEnabled: Bool) {
        store(\.showsVideoDetailPinnedProgressBar, isEnabled, key: Self.showsVideoDetailPinnedProgressBarKey)
    }
    static func storedPortraitFeedControlsPinned(userDefaults: UserDefaults = .standard) -> Bool {
        guard userDefaults.object(forKey: Self.portraitFeedControlsPinnedKey) != nil else {
            return Self.defaultPortraitFeedControlsPinned
        }
        return userDefaults.bool(forKey: Self.portraitFeedControlsPinnedKey)
    }

    func setPortraitFeedControlsPinned(_ isPinned: Bool) {
        store(\.portraitFeedControlsPinned, isPinned, key: Self.portraitFeedControlsPinnedKey)
    }
    func setPortraitFeedAutoAdvanceEnabled(_ isEnabled: Bool) {
        store(\.portraitFeedAutoAdvanceEnabled, isEnabled, key: Self.portraitFeedAutoAdvanceEnabledKey)
    }
    func setPortraitFeedVerticalOnlyEnabled(_ isEnabled: Bool) {
        store(\.portraitFeedVerticalOnlyEnabled, isEnabled, key: Self.portraitFeedVerticalOnlyEnabledKey)
    }
    func setVideoDetailAutoplayEnabled(_ isEnabled: Bool) {
        store(\.videoDetailAutoplayEnabled, isEnabled, key: Self.videoDetailAutoplayEnabledKey)
    }
    func setVideoDetailLandscapeRotationAutoFullscreenEnabled(_ isEnabled: Bool) {
        store(\.videoDetailLandscapeRotationAutoFullscreenEnabled, isEnabled,
            key: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey)
    }
    func setVideoDetailDefaultExpandDescriptionEnabled(_ isEnabled: Bool) {
        store(\.videoDetailDefaultExpandDescriptionEnabled, isEnabled,
            key: Self.videoDetailDefaultExpandDescriptionEnabledKey)
    }
    func setVideoDetailSwipeTabSwitchEnabled(_ isEnabled: Bool) {
        store(\.videoDetailSwipeTabSwitchEnabled, isEnabled, key: Self.videoDetailSwipeTabSwitchEnabledKey)
    }
    func setVideoDetailPortraitDefaultStandardAspectEnabled(_ isEnabled: Bool) {
        store(\.videoDetailPortraitDefaultStandardAspectEnabled, isEnabled,
            key: Self.videoDetailPortraitDefaultStandardAspectEnabledKey)
    }
    func setLiveRoomPortraitDefaultStandardAspectEnabled(_ isEnabled: Bool) {
        store(\.liveRoomPortraitDefaultStandardAspectEnabled, isEnabled,
            key: Self.liveRoomPortraitDefaultStandardAspectEnabledKey)
    }
    func setVideoDetailDefaultContentTab(_ tab: VideoDetailContentTab) {
        storeRaw(\.videoDetailDefaultContentTab, tab, key: Self.videoDetailDefaultContentTabKey)
    }
    func setVideoPlaybackOrder(_ order: VideoPlaybackOrder) {
        storeRaw(\.videoPlaybackOrder, order, key: Self.videoPlaybackOrderKey)
    }
    func setVideoListenPlaybackOrder(_ order: VideoListenPlaybackOrder) {
        storeRaw(\.videoListenPlaybackOrder, order, key: Self.videoListenPlaybackOrderKey)
    }
    func setVideoSubtitlePreference(_ preference: VideoSubtitlePreference) {
        storeRaw(\.videoSubtitlePreference, preference, key: Self.videoSubtitlePreferenceKey)
    }
    func setVideoListenPlaylistSortOrder(_ order: VideoListenPlaylistSortOrder) {
        storeRaw(\.videoListenPlaylistSortOrder, order, key: Self.videoListenPlaylistSortOrderKey)
    }
    func setIncognitoModeEnabled(_ isEnabled: Bool) { store(\.incognitoModeEnabled, isEnabled,
        key: Self.incognitoModeEnabledKey) }
    func setGuestModeEnabled(_ isEnabled: Bool) { store(\.guestModeEnabled, isEnabled, key: Self.guestModeEnabledKey) }
    @available(*, deprecated, message: "Multi-account routing is always enabled")
    func setMultiAccountExperimentEnabled(_ isEnabled: Bool) {
        if isEnabled { userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey) }
    }
    func recordAccountLibraryChange(purpose: BiliAccountPurpose = .interaction) {
        accountLibraryChangeRevision &+= 1
        if purpose == .historyRead {
            accountWatchLaterChangeRevision &+= 1
        } else { accountFavoriteChangeRevision &+= 1 }
    }
    func accountLibraryRevision(for purpose: BiliAccountPurpose) -> Int {
        purpose == .historyRead ? accountWatchLaterChangeRevision : accountFavoriteChangeRevision
    }
    func cachedWatchLaterContains(aid: Int?, bvid: String?, accountMID: Int?, credentialVersion: Int,
        cookieHeader: String) -> Bool? {
        guard let cache = watchLaterMembershipCache, cache.accountMID == accountMID,
            cache.credentialVersion == credentialVersion, cache.cookieHeader == cookieHeader
        else { return nil }
        if let aid, aid > 0 { return cache.aids.contains(aid) }
        guard let normalizedBVID = bvid?.trimmedNil?.lowercased() else { return nil }
        return cache.aidlessBVIDs.contains(normalizedBVID) || cache.bvidsByAID.values.contains(normalizedBVID)
    }
    func updateWatchLaterMembership(entries: [AccountVideoEntry], accountMID: Int?, credentialVersion: Int,
        cookieHeader: String) {
        var aids = Set<Int>()
        var bvidsByAID = [Int: String]()
        var aidlessBVIDs = Set<String>()
        for entry in entries {
            let normalizedBVID = entry.bvid.trimmedNil?.lowercased() ?? ""
            if let aid = entry.aid, aid > 0 {
                aids.insert(aid)
                if !normalizedBVID.isEmpty { bvidsByAID[aid] = normalizedBVID }
            } else if !normalizedBVID.isEmpty { aidlessBVIDs.insert(normalizedBVID) }
        }
        watchLaterMembershipCache = WatchLaterMembershipCache(
            accountMID: accountMID, credentialVersion: credentialVersion, cookieHeader: cookieHeader,
            aids: aids, bvidsByAID: bvidsByAID, aidlessBVIDs: aidlessBVIDs)
    }
    func applyWatchLaterMutation(addedAIDs: [Int], removedAIDs: [Int], accountMID: Int?, credentialVersion: Int,
        cookieHeader: String) {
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
    func setDynamicCommentHitAreaVisualizationExperimentEnabled(_ isEnabled: Bool) {
        store(\.dynamicCommentHitAreaVisualizationExperimentEnabled, isEnabled,
            key: Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey)
    }
    func blockHomeRecommendationUP(mid: Int64, name: String? = nil) {
        guard mid > 0 else { return }
        if let name = name?.trimmedNil, name != "Unknown" { blockedHomeRecommendationUPNames[String(mid)] = name }
        blockedHomeRecommendationUPMIDs.insert(mid)
        persistBlockedHomeRecommendationUPs()
    }
    func updateBlockedHomeRecommendationUPName(mid: Int64, name: String) {
        guard blockedHomeRecommendationUPMIDs.contains(mid), let trimmed = name.trimmedNil, trimmed != "Unknown" else { return }
        blockedHomeRecommendationUPNames[String(mid)] = trimmed
        persistBlockedHomeRecommendationUPs()
    }
    func unblockHomeRecommendationUP(mid: Int64) {
        guard blockedHomeRecommendationUPMIDs.remove(mid) != nil else { return }
        blockedHomeRecommendationUPNames.removeValue(forKey: String(mid))
        persistBlockedHomeRecommendationUPs()
    }
    func containsBlockedHomeRecommendationUP(mid: Int64) -> Bool { blockedHomeRecommendationUPMIDs.contains(mid) }
    private func persistBlockedHomeRecommendationUPs() {
        userDefaults.set(blockedHomeRecommendationUPNames, forKey: Self.blockedHomeRecommendationUPNamesKey)
        userDefaults.set(blockedHomeRecommendationUPMIDs.sorted().map(String.init),
            forKey: Self.blockedHomeRecommendationUPMIDsKey)
    }
    func setVideoDetailActionButtonStyle(_ style: VideoDetailActionButtonStyle) {
        storeRaw(\.videoDetailActionButtonStyle, style, key: Self.videoDetailActionButtonStyleKey)
    }
    func setShowsVideoDetailActionCounts(_ isEnabled: Bool) {
        store(\.showsVideoDetailActionCounts, isEnabled, key: Self.showsVideoDetailActionCountsKey)
    }
    private static func boolValue(forKey key: String, in userDefaults: UserDefaults) -> Bool? {
        if let value = userDefaults.object(forKey: key) as? Bool { return value }
        switch (userDefaults.object(forKey: key) as? String)?.trimmedNil?.lowercased() {
        case "1", "true", "yes", "y": return true
        case "0", "false", "no", "n": return false
        default: return nil
        }
    }
    func setShowsTabBarLabels(_ isEnabled: Bool) {
        store(\.showsTabBarLabels, isEnabled, key: Self.showsTabBarLabelsKey)
    }
    func setBottomScrollEdgeBlurEnabled(_ isEnabled: Bool) {
        store(\.bottomScrollEdgeBlurEnabled, isEnabled, key: BottomScrollEdgeBlurPolicy.storageKey)
    }
    func setMinimizesTabBarOnScroll(_ isEnabled: Bool) {
        store(\.minimizesTabBarOnScroll, isEnabled, key: Self.minimizesTabBarOnScrollKey)
    }
    func setDuoBarAxis(_ axis: DuoBarAxisPreference) {
        storeRaw(\.duoBarAxis, axis, key: Self.duoBarAxisKey)
        userDefaults.set(axis.rawValue, forKey: Self.duoOuterBarAxisKey)
        userDefaults.set(axis.rawValue, forKey: Self.duoInnerBarAxisKey)
    }
    func setDuoOuterBarAxis(_ axis: DuoBarAxisPreference) {
        setDuoBarAxis(axis)
    }
    func setDuoInnerBarAxis(_ axis: DuoBarAxisPreference) {
        setDuoBarAxis(axis)
    }
    func setHidesDuoVerticalRailDanmakuButton(_ isHidden: Bool) {
        store(\.hidesDuoVerticalRailDanmakuButton, isHidden, key: Self.hidesDuoVerticalRailDanmakuButtonKey)
    }
    func setRemoteImageClarityPreset(_ preset: RemoteImageClarityPreset) {
        storeRaw(\.remoteImageClarityPreset, preset, key: Self.remoteImageClarityPresetKey)
    }
    func setShowsVideoCoverDurationBadges(_ isEnabled: Bool) {
        store(\.showsVideoCoverDurationBadges, isEnabled, key: Self.videoCoverDurationBadgesEnabledKey)
    }
    func setShowsVideoCoverStats(_ isEnabled: Bool) {
        store(\.showsVideoCoverStats, isEnabled, key: VideoCoverStatsSettings.storageKey)
    }
    func setVideoCoverAspectRatio(_ aspectRatio: VideoCoverAspectRatio) {
        storeRaw(\.videoCoverAspectRatio, aspectRatio, key: VideoCoverAspectRatio.storageKey)
    }
    func setPadGridColumnDensity(_ density: PadGridColumnDensity) {
        storeRaw(\.padGridColumnDensity, density, key: PadGridColumnDensity.storageKey)
    }
    func setRemoteImageDiagnosticsEnabled(_ isEnabled: Bool) {
        remoteImageDiagnosticsEnabled = isEnabled
        RemoteImageDiagnosticsSettings.setEnabled(isEnabled, in: userDefaults)
        RemoteImageDisplayMemoryCache.shared.resetDiagnostics()
        RemoteImageCDNHealthMemory.shared.resetDiagnostics()
        Task { @MainActor [weak self] in
            guard let self, self.remoteImageDiagnosticsEnabled == isEnabled else { return }
            await RemoteImageCache.shared.resetDiagnostics()
            await RemoteImageLoadSuppressionGate.shared.resetDiagnostics()
        }
    }
    func setForce120HzScrollingEnabled(_ isEnabled: Bool) {
        force120HzScrollingEnabled = isEnabled
        RefreshRateManager.shared.setForce120HzEnabled(isEnabled)
    }
    func setRootTab(_ tab: AppTab, isVisible: Bool) {
        guard tab.canHideFromRootTabBar else { return }
        var tabs = visibleRootTabs
        if isVisible {
            guard !tabs.contains(tab), tabs.count < AppTab.maxVisibleTabCount else { return }
            if tab == .search {
                tabs.append(.search)
            } else {
                let canonicalOrder = AppTab.configurableTabs
                let targetIndex = canonicalOrder.firstIndex(of: tab) ?? canonicalOrder.count
                let searchIndex = tabs.firstIndex(of: .search) ?? tabs.count
                let predecessorIndex = tabs[..<searchIndex].lastIndex { existing in
                    existing != .search && (canonicalOrder.firstIndex(of: existing) ?? .max) < targetIndex
                }
                let insertionIndex = min(searchIndex, predecessorIndex.map { $0 + 1 } ?? 0)
                tabs.insert(tab, at: insertionIndex)
            }
        } else {
            guard tabs.contains(tab), tabs.count > 1 else { return }
            tabs.removeAll { $0 == tab }
        }
        setVisibleRootTabs(tabs)
    }
    func moveReorderableRootTabs(fromOffsets: IndexSet, toOffset: Int) {
        var updated = visibleRootTabs.filter(\.canReorderInRootTabBar)
        updated.move(fromOffsets: fromOffsets, toOffset: toOffset)
        if visibleRootTabs.contains(.search) { updated.append(.search) }
        setVisibleRootTabs(updated)
    }
    func resetVisibleRootTabs() { setVisibleRootTabs(AppTab.defaultVisibleTabs) }
    private func setVisibleRootTabs(_ tabs: [AppTab]) {
        let normalized = AppTab.normalizedVisibleTabs(tabs)
        guard normalized != visibleRootTabs else { return }
        visibleRootTabs = normalized
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleRootTabsKey)
    }
    static func storedVisibleHomePageOptions(userDefaults: UserDefaults = .standard) -> [HomePageOption] {
        HomePageOption.normalizedVisibleOptions(userDefaults.stringArray(forKey: Self.visibleHomePageOptionsKey))
    }
    static func storedDefaultHomePageOption(userDefaults: UserDefaults = .standard) -> HomePageOption {
        let visible = storedVisibleHomePageOptions(userDefaults: userDefaults)
        return HomePageOption.normalizedDefaultPage(
            userDefaults.string(forKey: Self.defaultHomePageOptionKey), visibleOptions: visible)
    }
    func setHomePageOption(_ option: HomePageOption, isVisible: Bool) {
        var options = visibleHomePageOptions
        if isVisible {
            guard !options.contains(option) else { return }
            let defaultIndex = HomePageOption.defaultOrder.firstIndex(of: option) ?? options.count
            let insertionIndex = options.firstIndex {
                (HomePageOption.defaultOrder.firstIndex(of: $0) ?? .max) > defaultIndex
            } ?? options.count
            options.insert(option, at: insertionIndex)
        } else {
            guard options.contains(option) else { return }
            if option.isBaseFeedPage, options.filter(\.isBaseFeedPage).count <= 1 { return }
            options.removeAll { $0 == option }
        }
        setVisibleHomePageOptions(options)
    }
    func moveVisibleHomePageOptions(fromOffsets: IndexSet, toOffset: Int) {
        var options = visibleHomePageOptions
        options.move(fromOffsets: fromOffsets, toOffset: toOffset)
        setVisibleHomePageOptions(options)
    }
    func setDefaultHomePageOption(_ option: HomePageOption) {
        let normalized = HomePageOption.normalizedDefaultPage(option.rawValue, visibleOptions: visibleHomePageOptions)
        guard normalized != defaultHomePageOption else { return }
        defaultHomePageOption = normalized
        userDefaults.set(normalized.rawValue, forKey: Self.defaultHomePageOptionKey)
    }
    func setDailyPicksPerRegionCount(_ count: Int) {
        let clamped = DailyPicksScoringConfiguration.clampedItemsPerRegion(count)
        guard clamped != dailyPicksPerRegionCount else { return }
        dailyPicksPerRegionCount = clamped
        userDefaults.set(clamped, forKey: Self.dailyPicksPerRegionCountKey)
    }
    func setDailyPicksRecommendationStyle(_ style: DailyPicksRecommendationStyle) {
        guard style != dailyPicksRecommendationStyle else { return }
        dailyPicksRecommendationStyle = style
        userDefaults.set(style.rawValue, forKey: Self.dailyPicksRecommendationStyleKey)
    }
    func resetHomePageCustomization() {
        setVisibleHomePageOptions(HomePageOption.defaultOrder)
        setDefaultHomePageOption(HomePageOption.defaultDefaultPage)
    }
    private func setVisibleHomePageOptions(_ options: [HomePageOption]) {
        let normalized = HomePageOption.normalizedVisibleOptions(options.map(\.rawValue))
        if normalized != visibleHomePageOptions {
            visibleHomePageOptions = normalized
            userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleHomePageOptionsKey)
        }
        let normalizedDefault = HomePageOption.normalizedDefaultPage(
            defaultHomePageOption.rawValue, visibleOptions: normalized)
        if normalizedDefault != defaultHomePageOption {
            defaultHomePageOption = normalizedDefault
            userDefaults.set(normalizedDefault.rawValue, forKey: Self.defaultHomePageOptionKey)
        }
    }
    func setDynamicFeedTab(_ kind: DynamicFeedKind, isVisible: Bool) {
        var kinds = visibleDynamicFeedKinds
        if isVisible {
            guard !kinds.contains(kind) else { return }
            let defaultIndex = DynamicFeedKind.defaultOrder.firstIndex(of: kind) ?? kinds.count
            let insertionIndex = kinds.firstIndex {
                (DynamicFeedKind.defaultOrder.firstIndex(of: $0) ?? .max) > defaultIndex
            } ?? kinds.count
            kinds.insert(kind, at: insertionIndex)
        } else {
            guard kinds.contains(kind), kinds.count > 1 else { return }
            kinds.removeAll { $0 == kind }
        }
        setVisibleDynamicFeedKinds(kinds)
    }
    func moveDynamicFeedKinds(fromOffsets: IndexSet, toOffset: Int) {
        var kinds = visibleDynamicFeedKinds
        kinds.move(fromOffsets: fromOffsets, toOffset: toOffset)
        setVisibleDynamicFeedKinds(kinds)
    }
    func resetDynamicFeedTabs() { setVisibleDynamicFeedKinds(DynamicFeedKind.defaultOrder) }
    private func setVisibleDynamicFeedKinds(_ kinds: [DynamicFeedKind]) {
        let normalized = DynamicFeedKind.normalizedVisibleKinds(kinds.map(\.rawValue))
        guard normalized != visibleDynamicFeedKinds else { return }
        visibleDynamicFeedKinds = normalized
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleDynamicFeedKindsKey)
    }
    func setDynamicFeedLayoutMode(_ mode: DynamicFeedLayoutMode, isVisible: Bool) {
        var modes = visibleDynamicFeedLayoutModes
        if isVisible {
            if !modes.contains(mode) {
                let allowed = Set(modes).union([mode])
                modes = DynamicFeedLayoutMode.defaultOrder.filter { allowed.contains($0) }
            }
        } else {
            guard modes.count > 1 else { return }
            modes.removeAll { $0 == mode }
        }
        setVisibleDynamicFeedLayoutModes(modes)
    }
    func resetDynamicFeedLayoutModes() {
        setVisibleDynamicFeedLayoutModes(DynamicFeedLayoutMode.defaultOrder)
    }
    private func setVisibleDynamicFeedLayoutModes(_ modes: [DynamicFeedLayoutMode]) {
        let normalized = DynamicFeedLayoutMode.normalizedVisibleModes(modes.map(\.rawValue))
        guard normalized != visibleDynamicFeedLayoutModes else { return }
        visibleDynamicFeedLayoutModes = normalized
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleDynamicFeedLayoutModesKey)
        let fallbackMode = normalized.first ?? Self.defaultDynamicFeedLayoutMode
        if !normalized.contains(dynamicFeedDefaultLayoutMode) {
            dynamicFeedDefaultLayoutMode = fallbackMode
            userDefaults.set(fallbackMode.rawValue, forKey: Self.dynamicFeedDefaultLayoutModeKey)
        }
        if !normalized.contains(dynamicFeedLayoutMode) {
            dynamicFeedLayoutMode = dynamicFeedDefaultLayoutMode
        }
    }
    func setDynamicFeedDefaultLayoutMode(_ mode: DynamicFeedLayoutMode) {
        if !visibleDynamicFeedLayoutModes.contains(mode) {
            setDynamicFeedLayoutMode(mode, isVisible: true)
        }
        dynamicFeedDefaultLayoutMode = mode
        dynamicFeedLayoutMode = mode
        userDefaults.set(mode.rawValue, forKey: Self.dynamicFeedDefaultLayoutModeKey)
    }
    func setDynamicFeedLayoutMode(_ mode: DynamicFeedLayoutMode) {
        let resolvedMode =
            visibleDynamicFeedLayoutModes.contains(mode)
            ? mode
            : (visibleDynamicFeedLayoutModes.first ?? Self.defaultDynamicFeedLayoutMode)
        dynamicFeedLayoutMode = resolvedMode
    }
    func resetDynamicFeedLayoutModeToDefault() {
        if dynamicFeedLayoutMode != dynamicFeedDefaultLayoutMode { dynamicFeedLayoutMode =
            dynamicFeedDefaultLayoutMode }
    }
    func syncDynamicFeedLayoutModeOnTabSelectionChange(
        from previousTab: AppTab, to nextTab: AppTab, isDynamicDetailPresented: Bool) {
        if nextTab == .dynamic, previousTab != .dynamic,
            !isDynamicDetailPresented { resetDynamicFeedLayoutModeToDefault() }
    }
    func setHomeFeedLayout(_ layout: HomeFeedLayout) { storeRaw(\.homeFeedLayout, layout, key: Self.homeFeedLayoutKey) }
    func setHomeVideoPlaybackMode(_ mode: HomeVideoPlaybackMode) {
        storeRaw(\.homeVideoPlaybackMode, mode, key: Self.homeVideoPlaybackModeKey)
    }
    func setPortraitFeedStreamSourcePreference(_ preference: PortraitFeedStreamSourcePreference) {
        storeRaw(\.portraitFeedStreamSourcePreference, preference, key: Self.portraitFeedStreamSourcePreferenceKey)
    }
    func setShowsHotSearches(_ isEnabled: Bool) { store(\.showsHotSearches, isEnabled, key: Self.showsHotSearchesKey) }
    private static func normalizedPlaybackRate(_ rate: Double) -> Double {
        supportedPlaybackRates.contains(rate) ? rate : 1.0
    }
    private static func normalizedPlaybackHistorySyncThresholdSeconds(_ seconds: Int) -> Int {
        supportedPlaybackHistorySyncThresholdSeconds.contains(seconds)
            ? seconds : defaultPlaybackHistorySyncThresholdSeconds
    }
    private static func normalizedVideoQuality(_ quality: Int?) -> Int? {
        guard let quality, supportedVideoQualities.contains(quality) else { return nil }
        return quality
    }
    private static func normalizedLiveQuality(_ quality: Int?) -> Int? {
        guard let quality, supportedLiveQualities.contains(quality) else { return nil }
        return quality
    }
    private static func normalizedPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) -> Int {
        min(max(minutes, playbackCDNProbeRefreshIntervalRange.lowerBound),
            playbackCDNProbeRefreshIntervalRange.upperBound)
    }
    private static func normalizedVisibleRootTabs(_ rawValues: [String]?) -> [AppTab] {
        guard let rawValues, !rawValues.isEmpty else { return AppTab.defaultVisibleTabs }
        return AppTab.normalizedVisibleTabs(rawValues.compactMap(AppTab.init(rawValue:)))
    }
    static func videoQualityTitle(_ quality: Int?) -> String { BiliVideoQuality.title(for: quality) }
    static func liveQualityTitle(_ quality: Int?) -> String { LiveStreamQuality.preferenceTitle(for: quality) }
    private static func persistStringArray(_ values: [String], forKey key: String, in userDefaults: UserDefaults) {
        if values.isEmpty { userDefaults.removeObject(forKey: key) } else { userDefaults.set(values, forKey: key) }
    }
    private static func foldedKeywordKey(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
    private static func normalizedKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { keyword in
            guard let normalized = keyword.trimmedNil,
                seen.insert(foldedKeywordKey(normalized)).inserted else { return nil }
            return normalized
        }
    }
    private static func normalizedCommentCollapseLineLimit(_ value: Int?) -> Int {
        guard let value, supportedCommentCollapseLineLimits.contains(value) else {
            return defaultCommentBodyCollapseLineLimit
        }
        return value
    }
    private static func normalizedRecommendFilterValue(_ value: Int?, supportedValues: [Int]) -> Int {
        guard let value, supportedValues.contains(value) else { return supportedValues.first ?? 0 }
        return value
    }
}

nonisolated enum AppAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum VideoDetailActionButtonStyle: String, CaseIterable, Identifiable {
    case plain, liquidGlass
    var id: String { rawValue }
    var title: String { self == .plain ? "普通按钮" : "液态玻璃按钮" }
    var usesPlainStyle: Bool { self == .plain }
}

enum HomeFeedLayout: String, CaseIterable, Identifiable {
    case doubleColumn, borderedDoubleColumn, borderedSingleColumn, singleColumn
    var id: String { rawValue }
    var isDoubleColumn: Bool { self == .doubleColumn || self == .borderedDoubleColumn }
    var title: String {
        switch self {
        case .doubleColumn: "自适应布局"
        case .borderedDoubleColumn: "有边框自适应布局"
        case .borderedSingleColumn: "有边框单列"
        case .singleColumn: "单列"
        }
    }
    var systemImage: String {
        switch self {
        case .doubleColumn: "square.grid.2x2"
        case .borderedDoubleColumn: "square.grid.2x2.fill"
        case .borderedSingleColumn: "rectangle.grid.1x2.fill"
        case .singleColumn: "rectangle.grid.1x2"
        }
    }
}
