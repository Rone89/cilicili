import AVFoundation
import Combine
import CoreText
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
struct PortraitFeedLegibilityScrim: View {
    let topSafeInset: CGFloat
    let bottomSafeInset: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.42), location: 0),
                    .init(color: Color.black.opacity(0.14), location: 0.58),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: max(topSafeInset, 0) + 74)
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Color.black.opacity(0.20), location: 0.30),
                    .init(color: Color.black.opacity(0.54), location: 0.64),
                    .init(color: Color.black.opacity(0.76), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: max(bottomSafeInset, 0) + 258)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Observable state bridging portrait player top & bottom `.toolbar` visibility, mode, and actions to SwiftUI.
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
private struct PortraitFeedActionSlotButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var highlightWidth: CGFloat? = PortraitFeedSwipeBottomActionPillLayout.pressHighlightWidth
    var highlightHeight: CGFloat = PortraitFeedSwipeBottomActionPillLayout.pressHighlightHeight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: highlightWidth, height: highlightHeight)
                        .padding(.horizontal, highlightWidth == nil ? 4 : 0)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.90 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

/// Mounts the portrait player's native `.toolbar` items:
/// - Top bar: leading collapse chevron (`⌄`) and trailing settings (`⚙️`, in swipe-feed mode) or cast (`📺`, in single-video portrait mode).
/// - Bottom bar (swipe-feed mode only): 3 logical Liquid Glass groups — Back (`‹`), fixed-width Like/Comment/Coin/Favorite capsule
///   with optional stacked 11 pt counts underneath each icon, and Danmaku (`弹+`).
struct PortraitFeedTopToolbarModifier: ViewModifier {
    @Environment(\.visibleHomePageOptions) private var visibleHomePageOptions
    @Environment(\.defaultHomePageOption) private var defaultHomePageOption
    @Environment(\.visibleRootTabs) private var visibleRootTabs
    @Environment(\.hiddenRootMenuPages) private var hiddenRootMenuPages
    @Environment(\.homeTopBarActions) private var homeTopBarActions
    @Environment(\.portraitFeedHomeSwitcherActions) private var homeSwitcherActions
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @Environment(\.usesDuoVerticalBar) private var envUsesDuoVerticalBar
    @ObservedObject var model: PortraitFeedTopToolbarModel
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    @State private var detectedVerticalRightRail = false
    @State private var detectedTrailingSafeInset: CGFloat = 0
    @State private var toolbarContainerWidth: CGFloat = PortraitFeedTopToolbarModifier.initialContainerWidth()

    private nonisolated struct RailGeometry: Equatable, Sendable {
        let usesVerticalTrailingRail: Bool
        let trailingSafeInset: CGFloat
        let containerWidth: CGFloat
    }

    private static func initialContainerWidth() -> CGFloat {
        if let width = UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.width,
            width.isFinite, width > 0
        {
            return width.rounded()
        }
        return PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
    }

