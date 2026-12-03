import Combine
import Foundation
import SwiftUI

struct StoredVideo: Identifiable, Codable, Hashable {
    var id: String { bvid }

    let bvid: String
    let aid: Int?
    let title: String
    let pic: String?
    let desc: String?
    let duration: Int?
    let pubdate: Int?
    let ownerMID: Int?
    let ownerName: String?
    let ownerFace: String?
    let viewCount: Int?
    let cid: Int?
    let savedAt: Date
    let playbackTime: TimeInterval?
    let playbackDuration: TimeInterval?

    init(
        video: VideoItem,
        savedAt: Date,
        cid: Int? = nil,
        playbackTime: TimeInterval? = nil,
        playbackDuration: TimeInterval? = nil
    ) {
        self.bvid = video.bvid
        self.aid = video.aid
        self.title = video.title
        self.pic = video.pic
        self.desc = video.desc
        self.duration = video.duration
        self.pubdate = video.pubdate
        self.ownerMID = video.owner?.mid
        self.ownerName = video.owner?.name
        self.ownerFace = video.owner?.face
        self.viewCount = video.stat?.view
        self.cid = cid ?? video.cid
        self.savedAt = savedAt
        self.playbackTime = playbackTime
        self.playbackDuration = playbackDuration
    }

    var videoItem: VideoItem {
        VideoItem(
            bvid: bvid,
            aid: aid,
            title: title,
            pic: pic,
            desc: desc,
            duration: duration,
            pubdate: pubdate,
            owner: owner,
            stat: VideoStat(view: viewCount, reply: nil, like: nil, coin: nil, favorite: nil),
            cid: cid,
            pages: nil,
            dimension: nil,
            historyResumeTime: resumeTime,
            historyCID: cid
        )
    }

    var resumeTime: TimeInterval? {
        guard let playbackTime,
            playbackTime >= TimeInterval(LibraryStore.defaultPlaybackHistorySyncThresholdSeconds)
        else { return nil }
        if let playbackDuration, playbackDuration > 0 {
            let remaining = playbackDuration - playbackTime
            guard remaining > 15, playbackTime / playbackDuration < 0.96 else { return nil }
        }
        return playbackTime
    }

    var playbackProgress: Double? {
        guard let playbackTime, playbackTime > 0 else { return nil }
        guard let playbackDuration, playbackDuration > 0 else { return nil }
        return min(max(playbackTime / playbackDuration, 0), 1)
    }

    private var owner: VideoOwner? {
        guard ownerMID != nil || ownerName != nil || ownerFace != nil else { return nil }
        return VideoOwner(mid: ownerMID ?? 0, name: ownerName ?? "", face: ownerFace)
    }
}

nonisolated struct StoredPlaybackProgress: Codable, Equatable, Sendable {
    let bvid: String
    let cid: Int?
    let playbackTime: TimeInterval
    let playbackDuration: TimeInterval?
    let updatedAt: Date
}

nonisolated enum DynamicFeedLayoutMode: String, CaseIterable, Identifiable, Sendable {
    case list
    case waterfall
    case uniformGrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list:
            return "经典列表"
        case .waterfall:
            return "瀑布流"
        case .uniformGrid:
            return "等高网格"
        }
    }

    var systemImage: String {
        switch self {
        case .list:
            return "list.bullet"
        case .waterfall:
            return "rectangle.3.group"
        case .uniformGrid:
            return "square.grid.2x2"
        }
    }

    var usesMultiColumnFeed: Bool {
        self == .waterfall || self == .uniformGrid
    }
}

