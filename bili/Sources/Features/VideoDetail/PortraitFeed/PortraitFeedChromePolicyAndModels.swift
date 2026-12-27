import AVFoundation
import Combine
import SwiftUI
import UIKit

nonisolated enum PortraitFeedChromePolicy {
    /// Portrait swipe feed uses a pure-black canvas during entry and vertical paging rather than displaying
    /// custom video thumbnails, avoiding a flash when the cover differs from frame 0.
    static let showsCoverPlaceholderDuringPaging = false
    /// Hold the live handoff `AVPlayerLayer` on top briefly after `hasPresentedPlayback` flips so
    /// `AVPlayerViewController` finishes compositing Video B underneath with zero black flash.
    static let liveStandbyHandoffSettleDelay: TimeInterval = 0.28
    /// Hold the non-Standby pure-black mask long enough to cover `AVPlayerViewController`'s ~100-166ms remote
    /// `CALayerHost` flush before smoothly fading into Video B.
    static let blackMaskRevealSettleDelay: TimeInterval = 0.18
    /// Square and near-square sources keep the collapse button: rotating them would not enlarge the picture.
    static let landscapeAspectRatioThreshold: CGFloat = 1.05
    static let rotateSymbolName = "rectangle.portrait.rotate"
    /// Top-bar button icon for returning from portrait fullscreen / 「刷视频」 to the regular video detail player.
    static let collapseToDetailSymbolName = "rectangle.topthird.inset.filled"
    /// Minimum touch-friendly height for the portrait player's bottom toolbar (back button + shared interaction pill).
    static let bottomToolbarMinimumHeight: CGFloat = 44
    static let bottomToolbarBackSpacing: CGFloat = 12
    static func bottomToolbarHeight(controlHeight: CGFloat) -> CGFloat {
        max(controlHeight, bottomToolbarMinimumHeight)
    }
    /// With interaction buttons moved into the bottom toolbar, the uploader row and title can span the full width.
    static let uploaderTrailingClearance: CGFloat = 0
    /// Official client: a landscape picture's center sits at about 41% of the screen height, not the middle.
    static let landscapePictureCenterFraction: CGFloat = 0.41
    /// How far a picture of `aspectRatio` moves up from the middle of the portrait player. Square and tall
    /// pictures stay centered; a picture never moves past the top of the container.
    static func videoLift(containerSize: CGSize, aspectRatio: CGFloat) -> CGFloat {
        guard aspectRatio.isFinite, aspectRatio > landscapeAspectRatioThreshold, containerSize.width > 1,
            containerSize.height > containerSize.width
        else { return 0 }
        let pictureHeight = containerSize.width / aspectRatio
        let lift = containerSize.height * (0.5 - landscapePictureCenterFraction)
        return max(0, min(lift, (containerSize.height - pictureHeight) / 2))
    }
    /// Resolves the authoritative presentation aspect ratio for a cover layer: prefer the video's true metadata
    /// dimension ratio so 9:16 videos with 16:9 covers never jump when the first frame swaps in.
    static func resolvedCoverAspectRatio(for video: VideoItem?, image: UIImage?) -> CGFloat {
        if let metaRatio = video.flatMap(HomePortraitPlaybackPolicy.metadataAspectRatio(for:)),
            metaRatio.isFinite, metaRatio > 0.1
        {
            return metaRatio
        }
        return aspectRatio(of: image)
    }
    /// Computes the exact frame matching the player's video rect (including landscape `videoLift`) inside `containerSize`.
    static func coverFrame(in containerSize: CGSize, aspectRatio: CGFloat) -> CGRect {
        guard containerSize.width > 1, containerSize.height > 1 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let safeRatio = (aspectRatio.isFinite && aspectRatio > 0.1) ? aspectRatio : (16.0 / 9.0)
        let containerRatio = containerSize.width / containerSize.height
        let width: CGFloat
        let height: CGFloat
        if safeRatio >= containerRatio {
            width = containerSize.width
            height = width / safeRatio
        } else {
            height = containerSize.height
            width = height * safeRatio
        }
        let lift = videoLift(containerSize: containerSize, aspectRatio: safeRatio)
        let x = (containerSize.width - width) / 2
        let y = (containerSize.height - height) / 2 - lift
        return CGRect(x: x, y: y, width: width, height: height)
    }
    /// Room for the top controls below the status bar (14 pt padding, a 38 pt button, a 6 pt gap), kept free of
    /// danmaku.
    static let danmakuBandTopChromeHeight: CGFloat = 58
    static let danmakuBandPictureGap: CGFloat = 6
    static let danmakuBandMinimumHeight: CGFloat = 28
    /// Room reserved above the bottom bar clearance for the uploader avatar, 2-line title, and progress slider so
    /// full-screen danmaku never collides with bottom portrait-feed controls.
    static let danmakuBandBottomControlsHeight: CGFloat = 140
    /// Full visible danmaku canvas for a lifted landscape picture in the portrait player: starts below the top
    /// controls and extends down above the bottom uploader/progress/toolbar area so `displayArea` presets
    /// (`1/4`, `半屏`, `3/4`, `全屏`) scale naturally across the screen (`1/4` stays in the top letterbox band,
    /// while `全屏` fills the viewport without covering controls). Nil for square and tall pictures.
    static func danmakuBand(
        containerSize: CGSize, aspectRatio: CGFloat, topSafeInset: CGFloat,
        bottomSafeInset: CGFloat = 0,
        bottomBarClearance: CGFloat = PortraitFeedChromePolicy.swipeFeedBottomBarClearance
    ) -> CGRect? {
        let lift = videoLift(containerSize: containerSize, aspectRatio: aspectRatio)
        guard lift > 0 else { return nil }
        let top = max(topSafeInset, 0) + danmakuBandTopChromeHeight
        let bottomReserve = max(bottomSafeInset, 0) + max(bottomBarClearance, 0) + danmakuBandBottomControlsHeight
        let bottom = containerSize.height - bottomReserve
        guard bottom - top >= danmakuBandMinimumHeight else { return nil }
        return CGRect(x: 0, y: top, width: containerSize.width, height: bottom - top)
    }
    /// Minimum vertical clearance above the bottom safe area so swipe-feed progress & uploader controls sit cleanly
    /// above the native iOS `.bottomBar` toolbar.
    static let swipeFeedBottomBarClearance: CGFloat = 62
    /// Compact bottom clearance used when iPhone Duo renders the swipe-feed toolbar on its right vertical rail.
    static let swipeFeedVerticalRailBottomClearance: CGFloat = 10
    /// Minimum trailing clearance for bottom controls when Duo hosts the swipe-feed toolbar on its right vertical rail.
    static let swipeFeedVerticalRailMinimumTrailingClearance: CGFloat = 64
    static func swipeFeedBottomClearance(usesVerticalRightRail: Bool) -> CGFloat {
        usesVerticalRightRail ? swipeFeedVerticalRailBottomClearance : swipeFeedBottomBarClearance
    }
    static func swipeFeedTrailingClearance(usesVerticalRightRail: Bool, detectedTrailingSafeInset: CGFloat) -> CGFloat {
        guard usesVerticalRightRail else { return 0 }
        let safeTrailing = detectedTrailingSafeInset.isFinite ? max(detectedTrailingSafeInset, 0) : 0
        return max(safeTrailing, swipeFeedVerticalRailMinimumTrailingClearance)
    }
    /// Portrait feed keeps Duo's native vertical bar aligned with the user's `duoBarAxis` setting whenever the
    /// swipe-feed toolbar is visible in upright orientation, and suppresses it in landscape fullscreen / hidden chrome.
    static func allowsDuoVerticalBar(
        isPortraitFeedPresentationActive: Bool,
        isLayoutLandscape: Bool,
        isFullscreenStageActive: Bool,
        isBottomBarVisible: Bool
    ) -> Bool {
        isPortraitFeedPresentationActive && !isLayoutLandscape && !isFullscreenStageActive && isBottomBarVisible
    }
    static func usesVerticalRightRail(
        disablesDuoVerticalBar: Bool,
        envUsesDuoVerticalBar: Bool,
        detectedVerticalTrailingRail: Bool
    ) -> Bool {
        !disablesDuoVerticalBar && (envUsesDuoVerticalBar || detectedVerticalTrailingRail)
    }
    static let landscapeFullscreenButtonPictureGap: CGFloat = 16
    static let landscapeFullscreenButtonHeight: CGFloat = 34
    /// Computes the top Y coordinate for the Option-A centered 「全屏观看」 pill placed directly beneath a 16:9
    /// landscape picture, clamped so it never collides with the bottom uploader/progress block.
    static func landscapeFullscreenButtonTop(
        containerSize: CGSize, aspectRatio: CGFloat, bottomOverlayReserve: CGFloat
    ) -> CGFloat? {
        guard aspectRatio.isFinite, aspectRatio > landscapeAspectRatioThreshold,
            containerSize.width > 1, containerSize.height > containerSize.width
        else { return nil }
        let pictureHeight = containerSize.width / aspectRatio
        let lift = videoLift(containerSize: containerSize, aspectRatio: aspectRatio)
        let pictureBottom = (containerSize.height + pictureHeight) / 2 - lift
        let idealTop = pictureBottom + landscapeFullscreenButtonPictureGap
        let maxTop = containerSize.height - bottomOverlayReserve - landscapeFullscreenButtonHeight - 12
        return min(idealTop, maxTop)
    }
    static func snapshotVerticalLift(
        isPortraitFeedActive: Bool,
        isPortraitFullscreen: Bool,
        isLandscape: Bool,
        containerSize: CGSize,
        aspectRatio: CGFloat
    ) -> CGFloat {
        guard isPortraitFeedActive, isPortraitFullscreen, !isLandscape else { return 0 }
        return videoLift(containerSize: containerSize, aspectRatio: aspectRatio)
    }
    /// Unified minimal dual-toolbar layout applies to every portrait feed presentation (swipe feed, home automatic
    /// portrait videos, home portrait mode, and detail portrait button); `allowsVerticalPaging` only gates swiping.
    static func usesUnifiedPortraitToolbarLayout(
        isPortraitFeedActive: Bool, allowsVerticalPaging _: Bool
    ) -> Bool {
        isPortraitFeedActive
    }
    /// Only the dedicated 「视频流」 feed (vertical paging active) supports Home-stream navigation routes;
    /// single-video portrait sessions collapse in-place instead.
    static func showsHomePageSwitcher(isPortraitFeedActive: Bool, allowsVerticalPaging: Bool) -> Bool {
        isPortraitFeedActive && allowsVerticalPaging
    }
    /// The top-leading Home page switcher pill (`视频流 ⌄`) is shown only when the user sets 「视频流」 as their
    /// default Home page; otherwise the top-leading bar shows only the collapse-to-detail button.
    static func showsTopBarHomeSwitcherPill(
        isPortraitFeedActive: Bool,
        allowsVerticalPaging: Bool,
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption]
    ) -> Bool {
        showsHomePageSwitcher(isPortraitFeedActive: isPortraitFeedActive, allowsVerticalPaging: allowsVerticalPaging)
            && defaultHomePage == .portraitStream
            && visibleHomeOptions.contains(.portraitStream)
    }
    /// Ordered options shown inside the 「刷视频」 top-leading Home page switcher menu, preserving the user's
    /// custom Home page visibility and order while always including `.portraitStream` as the active checkmark item.
    static func homeSwitcherMenuOptions(for visibleOptions: [HomePageOption]) -> [HomePageOption] {
        let normalized = HomePageOption.normalizedVisibleOptions(visibleOptions.map(\.rawValue))
        return normalized.contains(.portraitStream) ? normalized : normalized + [.portraitStream]
    }
    /// In dedicated 「刷视频」 (`allowsVerticalPaging == true`), tapping the top-left detail button pushes a real
    /// `PortraitFeedDetailRoute` onto `NavigationStack` so iOS's official interactive/content swipe-back gesture
    /// pops smoothly back to 「刷视频」. Single-video portrait mode collapses in-place.
    static func opensDetailViaNavigationPush(allowsVerticalPaging: Bool) -> Bool {
        allowsVerticalPaging
    }
    /// Whether the normal video detail page's bottom-left back button should show the 「刷视频」 icon
    /// (`play.square.stack`) because popping returns directly to 「刷视频」 underneath.
    static func showsPortraitSwipeFeedReturnButton(returnsToPortraitSwipeFeedOnPop: Bool) -> Bool {
        returnsToPortraitSwipeFeedOnPop
    }
    /// When the Home default page is 「视频流」 and we are in dedicated 「视频流」 mode, replace the bottom-left
    /// Back button with Playback Settings (`gear`) and replace the top-right Settings button with the Home-style
    /// Messages avatar button (with unread badge).
    static func usesDefaultHomeStreamChrome(
        showsHomePageSwitcher: Bool,
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption]
    ) -> Bool {
        showsHomePageSwitcher
            && defaultHomePage == .portraitStream
            && visibleHomeOptions.contains(.portraitStream)
    }
    /// Rotation chrome prewarm toggles `isBareSurfaceTransitionActive` for 2 ticks, which visibly flashes pinned
    /// portrait controls and native `.navigationBar`/`.bottomBar` 0.25s after entry and after every video switch.
    static func shouldPrewarmRotationChrome(isPortraitFeedActive: Bool) -> Bool {
        !isPortraitFeedActive
    }
    /// The detail player's 竖屏全屏 button appears only when returning from a portrait fullscreen session back to
    /// the normal detail page, or when Home playback mode is `.classic` and the current video is portrait (`< 0.9`).
    static func showsDetailPortraitEntry(
        mode: HomeVideoPlaybackMode, hasExistingPortraitSession: Bool, videoAspectRatio: CGFloat
    ) -> Bool {
        if hasExistingPortraitSession { return true }
        guard mode == .classic else { return false }
        return videoAspectRatio.isFinite && videoAspectRatio > 0
            && Double(videoAspectRatio) < HomePortraitPlaybackPolicy.portraitAspectRatioThreshold
    }
    static func aspectRatio(of image: UIImage?) -> CGFloat {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return 0 }
        return size.width / size.height
    }
}