    func body(content: Content) -> some View {
        let counts = model.interactionCounts
        let usesHomeRootChrome = PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
            showsHomePageSwitcher: model.showsHomePageSwitcher,
            defaultHomePage: defaultHomePageOption,
            visibleHomeOptions: visibleHomePageOptions)
        let showsTopBarHomeSwitcherPill = PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
            isPortraitFeedActive: model.isPortraitFeedActive,
            allowsVerticalPaging: model.showsHomePageSwitcher,
            defaultHomePage: defaultHomePageOption,
            visibleHomeOptions: visibleHomePageOptions)
        let isVerticalRightRail = PortraitFeedChromePolicy.usesVerticalRightRail(
            disablesDuoVerticalBar: disablesDuoVerticalBar,
            envUsesDuoVerticalBar: envUsesDuoVerticalBar,
            detectedVerticalTrailingRail: detectedVerticalRightRail)
        let effectiveVerticalRailTrailingInset = PortraitFeedChromePolicy.swipeFeedTrailingClearance(
            usesVerticalRightRail: isVerticalRightRail,
            detectedTrailingSafeInset: detectedTrailingSafeInset)
        content.onGeometryChange(for: AdaptiveGeometryInput.self) { proxy in
            AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
        } action: { input in
            let keyWindow = UIApplication.shared.playbackDetailForegroundKeyWindow
            let usesRail =
                AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                    containerSize: input.size, safeAreaInsets: input.safeAreaInsets)
                || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: keyWindow)
            let trailingInset = max(input.safeAreaInsets.trailing, keyWindow?.safeAreaInsets.right ?? 0)
            let containerWidth: CGFloat = {
                if input.size.width.isFinite, input.size.width > 0 {
                    return input.size.width.rounded()
                }
                if let windowWidth = keyWindow?.bounds.width, windowWidth.isFinite, windowWidth > 0 {
                    return windowWidth.rounded()
                }
                return PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
            }()
            let nextValue = RailGeometry(
                usesVerticalTrailingRail: usesRail,
                trailingSafeInset: trailingInset,
                containerWidth: containerWidth)
            if detectedVerticalRightRail != nextValue.usesVerticalTrailingRail {
                detectedVerticalRightRail = nextValue.usesVerticalTrailingRail
            }
            if abs(detectedTrailingSafeInset - nextValue.trailingSafeInset) > 0.5 {
                detectedTrailingSafeInset = nextValue.trailingSafeInset
            }
            if abs(toolbarContainerWidth - nextValue.containerWidth) > 0.5 {
                toolbarContainerWidth = nextValue.containerWidth
            }
        }.onChange(of: envUsesDuoVerticalBar) { _, nextValue in
            detectedVerticalRightRail = nextValue
        }.onChange(of: disablesDuoVerticalBar) { _, isDisabled in
            if isDisabled { detectedVerticalRightRail = false }
        }.onChange(of: effectiveVerticalRailTrailingInset, initial: true) { _, nextInset in
            let targetModel = model
            DispatchQueue.main.async { [weak targetModel] in
                targetModel?.updateVerticalRailTrailingInset(nextInset)
            }
        }.toolbar {
            if model.isVisible {
                if showsTopBarHomeSwitcherPill {
                    ToolbarItem(placement: .topBarLeading) {
                        PortraitFeedHomeSwitcherMenu(
                            visibleOptions: visibleHomePageOptions,
                            hiddenTabs: hiddenRootMenuPages ?? AppTab.hiddenDefaultRootPages(visibleTabs: visibleRootTabs),
                            onSelectHomePage: { selection in
                                homeSwitcherActions.onSelectHomePage(selection)
                                model.onBack?()
                            },
                            onOpenRootPage: { tab in
                                model.onPrepareExitToRootPage?()
                                homeSwitcherActions.onOpenRootPage(tab)
                            }
                        )
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed, placement: .topBarLeading)
                }
                ToolbarItem(placement: .topBarLeading) {
                    PortraitFeedClearGlassCircleButton(
                        systemName: PortraitFeedChromePolicy.collapseToDetailSymbolName,
                        accessibilityLabel: "进入视频详情页",
                        accessibilityIdentifier: "ui.player.portraitFeed.collapse"
                    ) {
                        if model.showsHomePageSwitcher, let (video, resumeTime) = model.onPrepareOpenDetailRoute?() {
                            homeSwitcherActions.onOpenVideoDetail(video, resumeTime)
                        } else {
                            model.onCollapse?()
                        }
                    }
                    .environment(\.colorScheme, .dark)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if usesHomeRootChrome {
                        let openMessages: () -> Void = {
                            model.onPreparePushOverlayRoute?()
                            homeTopBarActions.onOpenMessages()
                        }
                        let openProfile: () -> Void = {
                            model.onPreparePushOverlayRoute?()
                            homeTopBarActions.onOpenProfile()
                        }
                        Group {
                            if let vm = homeTopBarActions.accountMessageViewModel {
                                HomeTopBarProfileButtonWithUnread(
                                    viewModel: vm, isDarkOverlaySurface: true, action: openProfile,
                                    onOpenMessages: openMessages)
                            } else {
                                HomeTopBarProfileButtonContent(
                                    unreadBadgeText: nil, isDarkOverlaySurface: true, action: openProfile,
                                    onOpenMessages: openMessages)
                            }
                        }
                        .frame(
                            width: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter,
                            height: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter
                        )
                        .biliPlayerClearGlass(interactive: true, in: Circle())
                        .environment(\.colorScheme, .dark)
                    } else if model.isSwipeFeedMode {
                        PortraitFeedClearGlassCircleButton(
                            systemName: "gear",
                            accessibilityLabel: "更多播放设置",
                            accessibilityIdentifier: "ui.player.more"
                        ) {
                            model.onShowMoreControls?()
                        }
                        .environment(\.colorScheme, .dark)
                    } else {
                        PortraitFeedClearGlassCircleButton(
                            systemName: "tv.badge.wifi",
                            accessibilityLabel: "投屏",
                            accessibilityIdentifier: "ui.player.portraitFeed.cast"
                        ) {
                            model.onCast?()
                        }
                        .environment(\.colorScheme, .dark)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if model.isBottomBarVisible {
                if isVerticalRightRail {
                    // iPhone Duo right vertical rail keeps native shared background so consecutive items
                    // natively merge into one vertical Liquid Glass capsule without demoting to horizontal.
                    ToolbarItem(placement: .bottomBar) {
                        if usesHomeRootChrome {
                            Button {
                                Haptics.light()
                                model.onShowMoreControls?()
                            } label: {
                                Image(systemName: "gear")
                            }
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                            .accessibilityLabel("更多播放设置")
                            .accessibilityIdentifier("ui.player.more")
                        } else {
                            Button {
                                Haptics.light()
                                model.onBack?()
                            } label: {
                                Image(systemName: "chevron.backward")
                            }
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                            .accessibilityLabel("返回")
                            .accessibilityIdentifier("ui.player.portraitFeed.back")
                        }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .like, interactionStore: interactionStore, counts: counts,
                            action: { model.onLike?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .comment, interactionStore: interactionStore, counts: counts,
                            action: { model.onComment?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .coin, interactionStore: interactionStore, counts: counts,
                            action: { model.onCoin?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .favorite, interactionStore: interactionStore, counts: counts,
                            action: { model.onFavorite?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            Haptics.light()
                            model.onOpenDanmakuComposer?()
                        } label: {
                            Image("DanmakuCompose")
                        }
                        .foregroundStyle(.white)
                        .environment(\.colorScheme, .dark)
                        .accessibilityLabel("发弹幕")
                        .accessibilityIdentifier("ui.player.danmaku.send")
                    }
                } else {
                    // Horizontal bottom bar uses pure `.clear` Liquid Glass (`UIGlassEffectStyleClear`) via
                    // `.sharedBackgroundVisibility(.hidden)` so buttons stay uniformly translucent over media
                    // without `.regular` frosted light/dark switching or Light Mode push white flashes.
                    ToolbarItem(placement: .bottomBar) {
                        if usesHomeRootChrome {
                            PortraitFeedClearGlassCircleButton(
                                systemName: "gear",
                                accessibilityLabel: "更多播放设置",
                                accessibilityIdentifier: "ui.player.more"
                            ) {
                                model.onShowMoreControls?()
                            }
                            .environment(\.colorScheme, .dark)
                        } else {
                            PortraitFeedClearGlassCircleButton(
                                systemName: "chevron.backward",
                                accessibilityLabel: "返回",
                                accessibilityIdentifier: "ui.player.portraitFeed.back"
                            ) {
                                model.onBack?()
                            }
                            .environment(\.colorScheme, .dark)
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedSwipeBottomActionPill(
                            interactionStore: interactionStore,
                            counts: counts,
                            screenWidth: toolbarContainerWidth,
                            onLike: { model.onLike?() },
                            onComment: { model.onComment?() },
                            onCoin: { model.onCoin?() },
                            onFavorite: { model.onFavorite?() }
                        )
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedClearGlassCircleButton(
                            assetName: "DanmakuCompose",
                            accessibilityLabel: "发弹幕",
                            accessibilityIdentifier: "ui.player.danmaku.send"
                        ) {
                            model.onOpenDanmakuComposer?()
                        }
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        }
    }
}

/// Pure clear Liquid Glass circular button (`44 × 44 pt`) hosted in portrait-feed native toolbars with
/// `.sharedBackgroundVisibility(.hidden)` so it stays uniformly translucent without light/dark `.regular` frost.
private struct PortraitFeedClearGlassCircleButton: View {
    private enum IconSource {
        case system(String)
        case asset(String)
    }

    private let iconSource: IconSource
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    init(
        systemName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.iconSource = .system(systemName)
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    init(
        assetName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.iconSource = .asset(assetName)
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        let diameter = PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter
        Button {
            Haptics.light()
            action()
        } label: {
            Group {
                switch iconSource {
                case .system(let name):
                    Image(systemName: name)
                case .asset(let name):
                    Image(name)
                }
            }
            .font(.system(size: PortraitFeedSwipeBottomActionPillLayout.iconOnlySize, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .biliPlayerClearGlass(interactive: true, in: Circle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Top-leading compact Liquid Glass page switcher shown in 「刷视频」, matching the scrolled Home switcher pill
/// (`RootTitleSwitcherLabel` compact pill typography and chevron proportions) on top of the dark video bar.
struct PortraitFeedHomeSwitcherMenu: View {
    let visibleOptions: [HomePageOption]
    let hiddenTabs: [AppTab]
    let onSelectHomePage: (HomePageSelection) -> Void
    let onOpenRootPage: (AppTab) -> Void

    var body: some View {
        let menuOptions = PortraitFeedChromePolicy.homeSwitcherMenuOptions(for: visibleOptions)
        let selectionBinding = Binding<HomePageOption>(
            get: { .portraitStream },
            set: { option in
                guard option != .portraitStream, let selection = option.asPageSelection else { return }
                Haptics.light()
                onSelectHomePage(selection)
            })
        Menu {
            Picker("切换首页页面", selection: selectionBinding) {
                ForEach(menuOptions) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            }
            if !hiddenTabs.isEmpty {
                Section {
                    ForEach(hiddenTabs, id: \.self) { tab in
                        Button {
                            Haptics.light()
                            onOpenRootPage(tab)
                        } label: {
                            Label(tab.title, systemImage: tab == .mine ? "slider.horizontal.3" : tab.systemImage)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(HomePageOption.portraitStream.title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: RootTitleSwitcherPolicy.compactChevronPointSize, weight: .bold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.horizontal, max(RootTitleSwitcherPolicy.compactPillHorizontalPadding, 14))
            .frame(height: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter)
            .contentShape(Capsule())
            .biliPlayerClearGlass(interactive: true, in: Capsule())
        }
        .menuIndicator(.hidden)
        .tint(.primary)
        .accessibilityLabel("切换首页页面")
        .accessibilityValue(HomePageOption.portraitStream.title)
        .accessibilityIdentifier("ui.player.portraitFeed.homeSwitcher")
    }
}

/// Centered 4-action Liquid Glass capsule hosted in the swipe-feed native `.bottomBar`.
/// When interaction counts are enabled, each slot stacks a crisp symbol above an 11 pt monospaced rounded count
/// inside the 44 pt capsule — zero floating overhang, clear icon ownership, and immediate per-slot press feedback.
struct PortraitFeedSwipeBottomActionPill: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    var screenWidth: CGFloat = PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
    let onLike: () -> Void
    let onComment: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void

    var body: some View {
        let interaction = interactionStore.interactionState
        let layout = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: screenWidth)
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        HStack(spacing: 0) {
            actionButton(
                systemName: interaction.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                count: counts?.likes,
                accessibilityValue: counts?.likeAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isLiked,
                accessibilityLabel: interaction.isLiked ? "取消点赞" : "点赞",
                accessibilityIdentifier: "ui.player.portraitFeed.like",
                isDisabled: interactionStore.isMutatingLike,
                action: onLike
            )
            actionButton(
                systemName: "ellipsis.bubble",
                count: counts?.replies,
                accessibilityValue: counts?.replyAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: false,
                accessibilityLabel: "评论",
                accessibilityIdentifier: "ui.player.portraitFeed.comments",
                isDisabled: false,
                action: onComment
            )
            actionButton(
                systemName: interaction.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                count: counts?.coins,
                accessibilityValue: counts?.coinAccessibilityValue(userCoinCount: interaction.coinCount)
                    ?? (interaction.coinCount >= 2 ? "已投满 2 枚" : ""),
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isCoined,
                accessibilityLabel: interaction.isCoined ? "已投币" : "投币",
                accessibilityIdentifier: "ui.player.portraitFeed.coin",
                isDisabled: interactionStore.isMutatingCoin,
                action: onCoin
            )
            actionButton(
                systemName: interaction.isFavorited ? "star.fill" : "star",
                count: counts?.favorites,
                accessibilityValue: counts?.favoriteAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isFavorited,
                accessibilityLabel: interaction.isFavorited ? "已收藏" : "收藏",
                accessibilityIdentifier: "ui.player.portraitFeed.favorite",
                isDisabled: interactionStore.isMutatingFavorite,
                action: onFavorite
            )
        }
        .padding(.horizontal, layout.horizontalPadding)
        .frame(
            width: layout.totalWidth,
            height: PortraitFeedSwipeBottomActionPillLayout.pillHeight
        )
        .biliPlayerClearGlass(interactive: true, in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ui.player.portraitFeed.interactionToolbar")
    }

    @ViewBuilder
    private func actionButton(
        systemName: String, count: String?, accessibilityValue: String,
        countFontSize: CGFloat, layout: PortraitFeedSwipeBottomActionPillLayout.Metrics, isActive: Bool,
        accessibilityLabel: String, accessibilityIdentifier: String,
        isDisabled: Bool, action: @escaping () -> Void
    ) -> some View {
        let iconSize = count == nil
            ? PortraitFeedSwipeBottomActionPillLayout.iconOnlySize
            : PortraitFeedSwipeBottomActionPillLayout.stackedIconSize
        let icon = Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(isActive ? appTintColor : Color.white)
        let inactiveOpacity = colorSchemeContrast == .increased
            ? PortraitFeedSwipeBottomActionPillLayout.increasedContrastCountOpacity
            : PortraitFeedSwipeBottomActionPillLayout.inactiveCountOpacity
        let countColor: Color = isActive ? appTintColor : Color.white.opacity(inactiveOpacity)
        let button = Button {
            Haptics.light()
            action()
        } label: {
            VStack(spacing: count == nil ? 0 : PortraitFeedSwipeBottomActionPillLayout.stackedCountSpacing) {
                if reduceMotion {
                    icon
                } else {
                    icon.contentTransition(.symbolEffect(.replace))
                }
                if let count {
                    Text(verbatim: count)
                        .font(.system(size: countFontSize, weight: isActive ? .semibold : .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(countColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .frame(
                width: layout.slotWidth,
                height: PortraitFeedSwipeBottomActionPillLayout.pillHeight
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PortraitFeedActionSlotButtonStyle(highlightWidth: layout.pressHighlightWidth))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.52 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)

        if !accessibilityValue.isEmpty {
            button.accessibilityValue(Text(accessibilityValue))
        } else {
            button
        }
    }
}

/// Offscreen `@3x` image renderer for Duo vertical-rail action buttons when interaction counts are visible.
/// SwiftUI scrapes any `Text` inside a `.bottomBar` `Button` label into `UIBarButtonItem.title`, which widens the
/// item (`~54 pt`) and causes iOS 27.1's vertical bar engine on iPhone Duo to demote the entire toolbar back to a
/// horizontal bottom bar. Rendering the stacked symbol + count as a pure `UIImage` keeps `UIBarButtonItem.title == nil`.
/// On iOS 27.1 Duo, vertical-rail `UIKitBarItemHost` allows width expansion to `42 pt` (`40 pt` image + `2 pt` inset)
/// while clamping host height to `36 pt` (`34 pt` unscaled interior). Sizing the canvas to `40 × 34 pt` yields crisp
/// 1:1 `@3x` rendering with zero clipping/downscaling, a 2.5 pt icon-to-count gap, and full 10–10.5 pt legibility.
@MainActor enum PortraitFeedVerticalRailIconRenderer {
    static let canvasSize = CGSize(width: 40, height: 34)
    static let symbolPointSize: CGFloat = 13.5
    static let symbolBoxHeight: CGFloat = 16.0
    static let verticalSpacing: CGFloat = 2.5
    static let maximumCountFontSize: CGFloat = 10.5
    static let minimumCountFontSize: CGFloat = 10.0
    static let inactiveCountOpacity: CGFloat = 0.70
    static let increasedContrastCountOpacity: CGFloat = 0.94
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 128
        return cache
    }()

    static func image(
        symbolName: String,
        count: String,
        isActive: Bool,
        tintColor: Color,
        increasedContrast: Bool,
        countFontSize: CGFloat,
        displayScale: CGFloat
    ) -> UIImage {
        let safeScale = displayScale.isFinite && displayScale > 0 ? displayScale : 3
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let resolvedTint = UIColor(tintColor).resolvedColor(with: darkTraits)
        let iconUIColor: UIColor = isActive ? resolvedTint : .white
        let countUIColor: UIColor = isActive
            ? resolvedTint
            : UIColor.white.withAlphaComponent(increasedContrast ? increasedContrastCountOpacity : inactiveCountOpacity)
        let countWeight: UIFont.Weight = isActive ? .semibold : .medium
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        resolvedTint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let clampedBaseSize = min(max(countFontSize, minimumCountFontSize), maximumCountFontSize)
        let cacheKey =
            "\(symbolName)|\(count)|\(isActive ? 1 : 0)|\(increasedContrast ? 1 : 0)|\(Int((r * 255).rounded())),\(Int((g * 255).rounded())),\(Int((b * 255).rounded()))|\(Int((clampedBaseSize * 10).rounded()))|\(Int((safeScale * 10).rounded()))"
            as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let rendered = renderer.image { _ in
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .semibold)
            let symbolImage = UIImage(systemName: symbolName, withConfiguration: symbolConfig)?
                .withTintColor(iconUIColor, renderingMode: .alwaysOriginal)

            var activeFontSize = clampedBaseSize
            var textFont = roundedMonospacedFont(size: activeFontSize, weight: countWeight)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: textFont,
                .foregroundColor: countUIColor,
            ]
            let nsCount = count as NSString
            var textSize = nsCount.size(withAttributes: attributes)
            let maxTextWidth = canvasSize.width - 2
            if textSize.width > maxTextWidth, textSize.width > 0 {
                attributes[.kern] = -0.3
                textSize = nsCount.size(withAttributes: attributes)
            }
            if textSize.width > maxTextWidth, textSize.width > 0 {
                let ratio = maxTextWidth / textSize.width
                activeFontSize = max(minimumCountFontSize, ((activeFontSize * ratio) * 2).rounded(.down) / 2)
                textFont = roundedMonospacedFont(size: activeFontSize, weight: countWeight)
                attributes[.font] = textFont
                textSize = nsCount.size(withAttributes: attributes)
            }

            let totalHeight = symbolBoxHeight + verticalSpacing + ceil(textSize.height)
            let topY = max(0, ((canvasSize.height - totalHeight) * 0.5).rounded(.down))

            if let symbolImage, symbolImage.size.width > 0, symbolImage.size.height > 0 {
                let maxSymbolWidth = canvasSize.width - 8
                let scaleFactor = min(
                    1,
                    min(maxSymbolWidth / symbolImage.size.width, symbolBoxHeight / symbolImage.size.height))
                let drawWidth = symbolImage.size.width * scaleFactor
                let drawHeight = symbolImage.size.height * scaleFactor
                let drawRect = CGRect(
                    x: (canvasSize.width - drawWidth) * 0.5,
                    y: topY + (symbolBoxHeight - drawHeight) * 0.5,
                    width: drawWidth,
                    height: drawHeight)
                symbolImage.draw(in: drawRect)
            }

            let textOrigin = CGPoint(
                x: max(0, (canvasSize.width - textSize.width) * 0.5),
                y: min(canvasSize.height - ceil(textSize.height), topY + symbolBoxHeight + verticalSpacing))
            nsCount.draw(at: textOrigin, withAttributes: attributes)
        }.withRenderingMode(.alwaysOriginal)

        cache.setObject(rendered, forKey: cacheKey)
        return rendered
    }

    private static func roundedMonospacedFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        var descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        descriptor = descriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]]
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// Single vertical-rail toolbar button for Like / Comment / Coin / Favorite when iPhone Duo mounts the swipe-feed
/// `.bottomBar` on its right vertical rail; consecutive items are natively merged into one vertical glass capsule.
private struct PortraitFeedVerticalRailActionButton: View {
    enum Kind { case like, comment, coin, favorite }
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    let kind: Kind
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    let action: () -> Void

    var body: some View {
        let interaction = interactionStore.interactionState
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        let spec: (symbol: String, count: String?, a11yValue: String, isActive: Bool, a11yLabel: String, a11yID: String, isDisabled: Bool) = {
            switch kind {
            case .like:
                return (
                    interaction.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    counts?.likes, counts?.likeAccessibilityValue ?? "",
                    interaction.isLiked,
                    interaction.isLiked ? "取消点赞" : "点赞",
                    "ui.player.portraitFeed.like",
                    interactionStore.isMutatingLike)
            case .comment:
                return (
                    "ellipsis.bubble",
                    counts?.replies, counts?.replyAccessibilityValue ?? "",
                    false, "评论", "ui.player.portraitFeed.comments", false)
            case .coin:
                return (
                    interaction.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                    counts?.coins,
                    counts?.coinAccessibilityValue(userCoinCount: interaction.coinCount)
                        ?? (interaction.coinCount >= 2 ? "已投满 2 枚" : ""),
                    interaction.isCoined,
                    interaction.isCoined ? "已投币" : "投币",
                    "ui.player.portraitFeed.coin",
                    interactionStore.isMutatingCoin)
            case .favorite:
                return (
                    interaction.isFavorited ? "star.fill" : "star",
                    counts?.favorites, counts?.favoriteAccessibilityValue ?? "",
                    interaction.isFavorited,
                    interaction.isFavorited ? "已收藏" : "收藏",
                    "ui.player.portraitFeed.favorite",
                    interactionStore.isMutatingFavorite)
            }
        }()
        let button = Button {
            Haptics.light()
            action()
        } label: {
            if let count = spec.count {
                let rendered = PortraitFeedVerticalRailIconRenderer.image(
                    symbolName: spec.symbol,
                    count: count,
                    isActive: spec.isActive,
                    tintColor: appTintColor,
                    increasedContrast: colorSchemeContrast == .increased,
                    countFontSize: countFontSize,
                    displayScale: displayScale)
                Image(uiImage: rendered)
                    .renderingMode(.original)
            } else {
                let icon = Image(systemName: spec.symbol)
                    .font(.system(size: PortraitFeedSwipeBottomActionPillLayout.iconOnlySize, weight: .semibold))
                    .foregroundStyle(spec.isActive ? appTintColor : Color.white)
                if reduceMotion {
                    icon
                } else {
                    icon.contentTransition(.symbolEffect(.replace))
                }
            }
        }
        .tint(.primary)
        .disabled(spec.isDisabled)
        .opacity(spec.isDisabled ? 0.52 : 1)
        .accessibilityLabel(spec.a11yLabel)
        .accessibilityAddTraits(spec.isActive ? .isSelected : [])
        .accessibilityIdentifier(spec.a11yID)

        if !spec.a11yValue.isEmpty {
            button.accessibilityValue(Text(spec.a11yValue))
        } else {
            button
        }
    }
}

/// Option-A centered clear Liquid Glass pill placed directly beneath a 16:9 landscape video in swipe-feed mode.
struct PortraitFeedLandscapeFullscreenButton: View {
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: PortraitFeedChromePolicy.rotateSymbolName)
                    .font(.system(size: 13.5, weight: .semibold))
                Text("全屏观看")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .frame(height: PortraitFeedChromePolicy.landscapeFullscreenButtonHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("全屏观看")
        .accessibilityHint("旋转进入横屏全屏播放")
        .accessibilityIdentifier("ui.player.portraitFeed.rotate")
    }
}

/// Subtle centered clear glass play button shown when playback is paused in swipe-feed mode (where the bottom
/// pause button is omitted), providing both paused state feedback and an accessible tap-to-resume target.
struct PortraitFeedPausedCenterPlayButton: View {
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.96))
                .offset(x: 2)
                .frame(width: 60, height: 60)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .accessibilityLabel("继续播放")
        .accessibilityIdentifier("ui.player.portraitFeed.pausedResume")
    }
}

/// Uploader and title above the portrait player's progress bar, as in the official client: avatar with a follow
/// Uploader row above the bottom progress bar: avatar menu with bottom-trailing follow badge (matching
/// `VideoDetailActionStrip.ownerMenu`), uploader name, expandable title, and optional content notice.
/// No standalone follow button is shown; the rest of the row leaves taps and swipes to the player underneath.
struct PortraitFeedUploaderRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: VideoDetailDescriptionRenderStore
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let onFollow: () -> Void
    let onOpenSpace: (VideoOwner) -> Void
    /// Swipes that start on an expandable title still page between videos.
    var pagingGestures: PlayerSurfacePortraitFeedGestures?
    var maximumExpandedTitleHeight: CGFloat = PortraitFeedTitleExpansion.maximumExpandedHeight(containerHeight: 844)
    var onTitleExpansionChanged: (Bool) -> Void = { _ in }
    var body: some View {
        let content = PortraitFeedUploaderRowContent(
            owner: store.owner, fanCountText: store.fanCountText, title: store.titleText,
            notice: store.contentNoticeText)
        if content.isVisible {
            VStack(alignment: .leading, spacing: 8) {
                if let owner = content.uploader {
                    let isFollowing = interactionStore.interactionState.isFollowing
                    HStack(spacing: 10) {
                        ownerAvatarMenu(owner: owner, isFollowing: isFollowing)

                        Button {
                            onOpenSpace(owner)
                        } label: {
                            Text(owner.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(owner.name)
                        .accessibilityHint("打开 UP 主的个人空间")
                        .accessibilityValue(isFollowing ? "已关注" : "未关注")
                        .accessibilityIdentifier("ui.player.portraitFeed.uploaderSpace")
                    }
                }
                if let title = content.title {
                    PortraitFeedExpandableTitle(
                        title: title, videoIdentity: store.videoIdentity,
                        maximumExpandedHeight: maximumExpandedTitleHeight, pagingGestures: pagingGestures,
                        onExpansionChanged: onTitleExpansionChanged)
                }
                if let notice = content.notice {
                    // As in the official client: an info mark and the notice, e.g. 含AI生成内容.
                    HStack(spacing: 4) {
                        Image(systemName: "info.circle").font(.footnote)
                        Text(notice).font(.footnote).lineLimit(1)
                    }.foregroundStyle(Color.white.opacity(0.76)).allowsHitTesting(false)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("ui.player.portraitFeed.contentNotice")
                }
            }.padding(.trailing, PortraitFeedChromePolicy.uploaderTrailingClearance)
                .biliLiquidGlassForeground(shadowOpacity: 0.45)
                .animation(
                    reduceMotion ? nil : .smooth(duration: 0.2), value: interactionStore.interactionState.isFollowing)
                .accessibilityElement(children: .contain).accessibilityIdentifier("ui.player.portraitFeed.uploader")
        }
    }

    private func ownerAvatarMenu(owner: VideoOwner, isFollowing: Bool) -> some View {
        Menu {
            Button {
                onOpenSpace(owner)
            } label: {
                Label("个人空间", systemImage: "person.crop.rectangle")
            }
            .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu.space")

            Button {
                onFollow()
            } label: {
                Label(
                    PortraitFeedUploaderRowContent.ownerMenuFollowTitle(isFollowing: isFollowing),
                    systemImage: PortraitFeedUploaderRowContent.ownerMenuFollowSymbol(isFollowing: isFollowing))
            }
            .disabled(interactionStore.isMutatingFollow)
            .accessibilityHint(isFollowing ? "取消关注这位 UP 主" : "关注这位 UP 主")
            .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu.follow")
        } label: {
            PlaybackDetailOwnerAvatarImage(
                urlString: owner.face?.normalizedBiliURL(),
                side: PortraitFeedUploaderRowContent.avatarSide,
                pixelSize: 120, showsShadow: true, showsBorder: false
            )
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(Color.black)
                    Circle().fill(isFollowing ? Color.white.opacity(0.24) : appTintColor)
                    Image(systemName: PortraitFeedUploaderRowContent.avatarFollowBadgeSymbol(isFollowing: isFollowing))
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isFollowing ? Color.white.opacity(0.92) : Color.white)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .frame(
                    width: PortraitFeedUploaderRowContent.avatarFollowBadgeSide,
                    height: PortraitFeedUploaderRowContent.avatarFollowBadgeSide
                )
                .overlay { Circle().stroke(Color.black.opacity(0.85), lineWidth: 2) }
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isFollowing)
                .accessibilityHidden(true)
                .offset(x: 2, y: 2)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .tint(.primary)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("\(owner.name)，UP 主菜单")
        .accessibilityValue(isFollowing ? "已关注" : "未关注")
        .accessibilityHint("查看个人空间或更改关注状态")
        .accessibilityIdentifier("ui.player.portraitFeed.ownerMenu")
    }
}

/// Expansion of the portrait player's title. It shows two lines; a longer title expands on a tap and collapses on
/// another tap or when the player moves to another video. A title that fits stays plain text.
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
struct PortraitFeedExpandableTitle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let videoIdentity: String
    let maximumExpandedHeight: CGFloat
    let pagingGestures: PlayerSurfacePortraitFeedGestures?
    let onExpansionChanged: (Bool) -> Void
    @State private var expansion = PortraitFeedTitleExpansion()
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0
    @State private var dragMode = DragMode.undecided
    @GestureState private var isDragging = false
    private enum DragMode { case undecided, paging, ignored }
    private var isScrollable: Bool { expansion.isExpanded && fullHeight > maximumExpandedHeight }
    var body: some View {
        let isScrollable = self.isScrollable
        titleContent(isScrollable: isScrollable)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) { measurement }
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            .simultaneousGesture(pagingDrag, including: isScrollable || pagingGestures == nil ? .subviews : .all)
            .allowsHitTesting(expansion.isInteractive)
            .onAppear { syncVideo() }
            .onChange(of: videoIdentity) { _, _ in syncVideo() }
            .onChange(of: isDragging) { _, dragging in
                guard !dragging else { return }
                // A drag that ends normally resets `dragMode` in `onEnded`; one cancelled by the system does not.
                Task { @MainActor in
                    await Task.yield()
                    guard !isDragging, dragMode != .undecided else { return }
                    if dragMode == .paging { pagingGestures?.onPagingEnded(0, 0, true) }
                    dragMode = .undecided
                }
            }
            .onDisappear {
                if expansion.isExpanded { onExpansionChanged(false) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(expansion.isInteractive ? .isButton : [])
            .accessibilityHint(expansion.isInteractive ? (expansion.isExpanded ? "收起标题" : "展开完整标题") : "")
            .accessibilityAction { toggle() }
            .accessibilityIdentifier("ui.player.portraitFeed.title")
    }
    @ViewBuilder private func titleContent(isScrollable: Bool) -> some View {
        if isScrollable {
            ScrollView(.vertical) {
                titleText(lineLimit: nil)
            }.frame(height: maximumExpandedHeight).scrollBounceBehavior(.basedOnSize)
                .accessibilityIdentifier("ui.player.portraitFeed.titleScroll")
        } else {
            titleText(lineLimit: expansion.isExpanded ? nil : PortraitFeedTitleExpansion.collapsedLineLimit)
        }
    }
    private func titleText(lineLimit: Int?) -> some View {
        Text(title)
            .font(.system(size: 14.5, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.95))
            .lineSpacing(2.5)
            .lineLimit(lineLimit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    /// The whole title and its two-line form, measured at the row's width without being drawn.
    private var measurement: some View {
        ZStack(alignment: .topLeading) {
            titleText(lineLimit: nil).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard abs(fullHeight - height) > 0.5 else { return }
                fullHeight = height
                expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
            }
            titleText(lineLimit: PortraitFeedTitleExpansion.collapsedLineLimit)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    guard abs(collapsedHeight - height) > 0.5 else { return }
                    collapsedHeight = height
                    expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
                }
        }.hidden().allowsHitTesting(false).accessibilityHidden(true)
    }
    private var pagingDrag: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard let pagingGestures else { return }
                if dragMode == .undecided {
                    let translation = value.translation
                    dragMode =
                        abs(translation.height) > abs(translation.width) && pagingGestures.onPagingBegan()
                        ? .paging : .ignored
                }
                if dragMode == .paging { pagingGestures.onPagingChanged(value.translation.height) }
            }
            .onEnded { value in
                if dragMode == .paging {
                    pagingGestures?.onPagingEnded(value.translation.height, value.velocity.height, false)
                }
                dragMode = .undecided
            }
    }
    private func syncVideo() {
        let wasExpanded = expansion.isExpanded
        expansion.sync(videoIdentity: videoIdentity)
        expansion.updateMeasurement(fullHeight: fullHeight, collapsedHeight: collapsedHeight)
        if wasExpanded, !expansion.isExpanded { onExpansionChanged(false) }
    }
    private func toggle() {
        var didChange = false
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { didChange = expansion.toggle() }
        if didChange { onExpansionChanged(expansion.isExpanded) }
    }
}

/// What the uploader row shows in portrait playback: uploader identity, title and optional content notice
/// (follower count is intentionally omitted to keep the bottom chrome clean).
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
struct PortraitFeedBottomToolbar: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var store: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    let onBack: () -> Void
    let onLike: () -> Void
    let onComment: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void
    var body: some View {
        let state = store.interactionState
        let height = PortraitFeedChromePolicy.bottomToolbarHeight(controlHeight: metrics.controlHeight)
        let iconSize = max(metrics.iconSize + 2, 18)
        GlassEffectContainer(spacing: PortraitFeedChromePolicy.bottomToolbarBackSpacing) {
            HStack(spacing: PortraitFeedChromePolicy.bottomToolbarBackSpacing) {
                Button {
                    Haptics.light()
                    onBack()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: max(metrics.iconSize + 2, 17), weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: height, height: height)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
                .accessibilityLabel("返回")
                .accessibilityIdentifier("ui.player.portraitFeed.back")

                HStack(spacing: 0) {
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.likes,
                        accessibilityValue: counts?.likeAccessibilityValue ?? "",
                        systemName: state.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", isActive: state.isLiked,
                        accessibilityLabel: state.isLiked ? "取消点赞" : "点赞",
                        accessibilityIdentifier: "ui.player.portraitFeed.like", isDisabled: store.isMutatingLike,
                        action: onLike)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.replies,
                        accessibilityValue: counts?.replyAccessibilityValue ?? "",
                        systemName: "ellipsis.bubble",
                        isActive: false, accessibilityLabel: "评论",
                        accessibilityIdentifier: "ui.player.portraitFeed.comments", isDisabled: false,
                        action: onComment)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.coins,
                        accessibilityValue: counts?.coinAccessibilityValue(userCoinCount: state.coinCount)
                            ?? (state.coinCount >= 2 ? "已投满 2 枚" : ""),
                        systemName: state.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                        isActive: state.isCoined, accessibilityLabel: state.isCoined ? "已投币" : "投币",
                        accessibilityIdentifier: "ui.player.portraitFeed.coin", isDisabled: store.isMutatingCoin,
                        action: onCoin)
                    divider(height: height)
                    PortraitFeedBottomToolbarButton(
                        height: height, iconSize: iconSize, count: counts?.favorites,
                        accessibilityValue: counts?.favoriteAccessibilityValue ?? "",
                        systemName: state.isFavorited ? "star.fill" : "star", isActive: state.isFavorited,
                        accessibilityLabel: state.isFavorited ? "已收藏" : "收藏",
                        accessibilityIdentifier: "ui.player.portraitFeed.favorite", isDisabled: store.isMutatingFavorite,
                        action: onFavorite)
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("ui.player.portraitFeed.interactionToolbar")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
    private func divider(height: CGFloat) -> some View {
        Color.white.opacity(0.28)
            .frame(width: 0.5, height: height * 0.42)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PortraitFeedBottomToolbarButton: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    let height, iconSize: CGFloat
    let count: String?
    var accessibilityValue: String = ""
    let systemName: String
    let isActive: Bool
    let accessibilityLabel, accessibilityIdentifier: String
    let isDisabled: Bool
    let action: () -> Void
    var body: some View {
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        let inactiveOpacity = colorSchemeContrast == .increased
            ? PortraitFeedSwipeBottomActionPillLayout.increasedContrastCountOpacity
            : PortraitFeedSwipeBottomActionPillLayout.inactiveCountOpacity
        let countColor: Color = isActive ? appTintColor : Color.white.opacity(inactiveOpacity)
        let baseButton = Button {
            Haptics.light()
            action()
        } label: {
            VStack(spacing: count == nil ? 0 : PortraitFeedSwipeBottomActionPillLayout.stackedCountSpacing) {
                styledIcon(size: count == nil ? iconSize : PortraitFeedSwipeBottomActionPillLayout.stackedIconSize)
                if let count {
                    Text(verbatim: count)
                        .font(.system(size: countFontSize, weight: isActive ? .semibold : .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(countColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PortraitFeedActionSlotButtonStyle(highlightWidth: nil, highlightHeight: height - 8))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.52 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)

        if !accessibilityValue.isEmpty {
            baseButton.accessibilityValue(Text(accessibilityValue))
        } else if let count {
            baseButton.accessibilityValue(Text(count))
        } else {
            baseButton
        }
    }
    @ViewBuilder private func styledIcon(size: CGFloat) -> some View {
        let icon = Image(systemName: systemName)
            .font(.system(size: size, weight: .semibold))
        if isActive {
            if reduceMotion {
                icon.foregroundStyle(appTintColor)
            } else {
                icon.foregroundStyle(appTintColor).contentTransition(.symbolEffect(.replace))
            }
        } else if reduceMotion {
            icon.foregroundStyle(Color.white)
        } else {
            icon.foregroundStyle(Color.white).contentTransition(.symbolEffect(.replace))
        }
    }
}

/// Shown while the detail page is being built, so a portrait-player route never flashes the detail skeleton.
struct PortraitFeedInitialContent: View {
    let video: VideoItem
    var body: some View {
        ZStack {
            Color.black
            NativeLoadingIndicator().tint(.white)
        }.ignoresSafeArea().accessibilityElement(children: .ignore).accessibilityLabel("正在打开视频")
    }
}

/// Shown from Frame 0 of cold launch when the default Home page is 「刷视频」, covering the underlying Home feed
/// placeholder and TabBar until `PortraitFeedRoute` mounts so the ordinary Home skeleton never flashes.
struct PortraitFeedColdLaunchCurtain: View {
    var body: some View {
        ZStack {
            Color.black
            NativeLoadingIndicator().tint(.white)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在进入视频流")
    }
}

/// Full-bounds black container whose inner cover image and optional live `AVPlayerLayer` preview match the
/// video's true presentation frame & landscape `videoLift`.
@MainActor final class PortraitFeedAlignedCoverView: UIView {
    private let imageView = UIImageView()
    private let previewPlayerLayer = AVPlayerLayer()
    var video: VideoItem? {
        didSet {
            if oldValue?.bvid != video?.bvid || oldValue?.dimension?.aspectRatio != video?.dimension?.aspectRatio {
                setNeedsLayout()
            }
        }
    }
    var image: UIImage? {
        get { imageView.image }
        set {
            guard imageView.image !== newValue else { return }
            imageView.image = newValue
            setNeedsLayout()
        }
    }
    var previewPlayer: AVPlayer? {
        didSet {
            guard previewPlayerLayer.player !== previewPlayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewPlayerLayer.player = previewPlayer
            previewPlayerLayer.isHidden = (previewPlayer == nil)
            CATransaction.commit()
            setNeedsLayout()
        }
    }
    var isPreviewReadyForDisplay: Bool {
        previewPlayerLayer.player != nil && previewPlayerLayer.isReadyForDisplay
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)
        previewPlayerLayer.videoGravity = .resizeAspect
        previewPlayerLayer.isHidden = true
        layer.addSublayer(previewPlayerLayer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let ratio = PortraitFeedChromePolicy.resolvedCoverAspectRatio(for: video, image: image)
        imageView.frame = PortraitFeedChromePolicy.coverFrame(in: bounds.size, aspectRatio: ratio)
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: bounds.size, aspectRatio: ratio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewPlayerLayer.frame = bounds.offsetBy(dx: 0, dy: -lift)
        CATransaction.commit()
    }
}

/// Views the player surface host uses for the paging transition: the neighbor's cover (or live standby `AVPlayerLayer`
/// Frame-0 preview) that slides in, and the handoff layer kept over the player until the switched video renders.
@MainActor final class PortraitFeedSurfacePagingViews {
    let neighborImageView = PortraitFeedAlignedCoverView()
    let placeholderImageView = PortraitFeedAlignedCoverView()
    private(set) var direction: PortraitFeedDirection?
    private var neighborBVID: String?
    private var placeholderBVID: String?
    private(set) var standbyBVID: String?
    private var standbyVideo: VideoItem?
    private weak var standbyPlayer: AVPlayer?
    private(set) var isLiveStandbyHandoffActive = false
    var onRestoreNeighborContainer: (() -> Void)?
    var hasStandbyPreview: Bool { standbyBVID != nil && standbyPlayer != nil }
    private var images: [String: UIImage] = [:]
    private var imageOrder: [String] = []
    private var loadTasks: [String: Task<Void, Never>] = [:]
    private var firstFrameCancellable: AnyCancellable?
    private var pendingHideTask: Task<Void, Never>?
    private var placeholderGeneration: UInt64 = 0
    private static let imageCapacity = 6
    init() {
        for view in [neighborImageView, placeholderImageView] {
            view.isHidden = true
        }
    }
    func prepareImages(for videos: [VideoItem]) {
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else { return }
        videos.forEach(requestImage(for:))
    }
    func bindStandbyPreview(for video: VideoItem?, player: AVPlayer?) {
        if let video, let player {
            standbyBVID = video.bvid
            standbyVideo = video
            standbyPlayer = player
            guard !isLiveStandbyHandoffActive else { return }
            if direction == nil || direction == .next {
                neighborImageView.video = video
                neighborImageView.previewPlayer = player
                neighborImageView.isHidden = false
                neighborImageView.setNeedsLayout()
                neighborImageView.layoutIfNeeded()
            }
        } else {
            standbyBVID = nil
            standbyVideo = nil
            standbyPlayer = nil
            guard !isLiveStandbyHandoffActive else { return }
            neighborImageView.previewPlayer = nil
            if direction == nil {
                neighborImageView.isHidden = true
                neighborImageView.video = nil
            }
        }
    }
    func clearStandbyPreview() {
        let wasLiveHandoff = isLiveStandbyHandoffActive
        isLiveStandbyHandoffActive = false
        standbyBVID = nil
        standbyVideo = nil
        standbyPlayer = nil
        neighborImageView.previewPlayer = nil
        placeholderImageView.previewPlayer = nil
        if wasLiveHandoff {
            firstFrameCancellable = nil
            pendingHideTask?.cancel()
            pendingHideTask = nil
            placeholderGeneration &+= 1
            placeholderBVID = nil
            neighborImageView.isHidden = true
            neighborImageView.video = nil
            neighborImageView.image = nil
            onRestoreNeighborContainer?()
        } else if direction == nil {
            neighborImageView.isHidden = true
            neighborImageView.video = nil
        }
    }
    /// Returns true only when `neighborImageView` already displays the decoded standby `AVPlayer` for `video`.
    func canBeginLiveStandbyHandoff(for video: VideoItem) -> Bool {
        video.bvid == standbyBVID && standbyPlayer != nil
            && neighborImageView.previewPlayer === standbyPlayer
            && neighborImageView.isPreviewReadyForDisplay
    }
    /// Transfers commit-time live playback handoff to the *existing* `neighborImageView` `AVPlayerLayer` without
    /// ever reassigning `AVPlayer` to a new layer (which would drop `isReadyForDisplay` to black for 2–3 frames).
    func beginLiveStandbyHandoff(for video: VideoItem) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = video.bvid
        isLiveStandbyHandoffActive = true
        standbyBVID = nil
        standbyVideo = nil
        standbyPlayer = nil
        neighborBVID = nil
        direction = nil
        neighborImageView.video = video
        neighborImageView.image = nil
        neighborImageView.alpha = 1
        neighborImageView.isHidden = false
        placeholderImageView.layer.removeAllAnimations()
        placeholderImageView.isHidden = true
        placeholderImageView.previewPlayer = nil
        placeholderImageView.video = nil
        placeholderImageView.image = nil
        placeholderImageView.alpha = 1
    }
    func showNeighbor(_ video: VideoItem?, direction: PortraitFeedDirection?) {
        self.direction = direction
        guard let video, direction != nil else {
            hideNeighbor()
            return
        }
        neighborImageView.isHidden = false
        if direction == .next, video.bvid == standbyBVID, let player = standbyPlayer {
            neighborBVID = video.bvid
            neighborImageView.video = video
            neighborImageView.previewPlayer = player
            neighborImageView.image = nil
            return
        }
        neighborImageView.previewPlayer = nil
        guard neighborBVID != video.bvid else { return }
        neighborBVID = video.bvid
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else {
            neighborImageView.video = nil
            neighborImageView.image = nil
            return
        }
        neighborImageView.video = video
        neighborImageView.image = images[video.bvid]
        requestImage(for: video)
    }
    func hideNeighbor(keepsStandbyPreview: Bool = false) {
        neighborBVID = nil
        direction = nil
        if keepsStandbyPreview, let video = standbyVideo, let player = standbyPlayer {
            neighborImageView.isHidden = false
            neighborImageView.video = video
            neighborImageView.previewPlayer = player
            neighborImageView.image = nil
            return
        }
        neighborImageView.previewPlayer = nil
        neighborImageView.isHidden = true
        neighborImageView.video = nil
        neighborImageView.image = nil
    }
    func showPlaceholder(for video: VideoItem) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = video.bvid
        if isLiveStandbyHandoffActive {
            isLiveStandbyHandoffActive = false
            neighborImageView.previewPlayer = nil
            neighborImageView.video = nil
            neighborImageView.image = nil
            neighborImageView.isHidden = true
            onRestoreNeighborContainer?()
        }
        placeholderImageView.layer.removeAllAnimations()
        placeholderImageView.previewPlayer = nil
        if PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging {
            placeholderImageView.video = video
            placeholderImageView.image = images[video.bvid]
        } else {
            placeholderImageView.video = nil
            placeholderImageView.image = nil
        }
        placeholderImageView.alpha = 1
        placeholderImageView.isHidden = false
        placeholderImageView.setNeedsLayout()
        placeholderImageView.layoutIfNeeded()
        if PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging {
            requestImage(for: video)
        }
    }
    func hidePlaceholder(animated: Bool) {
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        placeholderBVID = nil
        let wasLiveHandoff = isLiveStandbyHandoffActive
        isLiveStandbyHandoffActive = false
        if wasLiveHandoff {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                if let nextVideo = standbyVideo, let nextPlayer = standbyPlayer {
                    neighborImageView.video = nextVideo
                    neighborImageView.previewPlayer = nextPlayer
                    neighborImageView.image = nil
                    neighborImageView.isHidden = false
                } else {
                    neighborImageView.previewPlayer = nil
                    neighborImageView.video = nil
                    neighborImageView.image = nil
                    neighborImageView.isHidden = true
                }
                placeholderImageView.isHidden = true
                placeholderImageView.previewPlayer = nil
                placeholderImageView.video = nil
                placeholderImageView.image = nil
                placeholderImageView.alpha = 1
                onRestoreNeighborContainer?()
            }
            CATransaction.commit()
            return
        }
        guard !placeholderImageView.isHidden else {
            placeholderImageView.previewPlayer = nil
            return
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            placeholderImageView.isHidden = true
            placeholderImageView.previewPlayer = nil
            placeholderImageView.video = nil
            placeholderImageView.image = nil
            placeholderImageView.alpha = 1
            return
        }
        UIView.animate(
            withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            self.placeholderImageView.alpha = 0
        } completion: { [weak self] _ in
            guard let self, self.placeholderBVID == nil else { return }
            self.placeholderImageView.isHidden = true
            self.placeholderImageView.previewPlayer = nil
            self.placeholderImageView.video = nil
            self.placeholderImageView.image = nil
            self.placeholderImageView.alpha = 1
        }
    }
    /// Keeps the cover until the next player presents its first frame; a paused or failed start keeps it.
    func hidePlaceholderOnFirstFrame(
        of players: AnyPublisher<PlayerStateViewModel?, Never>,
        expectedBVID: String? = nil,
        onBeforeReveal: (@MainActor (PlayerStateViewModel) -> Void)? = nil
    ) {
        let readyPlayers = players
            .compactMap { $0 }
            .filter { expectedBVID == nil || $0.metricsID == expectedBVID }
            .map { player in player.$hasPresentedPlayback.filter { $0 }.map { _ in player }.eraseToAnyPublisher() }
            .switchToLatest()
            .eraseToAnyPublisher()
        hidePlaceholderOnFirstFrameSignal(readyPlayers, expectedBVID: expectedBVID, onBeforeReveal: onBeforeReveal)
    }
    func hidePlaceholderOnFirstFrameSignal(
        _ readyPlayers: AnyPublisher<PlayerStateViewModel, Never>,
        expectedBVID: String? = nil,
        onBeforeReveal: (@MainActor (PlayerStateViewModel) -> Void)? = nil
    ) {
        let generation = placeholderGeneration
        firstFrameCancellable = readyPlayers
            .filter { expectedBVID == nil || $0.metricsID == expectedBVID }
            .first()
            .receive(on: RunLoop.main)
            .sink { [weak self] player in
                guard let self, self.placeholderBVID != nil, self.placeholderGeneration == generation else { return }
                onBeforeReveal?(player)
                let settleDelay = self.isLiveStandbyHandoffActive
                    ? PortraitFeedChromePolicy.liveStandbyHandoffSettleDelay
                    : PortraitFeedChromePolicy.blackMaskRevealSettleDelay
                let delayMs = max(0, Int((settleDelay * 1000).rounded()))
                self.pendingHideTask?.cancel()
                self.pendingHideTask = Task { @MainActor [weak self] in
                    if delayMs > 0 { try? await Task.sleep(for: .milliseconds(delayMs)) }
                    guard !Task.isCancelled, let self, self.placeholderBVID != nil,
                        self.placeholderGeneration == generation
                    else { return }
                    self.pendingHideTask = nil
                    self.hidePlaceholder(animated: true)
                }
            }
    }
    func tearDown() {
        loadTasks.values.forEach { $0.cancel() }
        loadTasks.removeAll()
        firstFrameCancellable = nil
        pendingHideTask?.cancel()
        pendingHideTask = nil
        placeholderGeneration &+= 1
        images.removeAll()
        imageOrder.removeAll()
        clearStandbyPreview()
        hideNeighbor()
        onRestoreNeighborContainer = nil
        placeholderImageView.isHidden = true
        placeholderImageView.previewPlayer = nil
        placeholderImageView.video = nil
        placeholderImageView.image = nil
    }
    private func requestImage(for video: VideoItem) {
        guard PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging else { return }
        let bvid = video.bvid
        guard images[bvid] == nil, loadTasks[bvid] == nil, let url = video.portraitFeedCoverURL else { return }
        loadTasks[bvid] = Task { [weak self] in
            let image = await RemoteImageCache.shared.load(
                url: url, scale: 1, targetPixelSize: PortraitFeedCoverImage.targetPixelSize)
            guard let self, !Task.isCancelled else { return }
            self.loadTasks[bvid] = nil
            guard let image else { return }
            self.store(image, for: bvid)
            if self.neighborBVID == bvid { self.neighborImageView.image = image }
            if self.placeholderBVID == bvid { self.placeholderImageView.image = image }
        }
    }
    private func store(_ image: UIImage, for bvid: String) {
        images[bvid] = image
        imageOrder.removeAll { $0 == bvid }
        imageOrder.append(bvid)
        while imageOrder.count > Self.imageCapacity {
            let evicted = imageOrder.removeFirst()
            if evicted != neighborBVID, evicted != placeholderBVID { images[evicted] = nil }
        }
    }
}