nonisolated enum CommentReplySheetViewMode: String, CaseIterable, Identifiable, Sendable {
    case tree
    case linear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tree: "树状"
        case .linear: "线性"
        }
    }

    var systemImage: String {
        switch self {
        case .tree: "list.bullet.indent"
        case .linear: "list.bullet"
        }
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var appearanceMode: AppAppearanceMode
    @Published private(set) var appIconPreference: AppIconPreference
    @Published private(set) var appTintColorHex: String
    @Published private(set) var followsSystemFontSize: Bool
    @Published private(set) var manualFontSize: AppManualFontSize
    @Published private(set) var defaultPlaybackRate: Double
    @Published private(set) var playbackHistorySyncThresholdSeconds: Int
    @Published private(set) var preferredVideoQuality: Int?
    @Published private(set) var cellularPreferredVideoQuality: Int?
    @Published private(set) var playbackStreamSourcePreference: PlaybackStreamSourcePreference
    @Published private(set) var videoCodecPreference: VideoCodecPreference
    @Published private(set) var forceHardwareDecodeEnabled: Bool
    @Published private(set) var playerThreeZoneVerticalGestureEnabled: Bool
    @Published private(set) var playerPinchFullscreenGestureEnabled: Bool
    @Published private(set) var playerHighEnergyCurveEnabled: Bool
    @Published private(set) var playbackCDNPreference: PlaybackCDNPreference
    @Published private(set) var playbackCustomCDNHost: String?
    @Published private(set) var playbackCDNProbeRefreshPolicy: PlaybackCDNProbeRefreshPolicy
    @Published private(set) var playbackCDNProbeRefreshIntervalMinutes: Int
    @Published private(set) var playbackNetworkAddressFamilyPreference: PlaybackNetworkAddressFamilyPreference
    @Published private(set) var prefersBackupAudioURL: Bool
    @Published private(set) var playbackCDNProbeSnapshot: PlaybackCDNProbeSnapshot?
    @Published private(set) var blocksAdDynamics: Bool
    @Published private(set) var blocksGoodsDynamics: Bool
    @Published private(set) var blocksGoodsComments: Bool
    @Published private(set) var blocksAtOnlyComments: Bool
    @Published private(set) var blockedCommentAtLimit: Int
    @Published private(set) var blockedCommentKeywords: [String]
    @Published private(set) var blockedCommentAuthorMIDs: Set<Int64>
    @Published private(set) var defaultCommentSort: CommentSort
    @Published private(set) var defaultCommentReplySort: CommentSort
    @Published private(set) var commentBodyCollapseLineLimit: Int
    @Published private(set) var commentInlineReplyExpandThreshold: Int
    @Published private(set) var defaultCommentReplySheetViewMode: CommentReplySheetViewMode
    @Published private(set) var blocksChargingVideos: Bool
    @Published private(set) var blockedDynamicKeywords: [String]
    @Published private(set) var recommendMinimumDurationSeconds: Int
    @Published private(set) var recommendMinimumViewCount: Int
    @Published private(set) var recommendMinimumLikeRatioPercent: Int
    @Published private(set) var blockedRecommendKeywords: [String]
    @Published private(set) var appliesRecommendFiltersToRelatedVideos: Bool
    @Published private(set) var danmakuEnabled: Bool
    @Published private(set) var danmakuSettings: DanmakuSettings
    @Published private(set) var danmakuSendStyle: DanmakuSendStylePreference
    @Published private(set) var sponsorBlockEnabled: Bool
    @Published private(set) var pictureInPictureEnabled: Bool
    @Published private(set) var autoPictureInPictureOnExitEnabled: Bool
    @Published private(set) var backgroundPlaybackEnabled: Bool
    @Published private(set) var playerPerformanceOverlayEnabled: Bool
    @Published private(set) var resourceLoadingResumePacketWarmupEnabled: Bool
    @Published private(set) var playbackPlayableFallbackDeadlineExperimentEnabled: Bool
    @Published private(set) var videoRotationFrameReportOverlayEnabled: Bool
    @Published private(set) var videoDetailNavigationLatencyDiagnosticsEnabled: Bool
    @Published private(set) var playerControlEdgeScrimEnabled: Bool
    @Published private(set) var showsVideoDetailNetworkDiagnosticsButton: Bool
    @Published private(set) var showsVideoDetailPinnedProgressBar: Bool
    @Published private(set) var videoDetailAutoplayEnabled: Bool
    @Published private(set) var videoDetailLandscapeRotationAutoFullscreenEnabled: Bool
    @Published private(set) var videoDetailDefaultExpandDescriptionEnabled: Bool
    @Published private(set) var videoDetailSwipeTabSwitchEnabled: Bool
    @Published private(set) var videoDetailDefaultContentTab: VideoDetailContentTab
    @Published private(set) var videoPlaybackOrder: VideoPlaybackOrder
    @Published private(set) var videoListenPlaybackOrder: VideoListenPlaybackOrder
    @Published private(set) var videoListenPlaylistSortOrder: VideoListenPlaylistSortOrder
    @Published private(set) var videoSubtitlePreference: VideoSubtitlePreference
    @Published private(set) var incognitoModeEnabled: Bool
    @Published private(set) var guestModeEnabled: Bool
    @Published private(set) var multiAccountEnabled: Bool
    @available(*, deprecated, message: "Use multiAccountEnabled")
    var multiAccountExperimentEnabled: Bool { multiAccountEnabled }
    @Published private(set) var blockedHomeRecommendationUPMIDs: Set<Int64>
    @Published private(set) var blockedHomeRecommendationUPNames: [String: String]
    @Published private(set) var accountLibraryChangeRevision = 0
    @Published private(set) var accountFavoriteChangeRevision = 0
    @Published private(set) var accountWatchLaterChangeRevision = 0
    @Published private(set) var dynamicCommentHitAreaVisualizationExperimentEnabled: Bool
    @Published private(set) var videoDetailActionButtonStyle: VideoDetailActionButtonStyle
    @Published private(set) var minimizesTabBarOnScroll: Bool
    @Published private(set) var liquidGlassStylePreference: AppLiquidGlassStylePreference
    @Published private(set) var remoteImageClarityPreset: RemoteImageClarityPreset
    @Published private(set) var videoCoverBadgeShadowOpacity: Double
    @Published private(set) var videoCoverBottomScrimEnabled: Bool
    @Published private(set) var showsVideoCoverDurationBadges: Bool
    @Published private(set) var showsVideoCoverStats: Bool
    @Published private(set) var remoteImageDiagnosticsEnabled: Bool
    @Published private(set) var force120HzScrollingEnabled: Bool
    @Published private(set) var visibleRootTabs: [AppTab]
    @Published private(set) var visibleDynamicFeedKinds: [DynamicFeedKind]
    @Published private(set) var dynamicFeedDefaultLayoutMode: DynamicFeedLayoutMode
    @Published private(set) var dynamicFeedLayoutMode: DynamicFeedLayoutMode
    @Published private(set) var homeFeedLayout: HomeFeedLayout
    @Published private(set) var homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference
    @Published private(set) var showsHotSearches: Bool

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
    private static let appIconPreferenceKey = "cc.bili.appearance.appIconPreference.v1"
    private static let appTintColorHexKey = "cc.bili.appearance.tintColorHex.v1"
    private static let followsSystemFontSizeKey = "cc.bili.appearance.followsSystemFontSize.v1"
    private static let manualFontSizeKey = "cc.bili.appearance.manualFontSize.v1"
    private static let appTintColorDefaultMigrationKey = "cc.bili.appearance.tintColorDefaultPinkMigration.v1"
    private static let appTintColorDefaultToneMigrationKey = "cc.bili.appearance.tintColorDefaultToneMigration.v2"
    private static let appTintColorPreviousDefaultMigrationKey =
        "cc.bili.appearance.tintColorPreviousDefaultMigration.v3"
    private static let defaultPlaybackRateKey = "cc.bili.playback.defaultPlaybackRate.v1"
    private static let playbackHistorySyncThresholdSecondsKey = "cc.bili.playback.historySyncThresholdSeconds.v1"
    private static let preferredVideoQualityKey = "cc.bili.playback.preferredVideoQuality.v1"
    private static let cellularPreferredVideoQualityKey = "cc.bili.playback.cellularPreferredVideoQuality.v1"
    private static let playbackStreamSourcePreferenceKey = "cc.bili.playback.streamSourcePreference.v1"
    private static let videoCodecPreferenceKey = VideoCodecPreference.storageKey
    private static let forceHardwareDecodeKey = PlaybackHardwareDecodePolicy.storageKey
    private static let playerThreeZoneVerticalGestureKey = "cc.bili.playback.threeZoneVerticalGesture.v1"
    private static let playerPinchFullscreenGestureKey = "cc.bili.player.pinchFullscreenGesture.v1"
    private static let playerHighEnergyCurveEnabledKey = "cc.bili.playback.highEnergyCurveEnabled.v1"
    private static let playbackCDNPreferenceKey = "cc.bili.playback.cdnPreference.v1"
    private static let playbackCustomCDNHostKey = PlaybackCDNPreference.customHostStorageKey
    private static let playbackCDNProbeRefreshPolicyKey = "cc.bili.playback.cdnProbeRefreshPolicy.v1"
    private static let playbackCDNProbeRefreshIntervalMinutesKey = "cc.bili.playback.cdnProbeRefreshIntervalMinutes.v1"
    private static let playbackNetworkAddressFamilyPreferenceKey = "cc.bili.playback.networkAddressFamilyPreference.v1"
    private static let prefersBackupAudioURLKey = PlaybackAudioURLPolicy.storageKey
    private static let playbackCDNProbeSnapshotKey = "cc.bili.playback.cdnProbeSnapshot.v1"
    private static let playbackCDNProbeSnapshotsByContextKey = "cc.bili.playback.cdnProbeSnapshotsByContext.v1"
    private static let playbackProgressByBVIDKey = "cc.bili.playback.progressByBVID.v1"
    private static let blocksAdDynamicsKey = "cc.bili.content.blocksAdDynamics.v1"
    private static let blocksGoodsDynamicsKey = "cc.bili.content.blocksGoodsDynamics.v1"
    private static let blocksGoodsCommentsKey = "cc.bili.content.blocksGoodsComments.v1"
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

    static let supportedBlockedCommentAtLimits = [0, 1, 2, 3, 5, 10]
    static let defaultCommentBodyCollapseLineLimit = 6
    static let supportedCommentCollapseLineLimits = [0, 3, 4, 6, 8, 12]
    static let defaultCommentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.defaultThreshold
    static let supportedCommentInlineReplyExpandThresholds = CommentInlineReplyExpandPolicy.supportedThresholds
    nonisolated static let defaultCommentReplySheetViewMode: CommentReplySheetViewMode = .tree
    private static let recommendMinimumDurationSecondsKey = "cc.bili.content.recommendMinimumDurationSeconds.v1"
    private static let recommendMinimumViewCountKey = "cc.bili.content.recommendMinimumViewCount.v1"
    private static let recommendMinimumLikeRatioPercentKey = "cc.bili.content.recommendMinimumLikeRatioPercent.v1"
    private static let blockedRecommendKeywordsKey = "cc.bili.content.blockedRecommendKeywords.v1"
    private static let appliesRecommendFiltersToRelatedVideosKey =
        "cc.bili.content.appliesRecommendFiltersToRelatedVideos.v1"
    private static let danmakuEnabledKey = "cc.bili.playback.danmakuEnabled.v1"
    private static let danmakuSettingsKey = "cc.bili.playback.danmakuSettings.v1"
    private static let danmakuSendStyleKey = "cc.bili.playback.danmakuSendStyle.v1"
    private static let sponsorBlockEnabledKey = "cc.bili.playback.sponsorBlockEnabled.v1"
    private static let pictureInPictureEnabledKey = "cc.bili.playback.pictureInPictureEnabled.v1"
    private static let autoPictureInPictureOnExitEnabledKey = "cc.bili.playback.autoPictureInPictureOnExitEnabled.v1"
    private static let backgroundPlaybackEnabledKey = "cc.bili.playback.backgroundPlaybackEnabled.v1"
    nonisolated static let playerPerformanceOverlayEnabledKey = "cc.bili.playback.performanceOverlayEnabled.v1"
    private static let resourceLoadingResumePacketWarmupEnabledKey = ResourceLoadingExperiment.Feature
        .resumePacketWarmup.storageKey
    private static let playbackPlayableFallbackDeadlineExperimentEnabledKey =
        PlayableFallbackDeadlineExperiment.storageKey
    private static let videoRotationFrameReportOverlayEnabledKey =
        "cc.bili.playback.rotationFrameReportOverlayEnabled.v1"
    private static let videoDetailNavigationLatencyDiagnosticsEnabledKey =
        "cc.bili.videoDetail.navigationLatencyDiagnosticsEnabled.v1"
    nonisolated static let playerControlEdgeScrimEnabledKey = "cc.bili.playback.controlEdgeScrimEnabled.v1"
    private static let legacyPlayerIconOnlyControlsExperimentEnabledKey =
        "cc.bili.playback.iconOnlyControlsExperimentEnabled.v1"
    private static let legacyPlayerFullscreenStatusExperimentEnabledKey =
        "cc.bili.playback.fullscreenStatusExperimentEnabled.v1"
    private static let showsVideoDetailNetworkDiagnosticsButtonKey =
        "cc.bili.videoDetail.showsNetworkDiagnosticsButton.v1"
    private static let showsVideoDetailPinnedProgressBarKey = "cc.bili.videoDetail.showsPinnedProgressBar.v1"
    private static let videoDetailAutoplayEnabledKey = "cc.bili.videoDetail.autoplayEnabled.v1"
    private static let videoDetailLandscapeRotationAutoFullscreenEnabledKey =
        "cc.bili.videoDetail.landscapeRotationAutoFullscreenEnabled.v1"
    private static let videoDetailDefaultExpandDescriptionEnabledKey =
        "cc.bili.videoDetail.defaultExpandDescriptionEnabled.v1"
    private static let videoDetailSwipeTabSwitchEnabledKey =
        "cc.bili.videoDetail.swipeTabSwitchEnabled.v1"
    private static let videoDetailDefaultContentTabKey =
        "cc.bili.videoDetail.defaultContentTab.v1"
    private static let videoPlaybackOrderKey = "cc.bili.playback.videoPlaybackOrder.v1"
    private static let videoListenPlaybackOrderKey = "cc.bili.playback.videoListenPlaybackOrder.v1"
    private static let videoListenPlaylistSortOrderKey = "cc.bili.playback.videoListenPlaylistSortOrder.v1"
    private static let videoSubtitlePreferenceKey = "cc.bili.playback.videoSubtitlePreference.v1"
    private static let incognitoModeEnabledKey = "cc.bili.privacy.incognitoModeEnabled.v1"
    private static let guestModeEnabledKey = "cc.bili.privacy.guestModeEnabled.v1"
    private static let multiAccountExperimentEnabledKey = "cc.bili.account.multiAccountExperimentEnabled.v1"
    private static let dynamicCommentHitAreaVisualizationExperimentEnabledKey =
        "cc.bili.experimental.dynamicCommentHitAreaVisualization.v1"
    private static let blockedHomeRecommendationUPNamesKey = "cc.bili.home.blockedUPNames.v1"
    private static let blockedHomeRecommendationUPMIDsKey = "cc.bili.home.blockedUPMIDs.v1"
    private static let videoDetailActionButtonStyleKey =
        "cc.bili.videoDetail.actionButtonStyle.v1"
    private static let minimizesTabBarOnScrollKey = "cc.bili.display.minimizesTabBarOnScroll.v1"
    private static let liquidGlassStylePreferenceKey = AppLiquidGlassStylePreference.storageKey
    private static let remoteImageClarityPresetKey = RemoteImageClarityPreset.storageKey
    private static let videoCoverBadgeShadowOpacityKey = VideoCoverBadgeShadow.storageKey
    private static let videoCoverBottomScrimEnabledKey = VideoCoverBottomScrimSettings.storageKey
    private static let videoCoverDurationBadgesEnabledKey = VideoCoverDurationBadgeSettings.storageKey
    private static let retiredExperimentKeys = [
        "cc.bili.experimental.dynamicFeedCategories.v1",
        "cc.bili.dynamic.videoFilterExperimentEnabled.v1",
        "cc.bili.videoDetail.nativeToolbarPickerExperimentEnabled.v1",
        "cc.bili.appearance.bottomScrollEdgeBlurExperimentEnabled.v1",
        "cc.bili.home.avatarNavigationExperimentEnabled.v1",
        "cc.bili.home.toolbarPickerStyle.v1",
        "cc.bili.experimental.videoDetailSponsoredBadge.v1",
        "cc.bili.experimental.videoDetailOwnerMenu.v1",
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
        "cc.bili.experimental.videoDetailToolbarCommentComposer.v1",
        "cc.bili.experimental.commentSheetPrimaryAuthorName.v1",
        "cc.bili.home.navigationModeSwitcherExperimentEnabled.v1",
        "cc.bili.home.navigationToolbarScrollVisibilityExperimentEnabled.v1",
        "cc.bili.home.navigationChromeDelayedReturnExperimentEnabled.v1",
        "cc.bili.home.navigationChromeUnifiedScrollVisibilityExperimentEnabled.v1",
        "cc.bili.home.navigationModeTitleTransitionExperimentEnabled.v1",
        "cc.bili.home.feedWarmupExperimentEnabled.v1",
        "cc.bili.dynamic.feedWarmupExperimentEnabled.v1",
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
        legacyPlayerIconOnlyControlsExperimentEnabledKey,
        legacyPlayerFullscreenStatusExperimentEnabledKey,
    ]
    private static let remoteImageDiagnosticsEnabledKey = RemoteImageDiagnosticsSettings.storageKey
    private static let force120HzScrollingEnabledKey = RefreshRateManager.isEnabledKey
    private static let visibleRootTabsKey = "cc.bili.display.visibleRootTabs.v1"
    private static let visibleDynamicFeedKindsKey = "cc.bili.display.visibleDynamicFeedKinds.v1"
    // Keep the v1 key so existing user preferences migrate as the default-on-open layout.
    private static let dynamicFeedDefaultLayoutModeKey = "cc.bili.dynamic.feedLayoutMode.v1"
    private static let homeFeedLayoutKey = "cc.bili.home.feedLayout.v1"
    private static let homeRecommendFeedSourcePreferenceKey = "cc.bili.home.recommendFeedSourcePreference.v1"
    private static let showsHotSearchesKey = "cc.bili.search.showsHotSearches.v1"
    private static let supportedPlaybackRates = [0.75, 1.0, 1.25, 1.5, 2.0]
    nonisolated static let defaultPreferredVideoQuality = 112
    nonisolated static let defaultCellularPreferredVideoQuality = 64
    nonisolated static let defaultAppTintColorHex = AppThemeTintColor.defaultHex
    nonisolated static let defaultPlaybackStreamSourcePreference: PlaybackStreamSourcePreference = .app
    nonisolated static let defaultHomeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference = .app
    nonisolated static let defaultDynamicFeedLayoutMode: DynamicFeedLayoutMode = .uniformGrid
    nonisolated static let defaultHomeFeedLayout: HomeFeedLayout = .doubleColumn
    nonisolated static let defaultSponsorBlockEnabled = true
    nonisolated static let defaultVideoDetailLandscapeRotationAutoFullscreenEnabled = true
    nonisolated static let defaultVideoDetailDefaultExpandDescriptionEnabled = false
    nonisolated static let defaultVideoDetailSwipeTabSwitchEnabled = true
    nonisolated static let defaultVideoDetailDefaultContentTab: VideoDetailContentTab = .detail

    nonisolated static func storedVideoDetailDefaultContentTab(
        in userDefaults: UserDefaults = .standard
    ) -> VideoDetailContentTab {
        userDefaults.string(forKey: videoDetailDefaultContentTabKey)
            .flatMap(VideoDetailContentTab.init(rawValue:))
            ?? defaultVideoDetailDefaultContentTab
    }
    nonisolated static let defaultPlaybackHistorySyncThresholdSeconds = 5
    nonisolated static let supportedPlaybackHistorySyncThresholdSeconds = [5, 10, 30]
    nonisolated static let supportedVideoQualities = BiliVideoQuality.supportedQualities
    nonisolated static let playbackCDNProbeRefreshIntervalRange: ClosedRange<Int> = 15...1440
    nonisolated static let defaultPlaybackCDNProbeRefreshIntervalMinutes = 1440
    nonisolated static let supportedRecommendMinimumDurations = [0, 30, 60, 90, 120]
    nonisolated static let supportedRecommendMinimumViews = [0, 50, 100, 500, 1000]
    nonisolated static let supportedRecommendMinimumLikeRatios = [0, 1, 2, 3, 4]
    private static let temporaryPlaybackCDNAvoidanceDuration: TimeInterval = 10 * 60
    private static let maxStoredPlaybackProgressCount = 240
    private var playbackCDNProbeSnapshotsByContext: [String: PlaybackCDNProbeSnapshot] = [:]
    private var temporarilyAvoidedPlaybackCDNPreferences: [PlaybackCDNPreference: Date] = [:]
    private var playbackProgressByBVID: [String: StoredPlaybackProgress] = [:]
    private var sessionWatchedBVIDs = Set<String>()
    private var hasLoadedPlaybackProgress = false

    var hasDecodedPlaybackProgress: Bool {
        hasLoadedPlaybackProgress
    }

    var effectivePlaybackCDNPreference: PlaybackCDNPreference {
        effectivePlaybackCDNPreference(for: playbackCDNPreference)
    }

    var effectivePreferredVideoQuality: Int? {
        effectivePreferredVideoQuality(for: PlaybackEnvironment.current.networkClass)
    }

    var automaticPlaybackCDNRecommendation: PlaybackCDNPreference? {
        playbackCDNRecommendation(allowExpired: true)
    }

    var activePlaybackCDNAvoidanceDescription: String? {
        let now = Date()
        let activeAvoidances =
            temporarilyAvoidedPlaybackCDNPreferences
            .filter { $0.value > now }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value < rhs.value
                }
                return lhs.key.title < rhs.key.title
            }
        guard !activeAvoidances.isEmpty else { return nil }
        return
            activeAvoidances
            .map { preference, expiresAt in
                "\(preference.title) 至 \(expiresAt.formatted(date: .omitted, time: .shortened))"
            }
            .joined(separator: "、")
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

    var appTintColor: Color {
        AppThemeTintColor.color(for: appTintColorHex)
    }

    nonisolated static let compactPageHorizontalInset: CGFloat = 16
    nonisolated static let regularPageHorizontalInset: CGFloat = 16
    nonisolated static let largeScreenHorizontalInsetBreakpoint: CGFloat = 414

    nonisolated static func standardPageHorizontalInset(forWidth width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return regularPageHorizontalInset }
        return width >= largeScreenHorizontalInsetBreakpoint
            ? regularPageHorizontalInset
            : compactPageHorizontalInset
    }

    /// The app-wide horizontal content inset for standard pages.
    ///
    /// Follows Apple HIG / UIKit `systemMinimumLayoutMargins`:
    /// - Compact widths (`< 414pt`, e.g. 375/393/402pt iPhones or narrow Slide Over): `16pt`
    /// - Large compact widths (`>= 414pt`, e.g. Plus / Pro Max 414/430/440pt): unified at `16pt`
    @MainActor
    static var standardPageHorizontalInset: CGFloat {
        standardPageHorizontalInset(forWidth: activeReferenceScreenWidth)
    }

    var standardPageHorizontalInset: CGFloat { Self.standardPageHorizontalInset }

    @MainActor
    private static var activeReferenceScreenWidth: CGFloat {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = windowScenes.first { $0.activationState == .foregroundActive }
            ?? windowScenes.first { $0.activationState == .foregroundInactive }
            ?? windowScenes.first
        let keyWindow = activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
        if let keyWindow, keyWindow.bounds.width > 0, keyWindow.bounds.height > 0 {
            if keyWindow.traitCollection.userInterfaceIdiom == .phone {
                return min(keyWindow.bounds.width, keyWindow.bounds.height)
            }
            return keyWindow.bounds.width
        }
        if let screenBounds = activeScene?.screen.bounds, screenBounds.width > 0, screenBounds.height > 0 {
            if UIDevice.current.userInterfaceIdiom == .phone {
                return min(screenBounds.width, screenBounds.height)
            }
            return screenBounds.width
        }
        return largeScreenHorizontalInsetBreakpoint
    }

    var needsPlaybackCDNProbeRefresh: Bool {
        guard playbackCDNPreference == .automatic else { return false }
        guard let snapshot = playbackCDNProbeSnapshotForCurrentContext else { return true }
        if snapshot.isExpired(freshnessInterval: playbackCDNProbeRefreshInterval) { return true }
        if snapshot.recommendedPreference == nil,
            snapshot.isExpired(freshnessInterval: 15 * 60)
        {
            return true
        }
        return false
    }

    var playbackCDNProbeRefreshInterval: TimeInterval {
        TimeInterval(playbackCDNProbeRefreshIntervalMinutes * 60)
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.playbackProgressStorage = PlaybackProgressStorage(
            defaults: userDefaults, key: Self.playbackProgressByBVIDKey
        )
        self.appearanceMode =
            AppAppearanceMode(
                rawValue: userDefaults.string(forKey: Self.appearanceModeKey) ?? ""
            ) ?? .system
        self.appIconPreference =
            AppIconPreference(
                rawValue: userDefaults.string(forKey: Self.appIconPreferenceKey) ?? ""
            ) ?? .system
        self.followsSystemFontSize =
            userDefaults.object(
                forKey: Self.followsSystemFontSizeKey
            ) as? Bool ?? true
        self.manualFontSize =
            (userDefaults.object(forKey: Self.manualFontSizeKey) as? Int)
            .flatMap(AppManualFontSize.init(rawValue:)) ?? .defaultValue
        let storedAppTintColorHex = AppThemeTintColor.normalizedHex(
            userDefaults.string(forKey: Self.appTintColorHexKey)
        )
        let hasMigratedLegacyAppTintDefaults = userDefaults.bool(
            forKey: Self.appTintColorDefaultToneMigrationKey
        )
        let hasMigratedPreviousAppTintDefault = userDefaults.bool(
            forKey: Self.appTintColorPreviousDefaultMigrationKey
        )
        if let storedAppTintColorHex,
            !hasMigratedLegacyAppTintDefaults,
            AppThemeTintColor.legacyDefaultHexes.contains(storedAppTintColorHex)
        {
            self.appTintColorHex = Self.defaultAppTintColorHex
            userDefaults.set(Self.defaultAppTintColorHex, forKey: Self.appTintColorHexKey)
        } else if let storedAppTintColorHex,
            !hasMigratedPreviousAppTintDefault,
            storedAppTintColorHex == AppThemeTintColor.previousDefaultHex
        {
            self.appTintColorHex = Self.defaultAppTintColorHex
            userDefaults.set(Self.defaultAppTintColorHex, forKey: Self.appTintColorHexKey)
        } else {
            self.appTintColorHex = storedAppTintColorHex ?? Self.defaultAppTintColorHex
        }
        if !hasMigratedLegacyAppTintDefaults {
            userDefaults.set(true, forKey: Self.appTintColorDefaultToneMigrationKey)
        }
        if !hasMigratedPreviousAppTintDefault {
            userDefaults.set(true, forKey: Self.appTintColorPreviousDefaultMigrationKey)
        }
        if !userDefaults.bool(forKey: Self.appTintColorDefaultMigrationKey) {
            userDefaults.set(true, forKey: Self.appTintColorDefaultMigrationKey)
        }
        self.defaultPlaybackRate = Self.normalizedPlaybackRate(
            userDefaults.object(forKey: Self.defaultPlaybackRateKey) as? Double ?? 1.0)
        self.playbackHistorySyncThresholdSeconds = Self.normalizedPlaybackHistorySyncThresholdSeconds(
            userDefaults.object(forKey: Self.playbackHistorySyncThresholdSecondsKey) as? Int
                ?? Self.defaultPlaybackHistorySyncThresholdSeconds
        )
        if let storedVideoQuality = userDefaults.object(forKey: Self.preferredVideoQualityKey) as? Int {
            self.preferredVideoQuality = storedVideoQuality == 0 ? nil : Self.normalizedVideoQuality(storedVideoQuality)
        } else {
            self.preferredVideoQuality = Self.defaultPreferredVideoQuality
        }
        if let storedCellularVideoQuality = userDefaults.object(forKey: Self.cellularPreferredVideoQualityKey) as? Int {
            self.cellularPreferredVideoQuality =
                storedCellularVideoQuality == 0 ? nil : Self.normalizedVideoQuality(storedCellularVideoQuality)
        } else {
            self.cellularPreferredVideoQuality = Self.defaultCellularPreferredVideoQuality
        }
        self.playbackStreamSourcePreference =
            PlaybackStreamSourcePreference(
                rawValue: userDefaults.string(forKey: Self.playbackStreamSourcePreferenceKey) ?? ""
            ) ?? Self.defaultPlaybackStreamSourcePreference
        self.videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        self.forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.stored(in: userDefaults)
        self.playerThreeZoneVerticalGestureEnabled = userDefaults.bool(forKey: Self.playerThreeZoneVerticalGestureKey)
        self.playerPinchFullscreenGestureEnabled = userDefaults.bool(forKey: Self.playerPinchFullscreenGestureKey)
        self.playerHighEnergyCurveEnabled = userDefaults.object(
            forKey: Self.playerHighEnergyCurveEnabledKey
        ) as? Bool ?? true
        self.playbackCDNPreference =
            PlaybackCDNPreference(
                rawValue: userDefaults.string(forKey: Self.playbackCDNPreferenceKey) ?? ""
            ) ?? .automatic
        self.playbackCustomCDNHost = PlaybackCDNPreference.normalizedCustomHost(
            userDefaults.string(forKey: Self.playbackCustomCDNHostKey)
        )
        self.playbackCDNProbeRefreshPolicy =
            PlaybackCDNProbeRefreshPolicy(
                rawValue: userDefaults.string(forKey: Self.playbackCDNProbeRefreshPolicyKey) ?? ""
            ) ?? .interval
        self.playbackCDNProbeRefreshIntervalMinutes = Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(
            userDefaults.object(forKey: Self.playbackCDNProbeRefreshIntervalMinutesKey) as? Int
                ?? Self.defaultPlaybackCDNProbeRefreshIntervalMinutes
        )
        let storedAddressFamilyPreference =
            PlaybackNetworkAddressFamilyPreference(
                rawValue: userDefaults.string(forKey: Self.playbackNetworkAddressFamilyPreferenceKey) ?? ""
            ) ?? .automatic
        self.playbackNetworkAddressFamilyPreference = storedAddressFamilyPreference
        self.prefersBackupAudioURL = PlaybackAudioURLPolicy.stored(in: userDefaults)
        let currentProbeContextKey = Self.playbackCDNProbeContextKey(
            networkClass: PlaybackEnvironment.current.networkClass,
            addressFamilyPreference: storedAddressFamilyPreference
        )
        if let contextData = userDefaults.data(forKey: Self.playbackCDNProbeSnapshotsByContextKey),
            let snapshots = try? JSONDecoder().decode([String: PlaybackCDNProbeSnapshot].self, from: contextData)
        {
            self.playbackCDNProbeSnapshotsByContext = snapshots
            self.playbackCDNProbeSnapshot = snapshots[currentProbeContextKey]
        } else if let probeSnapshotData = userDefaults.data(forKey: Self.playbackCDNProbeSnapshotKey),
            let probeSnapshot = try? JSONDecoder().decode(PlaybackCDNProbeSnapshot.self, from: probeSnapshotData)
        {
            self.playbackCDNProbeSnapshotsByContext = [currentProbeContextKey: probeSnapshot]
            self.playbackCDNProbeSnapshot = probeSnapshot
        } else {
            self.playbackCDNProbeSnapshot = nil
        }
        self.blocksAdDynamics = userDefaults.object(forKey: Self.blocksAdDynamicsKey) as? Bool ?? true
        self.blocksGoodsDynamics = userDefaults.object(forKey: Self.blocksGoodsDynamicsKey) as? Bool ?? true
        self.blocksGoodsComments = userDefaults.object(forKey: Self.blocksGoodsCommentsKey) as? Bool ?? true
        self.blocksAtOnlyComments = userDefaults.object(forKey: Self.blocksAtOnlyCommentsKey) as? Bool ?? false
        self.blockedCommentAtLimit = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.blockedCommentAtLimitKey) as? Int,
            supportedValues: Self.supportedBlockedCommentAtLimits
        )
        self.blockedCommentKeywords = Self.normalizedBlockedKeywords(
            userDefaults.stringArray(forKey: Self.blockedCommentKeywordsKey) ?? []
        )
        self.blockedCommentAuthorMIDs = Set(
            (userDefaults.stringArray(forKey: Self.blockedCommentAuthorMIDsKey) ?? [])
                .compactMap(Int64.init)
                .filter { $0 > 0 }
        )
        self.defaultCommentSort = userDefaults.string(forKey: Self.defaultCommentSortKey)
            .flatMap(CommentSort.init(rawValue:)) ?? .hot
        self.defaultCommentReplySort = userDefaults.string(forKey: Self.defaultCommentReplySortKey)
            .flatMap(CommentSort.init(rawValue:)) ?? .hot
        self.commentBodyCollapseLineLimit = Self.normalizedCommentCollapseLineLimit(
            userDefaults.object(forKey: Self.commentBodyCollapseLineLimitKey) as? Int
        )
        self.commentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.normalizedThreshold(
            userDefaults.object(forKey: Self.commentInlineReplyExpandThresholdKey) as? Int
        )
        self.defaultCommentReplySheetViewMode = userDefaults.string(
            forKey: Self.defaultCommentReplySheetViewModeKey
        ).flatMap(CommentReplySheetViewMode.init(rawValue:)) ?? Self.defaultCommentReplySheetViewMode
        self.blocksChargingVideos = userDefaults.object(forKey: Self.blocksChargingVideosKey) as? Bool ?? false
        self.blockedDynamicKeywords = Self.normalizedBlockedDynamicKeywords(
            userDefaults.stringArray(forKey: Self.blockedDynamicKeywordsKey) ?? []
        )
        self.recommendMinimumDurationSeconds = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumDurationSecondsKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumDurations
        )
        self.recommendMinimumViewCount = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumViewCountKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumViews
        )
        self.recommendMinimumLikeRatioPercent = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumLikeRatioPercentKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumLikeRatios
        )
        self.blockedRecommendKeywords = Self.normalizedBlockedRecommendKeywords(
            userDefaults.stringArray(forKey: Self.blockedRecommendKeywordsKey) ?? []
        )
        self.appliesRecommendFiltersToRelatedVideos =
            userDefaults.object(forKey: Self.appliesRecommendFiltersToRelatedVideosKey) as? Bool ?? false
        self.danmakuEnabled = userDefaults.object(forKey: Self.danmakuEnabledKey) as? Bool ?? true
        if let settingsData = userDefaults.data(forKey: Self.danmakuSettingsKey),
            let settings = try? JSONDecoder().decode(DanmakuSettings.self, from: settingsData)
        {
            self.danmakuSettings = settings.normalized
        } else {
            self.danmakuSettings = .default
        }
        if let sendStyleData = userDefaults.data(forKey: Self.danmakuSendStyleKey),
            let sendStyle = try? JSONDecoder().decode(DanmakuSendStylePreference.self, from: sendStyleData)
        {
            self.danmakuSendStyle = sendStyle.normalized
        } else {
            self.danmakuSendStyle = .default
        }
        self.sponsorBlockEnabled = userDefaults.object(forKey: Self.sponsorBlockEnabledKey) as? Bool
            ?? Self.defaultSponsorBlockEnabled
        let initialPictureInPictureEnabled = userDefaults.object(forKey: Self.pictureInPictureEnabledKey) as? Bool ?? false
        let initialAutoPictureInPictureOnExitEnabled =
            userDefaults.object(forKey: Self.autoPictureInPictureOnExitEnabledKey) as? Bool ?? false
        self.pictureInPictureEnabled = initialPictureInPictureEnabled
        self.autoPictureInPictureOnExitEnabled = initialAutoPictureInPictureOnExitEnabled
        self.backgroundPlaybackEnabled = userDefaults.object(forKey: Self.backgroundPlaybackEnabledKey) as? Bool ?? false
        self.playerPerformanceOverlayEnabled =
            userDefaults.object(forKey: Self.playerPerformanceOverlayEnabledKey) as? Bool ?? false
        self.resourceLoadingResumePacketWarmupEnabled =
            userDefaults.object(
                forKey: Self.resourceLoadingResumePacketWarmupEnabledKey
            ) as? Bool ?? true
        self.playbackPlayableFallbackDeadlineExperimentEnabled =
            userDefaults.object(
                forKey: Self.playbackPlayableFallbackDeadlineExperimentEnabledKey
            ) as? Bool ?? PlayableFallbackDeadlineExperiment.defaultIsEnabled
        self.videoRotationFrameReportOverlayEnabled =
            userDefaults.object(forKey: Self.videoRotationFrameReportOverlayEnabledKey) as? Bool ?? false
        self.videoDetailNavigationLatencyDiagnosticsEnabled =
            userDefaults.object(
                forKey: Self.videoDetailNavigationLatencyDiagnosticsEnabledKey
            ) as? Bool ?? false
        self.playerControlEdgeScrimEnabled =
            userDefaults.object(forKey: Self.playerControlEdgeScrimEnabledKey) as? Bool ?? true
        self.showsVideoDetailNetworkDiagnosticsButton =
            userDefaults.object(forKey: Self.showsVideoDetailNetworkDiagnosticsButtonKey) as? Bool ?? false
        self.showsVideoDetailPinnedProgressBar =
            userDefaults.object(forKey: Self.showsVideoDetailPinnedProgressBarKey) as? Bool ?? false
        self.videoDetailAutoplayEnabled =
            Self.boolValue(forKey: Self.videoDetailAutoplayEnabledKey, in: userDefaults) ?? true
        self.videoDetailLandscapeRotationAutoFullscreenEnabled =
            Self.boolValue(forKey: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled
        self.videoDetailDefaultExpandDescriptionEnabled =
            Self.boolValue(forKey: Self.videoDetailDefaultExpandDescriptionEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailDefaultExpandDescriptionEnabled
        self.videoDetailSwipeTabSwitchEnabled =
            Self.boolValue(forKey: Self.videoDetailSwipeTabSwitchEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailSwipeTabSwitchEnabled
        self.videoDetailDefaultContentTab =
            Self.storedVideoDetailDefaultContentTab(in: userDefaults)
        self.videoPlaybackOrder =
            userDefaults.string(
                forKey: Self.videoPlaybackOrderKey
            ).flatMap(VideoPlaybackOrder.init(rawValue:)) ?? .pause
        self.videoListenPlaybackOrder =
            userDefaults.string(
                forKey: Self.videoListenPlaybackOrderKey
            ).flatMap(VideoListenPlaybackOrder.init(rawValue:)) ?? .sequential
        self.videoListenPlaylistSortOrder =
            userDefaults.string(
                forKey: Self.videoListenPlaylistSortOrderKey
            ).flatMap(VideoListenPlaylistSortOrder.init(rawValue:)) ?? .normal
        self.videoSubtitlePreference =
            userDefaults.string(
                forKey: Self.videoSubtitlePreferenceKey
            ).flatMap(VideoSubtitlePreference.init(rawValue:)) ?? .off
        self.incognitoModeEnabled = userDefaults.object(forKey: Self.incognitoModeEnabledKey) as? Bool ?? false
        self.guestModeEnabled = userDefaults.object(forKey: Self.guestModeEnabledKey) as? Bool ?? false
        // Multi-account routing is now a regular account feature. Preserve the
        // old preference key for migration, but do not let a previous experiment
        // opt-out disable the feature.
        self.multiAccountEnabled = true
        if userDefaults.object(forKey: Self.multiAccountExperimentEnabledKey) as? Bool != true {
            userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey)
        }
        self.dynamicCommentHitAreaVisualizationExperimentEnabled =
            userDefaults.object(
                forKey: Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey
            ) as? Bool ?? false
        self.blockedHomeRecommendationUPNames = userDefaults.dictionary(forKey: Self.blockedHomeRecommendationUPNamesKey) as? [String: String] ?? [:]
        self.blockedHomeRecommendationUPMIDs = Set((userDefaults.stringArray(forKey: Self.blockedHomeRecommendationUPMIDsKey) ?? []).compactMap(Int64.init).filter { $0 > 0 })
        self.videoDetailActionButtonStyle =
            userDefaults.string(forKey: Self.videoDetailActionButtonStyleKey)
            .flatMap(VideoDetailActionButtonStyle.init(rawValue:)) ?? .plain
        self.minimizesTabBarOnScroll = userDefaults.object(forKey: Self.minimizesTabBarOnScrollKey) as? Bool ?? true
        self.liquidGlassStylePreference = AppLiquidGlassStylePreference(
            storedRawValue: userDefaults.string(forKey: Self.liquidGlassStylePreferenceKey)
        )
        let clarityPreset = RemoteImageClarityPreset.stored(in: userDefaults)
        self.remoteImageClarityPreset = clarityPreset
        // Persist the migrated value once so the legacy fallback settles without
        // dirtying UserDefaults on every subsequent cold launch.
        if userDefaults.string(forKey: Self.remoteImageClarityPresetKey) != clarityPreset.rawValue {
            userDefaults.set(clarityPreset.rawValue, forKey: Self.remoteImageClarityPresetKey)
        }
        self.videoCoverBadgeShadowOpacity = VideoCoverBadgeShadow.normalized(
            userDefaults.object(forKey: Self.videoCoverBadgeShadowOpacityKey) as? Double
                ?? VideoCoverBadgeShadow.defaultOpacity
        )
        self.videoCoverBottomScrimEnabled =
            userDefaults.object(forKey: Self.videoCoverBottomScrimEnabledKey) as? Bool
            ?? VideoCoverBottomScrimSettings.defaultIsEnabled
        self.showsVideoCoverDurationBadges =
            userDefaults.object(forKey: Self.videoCoverDurationBadgesEnabledKey) as? Bool
            ?? VideoCoverDurationBadgeSettings.defaultIsEnabled
        self.showsVideoCoverStats = userDefaults.bool(forKey: VideoCoverStatsSettings.storageKey)
        for key in Self.retiredExperimentKeys where userDefaults.object(forKey: key) != nil {
            userDefaults.removeObject(forKey: key)
        }
        self.remoteImageDiagnosticsEnabled =
            userDefaults.object(
                forKey: Self.remoteImageDiagnosticsEnabledKey
            ) as? Bool ?? RemoteImageDiagnosticsSettings.defaultIsEnabled
        self.force120HzScrollingEnabled =
            userDefaults.object(forKey: Self.force120HzScrollingEnabledKey) as? Bool ?? false
        self.visibleRootTabs = Self.normalizedVisibleRootTabs(
            userDefaults.stringArray(forKey: Self.visibleRootTabsKey)
        )
        self.visibleDynamicFeedKinds = DynamicFeedKind.normalizedVisibleKinds(
            userDefaults.stringArray(forKey: Self.visibleDynamicFeedKindsKey)
        )
        let defaultDynamicLayoutMode =
            DynamicFeedLayoutMode(
                rawValue: userDefaults.string(forKey: Self.dynamicFeedDefaultLayoutModeKey) ?? ""
            ) ?? Self.defaultDynamicFeedLayoutMode
        self.dynamicFeedDefaultLayoutMode = defaultDynamicLayoutMode
        self.dynamicFeedLayoutMode = defaultDynamicLayoutMode
        self.homeFeedLayout =
            HomeFeedLayout(
                rawValue: userDefaults.string(forKey: Self.homeFeedLayoutKey) ?? ""
            ) ?? Self.defaultHomeFeedLayout
        self.homeRecommendFeedSourcePreference =
            HomeRecommendFeedSourcePreference(
                rawValue: userDefaults.string(forKey: Self.homeRecommendFeedSourcePreferenceKey) ?? ""
            ) ?? Self.defaultHomeRecommendFeedSourcePreference
        self.showsHotSearches = userDefaults.object(forKey: Self.showsHotSearchesKey) as? Bool ?? true
    }

    /// Re-reads persisted preferences from `userDefaults` after a settings backup import.
    func reloadPreferencesFromUserDefaults() {
        appearanceMode =
            AppAppearanceMode(
                rawValue: userDefaults.string(forKey: Self.appearanceModeKey) ?? ""
            ) ?? .system
        appIconPreference =
            AppIconPreference(
                rawValue: userDefaults.string(forKey: Self.appIconPreferenceKey) ?? ""
            ) ?? .system
        followsSystemFontSize =
            userDefaults.object(
                forKey: Self.followsSystemFontSizeKey
            ) as? Bool ?? true
        manualFontSize =
            (userDefaults.object(forKey: Self.manualFontSizeKey) as? Int)
            .flatMap(AppManualFontSize.init(rawValue:)) ?? .defaultValue
        appTintColorHex =
            AppThemeTintColor.normalizedHex(
                userDefaults.string(forKey: Self.appTintColorHexKey)
            ) ?? Self.defaultAppTintColorHex
        defaultPlaybackRate = Self.normalizedPlaybackRate(
            userDefaults.object(forKey: Self.defaultPlaybackRateKey) as? Double ?? 1.0
        )
        playbackHistorySyncThresholdSeconds = Self.normalizedPlaybackHistorySyncThresholdSeconds(
            userDefaults.object(forKey: Self.playbackHistorySyncThresholdSecondsKey) as? Int
                ?? Self.defaultPlaybackHistorySyncThresholdSeconds
        )
        if let storedVideoQuality = userDefaults.object(forKey: Self.preferredVideoQualityKey) as? Int {
            preferredVideoQuality = storedVideoQuality == 0 ? nil : Self.normalizedVideoQuality(storedVideoQuality)
        } else {
            preferredVideoQuality = Self.defaultPreferredVideoQuality
        }
        if let storedCellularVideoQuality = userDefaults.object(forKey: Self.cellularPreferredVideoQualityKey) as? Int {
            cellularPreferredVideoQuality =
                storedCellularVideoQuality == 0 ? nil : Self.normalizedVideoQuality(storedCellularVideoQuality)
        } else {
            cellularPreferredVideoQuality = Self.defaultCellularPreferredVideoQuality
        }
        playbackStreamSourcePreference =
            PlaybackStreamSourcePreference(
                rawValue: userDefaults.string(forKey: Self.playbackStreamSourcePreferenceKey) ?? ""
            ) ?? Self.defaultPlaybackStreamSourcePreference
        videoCodecPreference = VideoCodecPreference.stored(in: userDefaults)
        forceHardwareDecodeEnabled = PlaybackHardwareDecodePolicy.stored(in: userDefaults)
        playerThreeZoneVerticalGestureEnabled = userDefaults.bool(forKey: Self.playerThreeZoneVerticalGestureKey)
        playerPinchFullscreenGestureEnabled = userDefaults.bool(forKey: Self.playerPinchFullscreenGestureKey)
        playerHighEnergyCurveEnabled = userDefaults.object(
            forKey: Self.playerHighEnergyCurveEnabledKey
        ) as? Bool ?? true
        playbackCDNPreference =
            PlaybackCDNPreference(
                rawValue: userDefaults.string(forKey: Self.playbackCDNPreferenceKey) ?? ""
            ) ?? .automatic
        playbackCustomCDNHost = PlaybackCDNPreference.normalizedCustomHost(
            userDefaults.string(forKey: Self.playbackCustomCDNHostKey)
        )
        playbackCDNProbeRefreshPolicy =
            PlaybackCDNProbeRefreshPolicy(
                rawValue: userDefaults.string(forKey: Self.playbackCDNProbeRefreshPolicyKey) ?? ""
            ) ?? .interval
        playbackCDNProbeRefreshIntervalMinutes = Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(
            userDefaults.object(forKey: Self.playbackCDNProbeRefreshIntervalMinutesKey) as? Int
                ?? Self.defaultPlaybackCDNProbeRefreshIntervalMinutes
        )
        playbackNetworkAddressFamilyPreference =
            PlaybackNetworkAddressFamilyPreference(
                rawValue: userDefaults.string(forKey: Self.playbackNetworkAddressFamilyPreferenceKey) ?? ""
            ) ?? .automatic
        prefersBackupAudioURL = PlaybackAudioURLPolicy.stored(in: userDefaults)
        blocksAdDynamics = userDefaults.object(forKey: Self.blocksAdDynamicsKey) as? Bool ?? true
        blocksGoodsDynamics = userDefaults.object(forKey: Self.blocksGoodsDynamicsKey) as? Bool ?? true
        blocksGoodsComments = userDefaults.object(forKey: Self.blocksGoodsCommentsKey) as? Bool ?? true
        blocksAtOnlyComments = userDefaults.object(forKey: Self.blocksAtOnlyCommentsKey) as? Bool ?? false
        blockedCommentAtLimit = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.blockedCommentAtLimitKey) as? Int,
            supportedValues: Self.supportedBlockedCommentAtLimits
        )
        blockedCommentKeywords = Self.normalizedBlockedKeywords(
            userDefaults.stringArray(forKey: Self.blockedCommentKeywordsKey) ?? []
        )
        blockedCommentAuthorMIDs = Set(
            (userDefaults.stringArray(forKey: Self.blockedCommentAuthorMIDsKey) ?? [])
                .compactMap(Int64.init)
                .filter { $0 > 0 }
        )
        defaultCommentSort = userDefaults.string(forKey: Self.defaultCommentSortKey)
            .flatMap(CommentSort.init(rawValue:)) ?? .hot
        defaultCommentReplySort = userDefaults.string(forKey: Self.defaultCommentReplySortKey)
            .flatMap(CommentSort.init(rawValue:)) ?? .hot
        commentBodyCollapseLineLimit = Self.normalizedCommentCollapseLineLimit(
            userDefaults.object(forKey: Self.commentBodyCollapseLineLimitKey) as? Int
        )
        commentInlineReplyExpandThreshold = CommentInlineReplyExpandPolicy.normalizedThreshold(
            userDefaults.object(forKey: Self.commentInlineReplyExpandThresholdKey) as? Int
        )
        defaultCommentReplySheetViewMode = userDefaults.string(
            forKey: Self.defaultCommentReplySheetViewModeKey
        ).flatMap(CommentReplySheetViewMode.init(rawValue:)) ?? Self.defaultCommentReplySheetViewMode
        blocksChargingVideos = userDefaults.object(forKey: Self.blocksChargingVideosKey) as? Bool ?? false
        blockedDynamicKeywords = Self.normalizedBlockedDynamicKeywords(
            userDefaults.stringArray(forKey: Self.blockedDynamicKeywordsKey) ?? []
        )
        recommendMinimumDurationSeconds = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumDurationSecondsKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumDurations
        )
        recommendMinimumViewCount = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumViewCountKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumViews
        )
        recommendMinimumLikeRatioPercent = Self.normalizedRecommendFilterValue(
            userDefaults.object(forKey: Self.recommendMinimumLikeRatioPercentKey) as? Int,
            supportedValues: Self.supportedRecommendMinimumLikeRatios
        )
        blockedRecommendKeywords = Self.normalizedBlockedRecommendKeywords(
            userDefaults.stringArray(forKey: Self.blockedRecommendKeywordsKey) ?? []
        )
        appliesRecommendFiltersToRelatedVideos =
            userDefaults.object(forKey: Self.appliesRecommendFiltersToRelatedVideosKey) as? Bool ?? false
        danmakuEnabled = userDefaults.object(forKey: Self.danmakuEnabledKey) as? Bool ?? true
        if let settingsData = userDefaults.data(forKey: Self.danmakuSettingsKey),
            let settings = try? JSONDecoder().decode(DanmakuSettings.self, from: settingsData)
        {
            danmakuSettings = settings.normalized
        } else {
            danmakuSettings = .default
        }
        if let sendStyleData = userDefaults.data(forKey: Self.danmakuSendStyleKey),
            let sendStyle = try? JSONDecoder().decode(DanmakuSendStylePreference.self, from: sendStyleData)
        {
            danmakuSendStyle = sendStyle.normalized
        } else {
            danmakuSendStyle = .default
        }
        sponsorBlockEnabled = userDefaults.object(forKey: Self.sponsorBlockEnabledKey) as? Bool
            ?? Self.defaultSponsorBlockEnabled
        pictureInPictureEnabled = userDefaults.object(forKey: Self.pictureInPictureEnabledKey) as? Bool ?? false
        autoPictureInPictureOnExitEnabled =
            userDefaults.object(forKey: Self.autoPictureInPictureOnExitEnabledKey) as? Bool ?? false
        backgroundPlaybackEnabled = userDefaults.object(forKey: Self.backgroundPlaybackEnabledKey) as? Bool ?? false
        playerPerformanceOverlayEnabled =
            userDefaults.object(forKey: Self.playerPerformanceOverlayEnabledKey) as? Bool ?? false
        resourceLoadingResumePacketWarmupEnabled =
            userDefaults.object(
                forKey: Self.resourceLoadingResumePacketWarmupEnabledKey
            ) as? Bool ?? true
        playbackPlayableFallbackDeadlineExperimentEnabled =
            userDefaults.object(
                forKey: Self.playbackPlayableFallbackDeadlineExperimentEnabledKey
            ) as? Bool ?? PlayableFallbackDeadlineExperiment.defaultIsEnabled
        videoRotationFrameReportOverlayEnabled =
            userDefaults.object(forKey: Self.videoRotationFrameReportOverlayEnabledKey) as? Bool ?? false
        videoDetailNavigationLatencyDiagnosticsEnabled =
            userDefaults.object(
                forKey: Self.videoDetailNavigationLatencyDiagnosticsEnabledKey
            ) as? Bool ?? false
        playerControlEdgeScrimEnabled =
            userDefaults.object(forKey: Self.playerControlEdgeScrimEnabledKey) as? Bool ?? true
        showsVideoDetailNetworkDiagnosticsButton =
            userDefaults.object(forKey: Self.showsVideoDetailNetworkDiagnosticsButtonKey) as? Bool ?? false
        showsVideoDetailPinnedProgressBar =
            userDefaults.object(forKey: Self.showsVideoDetailPinnedProgressBarKey) as? Bool ?? false
        videoDetailAutoplayEnabled =
            Self.boolValue(forKey: Self.videoDetailAutoplayEnabledKey, in: userDefaults) ?? true
        videoDetailLandscapeRotationAutoFullscreenEnabled =
            Self.boolValue(forKey: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled
        videoDetailDefaultExpandDescriptionEnabled =
            Self.boolValue(forKey: Self.videoDetailDefaultExpandDescriptionEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailDefaultExpandDescriptionEnabled
        videoDetailSwipeTabSwitchEnabled =
            Self.boolValue(forKey: Self.videoDetailSwipeTabSwitchEnabledKey, in: userDefaults)
                ?? Self.defaultVideoDetailSwipeTabSwitchEnabled
        videoDetailDefaultContentTab =
            Self.storedVideoDetailDefaultContentTab(in: userDefaults)
        videoPlaybackOrder =
            userDefaults.string(
                forKey: Self.videoPlaybackOrderKey
            ).flatMap(VideoPlaybackOrder.init(rawValue:)) ?? .pause
        videoListenPlaybackOrder =
            userDefaults.string(
                forKey: Self.videoListenPlaybackOrderKey
            ).flatMap(VideoListenPlaybackOrder.init(rawValue:)) ?? .sequential
        videoListenPlaylistSortOrder =
            userDefaults.string(
                forKey: Self.videoListenPlaylistSortOrderKey
            ).flatMap(VideoListenPlaylistSortOrder.init(rawValue:)) ?? .normal
        videoSubtitlePreference =
            userDefaults.string(
                forKey: Self.videoSubtitlePreferenceKey
            ).flatMap(VideoSubtitlePreference.init(rawValue:)) ?? .off
        incognitoModeEnabled = userDefaults.object(forKey: Self.incognitoModeEnabledKey) as? Bool ?? false
        guestModeEnabled = userDefaults.object(forKey: Self.guestModeEnabledKey) as? Bool ?? false
        dynamicCommentHitAreaVisualizationExperimentEnabled =
            userDefaults.object(
                forKey: Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey
            ) as? Bool ?? false
        blockedHomeRecommendationUPNames =
            userDefaults.dictionary(forKey: Self.blockedHomeRecommendationUPNamesKey) as? [String: String] ?? [:]
        blockedHomeRecommendationUPMIDs = Set(
            (userDefaults.stringArray(forKey: Self.blockedHomeRecommendationUPMIDsKey) ?? [])
                .compactMap(Int64.init)
                .filter { $0 > 0 }
        )
        videoDetailActionButtonStyle =
            userDefaults.string(forKey: Self.videoDetailActionButtonStyleKey)
            .flatMap(VideoDetailActionButtonStyle.init(rawValue:)) ?? .plain
        minimizesTabBarOnScroll = userDefaults.object(forKey: Self.minimizesTabBarOnScrollKey) as? Bool ?? true
        liquidGlassStylePreference = AppLiquidGlassStylePreference(
            storedRawValue: userDefaults.string(forKey: Self.liquidGlassStylePreferenceKey)
        )
        remoteImageClarityPreset = RemoteImageClarityPreset.stored(in: userDefaults)
        videoCoverBadgeShadowOpacity = VideoCoverBadgeShadow.normalized(
            userDefaults.object(forKey: Self.videoCoverBadgeShadowOpacityKey) as? Double
                ?? VideoCoverBadgeShadow.defaultOpacity
        )
        videoCoverBottomScrimEnabled =
            userDefaults.object(forKey: Self.videoCoverBottomScrimEnabledKey) as? Bool
            ?? VideoCoverBottomScrimSettings.defaultIsEnabled
        showsVideoCoverDurationBadges =
            userDefaults.object(forKey: Self.videoCoverDurationBadgesEnabledKey) as? Bool
            ?? VideoCoverDurationBadgeSettings.defaultIsEnabled
        showsVideoCoverStats = userDefaults.bool(forKey: VideoCoverStatsSettings.storageKey)
        remoteImageDiagnosticsEnabled =
            userDefaults.object(
                forKey: Self.remoteImageDiagnosticsEnabledKey
            ) as? Bool ?? RemoteImageDiagnosticsSettings.defaultIsEnabled
        force120HzScrollingEnabled =
            userDefaults.object(forKey: Self.force120HzScrollingEnabledKey) as? Bool ?? false
        visibleRootTabs = Self.normalizedVisibleRootTabs(
            userDefaults.stringArray(forKey: Self.visibleRootTabsKey)
        )
        visibleDynamicFeedKinds = DynamicFeedKind.normalizedVisibleKinds(
            userDefaults.stringArray(forKey: Self.visibleDynamicFeedKindsKey)
        )
        let defaultDynamicLayoutMode =
            DynamicFeedLayoutMode(
                rawValue: userDefaults.string(forKey: Self.dynamicFeedDefaultLayoutModeKey) ?? ""
            ) ?? Self.defaultDynamicFeedLayoutMode
        dynamicFeedDefaultLayoutMode = defaultDynamicLayoutMode
        dynamicFeedLayoutMode = defaultDynamicLayoutMode
        homeFeedLayout =
            HomeFeedLayout(
                rawValue: userDefaults.string(forKey: Self.homeFeedLayoutKey) ?? ""
            ) ?? Self.defaultHomeFeedLayout
        homeRecommendFeedSourcePreference =
            HomeRecommendFeedSourcePreference(
                rawValue: userDefaults.string(forKey: Self.homeRecommendFeedSourcePreferenceKey) ?? ""
            ) ?? Self.defaultHomeRecommendFeedSourcePreference
        showsHotSearches = userDefaults.object(forKey: Self.showsHotSearchesKey) as? Bool ?? true
        PlayerSettings.shared.reload()
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        appearanceMode = mode
        userDefaults.set(mode.rawValue, forKey: Self.appearanceModeKey)
    }

    func setAppIconPreference(_ preference: AppIconPreference) {
        appIconPreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.appIconPreferenceKey)
    }

    func setFollowsSystemFontSize(_ followsSystem: Bool) {
        followsSystemFontSize = followsSystem
        userDefaults.set(followsSystem, forKey: Self.followsSystemFontSizeKey)
    }

    func setManualFontSize(_ size: AppManualFontSize) {
        manualFontSize = size
        userDefaults.set(size.rawValue, forKey: Self.manualFontSizeKey)
    }

    @discardableResult
    func setAppTintColorHex(_ hex: String) -> Bool {
        guard let normalizedHex = AppThemeTintColor.normalizedHex(hex) else { return false }
        appTintColorHex = normalizedHex
        userDefaults.set(normalizedHex, forKey: Self.appTintColorHexKey)
        return true
    }

    func setAppTintColor(_ color: Color) {
        guard let hex = AppThemeTintColor.hexString(from: color) else { return }
        setAppTintColorHex(hex)
    }

    func resetAppTintColor() {
        setAppTintColorHex(Self.defaultAppTintColorHex)
    }

    func setDefaultPlaybackRate(_ rate: Double) {
        let normalizedRate = Self.normalizedPlaybackRate(rate)
        defaultPlaybackRate = normalizedRate
        userDefaults.set(normalizedRate, forKey: Self.defaultPlaybackRateKey)
    }

    func setPlaybackHistorySyncThresholdSeconds(_ seconds: Int) {
        let normalizedSeconds = Self.normalizedPlaybackHistorySyncThresholdSeconds(seconds)
        playbackHistorySyncThresholdSeconds = normalizedSeconds
        userDefaults.set(normalizedSeconds, forKey: Self.playbackHistorySyncThresholdSecondsKey)
    }

    private func ensurePlaybackProgressLoaded() {
        guard !hasLoadedPlaybackProgress else { return }
        hasLoadedPlaybackProgress = true
        if let progressData = userDefaults.data(forKey: Self.playbackProgressByBVIDKey),
            let progress = try? JSONDecoder().decode([String: StoredPlaybackProgress].self, from: progressData)
        {
            playbackProgressByBVID = progress
        }
    }

    func recordPlaybackProgress(
        video: VideoItem,
        cid: Int?,
        progress: TimeInterval,
        duration: TimeInterval?
    ) {
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bvid.isEmpty,
            progress.isFinite,
            progress >= TimeInterval(playbackHistorySyncThresholdSeconds)
        else { return }
        ensurePlaybackProgressLoaded()
        playbackProgressByBVID[bvid] = StoredPlaybackProgress(
            bvid: bvid,
            cid: cid ?? video.cid,
            playbackTime: progress,
            playbackDuration: duration,
            updatedAt: Date()
        )
        persistPlaybackProgress()
    }

    func localPlaybackResumeTime(
        for video: VideoItem,
        cid: Int?,
        duration: TimeInterval?
    ) -> TimeInterval? {
        guard let progress = localPlaybackProgress(for: video, duration: duration) else { return nil }
        if let progressCID = progress.cid,
            let cid,
            progressCID != cid
        {
            return nil
        }
        return progress.playbackTime
    }

    func localPlaybackProgress(
        for video: VideoItem,
        duration: TimeInterval?
    ) -> StoredPlaybackProgress? {
        guard !incognitoModeEnabled else { return nil }
        let bvid = video.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bvid.isEmpty else { return nil }
        ensurePlaybackProgressLoaded()
        guard let progress = playbackProgressByBVID[bvid],
            isUsablePlaybackProgress(progress, duration: duration)
        else { return nil }
        return progress
    }

    func recordSessionWatchedVideo(bvid: String) {
        guard !incognitoModeEnabled else { return }
        let normalized = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        sessionWatchedBVIDs.insert(normalized)
    }

    func watchedVideoBVIDs() -> Set<String> {
        guard !incognitoModeEnabled else { return [] }
        ensurePlaybackProgressLoaded()
        var watched = sessionWatchedBVIDs
        watched.formUnion(playbackProgressByBVID.keys)
        return watched
    }

    private func isUsablePlaybackProgress(
        _ progress: StoredPlaybackProgress,
        duration: TimeInterval?
    ) -> Bool {
        guard progress.playbackTime.isFinite,
            progress.playbackTime >= TimeInterval(playbackHistorySyncThresholdSeconds)
        else { return false }
        let resolvedDuration = duration ?? progress.playbackDuration
        if let resolvedDuration, resolvedDuration > 0 {
            let remaining = resolvedDuration - progress.playbackTime
            guard remaining > 15, progress.playbackTime / resolvedDuration < 0.96 else { return false }
        }
        return true
    }

    func setPreferredVideoQuality(_ quality: Int?) {
        let normalizedQuality = Self.normalizedVideoQuality(quality)
        preferredVideoQuality = normalizedQuality
        if let normalizedQuality {
            userDefaults.set(normalizedQuality, forKey: Self.preferredVideoQualityKey)
        } else {
            userDefaults.set(0, forKey: Self.preferredVideoQualityKey)
        }
    }

    func setCellularPreferredVideoQuality(_ quality: Int?) {
        let normalizedQuality = Self.normalizedVideoQuality(quality)
        cellularPreferredVideoQuality = normalizedQuality
        if let normalizedQuality {
            userDefaults.set(normalizedQuality, forKey: Self.cellularPreferredVideoQualityKey)
        } else {
            userDefaults.set(0, forKey: Self.cellularPreferredVideoQualityKey)
        }
    }

    func setPlaybackStreamSourcePreference(_ preference: PlaybackStreamSourcePreference) {
        playbackStreamSourcePreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.playbackStreamSourcePreferenceKey)
    }

    func setVideoCodecPreference(_ preference: VideoCodecPreference) {
        let resolvedPreference = preference.resolvedForCurrentDevice
        videoCodecPreference = resolvedPreference
        userDefaults.set(resolvedPreference.rawValue, forKey: Self.videoCodecPreferenceKey)
        PlayerSettings.shared.reload()
    }

    func setForceHardwareDecodeEnabled(_ isEnabled: Bool) {
        forceHardwareDecodeEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.forceHardwareDecodeKey)
        PlayerSettings.shared.reload()
    }

    func setPlayerThreeZoneVerticalGestureEnabled(_ isEnabled: Bool) {
        playerThreeZoneVerticalGestureEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.playerThreeZoneVerticalGestureKey)
    }

    func setPlayerPinchFullscreenGestureEnabled(_ isEnabled: Bool) {
        playerPinchFullscreenGestureEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.playerPinchFullscreenGestureKey)
    }

    func setPlayerHighEnergyCurveEnabled(_ isEnabled: Bool) {
        playerHighEnergyCurveEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.playerHighEnergyCurveEnabledKey)
    }

    func setHomeRecommendFeedSourcePreference(_ preference: HomeRecommendFeedSourcePreference) {
        homeRecommendFeedSourcePreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.homeRecommendFeedSourcePreferenceKey)
    }

    func setPlaybackCDNPreference(_ preference: PlaybackCDNPreference) {
        playbackCDNPreference = preference
        clearTemporaryPlaybackCDNAvoidance()
        userDefaults.set(preference.rawValue, forKey: Self.playbackCDNPreferenceKey)
    }

    func setPlaybackCustomCDNHost(_ host: String?) {
        let normalizedHost = PlaybackCDNPreference.normalizedCustomHost(host)
        guard playbackCustomCDNHost != normalizedHost else { return }
        playbackCustomCDNHost = normalizedHost
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
        if let normalizedHost {
            userDefaults.set(normalizedHost, forKey: Self.playbackCustomCDNHostKey)
        } else {
            userDefaults.removeObject(forKey: Self.playbackCustomCDNHostKey)
        }
    }

    func setPlaybackCDNProbeRefreshPolicy(_ policy: PlaybackCDNProbeRefreshPolicy) {
        playbackCDNProbeRefreshPolicy = policy
        userDefaults.set(policy.rawValue, forKey: Self.playbackCDNProbeRefreshPolicyKey)
    }

    func setPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) {
        let normalizedMinutes = Self.normalizedPlaybackCDNProbeRefreshIntervalMinutes(minutes)
        playbackCDNProbeRefreshIntervalMinutes = normalizedMinutes
        userDefaults.set(normalizedMinutes, forKey: Self.playbackCDNProbeRefreshIntervalMinutesKey)
    }

    func setPlaybackNetworkAddressFamilyPreference(_ preference: PlaybackNetworkAddressFamilyPreference) {
        playbackNetworkAddressFamilyPreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.playbackNetworkAddressFamilyPreferenceKey)
        clearTemporaryPlaybackCDNAvoidance()
        clearPlaybackCDNProbeSnapshots()
    }

    func setPrefersBackupAudioURL(_ isEnabled: Bool) {
        prefersBackupAudioURL = isEnabled
        userDefaults.set(isEnabled, forKey: Self.prefersBackupAudioURLKey)
    }

    func effectivePreferredVideoQuality(for networkClass: PlaybackEnvironment.NetworkClass) -> Int? {
        Self.effectivePreferredVideoQuality(
            preferred: preferredVideoQuality,
            cellular: cellularPreferredVideoQuality,
            networkClass: networkClass
        )
    }

    nonisolated static func effectivePreferredVideoQuality(
        preferred: Int?,
        cellular: Int?,
        networkClass: PlaybackEnvironment.NetworkClass
    ) -> Int? {
        switch networkClass {
        case .cellular, .constrained:
            return cellular ?? preferred
        case .wifi, .unknown:
            return preferred
        }
    }

    func effectivePlaybackCDNPreference(for preference: PlaybackCDNPreference) -> PlaybackCDNPreference {
        guard preference == .automatic else { return preference }
        return playbackCDNRecommendation(allowExpired: true) ?? .automatic
    }

    @discardableResult
    func temporarilyAvoidAutomaticPlaybackCDN(
        _ preference: PlaybackCDNPreference,
        duration: TimeInterval = 10 * 60
    ) -> Bool {
        guard playbackCDNPreference == .automatic,
            preference.isManualHost
        else { return false }
        let expiration = Date().addingTimeInterval(max(30, duration))
        temporarilyAvoidedPlaybackCDNPreferences[preference] = expiration
        objectWillChange.send()
        return true
    }

    func setPlaybackCDNProbeSnapshot(_ snapshot: PlaybackCDNProbeSnapshot?) {
        let contextKey = currentPlaybackCDNProbeContextKey
        let previousSnapshot = playbackCDNProbeSnapshotsByContext[contextKey]
        let currentPreference =
            previousSnapshot?.recommendedPreference
            ?? previousSnapshot?.actionableResults.first?.preference
        let keepsCurrentRecommendation =
            playbackCDNPreference == .automatic
            && currentPreference.map { !isPlaybackCDNTemporarilyAvoided($0) } != false
        let snapshot =
            playbackCDNPreference == .automatic
            ? snapshot?.stabilizedRecommendation(
                previous: previousSnapshot,
                keepsCurrentRecommendation: keepsCurrentRecommendation
            )
            : snapshot
        playbackCDNProbeSnapshot = snapshot
        if let snapshot {
            playbackCDNProbeSnapshotsByContext[contextKey] = snapshot
            if let data = try? JSONEncoder().encode(snapshot) {
                userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotKey)
            }
        } else {
            playbackCDNProbeSnapshotsByContext[contextKey] = nil
            userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey)
        }
        persistPlaybackCDNProbeSnapshotsByContext()
    }

    func syncPlaybackCDNProbeSnapshotForCurrentContext() {
        let currentSnapshot = playbackCDNProbeSnapshotsByContext[currentPlaybackCDNProbeContextKey]
        guard playbackCDNProbeSnapshot != currentSnapshot else { return }
        playbackCDNProbeSnapshot = currentSnapshot
    }

    private func playbackCDNRecommendation(allowExpired: Bool) -> PlaybackCDNPreference? {
        guard let snapshot = playbackCDNProbeSnapshotForCurrentContext,
            allowExpired || !snapshot.isExpired(freshnessInterval: playbackCDNProbeRefreshInterval)
        else { return nil }
        var seenPreferences = Set<PlaybackCDNPreference>()
        var candidates = [PlaybackCDNPreference]()
        func appendCandidate(_ preference: PlaybackCDNPreference?) {
            guard let preference,
                snapshot.result(for: preference)?.isActionableForPlaybackRecommendation == true,
                seenPreferences.insert(preference).inserted
            else { return }
            candidates.append(preference)
        }
        appendCandidate(snapshot.recommendedPreference)
        for result in snapshot.actionableResults {
            appendCandidate(result.preference)
        }
        return candidates.first { !isPlaybackCDNTemporarilyAvoided($0) }
    }

    private func isPlaybackCDNTemporarilyAvoided(_ preference: PlaybackCDNPreference, now: Date = Date()) -> Bool {
        guard let expiresAt = temporarilyAvoidedPlaybackCDNPreferences[preference] else { return false }
        return expiresAt > now
    }

    private func clearTemporaryPlaybackCDNAvoidance() {
        guard !temporarilyAvoidedPlaybackCDNPreferences.isEmpty else { return }
        temporarilyAvoidedPlaybackCDNPreferences.removeAll()
        objectWillChange.send()
    }

    var currentPlaybackCDNProbeContextKey: String {
        Self.playbackCDNProbeContextKey(
            networkClass: PlaybackEnvironment.current.networkClass,
            addressFamilyPreference: playbackNetworkAddressFamilyPreference
        )
    }

    private func clearPlaybackCDNProbeSnapshots() {
        playbackCDNProbeSnapshot = nil
        playbackCDNProbeSnapshotsByContext.removeAll()
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotKey)
        userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey)
    }

    private func persistPlaybackCDNProbeSnapshotsByContext() {
        guard !playbackCDNProbeSnapshotsByContext.isEmpty,
            let data = try? JSONEncoder().encode(playbackCDNProbeSnapshotsByContext)
        else {
            userDefaults.removeObject(forKey: Self.playbackCDNProbeSnapshotsByContextKey)
            return
        }
        userDefaults.set(data, forKey: Self.playbackCDNProbeSnapshotsByContextKey)
    }

    private func persistPlaybackProgress() {
        if playbackProgressByBVID.count > Self.maxStoredPlaybackProgressCount {
            playbackProgressByBVID = Dictionary(
                uniqueKeysWithValues: playbackProgressByBVID
                    .values
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .prefix(Self.maxStoredPlaybackProgressCount)
                    .map { ($0.bvid, $0) }
            )
        }
        playbackProgressStorage.save(playbackProgressByBVID)
    }

    private static func playbackCDNProbeContextKey(
        networkClass: PlaybackEnvironment.NetworkClass,
        addressFamilyPreference: PlaybackNetworkAddressFamilyPreference
    ) -> String {
        "\(networkClass.cacheKey)|\(addressFamilyPreference.rawValue)"
    }

    func setBlocksAdDynamics(_ isEnabled: Bool) {
        blocksAdDynamics = isEnabled
        userDefaults.set(isEnabled, forKey: Self.blocksAdDynamicsKey)
    }

    func setBlocksGoodsDynamics(_ isEnabled: Bool) {
        blocksGoodsDynamics = isEnabled
        userDefaults.set(isEnabled, forKey: Self.blocksGoodsDynamicsKey)
    }

    func setBlocksGoodsComments(_ isEnabled: Bool) {
        blocksGoodsComments = isEnabled
        userDefaults.set(isEnabled, forKey: Self.blocksGoodsCommentsKey)
    }

    var commentFilterPolicy: BiliCommentFilterPolicy {
        BiliCommentFilterPolicy(
            blocksGoodsComments: blocksGoodsComments,
            blocksAtOnlyComments: blocksAtOnlyComments,
            blockedAtMentionLimit: blockedCommentAtLimit,
            blockedKeywords: blockedCommentKeywords,
            blockedAuthorMIDs: blockedCommentAuthorMIDs
        )
    }

    func setBlocksAtOnlyComments(_ isEnabled: Bool) {
        blocksAtOnlyComments = isEnabled
        userDefaults.set(isEnabled, forKey: Self.blocksAtOnlyCommentsKey)
    }

    func setBlockedCommentAtLimit(_ limit: Int) {
        let normalized = Self.normalizedRecommendFilterValue(
            limit,
            supportedValues: Self.supportedBlockedCommentAtLimits
        )
        blockedCommentAtLimit = normalized
        userDefaults.set(normalized, forKey: Self.blockedCommentAtLimitKey)
    }

    func setBlockedCommentKeywords(_ keywords: [String]) {
        blockedCommentKeywords = Self.normalizedBlockedKeywords(keywords)
        persistBlockedCommentKeywords()
    }

    func addBlockedCommentKeyword(_ keyword: String) {
        let normalizedKeyword = Self.normalizedBlockedKeyword(keyword)
        guard !normalizedKeyword.isEmpty else { return }
        guard !blockedCommentKeywords.contains(where: {
            Self.blockedKeywordKey($0) == Self.blockedKeywordKey(normalizedKeyword)
        }) else {
            return
        }
        blockedCommentKeywords.append(normalizedKeyword)
        persistBlockedCommentKeywords()
    }

    func removeBlockedCommentKeyword(_ keyword: String) {
        let keywordKey = Self.blockedKeywordKey(keyword)
        let updated = blockedCommentKeywords.filter { Self.blockedKeywordKey($0) != keywordKey }
        guard updated.count != blockedCommentKeywords.count else { return }
        blockedCommentKeywords = updated
        persistBlockedCommentKeywords()
    }

    func clearBlockedCommentKeywords() {
        guard !blockedCommentKeywords.isEmpty else { return }
        blockedCommentKeywords = []
        persistBlockedCommentKeywords()
    }

    func addBlockedCommentAuthorMID(_ mid: Int64) {
        guard mid > 0 else { return }
        guard blockedCommentAuthorMIDs.insert(mid).inserted else { return }
        persistBlockedCommentAuthorMIDs()
    }

    func removeBlockedCommentAuthorMID(_ mid: Int64) {
        guard blockedCommentAuthorMIDs.remove(mid) != nil else { return }
        persistBlockedCommentAuthorMIDs()
    }

    func syncBlockedCommentAuthorMIDs(_ mids: Set<Int64>) {
        let valid = Set(mids.filter { $0 > 0 })
        guard valid != blockedCommentAuthorMIDs else { return }
        blockedCommentAuthorMIDs = valid
        persistBlockedCommentAuthorMIDs()
    }

    func setDefaultCommentSort(_ sort: CommentSort) {
        defaultCommentSort = sort
        userDefaults.set(sort.rawValue, forKey: Self.defaultCommentSortKey)
    }

    func setDefaultCommentReplySort(_ sort: CommentSort) {
        defaultCommentReplySort = sort
        userDefaults.set(sort.rawValue, forKey: Self.defaultCommentReplySortKey)
    }

    func setCommentBodyCollapseLineLimit(_ lineLimit: Int) {
        let normalized = Self.normalizedCommentCollapseLineLimit(lineLimit)
        commentBodyCollapseLineLimit = normalized
        userDefaults.set(normalized, forKey: Self.commentBodyCollapseLineLimitKey)
    }

    func setCommentInlineReplyExpandThreshold(_ threshold: Int) {
        let normalized = CommentInlineReplyExpandPolicy.normalizedThreshold(threshold)
        commentInlineReplyExpandThreshold = normalized
        userDefaults.set(normalized, forKey: Self.commentInlineReplyExpandThresholdKey)
    }

    func setDefaultCommentReplySheetViewMode(_ mode: CommentReplySheetViewMode) {
        defaultCommentReplySheetViewMode = mode
        userDefaults.set(mode.rawValue, forKey: Self.defaultCommentReplySheetViewModeKey)
    }

    func setBlocksChargingVideos(_ isEnabled: Bool) {
        blocksChargingVideos = isEnabled
        userDefaults.set(isEnabled, forKey: Self.blocksChargingVideosKey)
    }

    func setBlockedDynamicKeywords(_ keywords: [String]) {
        blockedDynamicKeywords = Self.normalizedBlockedDynamicKeywords(keywords)
        persistBlockedDynamicKeywords()
    }

    func addBlockedDynamicKeyword(_ keyword: String) {
        let normalizedKeyword = Self.normalizedBlockedDynamicKeyword(keyword)
        guard !normalizedKeyword.isEmpty else { return }
        guard
            !blockedDynamicKeywords.contains(where: {
                Self.blockedDynamicKeywordKey($0) == Self.blockedDynamicKeywordKey(normalizedKeyword)
            })
        else {
            return
        }
        blockedDynamicKeywords.append(normalizedKeyword)
        persistBlockedDynamicKeywords()
    }

    func removeBlockedDynamicKeyword(_ keyword: String) {
        let keywordKey = Self.blockedDynamicKeywordKey(keyword)
        let updated = blockedDynamicKeywords.filter { Self.blockedDynamicKeywordKey($0) != keywordKey }
        guard updated.count != blockedDynamicKeywords.count else { return }
        blockedDynamicKeywords = updated
        persistBlockedDynamicKeywords()
    }

    func removeBlockedDynamicKeywords(at offsets: IndexSet) {
        guard !offsets.isEmpty else { return }
        blockedDynamicKeywords.remove(atOffsets: offsets)
        persistBlockedDynamicKeywords()
    }

    func clearBlockedDynamicKeywords() {
        guard !blockedDynamicKeywords.isEmpty else { return }
        blockedDynamicKeywords = []
        persistBlockedDynamicKeywords()
    }

    func setRecommendMinimumDurationSeconds(_ seconds: Int) {
        recommendMinimumDurationSeconds = Self.normalizedRecommendFilterValue(
            seconds,
            supportedValues: Self.supportedRecommendMinimumDurations
        )
        userDefaults.set(recommendMinimumDurationSeconds, forKey: Self.recommendMinimumDurationSecondsKey)
    }

    func setRecommendMinimumViewCount(_ count: Int) {
        recommendMinimumViewCount = Self.normalizedRecommendFilterValue(
            count,
            supportedValues: Self.supportedRecommendMinimumViews
        )
        userDefaults.set(recommendMinimumViewCount, forKey: Self.recommendMinimumViewCountKey)
    }

    func setRecommendMinimumLikeRatioPercent(_ percent: Int) {
        recommendMinimumLikeRatioPercent = Self.normalizedRecommendFilterValue(
            percent,
            supportedValues: Self.supportedRecommendMinimumLikeRatios
        )
        userDefaults.set(recommendMinimumLikeRatioPercent, forKey: Self.recommendMinimumLikeRatioPercentKey)
    }

    func setAppliesRecommendFiltersToRelatedVideos(_ isEnabled: Bool) {
        appliesRecommendFiltersToRelatedVideos = isEnabled
        userDefaults.set(isEnabled, forKey: Self.appliesRecommendFiltersToRelatedVideosKey)
    }

    func setBlockedRecommendKeywords(_ keywords: [String]) {
        blockedRecommendKeywords = Self.normalizedBlockedRecommendKeywords(keywords)
        persistBlockedRecommendKeywords()
    }

    func addBlockedRecommendKeyword(_ keyword: String) {
        let normalizedKeyword = Self.normalizedBlockedRecommendKeyword(keyword)
        guard !normalizedKeyword.isEmpty else { return }
        guard
            !blockedRecommendKeywords.contains(where: {
                Self.blockedRecommendKeywordKey($0) == Self.blockedRecommendKeywordKey(normalizedKeyword)
            })
        else {
            return
        }
        blockedRecommendKeywords.append(normalizedKeyword)
        persistBlockedRecommendKeywords()
    }

    func removeBlockedRecommendKeyword(_ keyword: String) {
        let keywordKey = Self.blockedRecommendKeywordKey(keyword)
        let updated = blockedRecommendKeywords.filter { Self.blockedRecommendKeywordKey($0) != keywordKey }
        guard updated.count != blockedRecommendKeywords.count else { return }
        blockedRecommendKeywords = updated
        persistBlockedRecommendKeywords()
    }

    func removeBlockedRecommendKeywords(at offsets: IndexSet) {
        guard !offsets.isEmpty else { return }
        blockedRecommendKeywords.remove(atOffsets: offsets)
        persistBlockedRecommendKeywords()
    }

    func clearBlockedRecommendKeywords() {
        guard !blockedRecommendKeywords.isEmpty else { return }
        blockedRecommendKeywords = []
        persistBlockedRecommendKeywords()
    }

    func setDanmakuEnabled(_ isEnabled: Bool) {
        danmakuEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.danmakuEnabledKey)
    }

    func setDanmakuSettings(_ settings: DanmakuSettings) {
        let normalizedSettings = settings.normalized
        danmakuSettings = normalizedSettings
        guard let data = try? JSONEncoder().encode(normalizedSettings) else { return }
        userDefaults.set(data, forKey: Self.danmakuSettingsKey)
    }

    func setDanmakuSendStyle(_ style: DanmakuSendStylePreference) {
        let normalizedStyle = style.normalized
        guard danmakuSendStyle != normalizedStyle else { return }
        danmakuSendStyle = normalizedStyle
        guard let data = try? JSONEncoder().encode(normalizedStyle) else { return }
        userDefaults.set(data, forKey: Self.danmakuSendStyleKey)
    }

    func setSponsorBlockEnabled(_ isEnabled: Bool) {
        sponsorBlockEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.sponsorBlockEnabledKey)
    }

    var allowsPictureInPictureController: Bool {
        pictureInPictureEnabled || autoPictureInPictureOnExitEnabled
    }

    func setPictureInPictureEnabled(_ isEnabled: Bool) {
        pictureInPictureEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.pictureInPictureEnabledKey)
    }

    func setAutoPictureInPictureOnExitEnabled(_ isEnabled: Bool) {
        autoPictureInPictureOnExitEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.autoPictureInPictureOnExitEnabledKey)
    }

    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) {
        backgroundPlaybackEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.backgroundPlaybackEnabledKey)
    }

    func setPlayerPerformanceOverlayEnabled(_ isEnabled: Bool) {
        playerPerformanceOverlayEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.playerPerformanceOverlayEnabledKey)
        if !isEnabled, userDefaults === UserDefaults.standard {
            PlaybackHitchMonitor.shared.stopIfMonitoringDisabled(userDefaults: userDefaults)
        }
    }

    func setResourceLoadingResumePacketWarmupEnabled(_ isEnabled: Bool) {
        resourceLoadingResumePacketWarmupEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.resourceLoadingResumePacketWarmupEnabledKey)
    }

    func setPlaybackPlayableFallbackDeadlineExperimentEnabled(_ isEnabled: Bool) {
        playbackPlayableFallbackDeadlineExperimentEnabled = isEnabled
        userDefaults.set(
            isEnabled,
            forKey: Self.playbackPlayableFallbackDeadlineExperimentEnabledKey
        )
    }

    var usesNativePlaybackSurface: Bool {
        true
    }

    var usesSystemNativePlaybackControlsUI: Bool {
        false
    }

    var usesCustomPlaybackControlsOverlay: Bool {
        true
    }

    func setVideoRotationFrameReportOverlayEnabled(_ isEnabled: Bool) {
        videoRotationFrameReportOverlayEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoRotationFrameReportOverlayEnabledKey)
    }

    func setVideoDetailNavigationLatencyDiagnosticsEnabled(_ isEnabled: Bool) {
        videoDetailNavigationLatencyDiagnosticsEnabled = isEnabled
        userDefaults.set(
            isEnabled,
            forKey: Self.videoDetailNavigationLatencyDiagnosticsEnabledKey
        )
    }

    func setPlayerControlEdgeScrimEnabled(_ isEnabled: Bool) {
        playerControlEdgeScrimEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.playerControlEdgeScrimEnabledKey)
    }

    func setShowsVideoDetailNetworkDiagnosticsButton(_ isEnabled: Bool) {
        showsVideoDetailNetworkDiagnosticsButton = isEnabled
        userDefaults.set(isEnabled, forKey: Self.showsVideoDetailNetworkDiagnosticsButtonKey)
    }

    func setShowsVideoDetailPinnedProgressBar(_ isEnabled: Bool) {
        showsVideoDetailPinnedProgressBar = isEnabled
        userDefaults.set(isEnabled, forKey: Self.showsVideoDetailPinnedProgressBarKey)
    }

    func setVideoDetailAutoplayEnabled(_ isEnabled: Bool) {
        videoDetailAutoplayEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoDetailAutoplayEnabledKey)
    }

    func setVideoDetailLandscapeRotationAutoFullscreenEnabled(_ isEnabled: Bool) {
        videoDetailLandscapeRotationAutoFullscreenEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoDetailLandscapeRotationAutoFullscreenEnabledKey)
    }

    func setVideoDetailDefaultExpandDescriptionEnabled(_ isEnabled: Bool) {
        videoDetailDefaultExpandDescriptionEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoDetailDefaultExpandDescriptionEnabledKey)
    }

    func setVideoDetailSwipeTabSwitchEnabled(_ isEnabled: Bool) {
        videoDetailSwipeTabSwitchEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoDetailSwipeTabSwitchEnabledKey)
    }

    func setVideoDetailDefaultContentTab(_ tab: VideoDetailContentTab) {
        videoDetailDefaultContentTab = tab
        userDefaults.set(tab.rawValue, forKey: Self.videoDetailDefaultContentTabKey)
    }

    func setVideoPlaybackOrder(_ order: VideoPlaybackOrder) {
        videoPlaybackOrder = order
        userDefaults.set(order.rawValue, forKey: Self.videoPlaybackOrderKey)
    }

    func setVideoListenPlaybackOrder(_ order: VideoListenPlaybackOrder) {
        videoListenPlaybackOrder = order
        userDefaults.set(order.rawValue, forKey: Self.videoListenPlaybackOrderKey)
    }

    func setVideoSubtitlePreference(_ preference: VideoSubtitlePreference) {
        videoSubtitlePreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.videoSubtitlePreferenceKey)
    }

    func setVideoListenPlaylistSortOrder(_ order: VideoListenPlaylistSortOrder) {
        videoListenPlaylistSortOrder = order
        userDefaults.set(order.rawValue, forKey: Self.videoListenPlaylistSortOrderKey)
    }

    func setIncognitoModeEnabled(_ isEnabled: Bool) {
        incognitoModeEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.incognitoModeEnabledKey)
    }

    func setGuestModeEnabled(_ isEnabled: Bool) {
        guestModeEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.guestModeEnabledKey)
    }

    @available(*, deprecated, message: "Multi-account routing is always enabled")
    func setMultiAccountExperimentEnabled(_ isEnabled: Bool) {
        guard isEnabled else { return }
        userDefaults.set(true, forKey: Self.multiAccountExperimentEnabledKey)
    }

    func recordAccountLibraryChange(purpose: BiliAccountPurpose = .interaction) {
        accountLibraryChangeRevision &+= 1
        if purpose == .historyRead { accountWatchLaterChangeRevision &+= 1 }
        else { accountFavoriteChangeRevision &+= 1 }
    }

    func accountLibraryRevision(for purpose: BiliAccountPurpose) -> Int {
        purpose == .historyRead ? accountWatchLaterChangeRevision : accountFavoriteChangeRevision
    }

    func cachedWatchLaterContains(
        aid: Int?,
        bvid: String?,
        accountMID: Int?,
        credentialVersion: Int,
        cookieHeader: String
    ) -> Bool? {
        guard let cache = watchLaterMembershipCache,
              cache.accountMID == accountMID,
              cache.credentialVersion == credentialVersion,
              cache.cookieHeader == cookieHeader
        else { return nil }

        if let aid, aid > 0 {
            return cache.aids.contains(aid)
        }
        let normalizedBVID = Self.normalizedWatchLaterBVID(bvid)
        guard !normalizedBVID.isEmpty else { return nil }
        return cache.aidlessBVIDs.contains(normalizedBVID)
            || cache.bvidsByAID.values.contains(normalizedBVID)
    }

    func updateWatchLaterMembership(
        entries: [AccountVideoEntry],
        accountMID: Int?,
        credentialVersion: Int,
        cookieHeader: String
    ) {
        var aids = Set<Int>()
        var bvidsByAID = [Int: String]()
        var aidlessBVIDs = Set<String>()
        for entry in entries {
            let normalizedBVID = Self.normalizedWatchLaterBVID(entry.bvid)
            if let aid = entry.aid, aid > 0 {
                aids.insert(aid)
                if !normalizedBVID.isEmpty {
                    bvidsByAID[aid] = normalizedBVID
                }
            } else if !normalizedBVID.isEmpty {
                aidlessBVIDs.insert(normalizedBVID)
            }
        }
        watchLaterMembershipCache = WatchLaterMembershipCache(
            accountMID: accountMID,
            credentialVersion: credentialVersion,
            cookieHeader: cookieHeader,
            aids: aids,
            bvidsByAID: bvidsByAID,
            aidlessBVIDs: aidlessBVIDs
        )
    }

    func applyWatchLaterMutation(
        addedAIDs: [Int],
        removedAIDs: [Int],
        accountMID: Int?,
        credentialVersion: Int,
        cookieHeader: String
    ) {
        guard var cache = watchLaterMembershipCache,
              cache.accountMID == accountMID,
              cache.credentialVersion == credentialVersion,
              cache.cookieHeader == cookieHeader
        else { return }

        for aid in addedAIDs where aid > 0 {
            cache.aids.insert(aid)
        }
        for aid in removedAIDs where aid > 0 {
            cache.aids.remove(aid)
            cache.bvidsByAID.removeValue(forKey: aid)
        }
        watchLaterMembershipCache = cache
    }

    func clearWatchLaterMembership(
        accountMID: Int?,
        credentialVersion: Int,
        cookieHeader: String
    ) {
        watchLaterMembershipCache = WatchLaterMembershipCache(
            accountMID: accountMID,
            credentialVersion: credentialVersion,
            cookieHeader: cookieHeader,
            aids: [],
            bvidsByAID: [:],
            aidlessBVIDs: []
        )
    }

    private static func normalizedWatchLaterBVID(_ bvid: String?) -> String {
        (bvid ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func setDynamicCommentHitAreaVisualizationExperimentEnabled(_ isEnabled: Bool) {
        dynamicCommentHitAreaVisualizationExperimentEnabled = isEnabled
        userDefaults.set(
            isEnabled,
            forKey: Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey
        )
    }

    func blockHomeRecommendationUP(mid: Int64, name: String? = nil) {
        guard mid > 0 else { return }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != "Unknown" {
            blockedHomeRecommendationUPNames[String(mid)] = name
        }
        blockedHomeRecommendationUPMIDs.insert(mid)
        persistBlockedHomeRecommendationUPs()
    }

    func updateBlockedHomeRecommendationUPName(mid: Int64, name: String) {
        guard blockedHomeRecommendationUPMIDs.contains(mid) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "Unknown" else { return }
        blockedHomeRecommendationUPNames[String(mid)] = name
        persistBlockedHomeRecommendationUPs()
    }

    func unblockHomeRecommendationUP(mid: Int64) {
        guard blockedHomeRecommendationUPMIDs.contains(mid) else { return }
        blockedHomeRecommendationUPMIDs.remove(mid)
        blockedHomeRecommendationUPNames.removeValue(forKey: String(mid))
        persistBlockedHomeRecommendationUPs()
    }

    func containsBlockedHomeRecommendationUP(mid: Int64) -> Bool {
        blockedHomeRecommendationUPMIDs.contains(mid)
    }

    private func persistBlockedHomeRecommendationUPs() {
        userDefaults.set(blockedHomeRecommendationUPNames, forKey: Self.blockedHomeRecommendationUPNamesKey)
        userDefaults.set(blockedHomeRecommendationUPMIDs.sorted().map(String.init), forKey: Self.blockedHomeRecommendationUPMIDsKey)
    }

    func setVideoDetailActionButtonStyle(_ style: VideoDetailActionButtonStyle) {
        videoDetailActionButtonStyle = style
        userDefaults.set(style.rawValue, forKey: Self.videoDetailActionButtonStyleKey)
    }

    private static func boolValue(forKey key: String, in userDefaults: UserDefaults) -> Bool? {
        if let value = userDefaults.object(forKey: key) as? Bool {
            return value
        }
        guard let value = userDefaults.object(forKey: key) as? String else { return nil }
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "y":
            return true
        case "0", "false", "no", "n":
            return false
        default:
            return nil
        }
    }

    func setMinimizesTabBarOnScroll(_ isEnabled: Bool) {
        minimizesTabBarOnScroll = isEnabled
        userDefaults.set(isEnabled, forKey: Self.minimizesTabBarOnScrollKey)
    }

    func setLiquidGlassStylePreference(_ preference: AppLiquidGlassStylePreference) {
        liquidGlassStylePreference = preference
        userDefaults.set(preference.rawValue, forKey: Self.liquidGlassStylePreferenceKey)
    }

    func setRemoteImageClarityPreset(_ preset: RemoteImageClarityPreset) {
        remoteImageClarityPreset = preset
        userDefaults.set(preset.rawValue, forKey: Self.remoteImageClarityPresetKey)
    }

    func setVideoCoverBadgeShadowOpacity(_ opacity: Double) {
        let normalizedOpacity = VideoCoverBadgeShadow.normalized(opacity)
        videoCoverBadgeShadowOpacity = normalizedOpacity
        userDefaults.set(normalizedOpacity, forKey: Self.videoCoverBadgeShadowOpacityKey)
    }

    func setVideoCoverBottomScrimEnabled(_ isEnabled: Bool) {
        videoCoverBottomScrimEnabled = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoCoverBottomScrimEnabledKey)
    }

    func setShowsVideoCoverDurationBadges(_ isEnabled: Bool) {
        showsVideoCoverDurationBadges = isEnabled
        userDefaults.set(isEnabled, forKey: Self.videoCoverDurationBadgesEnabledKey)
    }

    func setShowsVideoCoverStats(_ isEnabled: Bool) {
        showsVideoCoverStats = isEnabled
        userDefaults.set(isEnabled, forKey: VideoCoverStatsSettings.storageKey)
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
        // A native TabView always needs a selectable root page.
        guard isVisible || !visibleRootTabs.contains(tab) || visibleRootTabs.count > 1 else { return }
        var tabs = visibleRootTabs
        if isVisible {
            if !tabs.contains(tab) {
                let defaultIndex = AppTab.defaultVisibleTabs.firstIndex(of: tab) ?? tabs.count
                let insertionIndex =
                    tabs.firstIndex { existing in
                        let existingIndex = AppTab.defaultVisibleTabs.firstIndex(of: existing) ?? Int.max
                        return existingIndex > defaultIndex
                    } ?? tabs.count
                tabs.insert(tab, at: insertionIndex)
            }
        } else {
            tabs.removeAll { $0 == tab }
        }
        setVisibleRootTabs(tabs)
    }

    func resetVisibleRootTabs() {
        setVisibleRootTabs(AppTab.defaultVisibleTabs)
    }

    private func setVisibleRootTabs(_ tabs: [AppTab]) {
        let normalized = AppTab.normalizedVisibleTabs(tabs)
        guard normalized != visibleRootTabs else { return }
        visibleRootTabs = normalized
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleRootTabsKey)
    }

    func setDynamicFeedTab(_ kind: DynamicFeedKind, isVisible: Bool) {
        var kinds = visibleDynamicFeedKinds
        if isVisible {
            guard !kinds.contains(kind) else { return }
            // Re-showing an option slots it back by product default order, so the
            // segment order stays deterministic without persisting hidden rows.
            let defaultIndex = DynamicFeedKind.defaultOrder.firstIndex(of: kind) ?? kinds.count
            let insertionIndex =
                kinds.firstIndex { existing in
                    (DynamicFeedKind.defaultOrder.firstIndex(of: existing) ?? Int.max) > defaultIndex
                } ?? kinds.count
            kinds.insert(kind, at: insertionIndex)
        } else {
            // A native segmented control always needs at least one segment.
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

    func resetDynamicFeedTabs() {
        setVisibleDynamicFeedKinds(DynamicFeedKind.defaultOrder)
    }

    private func setVisibleDynamicFeedKinds(_ kinds: [DynamicFeedKind]) {
        let normalized = DynamicFeedKind.normalizedVisibleKinds(kinds.map(\.rawValue))
        guard normalized != visibleDynamicFeedKinds else { return }
        visibleDynamicFeedKinds = normalized
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleDynamicFeedKindsKey)
    }

    /// Updates the persisted default layout used whenever opening or returning to the Dynamic page,
    /// and applies it to the active session layout immediately.
    func setDynamicFeedDefaultLayoutMode(_ mode: DynamicFeedLayoutMode) {
        dynamicFeedDefaultLayoutMode = mode
        dynamicFeedLayoutMode = mode
        userDefaults.set(mode.rawValue, forKey: Self.dynamicFeedDefaultLayoutModeKey)
    }

    /// Temporarily switches the Dynamic page layout for the current view session without overwriting
    /// `dynamicFeedDefaultLayoutMode`.
    func setDynamicFeedLayoutMode(_ mode: DynamicFeedLayoutMode) {
        dynamicFeedLayoutMode = mode
    }

    /// Restores the active Dynamic page layout back to `dynamicFeedDefaultLayoutMode`.
    func resetDynamicFeedLayoutModeToDefault() {
        guard dynamicFeedLayoutMode != dynamicFeedDefaultLayoutMode else { return }
        dynamicFeedLayoutMode = dynamicFeedDefaultLayoutMode
    }

    /// Resets the Dynamic page layout to its default when switching back into the Dynamic tab root,
    /// while preserving a temporary in-page switch across pushed detail views.
    func syncDynamicFeedLayoutModeOnTabSelectionChange(
        from previousTab: AppTab,
        to nextTab: AppTab,
        isDynamicDetailPresented: Bool
    ) {
        guard nextTab == .dynamic, previousTab != .dynamic, !isDynamicDetailPresented else { return }
        resetDynamicFeedLayoutModeToDefault()
    }

    func setHomeFeedLayout(_ layout: HomeFeedLayout) {
        homeFeedLayout = layout
        userDefaults.set(layout.rawValue, forKey: Self.homeFeedLayoutKey)
    }

    func setShowsHotSearches(_ isEnabled: Bool) {
        showsHotSearches = isEnabled
        userDefaults.set(isEnabled, forKey: Self.showsHotSearchesKey)
    }

    private static func normalizedPlaybackRate(_ rate: Double) -> Double {
        supportedPlaybackRates.contains(rate) ? rate : 1.0
    }

    private static func normalizedPlaybackHistorySyncThresholdSeconds(_ seconds: Int) -> Int {
        supportedPlaybackHistorySyncThresholdSeconds.contains(seconds)
            ? seconds
            : defaultPlaybackHistorySyncThresholdSeconds
    }

    private static func normalizedVideoQuality(_ quality: Int?) -> Int? {
        guard let quality, supportedVideoQualities.contains(quality) else { return nil }
        return quality
    }

    private static func normalizedPlaybackCDNProbeRefreshIntervalMinutes(_ minutes: Int) -> Int {
        min(
            max(minutes, playbackCDNProbeRefreshIntervalRange.lowerBound),
            playbackCDNProbeRefreshIntervalRange.upperBound)
    }

    private static func normalizedVisibleRootTabs(_ rawValues: [String]?) -> [AppTab] {
        guard let rawValues, !rawValues.isEmpty else {
            return AppTab.defaultVisibleTabs
        }
        let tabs = rawValues.compactMap(AppTab.init(rawValue:))
        return AppTab.normalizedVisibleTabs(tabs)
    }

    static func videoQualityTitle(_ quality: Int?) -> String {
        BiliVideoQuality.title(for: quality)
    }

    private func persistBlockedDynamicKeywords() {
        Self.persistStringArray(blockedDynamicKeywords, forKey: Self.blockedDynamicKeywordsKey, in: userDefaults)
    }

    private func persistBlockedCommentKeywords() {
        Self.persistStringArray(blockedCommentKeywords, forKey: Self.blockedCommentKeywordsKey, in: userDefaults)
    }

    private func persistBlockedCommentAuthorMIDs() {
        let values = blockedCommentAuthorMIDs.sorted().map(String.init)
        Self.persistStringArray(values, forKey: Self.blockedCommentAuthorMIDsKey, in: userDefaults)
    }

    private static func persistStringArray(_ values: [String], forKey key: String, in userDefaults: UserDefaults) {
        guard !values.isEmpty else {
            userDefaults.removeObject(forKey: key)
            return
        }
        userDefaults.set(values, forKey: key)
    }

    private static func normalizedBlockedKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { keyword in
            let normalized = normalizedBlockedKeyword(keyword)
            guard !normalized.isEmpty else { return nil }
            let key = blockedKeywordKey(normalized)
            guard seen.insert(key).inserted else { return nil }
            return normalized
        }
    }

    private static func normalizedBlockedKeyword(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blockedKeywordKey(_ keyword: String) -> String {
        normalizedBlockedKeyword(keyword).folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
    }

    private static func normalizedCommentCollapseLineLimit(_ value: Int?) -> Int {
        guard let value else { return defaultCommentBodyCollapseLineLimit }
        if supportedCommentCollapseLineLimits.contains(value) {
            return value
        }
        return defaultCommentBodyCollapseLineLimit
    }

    private func persistBlockedRecommendKeywords() {
        guard !blockedRecommendKeywords.isEmpty else {
            userDefaults.removeObject(forKey: Self.blockedRecommendKeywordsKey)
            return
        }
        userDefaults.set(blockedRecommendKeywords, forKey: Self.blockedRecommendKeywordsKey)
    }

    private static func normalizedBlockedDynamicKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { keyword in
            let normalized = normalizedBlockedDynamicKeyword(keyword)
            guard !normalized.isEmpty else { return nil }
            let key = blockedDynamicKeywordKey(normalized)
            guard seen.insert(key).inserted else { return nil }
            return normalized
        }
    }

    private static func normalizedBlockedDynamicKeyword(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blockedDynamicKeywordKey(_ keyword: String) -> String {
        normalizedBlockedDynamicKeyword(keyword).folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
    }

    private static func normalizedBlockedRecommendKeywords(_ keywords: [String]) -> [String] {
        var seen = Set<String>()
        return keywords.compactMap { keyword in
            let normalized = normalizedBlockedRecommendKeyword(keyword)
            guard !normalized.isEmpty else { return nil }
            let key = blockedRecommendKeywordKey(normalized)
            guard seen.insert(key).inserted else { return nil }
            return normalized
        }
    }

    private static func normalizedBlockedRecommendKeyword(_ keyword: String) -> String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blockedRecommendKeywordKey(_ keyword: String) -> String {
        normalizedBlockedRecommendKeyword(keyword).folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
    }

    private static func normalizedRecommendFilterValue(_ value: Int?, supportedValues: [Int]) -> Int {
        guard let value, supportedValues.contains(value) else {
            return supportedValues.first ?? 0
        }
        return value
    }
}