/// Progressive top and bottom legibility scrims for the portrait player (Apple HIG `accessibility.md › Vision`
/// and `liquid-glass.md › Which variant`). Fades out cleanly with controls so pure playback stays untouched.
@MainActor final class PortraitFeedTopToolbarModel: ObservableObject {
    @Published private(set) var isPortraitFeedActive = false
    @Published private(set) var isSwipeFeedMode = false
    @Published private(set) var showsHomePageSwitcher = false
    @Published private(set) var isVisible = false
    @Published private(set) var interactionCounts: PortraitFeedInteractionCounts? = nil
    @Published private(set) var verticalRailTrailingInset: CGFloat = 0
    var isBottomBarVisible: Bool { isSwipeFeedMode && isVisible }
    var hasBoundBottomBarActions: Bool {
        onBack != nil && onShowMoreControls != nil && onLike != nil && onComment != nil
            && onCoin != nil && onFavorite != nil && onOpenDanmakuComposer != nil
    }
    var onCollapse: (() -> Void)?
    var onPrepareOpenDetailRoute: (() -> (VideoItem, TimeInterval?))?
    var onPrepareExitToRootPage: (() -> Void)?
    var onPreparePushOverlayRoute: (() -> Void)?
    var onCast: (() -> Void)?
    var onShowMoreControls: (() -> Void)?
    var onBack: (() -> Void)?
    var onLike: (() -> Void)?
    var onComment: (() -> Void)?
    var onCoin: (() -> Void)?
    var onFavorite: (() -> Void)?
    var onOpenDanmakuComposer: (() -> Void)?

    func update(
        isPortraitFeedActive: Bool, isSwipeFeedMode: Bool, showsHomePageSwitcher: Bool = false, isVisible: Bool,
        interactionCounts: PortraitFeedInteractionCounts? = nil
    ) {
        if self.isPortraitFeedActive != isPortraitFeedActive {
            self.isPortraitFeedActive = isPortraitFeedActive
        }
        if self.isSwipeFeedMode != isSwipeFeedMode {
            self.isSwipeFeedMode = isSwipeFeedMode
        }
        if self.showsHomePageSwitcher != showsHomePageSwitcher {
            self.showsHomePageSwitcher = showsHomePageSwitcher
        }
        if self.isVisible != isVisible {
            self.isVisible = isVisible
        }
        if self.interactionCounts != interactionCounts {
            self.interactionCounts = interactionCounts
        }
    }

    func updateVerticalRailTrailingInset(_ inset: CGFloat) {
        let clamped = inset.isFinite ? max(inset, 0) : 0
        if abs(verticalRailTrailingInset - clamped) > 0.5 {
            verticalRailTrailingInset = clamped
        }
    }

    func reset() {
        update(
            isPortraitFeedActive: false, isSwipeFeedMode: false, showsHomePageSwitcher: false, isVisible: false,
            interactionCounts: nil)
        updateVerticalRailTrailingInset(0)
        onCollapse = nil
        onPrepareOpenDetailRoute = nil
        onPrepareExitToRootPage = nil
        onPreparePushOverlayRoute = nil
        onCast = nil
        onShowMoreControls = nil
        onBack = nil
        onLike = nil
        onComment = nil
        onCoin = nil
        onFavorite = nil
        onOpenDanmakuComposer = nil
    }
}