extension PlaybackEnvironment.NetworkClass {
    fileprivate var cacheKey: String {
        switch self {
        case .wifi:
            return "wifi"
        case .cellular:
            return "cellular"
        case .constrained:
            return "constrained"
        case .unknown:
            return "unknown"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system:
            return "跟随系统"
        case .light:
            return "浅色"
        case .dark:
            return "深色"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

enum VideoDetailActionButtonStyle: String, CaseIterable, Identifiable {
    case plain
    case liquidGlass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain:
            return "普通按钮"
        case .liquidGlass:
            return "液态玻璃按钮"
        }
    }

    var usesPlainStyle: Bool {
        self == .plain
    }
}

enum HomeFeedLayout: String, CaseIterable, Identifiable {
    case doubleColumn
    case borderedDoubleColumn
    case borderedSingleColumn
    case singleColumn

    var id: String { rawValue }

    var isDoubleColumn: Bool {
        switch self {
        case .doubleColumn, .borderedDoubleColumn:
            return true
        case .borderedSingleColumn, .singleColumn:
            return false
        }
    }

    var title: String {
        switch self {
        case .doubleColumn:
            return "自适应布局"
        case .borderedDoubleColumn:
            return "有边框自适应布局"
        case .borderedSingleColumn:
            return "有边框单列"
        case .singleColumn:
            return "单列"
        }
    }

    var systemImage: String {
        switch self {
        case .doubleColumn:
            return "square.grid.2x2"
        case .borderedDoubleColumn:
            return "square.grid.2x2.fill"
        case .borderedSingleColumn:
            return "rectangle.grid.1x2.fill"
        case .singleColumn:
            return "rectangle.grid.1x2"
        }
    }
}