/// Layout contract for the swipe-feed bottom toolbar's centered 4-action Liquid Glass capsule.
/// Adapts slot width and inner padding to the active screen/container width using real measured iOS 26/27
/// Liquid Glass `UIToolbar` edge insets (`28 pt` on Face ID displays, `20 pt` on 375 pt compact displays)
/// and inter-group minimum spacing (`>= 12 pt` cliff; target `14–24 pt`) so Back, the 4-action capsule,
/// and Danmaku never collapse into a UIKit `...` overflow button on any iPhone or Duo width.
nonisolated enum PortraitFeedSwipeBottomActionPillLayout {
    struct Metrics: Equatable, Sendable {
        let slotWidth: CGFloat
        let horizontalPadding: CGFloat
        let edgeInset: CGFloat
        let sideSpacerWidth: CGFloat
        let pressHighlightWidth: CGFloat

        var totalWidth: CGFloat {
            slotWidth * CGFloat(PortraitFeedSwipeBottomActionPillLayout.slotCount) + horizontalPadding * 2
        }
    }

    static let slotCount = 4
    static let referenceScreenWidth: CGFloat = 393
    static let pillHeight: CGFloat = 44
    static let minimumSlotWidth: CGFloat = 48
    static let maximumSlotWidth: CGFloat = 58
    static let defaultMetrics = metrics(forScreenWidth: referenceScreenWidth)
    static let slotWidth: CGFloat = defaultMetrics.slotWidth
    static let horizontalPadding: CGFloat = defaultMetrics.horizontalPadding
    static let totalWidth: CGFloat = defaultMetrics.totalWidth
    static let estimatedNativeGlassHorizontalPadding: CGFloat = 16
    static let iconOnlySize: CGFloat = 17.5
    static let stackedIconSize: CGFloat = 15.0
    static let stackedCountSpacing: CGFloat = 2.5
    static let countFontBaseSize: CGFloat = 11.0
    static let countFontMaxSize: CGFloat = 12.5
    static let inactiveCountOpacity: Double = 0.68
    static let increasedContrastCountOpacity: Double = 0.94
    static let pressHighlightWidth: CGFloat = defaultMetrics.pressHighlightWidth
    static let pressHighlightHeight: CGFloat = 38
    static let outerCircularButtonWidth: CGFloat = 44
    static let minimumSideSpacerWidth: CGFloat = 14
    static let minimumToolbarEdgeInset: CGFloat = 25
    static let faceIDToolbarEdgeInset: CGFloat = 28
    static let usesInlineStackedCounts = true
    static let usesNativeToolbarSharedBackground = false
    static let usesClearGlassToolbarChrome = true
    static let clearGlassButtonDiameter: CGFloat = 44

    static func metrics(forScreenWidth screenWidth: CGFloat) -> Metrics {
        let safeWidth = (screenWidth.isFinite && screenWidth > 0) ? screenWidth : referenceScreenWidth
        let edgeInset: CGFloat = safeWidth >= 390 ? faceIDToolbarEdgeInset : minimumToolbarEdgeInset
        let sideSpacerWidth: CGFloat
        if safeWidth >= 440 {
            sideSpacerWidth = 24
        } else if safeWidth >= 428 {
            sideSpacerWidth = 22
        } else if safeWidth >= 414 {
            sideSpacerWidth = 19
        } else if safeWidth >= 402 {
            sideSpacerWidth = 17
        } else if safeWidth >= 390 {
            sideSpacerWidth = 15
        } else {
            sideSpacerWidth = minimumSideSpacerWidth
        }
        let horizontalPadding: CGFloat = safeWidth >= 428 ? 4 : 0
        let usableWidth = safeWidth - edgeInset * 2
        let availableForPill =
            usableWidth - outerCircularButtonWidth * 2 - sideSpacerWidth * 2 - estimatedNativeGlassHorizontalPadding
        let rawSlotWidth = floor((availableForPill - horizontalPadding * 2) / CGFloat(slotCount))
        let slotWidth = min(max(rawSlotWidth, minimumSlotWidth), maximumSlotWidth)
        let pressHighlightWidth = max(slotWidth - 8, 42)
        return Metrics(
            slotWidth: slotWidth,
            horizontalPadding: horizontalPadding,
            edgeInset: edgeInset,
            sideSpacerWidth: sideSpacerWidth,
            pressHighlightWidth: pressHighlightWidth)
    }

    static func clampedCountFontSize(scaledSize: CGFloat) -> CGFloat {
        min(max(scaledSize, countFontBaseSize), countFontMaxSize)
    }

    static func fitsInToolbar(screenWidth: CGFloat) -> Bool {
        let resolved = metrics(forScreenWidth: screenWidth)
        let usableWidth = screenWidth - resolved.edgeInset * 2
        let pillRenderedWidth = resolved.totalWidth + estimatedNativeGlassHorizontalPadding
        let requiredWidth = outerCircularButtonWidth * 2 + pillRenderedWidth + resolved.sideSpacerWidth * 2
        return requiredWidth <= usableWidth
    }
}

/// Interactive per-slot press state for custom buttons hosted inside a shared Liquid Glass capsule
/// (`buttons.md › Best practices`: custom buttons must provide an immediate press state).
nonisolated struct PortraitFeedTitleExpansion: Equatable, Sendable {
    static let collapsedLineLimit = 2
    private(set) var videoIdentity: String?
    private(set) var isExpanded = false
    /// The whole title needs more than two lines at the current width.
    private(set) var isTruncated = false
    /// Only a long or expanded title takes touches; any other title leaves them to the player.
    var isInteractive: Bool { isTruncated || isExpanded }
    /// Another video always starts collapsed. Returns true when an expanded title collapsed.
    @discardableResult mutating func sync(videoIdentity: String) -> Bool {
        guard self.videoIdentity != videoIdentity else { return false }
        self.videoIdentity = videoIdentity
        let wasExpanded = isExpanded
        isExpanded = false
        isTruncated = false
        return wasExpanded
    }
    /// Heights of the whole title and of its two-line form at the same width.
    mutating func updateMeasurement(fullHeight: CGFloat, collapsedHeight: CGFloat) {
        isTruncated = Self.isTruncated(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
    }
    static func isTruncated(fullHeight: CGFloat, collapsedHeight: CGFloat) -> Bool {
        fullHeight.isFinite && collapsedHeight > 0 && fullHeight - collapsedHeight > 1
    }
    /// Returns true when the state changed. A title that fits in two lines never expands.
    @discardableResult mutating func toggle() -> Bool {
        guard isInteractive else { return false }
        isExpanded.toggle()
        return true
    }
    /// Tallest an expanded title grows before it scrolls: a quarter of the screen, kept between 120 and 260 pt so
    /// it stays clear of the interaction column and leaves the progress bar where it is.
    static func maximumExpandedHeight(containerHeight: CGFloat) -> CGFloat {
        guard containerHeight.isFinite, containerHeight > 0 else { return 120 }
        return min(max((containerHeight * 0.25).rounded(), 120), 260)
    }
}

/// The portrait player's title. Taps on a long title expand or collapse it; a vertical swipe on it still pages,
/// unless the expanded title is tall enough to scroll.
nonisolated struct PortraitFeedUploaderRowContent: Equatable {
    static let avatarSide: CGFloat = 40
    static let avatarFollowBadgeSide: CGFloat = 16
    static let showsStandaloneFollowButton = false
    static func avatarFollowBadgeSymbol(isFollowing: Bool) -> String { isFollowing ? "checkmark" : "plus" }
    static func ownerMenuFollowTitle(isFollowing: Bool) -> String { isFollowing ? "已关注" : "关注" }
    static func ownerMenuFollowSymbol(isFollowing: Bool) -> String { isFollowing ? "checkmark" : "person.badge.plus" }
    let uploader: VideoOwner?
    let followerText: String?
    let title: String?
    let notice: String?
    init(owner: VideoOwner?, fanCountText _: String = "", title: String, notice: String? = nil) {
        let hasName = owner.map { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
        uploader = hasName ? owner : nil
        followerText = nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmedTitle.isEmpty ? nil : trimmedTitle
        let trimmedNotice = notice?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.notice = trimmedNotice.isEmpty ? nil : trimmedNotice
    }
    var isVisible: Bool { uploader != nil || title != nil || notice != nil }
}

/// Use the video's aggregate statistics formatted identically to `VideoDetailActionStrip` (`0`, `144`, `1.2k`, `12k`,
/// `340m`; zero counts render as `"0"` in portrait feed while unavailable/negative values remain `nil`), keeping raw
/// totals for natural Chinese VoiceOver readouts.
nonisolated struct PortraitFeedInteractionCounts: Equatable {
    let likes, replies, coins, favorites: String?
    let likeTotal, replyTotal, coinTotal, favoriteTotal: Int?

    init?(enabled: Bool, stat: VideoStat?) {
        guard enabled else { return nil }
        likeTotal = stat?.like.flatMap { $0 >= 0 ? $0 : nil }
        replyTotal = stat?.reply.flatMap { $0 >= 0 ? $0 : nil }
        coinTotal = stat?.coin.flatMap { $0 >= 0 ? $0 : nil }
        favoriteTotal = stat?.favorite.flatMap { $0 >= 0 ? $0 : nil }
        likes = VideoDetailActionCountFormatter.badgeText(for: likeTotal, includesZero: true)
        replies = VideoDetailActionCountFormatter.badgeText(for: replyTotal, includesZero: true)
        coins = VideoDetailActionCountFormatter.badgeText(for: coinTotal, includesZero: true)
        favorites = VideoDetailActionCountFormatter.badgeText(for: favoriteTotal, includesZero: true)
    }

    var likeAccessibilityValue: String { Self.spokenCount(likeTotal, unit: "次点赞") }
    var replyAccessibilityValue: String { Self.spokenCount(replyTotal, unit: "条评论") }
    var favoriteAccessibilityValue: String { Self.spokenCount(favoriteTotal, unit: "次收藏") }

    func coinAccessibilityValue(userCoinCount: Int) -> String {
        let base = Self.spokenCount(coinTotal, unit: "枚投币")
        return VideoDetailCoinAccessibilityPolicy.coinAccessibilityValue(
            badgeText: base.isEmpty ? nil : base, userCoinCount: userCoinCount)
    }

    private static func spokenCount(_ total: Int?, unit: String) -> String {
        guard let total, total >= 0 else { return "" }
        return "\(total == 0 ? "0" : BiliFormatters.compactCount(total)) \(unit)"
    }
}

/// Bottom toolbar of the single-video portrait player: leading circular glass back button and a shared horizontal
/// Liquid Glass capsule holding like, comments, coin and favorite actions with optional inline stacked 11 pt counts.
