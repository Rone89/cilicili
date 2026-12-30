import CoreGraphics
import Foundation
import SwiftUI
import UIKit

@MainActor struct VideoDetailShellLayout: Equatable {
    static let collapsedToolbarHeight: CGFloat = 54
    static let pausedCollapsedBarHeight: CGFloat = 54
    let adaptiveMode: VideoDetailAdaptiveMode
    let playerStageFrame, playerFrame: CGRect
    let detailContentFrame: CGRect
    let danmakuCanvasSize: CGSize
    let contentFrame: CGRect
    let contentTopInset: CGFloat?
    let usesFullscreenLayout, usesDuoFoldedHorizontalBounds: Bool
    static func standardPlayerHeight(forWidth width: CGFloat) -> CGFloat { (max(width, 0) * 9 / 16).rounded() }
    static func supportsInteractiveCollapse(videoAspectRatio: CGFloat, isPlaybackActive: Bool = false) -> Bool {
        videoAspectRatio > 0 && isPlaybackActive
            && (videoAspectRatio < 0.9 || usesFullWidthAspectRatioVideo(videoAspectRatio: videoAspectRatio))
    }
    static func usesFullWidthAspectRatioVideo(videoAspectRatio: CGFloat) -> Bool {
        videoAspectRatio.isFinite && videoAspectRatio >= 1 && videoAspectRatio < 16.0 / 9
    }
    static func scrollContentMinimumHeight(
        viewportHeight: CGFloat, expandedPlayerHeight: CGFloat, minimumPlayerHeight: CGFloat
    ) -> CGFloat { max(viewportHeight, 0) + max(expandedPlayerHeight - minimumPlayerHeight, 0) }
    static func interactiveScrollMetrics(
        scrollOffset: CGFloat, expandedPlayerHeight: CGFloat, minimumPlayerHeight: CGFloat
    ) -> VideoDetailInteractiveScrollMetrics {
        VideoDetailInteractiveScrollMetrics(
            scrollOffset: scrollOffset, expandedPlayerHeight: expandedPlayerHeight,
            minimumPlayerHeight: minimumPlayerHeight)
    }
    static func expandedPlayerHeight(bounds: CGSize, videoAspectRatio: CGFloat) -> CGFloat {
        let standard = standardPlayerHeight(forWidth: bounds.width)
        if usesFullWidthAspectRatioVideo(videoAspectRatio: videoAspectRatio) {
            return max(bounds.width, 0) / videoAspectRatio
        }
        guard videoAspectRatio < 0.9 else { return standard }
        let proposed = max(bounds.height * 0.65, bounds.width)
        let maximum = max(standard, bounds.height * 0.72)
        return max(standard, min(proposed, maximum))
    }
    static func minimumPlayerHeight(
        forWidth width: CGFloat, isPlaybackActive _: Bool, videoAspectRatio _: CGFloat = 16.0 / 9
    ) -> CGFloat { standardPlayerHeight(forWidth: width) }
    static func resolvedPlayerHeight(
        bounds: CGSize, videoAspectRatio: CGFloat, currentPlayerHeight: CGFloat?, isPlaybackActive: Bool
    ) -> CGFloat {
        let expanded = expandedPlayerHeight(bounds: bounds, videoAspectRatio: videoAspectRatio)
        let minimum = minimumPlayerHeight(
            forWidth: bounds.width, isPlaybackActive: isPlaybackActive, videoAspectRatio: videoAspectRatio)
        return max(minimum, min(currentPlayerHeight ?? expanded, expanded))
    }
    static func resolve(
        bounds: CGRect, safeAreaTop: CGFloat, safeAreaBottom: CGFloat = 0, safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0, videoAspectRatio: CGFloat, currentPlayerHeight: CGFloat?, isPlaybackActive: Bool,
        isLandscape: Bool, isPortraitFullscreen: Bool, fullscreenContentFrameSize: CGSize? = nil,
        horizontalSizeClass: UserInterfaceSizeClass? = nil
    ) -> Self {
        let usesFullscreenLayout = isLandscape || isPortraitFullscreen
        let adaptiveMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: bounds.size, horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: usesFullscreenLayout, adaptiveEnabled: true)
        if usesFullscreenLayout {
            let frozenContentSize = fullscreenContentFrameSize ?? bounds.size
            return Self(
                adaptiveMode: .fullscreen, playerStageFrame: bounds, playerFrame: bounds,
                detailContentFrame: .zero, danmakuCanvasSize: bounds.size,
                contentFrame: CGRect(
                    x: bounds.minX, y: bounds.maxY, width: frozenContentSize.width,
                    height: max(frozenContentSize.height, 1)), contentTopInset: nil, usesFullscreenLayout: true,
                usesDuoFoldedHorizontalBounds: false)
        }
        if adaptiveMode == .twoColumnSplit {
            let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width)
            let effectiveTopSafeArea = max(safeAreaTop, 0)
            let availableStageHeight = max(bounds.height - effectiveTopSafeArea, 220)
            let standard169Height = standardPlayerHeight(forWidth: split.playerColumnWidth)
            let maxStageHeight = max(
                min((availableStageHeight * 0.60).rounded(), availableStageHeight - 240),
                min(availableStageHeight, 220))
            let playerHeight = min(availableStageHeight, max(min(standard169Height, maxStageHeight), 220))
            let playerY = bounds.minY + effectiveTopSafeArea
            let playerFrame = CGRect(x: bounds.minX, y: playerY, width: split.playerColumnWidth, height: playerHeight)
            let playerStageFrame = CGRect(
                x: bounds.minX, y: bounds.minY, width: split.playerColumnWidth,
                height: effectiveTopSafeArea + playerHeight)
            let detailContentFrame = CGRect(
                x: bounds.minX, y: playerFrame.maxY, width: split.playerColumnWidth,
                height: max(bounds.maxY - playerFrame.maxY, 0))
            let contentFrame = CGRect(
                x: bounds.minX + split.playerColumnWidth, y: bounds.minY, width: split.contentColumnWidth,
                height: max(bounds.height, 0))
            return Self(
                adaptiveMode: .twoColumnSplit, playerStageFrame: playerStageFrame, playerFrame: playerFrame,
                detailContentFrame: detailContentFrame, danmakuCanvasSize: playerFrame.size,
                contentFrame: contentFrame, contentTopInset: 0,
                usesFullscreenLayout: false, usesDuoFoldedHorizontalBounds: false)
        }
        _ = (safeAreaBottom, safeAreaLeading, safeAreaTrailing)
        let stageMinX = bounds.minX
        let stageWidth = bounds.width
        let stageBoundsSize = CGSize(width: stageWidth, height: bounds.height)
        let expandedHeight = expandedPlayerHeight(bounds: stageBoundsSize, videoAspectRatio: videoAspectRatio)
        let playerHeight = resolvedPlayerHeight(
            bounds: stageBoundsSize, videoAspectRatio: videoAspectRatio, currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActive)
        let effectiveSafeAreaTop =
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(containerSize: bounds.size, userInterfaceIdiom: .phone)
            ? 0 : max(0, safeAreaTop)
        let playerFrame = CGRect(
            x: stageMinX, y: bounds.minY + effectiveSafeAreaTop, width: stageWidth, height: max(playerHeight, 0))
        return Self(
            adaptiveMode: .compactStacked, playerStageFrame: playerFrame, playerFrame: playerFrame,
            detailContentFrame: .zero, danmakuCanvasSize: CGSize(width: stageWidth, height: expandedHeight),
            contentFrame: CGRect(
                x: stageMinX, y: bounds.minY + effectiveSafeAreaTop, width: stageWidth,
                height: max(bounds.height - effectiveSafeAreaTop, 0)), contentTopInset: expandedHeight,
            usesFullscreenLayout: false, usesDuoFoldedHorizontalBounds: false)
    }
}

@MainActor struct VideoDetailInteractiveScrollMetrics: Equatable {
    let scrollOffset: CGFloat
    let collapseOffset, contentOffset, collapseDistance: CGFloat
    init(scrollOffset: CGFloat, expandedPlayerHeight: CGFloat, minimumPlayerHeight: CGFloat) {
        let normalizedScrollOffset = max(scrollOffset, 0)
        let expandedHeight = max(expandedPlayerHeight, 0)
        let minimumHeight = min(max(minimumPlayerHeight, 0), expandedHeight)
        let distance = max(expandedHeight - minimumHeight, 0)
        self.scrollOffset = normalizedScrollOffset
        collapseOffset = min(normalizedScrollOffset, distance)
        contentOffset = max(normalizedScrollOffset - distance, 0)
        collapseDistance = distance
    }
    var isPlayerCollapsed: Bool { collapseOffset >= collapseDistance - 0.5 }
}

@MainActor struct VideoDetailContentSheetConfiguration: Equatable {
    var restingTopY: CGFloat = 0
    var minimumTopY: CGFloat = 0
    var standardPlayerHeight: CGFloat = 0
    var topSafeArea: CGFloat = 0
    var isPausedCoverMode: Bool = false
    var isCompactStacked: Bool = false
    var maxTravel: CGFloat { max(restingTopY - minimumTopY, 0) }
    var pausedTopBarContentInset: CGFloat {
        guard isCompactStacked, isPausedCoverMode, minimumTopY > 0.5 else { return 0 }
        return max(topSafeArea, 0) + minimumTopY
    }
    func sheetTopY(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        let clamped = min(max(outerOffset, 0), maxTravel)
        return max(minimumTopY, restingTopY - clamped)
    }
    func coverOffset(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        guard isPausedCoverMode else { return 0 }
        return min(max(outerOffset, 0), maxTravel)
    }
    func collapsedHeaderRatio(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        guard isCompactStacked, isPausedCoverMode, maxTravel > 0.5 else { return 0 }
        let visibleHeight = sheetTopY(forOuterOffset: outerOffset)
        let referenceHeight = standardPlayerHeight > minimumTopY + 1 ? standardPlayerHeight : restingTopY
        let fadeStartHeight = max(min(restingTopY, referenceHeight), minimumTopY + 1)
        let span = max(fadeStartHeight - minimumTopY, 1)
        return min(max((fadeStartHeight - visibleHeight) / span, 0), 1)
    }
    func usesAdaptiveStatusBarStyle(forOuterOffset outerOffset: CGFloat, currentlyActive: Bool = false) -> Bool {
        usesCollapsedToolbar(forOuterOffset: outerOffset, currentlyVisible: currentlyActive)
    }
    func usesCollapsedToolbar(forOuterOffset outerOffset: CGFloat, currentlyVisible: Bool = false) -> Bool {
        let ratio = collapsedHeaderRatio(forOuterOffset: outerOffset)
        return currentlyVisible ? ratio >= 0.94 : ratio >= 0.98
    }
}

@MainActor enum VideoDetailContentSheetPolicy {
    static let snapFlickVelocityThreshold: CGFloat = 0.25
    static let nativeFastFlickVelocityThreshold: CGFloat = 0.45
    static let snapProjectionMilliseconds: CGFloat = 140
    static let maxNormalizedSpringVelocity: CGFloat = 18

    static func snapTargetOffset(
        currentOffset: CGFloat, velocityY: CGFloat, maxTravel: CGFloat, isPausedCoverMode: Bool
    ) -> CGFloat {
        guard maxTravel > 0.5 else { return 0 }
        let clamped = min(max(currentOffset, 0), maxTravel)
        guard isPausedCoverMode else { return clamped }
        if velocityY >= snapFlickVelocityThreshold { return maxTravel }
        if velocityY <= -snapFlickVelocityThreshold { return 0 }
        let projected = clamped + velocityY * snapProjectionMilliseconds
        return projected >= maxTravel * 0.5 ? maxTravel : 0
    }

    static func normalizedSpringInitialVelocity(
        velocityPointsPerSecond: CGFloat, remainingDistance: CGFloat
    ) -> CGFloat {
        guard abs(remainingDistance) > 0.5 else { return 0 }
        let raw = velocityPointsPerSecond / remainingDistance
        return min(max(raw, 0), maxNormalizedSpringVelocity)
    }

    static func usesNativeDecelerationForMidTravelFlick(
        currentOffset: CGFloat, targetOffset: CGFloat, velocityY: CGFloat
    ) -> Bool {
        let delta = targetOffset - currentOffset
        if delta > 0.5 { return velocityY >= nativeFastFlickVelocityThreshold }
        if delta < -0.5 { return velocityY <= -nativeFastFlickVelocityThreshold }
        return false
    }

    static func shouldBeginVerticalPan(velocity: CGPoint, translation: CGPoint) -> Bool {
        if abs(velocity.x) > abs(velocity.y), abs(velocity.x) > 1 { return false }
        if abs(translation.x) > abs(translation.y), abs(translation.x) > 1 { return false }
        return true
    }
}

@MainActor struct VideoDetailPausedContentCoverState: Equatable {
    private(set) var coverOffset: CGFloat = 0
    mutating func reset() { coverOffset = 0 }
    mutating func handlePlaybackPaused() { coverOffset = 0 }
    @discardableResult mutating func handlePlaybackResumed() -> CGFloat {
        let previous = coverOffset
        coverOffset = 0
        return previous
    }
    @discardableResult mutating func updateCoverOffset(_ nextOffset: CGFloat, maxCoverDistance: CGFloat) -> Bool {
        let clamped = min(max(nextOffset, 0), max(maxCoverDistance, 0))
        let changed = abs(clamped - coverOffset) > 0.01
        coverOffset = clamped
        return changed
    }
}

struct VideoDetailScrollAdjustment: Equatable {
    let tab: VideoDetailContentTab
    let offset: CGFloat
    let token: Int
}

@MainActor private func enclosingNavigationController(from view: UIView) -> UINavigationController? {
    var responder: UIResponder? = view
    while let current = responder {
        if let controller = current as? UIViewController { return controller.navigationController }
        responder = current.next
    }
    return nil
}

@MainActor private func detachScrollEdgeInteraction(_ interaction: inout UIScrollEdgeElementContainerInteraction?) {
    if let interaction {
        interaction.view?.removeInteraction(interaction)
        interaction.scrollView = nil
    }
    interaction = nil
}

/// Keeps the container of a native scroll edge effect in the appearance of the scroll view that hosts the effect.
/// Light-mode playback darkens the whole window for status-bar contrast, so the navigation toolbar turns dark while the
/// page and its scroll views stay light; with that mix iOS 26 draws stripes along the bottom edge (#79). Each binding
/// holds the toolbar while it is attached, and the toolbar's own override comes back when the last holder lets go.
@MainActor final class VideoDetailEdgeEffectContainerAppearance {
    static let shared = VideoDetailEdgeEffectContainerAppearance()
    private struct Holder {
        weak var value: AnyObject?
        let style: UIUserInterfaceStyle
    }
    private struct Hold {
        weak var container: UIView?
        var originalStyle: UIUserInterfaceStyle
        var holders: [Holder]
    }
    private var holds: [ObjectIdentifier: Hold] = [:]
    func hold(_ container: UIView, style: UIUserInterfaceStyle, for holder: AnyObject) {
        guard style != .unspecified else {
            release(container, for: holder)
            return
        }
        let key = ObjectIdentifier(container)
        holds = holds.filter { $0.value.container != nil }
        var hold: Hold
        if let existing = holds[key], existing.container === container {
            hold = existing
            if container.overrideUserInterfaceStyle != existing.holders.last?.style {
                // Another page changed the shared toolbar while our binding was still alive.
                hold.originalStyle = container.overrideUserInterfaceStyle
            }
        } else {
            hold = Hold(container: container, originalStyle: container.overrideUserInterfaceStyle, holders: [])
        }
        // Holders are weak so a binding that went away without detaching cannot pin the container forever.
        hold.holders.removeAll { $0.value == nil || $0.value === holder }
        hold.holders.append(Holder(value: holder, style: style))
        holds[key] = hold
        if container.overrideUserInterfaceStyle != style {
            UIView.performWithoutAnimation {
                container.overrideUserInterfaceStyle = style
                container.updateTraitsIfNeeded()
            }
        } else if container.traitCollection.userInterfaceStyle != style {
            UIView.performWithoutAnimation {
                container.updateTraitsIfNeeded()
            }
        }
    }
    func release(_ container: UIView, for holder: AnyObject) {
        let key = ObjectIdentifier(container)
        guard var hold = holds[key], hold.container === container else { return }
        let previousStyle = hold.holders.last?.style
        hold.holders.removeAll { $0.value == nil || $0.value === holder }
        holds[key] = hold.holders.isEmpty ? nil : hold
        // A cancelled push can uncover a still-active binding with a different appearance.
        let nextStyle = hold.holders.last?.style ?? hold.originalStyle
        if container.overrideUserInterfaceStyle == previousStyle, container.overrideUserInterfaceStyle != nextStyle {
            UIView.performWithoutAnimation {
                container.overrideUserInterfaceStyle = nextStyle
                container.updateTraitsIfNeeded()
            }
        }
    }
}

@MainActor final class VideoDetailBottomEdgeEffectBinding {
    private var interaction: UIScrollEdgeElementContainerInteraction?
    private weak var scrollView: UIScrollView?
    private weak var appearanceHeldContainer: UIView?
    private var originalStyle: UIScrollEdgeEffect.Style?
    private var originalHidden = false
    isolated deinit { detach() }
    static func toolbarTarget(from view: UIView) -> (navigation: UINavigationController, toolbar: UIToolbar)? {
        guard let navigation = enclosingNavigationController(from: view), !navigation.isToolbarHidden,
            let toolbar = navigation.toolbar, !toolbar.isHidden
        else { return nil }
        return (navigation: navigation, toolbar: toolbar)
    }
    var isBoundToVisibleContainer: Bool {
        guard let view = interaction?.view, let scrollView else { return false }
        return view.window != nil && !view.isHidden && scrollView.bottomEdgeEffect.style == .soft
            && !scrollView.bottomEdgeEffect.isHidden
    }
    func update(scrollView: UIScrollView, container: UIView?, enabled: Bool, isActiveContent: Bool = true) {
        guard enabled, let container else {
            detach()
            return
        }
        if self.scrollView !== scrollView {
            detach()
            self.scrollView = scrollView
            originalStyle = scrollView.bottomEdgeEffect.style
            originalHidden = scrollView.bottomEdgeEffect.isHidden
        }
        if scrollView.bottomEdgeEffect.style != .soft { scrollView.bottomEdgeEffect.style = .soft }
        if scrollView.bottomEdgeEffect.isHidden { scrollView.bottomEdgeEffect.isHidden = false }
        guard isActiveContent else {
            detachScrollEdgeInteraction(&interaction)
            releaseContainerAppearance()
            return
        }
        holdContainerAppearance(container, matching: scrollView)
        if interaction?.view === container { return }
        detachScrollEdgeInteraction(&interaction)
        let next = UIScrollEdgeElementContainerInteraction()
        next.scrollView = scrollView
        next.edge = .bottom
        container.addInteraction(next)
        interaction = next
    }
    private func holdContainerAppearance(_ container: UIView, matching scrollView: UIScrollView) {
        if let appearanceHeldContainer, appearanceHeldContainer !== container {
            VideoDetailEdgeEffectContainerAppearance.shared.release(appearanceHeldContainer, for: self)
        }
        appearanceHeldContainer = container
        let hostStyle =
            scrollView.overrideUserInterfaceStyle != .unspecified
            ? scrollView.overrideUserInterfaceStyle : scrollView.traitCollection.userInterfaceStyle
        VideoDetailEdgeEffectContainerAppearance.shared.hold(container, style: hostStyle, for: self)
    }
    private func releaseContainerAppearance() {
        guard let appearanceHeldContainer else { return }
        VideoDetailEdgeEffectContainerAppearance.shared.release(appearanceHeldContainer, for: self)
        self.appearanceHeldContainer = nil
    }
    func detach() {
        detachScrollEdgeInteraction(&interaction)
        releaseContainerAppearance()
        if let scrollView, let originalStyle {
            scrollView.bottomEdgeEffect.style = originalStyle
            scrollView.bottomEdgeEffect.isHidden = originalHidden
        }
        scrollView = nil
        originalStyle = nil
    }
}

@MainActor final class VideoDetailTopEdgeEffectBinding {
    private var interaction: UIScrollEdgeElementContainerInteraction?
    private weak var scrollView: UIScrollView?
    var boundContainerView: UIView? { interaction?.view }
    static func navigationBarTarget(from view: UIView) -> UINavigationBar? {
        guard let navigation = enclosingNavigationController(from: view), !navigation.isNavigationBarHidden,
            !navigation.navigationBar.isHidden
        else { return nil }
        return navigation.navigationBar
    }
    func update(scrollView: UIScrollView, container: UIView?, enabled: Bool, isActiveContent: Bool) {
        if self.scrollView !== scrollView {
            detach()
            self.scrollView = scrollView
        }
        guard enabled else {
            detachScrollEdgeInteraction(&interaction)
            if !scrollView.topEdgeEffect.isHidden { scrollView.topEdgeEffect.isHidden = true }
            return
        }
        if scrollView.topEdgeEffect.style != .hard { scrollView.topEdgeEffect.style = .hard }
        if scrollView.topEdgeEffect.isHidden { scrollView.topEdgeEffect.isHidden = false }
        guard isActiveContent, let container else {
            detachScrollEdgeInteraction(&interaction)
            return
        }
        if interaction?.view === container, interaction?.scrollView === scrollView { return }
        detachScrollEdgeInteraction(&interaction)
        let next = UIScrollEdgeElementContainerInteraction()
        next.scrollView = scrollView
        next.edge = .top
        container.addInteraction(next)
        interaction = next
    }
    func detach() {
        detachScrollEdgeInteraction(&interaction)
        if let scrollView, !scrollView.topEdgeEffect.isHidden { scrollView.topEdgeEffect.isHidden = true }
        scrollView = nil
    }
}

@MainActor final class VideoDetailEdgeEffectScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
            !VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: panGestureRecognizer.velocity(in: self),
                translation: panGestureRecognizer.translation(in: self))
        {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

nonisolated enum VideoDetailTabSwipeNavigationPolicy {
    static let horizontalAxisBias: CGFloat = 1.25
    static let commitDistanceFraction: CGFloat = 0.25
    static let commitVelocityThreshold: CGFloat = 380
    static let cancelOppositeVelocityThreshold: CGFloat = 180
    static let tapCancelHorizontalTravelThreshold: CGFloat = 10
    static let tapCancelTotalTravelThreshold: CGFloat = 14
    static let postDragTapSuppressionDuration: TimeInterval = 0.25
    static func orderedTabs(defaultContentTab: VideoDetailContentTab) -> [VideoDetailContentTab] {
        defaultContentTab == .comments ? [.comments, .detail] : [.detail, .comments]
    }
    static func trailingTab(defaultContentTab: VideoDetailContentTab) -> VideoDetailContentTab {
        defaultContentTab == .comments ? .detail : .comments
    }
    static func allowsSystemBackGesture(
        swipeTabSwitchEnabled: Bool, selectedTab: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail
    ) -> Bool {
        guard swipeTabSwitchEnabled else { return true }
        return selectedTab == defaultContentTab
    }
    static func shouldBeginSystemBackGesture(
        swipeTabSwitchEnabled: Bool, selectedTab: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail, velocity: CGPoint?,
        translation: CGPoint? = nil, isEdgeBackGesture: Bool = false
    ) -> Bool {
        guard
            allowsSystemBackGesture(
                swipeTabSwitchEnabled: swipeTabSwitchEnabled, selectedTab: selectedTab,
                defaultContentTab: defaultContentTab)
        else {
            return false
        }
        let dx: CGFloat
        let dy: CGFloat
        if let velocity, abs(velocity.x) >= 40 || abs(velocity.y) >= 40 {
            dx = velocity.x
            dy = velocity.y
        } else if let translation, abs(translation.x) >= 4 || abs(translation.y) >= 4 {
            dx = translation.x
            dy = translation.y
        } else if let velocity, abs(velocity.x) > 1 || abs(velocity.y) > 1 {
            dx = velocity.x
            dy = velocity.y
        } else if let translation, abs(translation.x) > 0.5 || abs(translation.y) > 0.5 {
            dx = translation.x
            dy = translation.y
        } else {
            return true
        }
        if isEdgeBackGesture { return dx >= 0 && abs(dx) >= abs(dy) }
        return dx > 0 && abs(dx) > abs(dy)
    }
    static func targetTab(
        forSwipeFrom currentTab: VideoDetailContentTab, defaultContentTab: VideoDetailContentTab = .detail,
        velocity: CGPoint, translation: CGPoint
    ) -> VideoDetailContentTab? {
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        guard abs(dx) > abs(dy) * horizontalAxisBias else { return nil }
        if currentTab == defaultContentTab {
            return dx < 0 ? trailingTab(defaultContentTab: defaultContentTab) : nil
        }
        return dx > 0 ? defaultContentTab : nil
    }
    static func clampedDragOffset(
        for rawTranslationX: CGFloat, from currentTab: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail, containerWidth: CGFloat
    ) -> CGFloat {
        let width = max(containerWidth, 1)
        if currentTab == defaultContentTab {
            return min(max(rawTranslationX, -width), 0)
        }
        return min(max(rawTranslationX, 0), width)
    }
    static func shouldCommitTabSwitch(
        from currentTab: VideoDetailContentTab, defaultContentTab: VideoDetailContentTab = .detail,
        translationX: CGFloat, velocityX: CGFloat, containerWidth: CGFloat
    ) -> Bool {
        let width = max(containerWidth, 1)
        if currentTab == defaultContentTab {
            if velocityX <= -commitVelocityThreshold { return true }
            if velocityX >= cancelOppositeVelocityThreshold { return false }
            return translationX <= -width * commitDistanceFraction
        }
        if velocityX >= commitVelocityThreshold { return true }
        if velocityX <= -cancelOppositeVelocityThreshold { return false }
        return translationX >= width * commitDistanceFraction
    }
    static func pageOffsetX(
        for tab: VideoDetailContentTab, selection: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail, dragOffset: CGFloat, isTransitionActive: Bool,
        containerWidth: CGFloat
    ) -> CGFloat {
        guard isTransitionActive else { return 0 }
        let width = max(containerWidth, 1)
        let baseOffset: CGFloat
        if tab == selection {
            baseOffset = 0
        } else if tab == defaultContentTab {
            baseOffset = -width
        } else {
            baseOffset = width
        }
        return baseOffset + dragOffset
    }
}

@MainActor final class VideoDetailTabSwipeDriver {
    private weak var detailSlideView: UIView?
    private weak var detailScrollView: UIScrollView?
    private weak var detailHostingView: UIView?
    private var detailAlignScrollOffset: ((CGFloat) -> Void)?
    private weak var commentsSlideView: UIView?
    private weak var commentsTableView: UIScrollView?
    private var commentsAlignScrollOffset: ((CGFloat) -> Void)?
    private(set) var isTransitionActive = false
    private var activeAnimator: UIViewPropertyAnimator?
    private var pendingFinalTab: VideoDetailContentTab?
    private var pendingCommitCallback: (() -> Void)?
    private var pendingCommittedTab: VideoDetailContentTab?
    private var pendingConfirmationTabs: Set<VideoDetailContentTab> = []
    private var lastAppliedSelectedTab: VideoDetailContentTab = .detail
    func effectiveSelectedTab(fallback: VideoDetailContentTab) -> VideoDetailContentTab {
        if activeAnimator != nil, let pendingFinalTab { return pendingFinalTab }
        if let pendingCommittedTab { return pendingCommittedTab }
        return fallback
    }
    func registerDetailViews(
        slideView: UIView, scrollView: UIScrollView, hostingView: UIView?, isActive: Bool,
        alignScrollOffset: ((CGFloat) -> Void)? = nil
    ) {
        detailSlideView = slideView
        detailScrollView = scrollView
        detailHostingView = hostingView
        detailAlignScrollOffset = alignScrollOffset
        let effectiveActive = resolvedActiveState(for: .detail, reportedIsActive: isActive)
        if effectiveActive { lastAppliedSelectedTab = .detail }
        guard !isTransitionActive else { return }
        applySteadyStateToDetail(isActive: effectiveActive)
    }
    func unregisterDetailViews(slideView: UIView) {
        guard detailSlideView === slideView else { return }
        detailSlideView = nil
        detailScrollView = nil
        detailHostingView = nil
        detailAlignScrollOffset = nil
    }
    func registerCommentsViews(
        slideView: UIView, tableView: UIScrollView, isActive: Bool, alignScrollOffset: ((CGFloat) -> Void)? = nil
    ) {
        commentsSlideView = slideView
        commentsTableView = tableView
        commentsAlignScrollOffset = alignScrollOffset
        let effectiveActive = resolvedActiveState(for: .comments, reportedIsActive: isActive)
        if effectiveActive { lastAppliedSelectedTab = .comments }
        guard !isTransitionActive else { return }
        applySteadyStateToComments(isActive: effectiveActive)
    }
    func unregisterCommentsViews(slideView: UIView) {
        guard commentsSlideView === slideView else { return }
        commentsSlideView = nil
        commentsTableView = nil
        commentsAlignScrollOffset = nil
    }
    func syncSteadyStateVisibility(selectedTab: VideoDetailContentTab) {
        if let pendingCommittedTab, pendingCommittedTab != selectedTab {
            self.pendingCommittedTab = nil
            pendingConfirmationTabs.removeAll()
        }
        lastAppliedSelectedTab = selectedTab
        guard !isTransitionActive else { return }
        applySteadyStateToDetail(isActive: selectedTab == .detail)
        applySteadyStateToComments(isActive: selectedTab == .comments)
    }
    func canAnimateInteractiveSwipe(to targetTab: VideoDetailContentTab) -> Bool {
        switch targetTab {
        case .detail, .comments: return detailSlideView != nil && commentsSlideView != nil
        }
    }
    func beginInteractiveDrag(
        from startTab: VideoDetailContentTab, to targetTab: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail, containerWidth: CGFloat,
        targetScrollOffset: CGFloat?
    ) {
        finalizeActiveAnimatorImmediatelyIfNeeded()
        pendingCommittedTab = nil
        pendingConfirmationTabs.removeAll()
        isTransitionActive = true
        if let targetScrollOffset { alignIncomingScrollOffsetDirectly(targetScrollOffset, for: targetTab) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        detailSlideView?.isHidden = false
        detailSlideView?.isUserInteractionEnabled = false
        detailHostingView?.isHidden = false
        commentsSlideView?.isHidden = false
        commentsSlideView?.isUserInteractionEnabled = false
        commentsTableView?.isHidden = false
        detailSlideView?.layoutIfNeeded()
        commentsSlideView?.layoutIfNeeded()
        CATransaction.commit()
        updateInteractiveDrag(
            offset: 0, from: startTab, defaultContentTab: defaultContentTab, containerWidth: containerWidth)
    }
    func updateInteractiveDrag(
        offset: CGFloat, from startTab: VideoDetailContentTab, defaultContentTab: VideoDetailContentTab = .detail,
        containerWidth: CGFloat
    ) {
        let detailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail, selection: startTab, defaultContentTab: defaultContentTab, dragOffset: offset,
            isTransitionActive: true, containerWidth: containerWidth)
        let commentsX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .comments, selection: startTab, defaultContentTab: defaultContentTab, dragOffset: offset,
            isTransitionActive: true, containerWidth: containerWidth)
        detailSlideView?.transform = CGAffineTransform(translationX: detailX, y: 0)
        commentsSlideView?.transform = CGAffineTransform(translationX: commentsX, y: 0)
    }
    func finishInteractiveDrag(
        shouldCommit: Bool, from startTab: VideoDetailContentTab, to targetTab: VideoDetailContentTab,
        defaultContentTab: VideoDetailContentTab = .detail, currentOffset: CGFloat, velocityX: CGFloat,
        containerWidth: CGFloat, commitSelection: @escaping () -> Void
    ) {
        let width = max(containerWidth, 1)
        let finalTab = shouldCommit ? targetTab : startTab
        let finalDetailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail, selection: finalTab, defaultContentTab: defaultContentTab, dragOffset: 0,
            isTransitionActive: true, containerWidth: width)
        let finalCommentsX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .comments, selection: finalTab, defaultContentTab: defaultContentTab, dragOffset: 0,
            isTransitionActive: true, containerWidth: width)
        let currentDetailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail, selection: startTab, defaultContentTab: defaultContentTab, dragOffset: currentOffset,
            isTransitionActive: true, containerWidth: width)
        let signedDelta = finalDetailX - currentDetailX
        guard abs(signedDelta) > 0.5 else {
            completeTransition(finalTab: finalTab, commitCallback: shouldCommit ? commitSelection : nil)
            return
        }
        let unitVelocity = min(max(velocityX / signedDelta, 0), 18)
        let timing = UISpringTimingParameters(dampingRatio: 1.0, initialVelocity: CGVector(dx: unitVelocity, dy: 0))
        let animator = UIViewPropertyAnimator(duration: 0.26, timingParameters: timing)
        animator.isInterruptible = true
        pendingFinalTab = finalTab
        pendingCommitCallback = shouldCommit ? commitSelection : nil
        activeAnimator = animator
        animator.addAnimations { [weak self] in
            self?.detailSlideView?.transform = CGAffineTransform(translationX: finalDetailX, y: 0)
            self?.commentsSlideView?.transform = CGAffineTransform(translationX: finalCommentsX, y: 0)
        }
        animator.addCompletion { [weak self] _ in
            guard let self, self.activeAnimator === animator else { return }
            self.completeTransition(finalTab: finalTab, commitCallback: shouldCommit ? commitSelection : nil)
        }
        animator.startAnimation()
    }
    func resetImmediately() {
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        pendingFinalTab = nil
        pendingCommitCallback = nil
        pendingCommittedTab = nil
        pendingConfirmationTabs.removeAll()
        isTransitionActive = false
        applySteadyStateToDetail(isActive: lastAppliedSelectedTab == .detail)
        applySteadyStateToComments(isActive: lastAppliedSelectedTab == .comments)
    }
    func finalizeActiveAnimatorImmediatelyIfNeeded() {
        guard let animator = activeAnimator else { return }
        let finalTab = pendingFinalTab ?? lastAppliedSelectedTab
        let commitCallback = pendingCommitCallback
        activeAnimator = nil
        pendingFinalTab = nil
        pendingCommitCallback = nil
        animator.stopAnimation(true)
        completeTransition(finalTab: finalTab, commitCallback: commitCallback)
    }
    private func resolvedActiveState(for tab: VideoDetailContentTab, reportedIsActive: Bool) -> Bool {
        guard let pendingCommittedTab else { return reportedIsActive }
        let expectedActive = (pendingCommittedTab == tab)
        if reportedIsActive == expectedActive {
            pendingConfirmationTabs.remove(tab)
            if pendingConfirmationTabs.isEmpty { self.pendingCommittedTab = nil }
            return reportedIsActive
        }
        return expectedActive
    }
    private func completeTransition(finalTab: VideoDetailContentTab, commitCallback: (() -> Void)?) {
        activeAnimator = nil
        pendingFinalTab = nil
        pendingCommitCallback = nil
        isTransitionActive = false
        lastAppliedSelectedTab = finalTab
        if commitCallback != nil {
            pendingCommittedTab = finalTab
            pendingConfirmationTabs = Set(VideoDetailContentTab.allCases)
        } else {
            pendingCommittedTab = nil
            pendingConfirmationTabs.removeAll()
        }
        applySteadyStateToDetail(isActive: finalTab == .detail)
        applySteadyStateToComments(isActive: finalTab == .comments)
        commitCallback?()
    }
    private func applySlideSteadyState(_ slideView: UIView?, isActive: Bool) {
        slideView?.transform = .identity
        slideView?.isHidden = !isActive
        slideView?.isUserInteractionEnabled = isActive
        slideView?.accessibilityElementsHidden = !isActive
    }
    private func applySteadyStateToDetail(isActive: Bool) {
        applySlideSteadyState(detailSlideView, isActive: isActive)
        detailScrollView?.accessibilityElementsHidden = !isActive
        detailHostingView?.isHidden = !isActive
        detailHostingView?.accessibilityElementsHidden = !isActive
    }
    private func applySteadyStateToComments(isActive: Bool) {
        applySlideSteadyState(commentsSlideView, isActive: isActive)
        commentsTableView?.isHidden = !isActive
        commentsTableView?.isUserInteractionEnabled = isActive
        commentsTableView?.accessibilityElementsHidden = !isActive
    }
    private func alignIncomingScrollOffsetDirectly(_ virtualOffset: CGFloat, for tab: VideoDetailContentTab) {
        let normalized = max(virtualOffset, 0)
        switch tab {
        case .detail:
            if let detailAlignScrollOffset {
                detailAlignScrollOffset(normalized)
                return
            }
            guard let scrollView = detailScrollView else { return }
            if abs(scrollView.contentOffset.y - normalized) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: normalized), animated: false)
            }
        case .comments:
            if let commentsAlignScrollOffset {
                commentsAlignScrollOffset(normalized)
                return
            }
            guard let tableView = commentsTableView else { return }
            let targetY = normalized - tableView.contentInset.top
            if abs(tableView.contentOffset.y - targetY) > 0.5 {
                tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x, y: targetY), animated: false)
            }
        }
    }
}

@MainActor final class VideoDetailHorizontalTabSwipeController: NSObject, UIGestureRecognizerDelegate {
    let panGestureRecognizer: UIPanGestureRecognizer
    private let driver: VideoDetailTabSwipeDriver
    private let isEnabled: () -> Bool
    private let currentTab: () -> VideoDetailContentTab
    private let defaultContentTab: () -> VideoDetailContentTab
    private let playerFrame: () -> CGRect
    private let contentFrame: () -> CGRect
    private let onPrepareTargetScrollOffset: (VideoDetailContentTab) -> CGFloat?
    private let onCommitTab: (VideoDetailContentTab) -> Void
    private var activeDragStartTab, activeDragTargetTab: VideoDetailContentTab?
    private var activeDragDefaultContentTab: VideoDetailContentTab = .detail
    private var activeDragCurrentOffset: CGFloat = 0
    init(
        driver: VideoDetailTabSwipeDriver, isEnabled: @escaping () -> Bool,
        currentTab: @escaping () -> VideoDetailContentTab,
        defaultContentTab: @escaping () -> VideoDetailContentTab = { .detail },
        playerFrame: @escaping () -> CGRect,
        contentFrame: @escaping () -> CGRect,
        onPrepareTargetScrollOffset: @escaping (VideoDetailContentTab) -> CGFloat?,
        onCommitTab: @escaping (VideoDetailContentTab) -> Void
    ) {
        self.driver = driver
        self.isEnabled = isEnabled
        self.currentTab = currentTab
        self.defaultContentTab = defaultContentTab
        self.playerFrame = playerFrame
        self.contentFrame = contentFrame
        self.onPrepareTargetScrollOffset = onPrepareTargetScrollOffset
        self.onCommitTab = onCommitTab
        self.panGestureRecognizer = UIPanGestureRecognizer()
        super.init()
        panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        panGestureRecognizer.delegate = self
        panGestureRecognizer.maximumNumberOfTouches = 1
        panGestureRecognizer.cancelsTouchesInView = true
    }
    func attach(to view: UIView) {
        guard panGestureRecognizer.view !== view else { return }
        panGestureRecognizer.view?.removeGestureRecognizer(panGestureRecognizer)
        view.addGestureRecognizer(panGestureRecognizer)
    }
    func cancelActiveTransition() {
        activeDragStartTab = nil
        activeDragTargetTab = nil
        activeDragCurrentOffset = 0
        if panGestureRecognizer.state == .began || panGestureRecognizer.state == .changed {
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
        }
        driver.resetImmediately()
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, isEnabled(), let hostView = panGestureRecognizer.view else {
            return false
        }
        let location = touch.location(in: hostView)
        if playerFrame().contains(location) { return false }
        let contentBounds = contentFrame()
        if !contentBounds.isEmpty, !contentBounds.contains(location) { return false }
        if Self.shouldIgnoreTouch(on: touch.view, within: hostView) { return false }
        return true
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, isEnabled(), let hostView = panGestureRecognizer.view else {
            return false
        }
        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        let startTab = currentTab()
        let leadingTab = defaultContentTab()
        let velocity = panGestureRecognizer.velocity(in: hostView)
        let translation = panGestureRecognizer.translation(in: hostView)
        guard
            let targetTab = VideoDetailTabSwipeNavigationPolicy.targetTab(
                forSwipeFrom: startTab, defaultContentTab: leadingTab, velocity: velocity, translation: translation)
        else { return false }
        activeDragStartTab = startTab
        activeDragTargetTab = targetTab
        activeDragDefaultContentTab = leadingTab
        activeDragCurrentOffset = 0
        return true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { false }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, isEnabled(), let hostView = panGestureRecognizer.view,
            let scrollView = otherGestureRecognizer.view as? UIScrollView,
            otherGestureRecognizer === scrollView.panGestureRecognizer, scrollView.isDescendant(of: hostView),
            !Self.isHorizontallyScrollable(scrollView)
        else { return false }
        return true
    }
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let width = resolvedContainerWidth(in: gesture.view)
        switch gesture.state {
        case .began:
            guard let startTab = activeDragStartTab, let targetTab = activeDragTargetTab else { return }
            guard driver.canAnimateInteractiveSwipe(to: targetTab) else {
                activeDragStartTab = nil
                activeDragTargetTab = nil
                onCommitTab(targetTab)
                return
            }
            let leadingTab = activeDragDefaultContentTab
            let targetScrollOffset = onPrepareTargetScrollOffset(targetTab)
            driver.beginInteractiveDrag(
                from: startTab, to: targetTab, defaultContentTab: leadingTab, containerWidth: width,
                targetScrollOffset: targetScrollOffset)
            let clamped = VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: gesture.translation(in: gesture.view).x, from: startTab, defaultContentTab: leadingTab,
                containerWidth: width)
            activeDragCurrentOffset = clamped
            driver.updateInteractiveDrag(
                offset: clamped, from: startTab, defaultContentTab: leadingTab, containerWidth: width)
        case .changed:
            guard let startTab = activeDragStartTab else { return }
            let leadingTab = activeDragDefaultContentTab
            let clamped = VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: gesture.translation(in: gesture.view).x, from: startTab, defaultContentTab: leadingTab,
                containerWidth: width)
            activeDragCurrentOffset = clamped
            driver.updateInteractiveDrag(
                offset: clamped, from: startTab, defaultContentTab: leadingTab, containerWidth: width)
        case .ended, .cancelled, .failed:
            guard let startTab = activeDragStartTab, let targetTab = activeDragTargetTab else {
                driver.resetImmediately()
                return
            }
            let leadingTab = activeDragDefaultContentTab
            let currentOffset = activeDragCurrentOffset
            activeDragStartTab = nil
            activeDragTargetTab = nil
            activeDragCurrentOffset = 0
            let rawX = gesture.translation(in: gesture.view).x
            let velocityX = gesture.velocity(in: gesture.view).x
            let shouldCommit =
                gesture.state == .ended
                && VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                    from: startTab, defaultContentTab: leadingTab, translationX: rawX, velocityX: velocityX,
                    containerWidth: width)
            driver.finishInteractiveDrag(
                shouldCommit: shouldCommit, from: startTab, to: targetTab, defaultContentTab: leadingTab,
                currentOffset: currentOffset, velocityX: velocityX, containerWidth: width
            ) { [weak self] in self?.onCommitTab(targetTab) }
        default: break
        }
    }
    private func resolvedContainerWidth(in view: UIView?) -> CGFloat {
        let frameWidth = contentFrame().width
        if frameWidth > 1 { return frameWidth }
        return max(view?.bounds.width ?? 390, 1)
    }
    static func isHorizontallyScrollable(_ scrollView: UIScrollView) -> Bool {
        let visibleWidth =
            scrollView.bounds.width - scrollView.adjustedContentInset.left - scrollView.adjustedContentInset.right
        return scrollView.contentSize.width > max(visibleWidth, 0) + 1
    }
    private static func shouldIgnoreTouch(on view: UIView?, within hostView: UIView) -> Bool {
        var cursor = view
        while let current = cursor, current !== hostView {
            if current is UISlider || current is UISegmentedControl || current is UIToolbar
                || current is UINavigationBar
            {
                return true
            }
            if let scrollView = current as? UIScrollView, isHorizontallyScrollable(scrollView) { return true }
            cursor = current.superview
        }
        return false
    }
}

@MainActor final class VideoDetailContentTapGuard {
    private let now: () -> TimeInterval
    private weak var tabSwipeDriver: VideoDetailTabSwipeDriver?
    private(set) var isSystemBackGestureActive = false
    private var isTouchActive = false
    private var didCurrentTouchExceedTapSlop = false
    private var lastSuppressedTouchEndTimestamp, lastSystemBackGestureEndTimestamp: TimeInterval?
    init(now: @escaping () -> TimeInterval = { CACurrentMediaTime() }) { self.now = now }
    func attach(tabSwipeDriver: VideoDetailTabSwipeDriver) { self.tabSwipeDriver = tabSwipeDriver }
    func beginTouch() {
        isTouchActive = true
        didCurrentTouchExceedTapSlop = false
        lastSuppressedTouchEndTimestamp = nil
        if !isSystemBackGestureActive { lastSystemBackGestureEndTimestamp = nil }
    }
    func recordTouchMovement(maxHorizontalTravel: CGFloat, maxTotalTravel: CGFloat) {
        if maxHorizontalTravel > VideoDetailTabSwipeNavigationPolicy.tapCancelHorizontalTravelThreshold
            || maxTotalTravel > VideoDetailTabSwipeNavigationPolicy.tapCancelTotalTravelThreshold
        {
            didCurrentTouchExceedTapSlop = true
        }
    }
    func endTouch() {
        isTouchActive = false
        if didCurrentTouchExceedTapSlop { lastSuppressedTouchEndTimestamp = now() }
    }
    func cancelTouch() {
        isTouchActive = false
        didCurrentTouchExceedTapSlop = true
        lastSuppressedTouchEndTimestamp = now()
    }
    func markSystemBackGestureShouldBegin() {
        didCurrentTouchExceedTapSlop = true
        lastSystemBackGestureEndTimestamp = now()
    }
    func setSystemBackGestureActive(_ active: Bool) {
        if active {
            isSystemBackGestureActive = true
            didCurrentTouchExceedTapSlop = true
            lastSystemBackGestureEndTimestamp = nil
        } else {
            let wasActive = isSystemBackGestureActive
            isSystemBackGestureActive = false
            if wasActive { lastSystemBackGestureEndTimestamp = now() }
        }
    }
    func reset() {
        isSystemBackGestureActive = false
        isTouchActive = false
        didCurrentTouchExceedTapSlop = false
        lastSuppressedTouchEndTimestamp = nil
        lastSystemBackGestureEndTimestamp = nil
    }
    func shouldAllowContentTap() -> Bool {
        if isSystemBackGestureActive { return false }
        if tabSwipeDriver?.isTransitionActive == true { return false }
        if isTouchActive, didCurrentTouchExceedTapSlop { return false }
        let currentTime = now()
        let suppressionDuration = VideoDetailTabSwipeNavigationPolicy.postDragTapSuppressionDuration
        if let suppressedAt = lastSuppressedTouchEndTimestamp, currentTime - suppressedAt <= suppressionDuration {
            return false
        }
        if let backEndedAt = lastSystemBackGestureEndTimestamp, currentTime - backEndedAt <= suppressionDuration {
            return false
        }
        return true
    }
}

@MainActor final class VideoDetailTouchTravelObserverGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate
{
    weak var tapGuard: VideoDetailContentTapGuard?
    private var trackedTouch: UITouch?
    private var initialWindowLocation: CGPoint = .zero
    private var maxHorizontalTravel: CGFloat = 0
    private var maxTotalTravel: CGFloat = 0
    init(tapGuard: VideoDetailContentTapGuard?) {
        self.tapGuard = tapGuard
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard trackedTouch == nil, let touch = touches.first else { return }
        trackedTouch = touch
        initialWindowLocation = touch.location(in: nil)
        maxHorizontalTravel = 0
        maxTotalTravel = 0
        tapGuard?.beginTouch()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        recordDisplacement(for: trackedTouch)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        recordDisplacement(for: trackedTouch)
        tapGuard?.endTouch()
        self.trackedTouch = nil
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        tapGuard?.cancelTouch()
        self.trackedTouch = nil
        state = .failed
    }
    override func reset() {
        super.reset()
        trackedTouch = nil
        maxHorizontalTravel = 0
        maxTotalTravel = 0
    }
    private func recordDisplacement(for touch: UITouch) {
        let current = touch.location(in: nil)
        let dx = abs(current.x - initialWindowLocation.x)
        let dy = abs(current.y - initialWindowLocation.y)
        let distance = hypot(dx, dy)
        if dx > maxHorizontalTravel { maxHorizontalTravel = dx }
        if distance > maxTotalTravel { maxTotalTravel = distance }
        tapGuard?.recordTouchMovement(maxHorizontalTravel: maxHorizontalTravel, maxTotalTravel: maxTotalTravel)
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { true }
}

struct VideoDetailNativeContentTabView<Content: View>: View {
    private let segmentedPickerHeight: CGFloat = 40
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoDetailHasOuterBottomBar) private var hasOuterBottomBar
    @Environment(\.bottomScrollEdgeBlurEnabled) private var bottomScrollEdgeBlurEnabled
    @Binding var selection: VideoDetailContentTab
    let layoutWidth: CGFloat
    let topInset: CGFloat
    var standardHorizontalInset: CGFloat = 20
    var commentsTrailingInset: CGFloat? = nil
    var bottomInset: CGFloat = 0
    var scrollAdjustment: VideoDetailScrollAdjustment?
    let mountsSecondaryContent: Bool
    var hidesBottomToolbar = false
    var managesBottomToolbar = true
    var placesTopInsetInScrollContent = false
    var interactiveMinimumPlayerHeight = VideoDetailShellLayout.collapsedToolbarHeight
    var contentRevision: Int = 0
    var swipeTabSwitchEnabled = LibraryStore.defaultVideoDetailSwipeTabSwitchEnabled
    var defaultContentTab: VideoDetailContentTab = LibraryStore.defaultVideoDetailDefaultContentTab
    var tabSwipeDriver: VideoDetailTabSwipeDriver? = nil
    var contentTapGuard: VideoDetailContentTapGuard? = nil
    var sheetDriver: VideoDetailContentSheetDriver? = nil
    var onOpenCommentComposer: (() -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    var onSelectionWillChange: ((VideoDetailContentTab) -> Void)? = nil
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    var onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)? = nil
    var summary: AnyView? = nil
    var detailPage: ((VideoDetailDetailPageContext) -> AnyView)? = nil
    var commentsPage: ((VideoDetailCommentsPageContext) -> AnyView)? = nil
    let content: (VideoDetailContentTab, Bool) -> Content
    var body: some View {
        Group {
            if placesTopInsetInScrollContent {
                tabContent
            } else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: topInset).accessibilityHidden(true)
                    tabContent
                }
            }
        }.ignoresSafeArea(.container, edges: .bottom).modifier(
            VideoDetailBottomToolbarModifier(
                isEnabled: managesBottomToolbar && !hasOuterBottomBar, isHidden: hidesBottomToolbar,
                selection: toolbarSelection, defaultContentTab: defaultContentTab,
                onOpenDanmakuComposer: onOpenDanmakuComposer)
        ).nativeBottomScrollEdgeBlur(isEnabled: !hidesBottomToolbar).nativeBottomScrollEdgeBlurVisibility(
            isHidden: hidesBottomToolbar
        ).tint(appTintColor).environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset).environment(
            \.videoDetailCommentsTrailingInset, commentsTrailingInset ?? standardHorizontalInset)
    }
    @ViewBuilder private var tabContent: some View {
        let usesDirectUIKitSwipe = swipeTabSwitchEnabled && tabSwipeDriver != nil
        ZStack {
            ForEach(VideoDetailContentTab.allCases) { tab in
                let isSelected = selection == tab
                page(for: tab).opacity(usesDirectUIKitSwipe || isSelected ? 1 : 0).allowsHitTesting(
                    usesDirectUIKitSwipe || isSelected
                ).accessibilityHidden(!isSelected).zIndex(isSelected ? 1 : 0)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped().animation(
            usesDirectUIKitSwipe ? nil : .smooth(duration: 0.28), value: selection
        ).background(VideoDetailTheme.background)
    }
    private var toolbarSelection: Binding<VideoDetailContentTab> {
        Binding(
            get: { selection },
            set: { newSelection in
                guard newSelection != selection else { return }
                onSelectionWillChange?(newSelection)
                selection = newSelection
            })
    }
    @ViewBuilder private func page(for tab: VideoDetailContentTab) -> some View {
        let mountsPageContent = mountsSecondaryContent || (tab == .comments && selection == .comments)
        let pageContent = { content(tab, mountsPageContent) }
        if placesTopInsetInScrollContent, tab == .detail, let detailPage {
            detailPage(
                VideoDetailDetailPageContext(
                    tab: tab, layoutWidth: layoutWidth, topInset: sheetDriver != nil ? 0 : topInset,
                    bottomInset: bottomInset + segmentedPickerHeight + 16,
                    minimumPlayerHeight: interactiveMinimumPlayerHeight,
                    standardHorizontalInset: standardHorizontalInset,
                    topContentPadding: PlaybackDetailContentMetrics.topPadding,
                    isActive: selection == tab, mountsSecondaryContent: mountsPageContent,
                    contentRevision: contentRevision, tabSwipeDriver: tabSwipeDriver,
                    contentTapGuard: contentTapGuard, sheetDriver: sheetDriver,
                    showsBottomEdgeEffect: !hidesBottomToolbar && bottomScrollEdgeBlurEnabled,
                    showsTopEdgeEffect: false, showsVerticalScrollIndicator: false, usesSheetChrome: true,
                    scrollAdjustment: scrollAdjustment, onScrollOffsetChange: onScrollOffsetChange,
                    onScrollPhaseChange: onScrollPhaseChange))
        } else if placesTopInsetInScrollContent, tab == .comments, let commentsPage {
            if mountsPageContent {
                commentsPage(
                    VideoDetailCommentsPageContext(
                        tab: tab, topInset: sheetDriver != nil ? 0 : topInset,
                        bottomInset: bottomInset + segmentedPickerHeight + 16,
                        minimumPlayerHeight: interactiveMinimumPlayerHeight,
                        standardHorizontalInset: standardHorizontalInset,
                        trailingHorizontalInset: commentsTrailingInset ?? standardHorizontalInset,
                        isActive: selection == tab,
                        tabSwipeDriver: tabSwipeDriver, contentTapGuard: contentTapGuard, sheetDriver: sheetDriver,
                        showsBottomEdgeEffect: !hidesBottomToolbar && bottomScrollEdgeBlurEnabled,
                        scrollAdjustment: scrollAdjustment,
                        onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange))
            } else {
                Color.clear.allowsHitTesting(false)
            }
        } else if placesTopInsetInScrollContent {
            GeometryReader { proxy in
                VideoDetailInteractiveScrollHost(
                    tab: tab, viewportHeight: proxy.size.height, scrollAdjustment: scrollAdjustment,
                    onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange,
                    summary: tab == .detail ? summary : nil, topInset: sheetDriver != nil ? 0 : topInset,
                    minimumPlayerHeight: interactiveMinimumPlayerHeight,
                    bottomEdgeBlurEnabled: !hidesBottomToolbar && bottomScrollEdgeBlurEnabled,
                    isActiveContent: selection == tab, tabSwipeDriver: tab == .detail ? tabSwipeDriver : nil,
                    contentTapGuard: tab == .detail ? contentTapGuard : nil, sheetDriver: sheetDriver,
                    contentRevision: contentRevision, contentMountsSecondaryContent: mountsPageContent,
                    bottomInset: bottomInset + segmentedPickerHeight + 16,
                    standardHorizontalInset: standardHorizontalInset, content: pageContent)
            }
        } else {
            VideoDetailScrollingTabPage(
                tab: tab, scrollAdjustment: scrollAdjustment, onScrollOffsetChange: onScrollOffsetChange,
                onScrollPhaseChange: onScrollPhaseChange, summary: tab == .detail ? summary : nil, topInset: 0,
                minimumPlayerHeight: 0, bottomInset: bottomInset + segmentedPickerHeight + 16,
                standardHorizontalInset: standardHorizontalInset,
                commentsTrailingInset: commentsTrailingInset ?? standardHorizontalInset,
                content: { _ in pageContent() })
        }
    }
}

@MainActor private final class VideoDetailInteractiveScrollContainerView: UIView {
    let sheetChrome = VideoDetailNestedSheetChrome()
    let slideView = UIView()
    let scrollView: VideoDetailEdgeEffectScrollView
    let touchTravelObserver: VideoDetailTouchTravelObserverGestureRecognizer
    init(scrollView: VideoDetailEdgeEffectScrollView, contentTapGuard: VideoDetailContentTapGuard?) {
        self.scrollView = scrollView
        self.touchTravelObserver = VideoDetailTouchTravelObserverGestureRecognizer(tapGuard: contentTapGuard)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        slideView.backgroundColor = UIColor(VideoDetailTheme.background)
        slideView.addGestureRecognizer(touchTravelObserver)
        sheetChrome.install(in: self, wrapping: slideView, innerScrollView: scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        slideView.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: slideView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
        ])
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        sheetChrome.layoutDidChange(bounds: bounds)
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !slideView.isHidden, slideView.isUserInteractionEnabled else { return nil }
        return super.hitTest(point, with: event)
    }
}

@MainActor private struct VideoDetailInteractiveScrollHost<Content: View>: UIViewRepresentable {
    let tab: VideoDetailContentTab
    let viewportHeight: CGFloat
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    let summary: AnyView?
    let topInset, minimumPlayerHeight: CGFloat
    let bottomEdgeBlurEnabled, isActiveContent: Bool
    let tabSwipeDriver: VideoDetailTabSwipeDriver?
    let contentTapGuard: VideoDetailContentTapGuard?
    let sheetDriver: VideoDetailContentSheetDriver?
    let contentRevision: Int
    let contentMountsSecondaryContent: Bool
    let bottomInset, standardHorizontalInset: CGFloat
    let content: () -> Content
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> VideoDetailInteractiveScrollContainerView {
        let scrollView = VideoDetailEdgeEffectScrollView()
        scrollView.accessibilityElementsHidden = !isActiveContent
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = context.coordinator
        let hostingController = UIHostingController(rootView: scrollContent)
        hostingController.sizingOptions = .intrinsicContentSize
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        hostingController.view.isHidden = !isActiveContent
        hostingController.view.accessibilityElementsHidden = !isActiveContent
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hostingController.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        let container = VideoDetailInteractiveScrollContainerView(
            scrollView: scrollView, contentTapGuard: contentTapGuard)
        container.sheetChrome.setActiveTab(isActiveContent)
        container.sheetChrome.configureBottomEdgeEffect(
            enabled: bottomEdgeBlurEnabled, isActiveContent: isActiveContent)
        container.sheetChrome.attach(to: sheetDriver)
        let coordinator = context.coordinator
        coordinator.hostingController = hostingController
        coordinator.sheetChrome = container.sheetChrome
        coordinator.tabSwipeDriver = tabSwipeDriver
        registerDetailViewsIfNeeded(container: container, scrollView: scrollView, coordinator: coordinator)
        coordinator.update(
            scrollView: scrollView, tab: tab, scrollAdjustment: scrollAdjustment,
            onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange,
            bottomInset: bottomInset, contentConfiguration: contentConfiguration)
        return container
    }
    func updateUIView(_ container: VideoDetailInteractiveScrollContainerView, context: Context) {
        let scrollView = container.scrollView
        let coordinator = context.coordinator
        container.touchTravelObserver.tapGuard = contentTapGuard
        container.sheetChrome.setActiveTab(isActiveContent)
        container.sheetChrome.attach(to: sheetDriver)
        coordinator.sheetChrome = container.sheetChrome
        if coordinator.tabSwipeDriver !== tabSwipeDriver {
            coordinator.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
            coordinator.tabSwipeDriver = tabSwipeDriver
        }
        let isSwipeTransitionActive = tabSwipeDriver?.isTransitionActive == true
        registerDetailViewsIfNeeded(
            container: container, scrollView: scrollView, coordinator: coordinator, resetsTransformWhenDisabled: true)
        if !isSwipeTransitionActive {
            container.sheetChrome.configureBottomEdgeEffect(
                enabled: bottomEdgeBlurEnabled, isActiveContent: isActiveContent)
        }
        let contentChanged = coordinator.contentConfiguration != contentConfiguration
        if contentChanged {
            coordinator.hostingController?.rootView = scrollContent
            coordinator.contentConfiguration = contentConfiguration
        }
        coordinator.update(
            scrollView: scrollView, tab: tab, scrollAdjustment: scrollAdjustment,
            onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange,
            bottomInset: bottomInset, contentConfiguration: contentConfiguration)
    }
    private func registerDetailViewsIfNeeded(
        container: VideoDetailInteractiveScrollContainerView, scrollView: UIScrollView, coordinator: Coordinator,
        resetsTransformWhenDisabled: Bool = false
    ) {
        if let tabSwipeDriver {
            tabSwipeDriver.registerDetailViews(
                slideView: container.slideView, scrollView: scrollView,
                hostingView: coordinator.hostingController?.view, isActive: isActiveContent,
                alignScrollOffset: { [weak coordinator, weak scrollView] offset in
                    guard let coordinator, let scrollView else { return }
                    coordinator.alignVirtualScrollOffsetForSwipe(offset, in: scrollView)
                })
        } else {
            if resetsTransformWhenDisabled {
                container.slideView.transform = .identity
                scrollView.accessibilityElementsHidden = !isActiveContent
                coordinator.hostingController?.view.isHidden = !isActiveContent
                coordinator.hostingController?.view.accessibilityElementsHidden = !isActiveContent
            }
            container.slideView.isHidden = !isActiveContent
            container.slideView.isUserInteractionEnabled = isActiveContent
        }
    }
    static func dismantleUIView(_ container: VideoDetailInteractiveScrollContainerView, coordinator: Coordinator) {
        container.touchTravelObserver.tapGuard = nil
        container.slideView.removeGestureRecognizer(container.touchTravelObserver)
        container.sheetChrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
        container.sheetChrome.detach()
        coordinator.sheetChrome = nil
        coordinator.tabSwipeDriver?.unregisterDetailViews(slideView: container.slideView)
        coordinator.tabSwipeDriver = nil
        container.scrollView.delegate = nil
        coordinator.hostingController?.view.removeFromSuperview()
        coordinator.hostingController = nil
    }
    private var scrollContent: AnyView {
        let usesNestedSheet = sheetDriver != nil
        return AnyView(
            VStack(spacing: 0) {
                if topInset > 0.5 { Color.clear.frame(height: topInset).accessibilityHidden(true) }
                LazyVStack(spacing: 12) {
                    summary
                    content()
                }.padding(.top, PlaybackDetailContentMetrics.topPadding)
            }.frame(
                minHeight: usesNestedSheet
                    ? max(
                        viewportHeight - (sheetDriver?.configuration.topSafeArea ?? 0)
                            - (sheetDriver?.configuration.restingTopY ?? 0), 0)
                    : VideoDetailShellLayout.scrollContentMinimumHeight(
                        viewportHeight: viewportHeight, expandedPlayerHeight: topInset,
                        minimumPlayerHeight: minimumPlayerHeight), alignment: .top
            ).environment(\.videoDetailCommentsEmptyStateMinimumHeight, max(viewportHeight - bottomInset, 0))
                .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset))
    }
    private var contentConfiguration: ContentConfiguration {
        ContentConfiguration(
            viewportHeight: viewportHeight, topInset: topInset, minimumPlayerHeight: minimumPlayerHeight,
            contentRevision: contentRevision, contentMountsSecondaryContent: contentMountsSecondaryContent)
    }
    fileprivate struct ContentConfiguration: Equatable {
        let viewportHeight, topInset, minimumPlayerHeight: CGFloat
        let contentRevision: Int
        let contentMountsSecondaryContent: Bool
    }
    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        var hostingController: UIHostingController<AnyView>?
        weak var tabSwipeDriver: VideoDetailTabSwipeDriver?
        weak var sheetChrome: VideoDetailNestedSheetChrome?
        fileprivate var contentConfiguration: ContentConfiguration?
        private var tab: VideoDetailContentTab?
        private var onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
        private var onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
        private var appliedScrollAdjustmentToken: Int?
        private var isApplyingScrollAdjustment = false
        private var virtualScrollOffset: CGFloat = 0
        private var lastReportedVirtualScrollOffset: CGFloat?
        private var pendingReportedScroll: (tab: VideoDetailContentTab, offset: CGFloat)?
        private var isReportScheduled = false
        private var hasUserScrolled = false
        private var isUpdatingView = false
        fileprivate func update(
            scrollView: UIScrollView, tab: VideoDetailContentTab, scrollAdjustment: VideoDetailScrollAdjustment?,
            onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?,
            onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?, bottomInset: CGFloat,
            contentConfiguration: ContentConfiguration
        ) {
            isUpdatingView = true
            defer { isUpdatingView = false }
            let tabChanged = self.tab != tab
            self.tab = tab
            self.onScrollOffsetChange = onScrollOffsetChange
            self.onScrollPhaseChange = onScrollPhaseChange
            self.contentConfiguration = contentConfiguration
            if tabChanged {
                lastReportedVirtualScrollOffset = nil
                pendingReportedScroll = nil
            }
            let resolvedBottomInset = max(bottomInset, 0)
            if scrollView.contentInset.bottom != resolvedBottomInset {
                scrollView.contentInset.bottom = resolvedBottomInset
                scrollView.verticalScrollIndicatorInsets.bottom = resolvedBottomInset
            }
            if !scrollView.isTracking && !scrollView.isDecelerating {
                applyVirtualScrollOffset(virtualScrollOffset, to: scrollView)
            }
            guard let scrollAdjustment, scrollAdjustment.tab == tab,
                appliedScrollAdjustmentToken != scrollAdjustment.token
            else { return }
            appliedScrollAdjustmentToken = scrollAdjustment.token
            applyVirtualScrollOffset(scrollAdjustment.offset, to: scrollView)
        }
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard let tab else { return }
            hasUserScrolled = true
            sheetChrome?.handleInnerWillBeginDragging(scrollView)
            onScrollPhaseChange?(tab, .tracking)
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isApplyingScrollAdjustment, let tab else { return }
            if sheetChrome?.isSyncingInnerScroll == true { return }
            guard hasUserScrolled else {
                applyVirtualScrollOffset(0, to: scrollView)
                return
            }
            if sheetChrome?.coordinateInnerDidScroll(scrollView) == true {
                virtualScrollOffset = max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
                return
            }
            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            virtualScrollOffset = max(0, clampedOffsetY - minY)
            reportScrollOffset(
                tab: tab, offset: virtualScrollOffset,
                immediately: !isUpdatingView && (scrollView.isDragging || scrollView.isDecelerating))
        }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard let tab else { return }
            if !decelerate { sheetChrome?.handleInnerDidEndScroll() }
            onScrollPhaseChange?(tab, decelerate ? .decelerating : .idle)
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            guard let tab else { return }
            sheetChrome?.handleInnerDidEndScroll()
            let minY = -scrollView.contentInset.top
            let maxOffsetY = max(
                minY, scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height)
            let clampedOffsetY = min(max(minY, scrollView.contentOffset.y), maxOffsetY)
            applyVirtualScrollOffset(max(0, clampedOffsetY - minY), to: scrollView)
            if hasUserScrolled { reportScrollOffset(tab: tab, offset: virtualScrollOffset, immediately: true) }
            onScrollPhaseChange?(tab, .idle)
        }
        func alignVirtualScrollOffsetForSwipe(_ offset: CGFloat, in scrollView: UIScrollView) {
            applyVirtualScrollOffset(offset, to: scrollView)
        }
        private func applyVirtualScrollOffset(_ offset: CGFloat, to scrollView: UIScrollView) {
            let normalizedOffset = max(offset, 0)
            virtualScrollOffset = normalizedOffset
            let contentOffset = normalizedOffset - scrollView.contentInset.top
            guard abs(scrollView.contentOffset.y - contentOffset) > 0.5 else { return }
            isApplyingScrollAdjustment = true
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: contentOffset), animated: false)
            isApplyingScrollAdjustment = false
        }
        private func reportScrollOffset(tab: VideoDetailContentTab, offset: CGFloat, immediately: Bool = false) {
            guard lastReportedVirtualScrollOffset.map({ abs($0 - offset) > 0.5 }) ?? true else { return }
            lastReportedVirtualScrollOffset = offset
            if immediately {
                pendingReportedScroll = nil
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { onScrollOffsetChange?(tab, offset) }
                return
            }
            pendingReportedScroll = (tab, offset)
            guard !isReportScheduled else { return }
            isReportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isReportScheduled = false
                guard let report = self.pendingReportedScroll else { return }
                self.pendingReportedScroll = nil
                guard self.tab == report.tab else { return }
                self.onScrollOffsetChange?(report.tab, report.offset)
            }
        }
    }
}

private struct VideoDetailScrollingTabPage<Content: View>: View {
    let tab: VideoDetailContentTab
    let scrollAdjustment: VideoDetailScrollAdjustment?
    let onScrollOffsetChange: ((VideoDetailContentTab, CGFloat) -> Void)?
    let onScrollPhaseChange: ((VideoDetailContentTab, ScrollPhase) -> Void)?
    let summary: AnyView?
    let topInset, minimumPlayerHeight, bottomInset, standardHorizontalInset: CGFloat
    var commentsTrailingInset: CGFloat? = nil
    @ViewBuilder let content: (VideoDetailContentTab) -> Content
    @State private var position = ScrollPosition()
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                scrollStack.padding(.top, 12).frame(
                    minHeight: minimumScrollableContentHeight(viewportHeight: proxy.size.height), alignment: .top)
            }.environment(
                \.videoDetailCommentsEmptyStateMinimumHeight, topInset > 0 ? max(proxy.size.height - bottomInset, 0) : 0
            ).environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset).environment(
                \.videoDetailCommentsTrailingInset, commentsTrailingInset ?? standardHorizontalInset
            ).scrollPosition($position)
                .contentMargins(.bottom, bottomInset, for: .scrollContent).scrollIndicators(.hidden)
                .scrollEdgeEffectStyle(.soft, for: .top).nativeTopScrollEdgeEffect()
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    guard onScrollOffsetChange != nil else { return 0 }
                    let raw = max(0, geometry.contentOffset.y + geometry.contentInsets.top)
                    return (raw * 2).rounded() / 2
                } action: { _, offset in
                    onScrollOffsetChange?(tab, offset)
                }.onScrollPhaseChange { _, phase in onScrollPhaseChange?(tab, phase) }.onChange(of: scrollAdjustment) {
                    _, adjustment in
                    guard let adjustment, adjustment.tab == tab else { return }
                    position.scrollTo(y: adjustment.offset)
                }
        }
    }
    private func minimumScrollableContentHeight(viewportHeight: CGFloat) -> CGFloat {
        VideoDetailShellLayout.scrollContentMinimumHeight(
            viewportHeight: viewportHeight, expandedPlayerHeight: topInset, minimumPlayerHeight: minimumPlayerHeight)
    }
    private var scrollStack: some View {
        LazyVStack(spacing: 12) {
            if topInset > 0, minimumPlayerHeight > 0 { Color.clear.frame(height: topInset).accessibilityHidden(true) }
            summary
            content(tab)
        }
    }
}

struct VideoDetailBottomToolbarModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.navigationHistoryBackAction) private var navigationHistoryBackAction
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @Environment(\.usesDuoVerticalBar) private var envUsesDuoVerticalBar
    @State private var usesVerticalRightRail = false
    @State private var isTwoColumnSplit = false
    var isEnabled = true
    let isHidden: Bool
    var preservesExternalBottomBar = false
    var isPausedCollapsedToolbarVisible = false
    @Binding var selection: VideoDetailContentTab
    var defaultContentTab: VideoDetailContentTab = LibraryStore.defaultVideoDetailDefaultContentTab
    var onOpenCommentComposer: (() -> Void)? = nil
    let onOpenDanmakuComposer: (() -> Void)?
    var hidesVerticalRailDanmakuButton = false
    var collapsedToolbarTitleStore: VideoDetailDescriptionRenderStore? = nil
    var collapsedToolbarFallbackTitle: String = ""
    var collapsedToolbarPlaybackClock: PlayerPlaybackClock? = nil
    var onResumeFromCollapsedToolbar: (() -> Void)? = nil
    var onExpandFromCollapsedToolbar: (() -> Void)? = nil
    var returnToPortraitSwipeFeedAction: (() -> Void)? = nil
    var allowsSplitToolbarBackWhenImmersive = false
    nonisolated static func showsToolbarDanmakuButton(
        hasHandler: Bool, isVerticalRightRail: Bool, hidesVerticalRailDanmakuButton: Bool
    ) -> Bool {
        guard hasHandler else { return false }
        return !isVerticalRightRail || !hidesVerticalRailDanmakuButton
    }
    nonisolated static func showsSplitToolbarBackButton(
        isHidden: Bool, isTwoColumnSplit: Bool, isVerticalRightRail: Bool, isPausedCollapsedToolbarVisible: Bool,
        allowsWhenImmersiveSplit: Bool = false
    ) -> Bool {
        (!isHidden || allowsWhenImmersiveSplit) && !isPausedCollapsedToolbarVisible && isTwoColumnSplit
            && !isVerticalRightRail
    }
    /// Two-column split pages host their own inline split bottom bar when horizontal; they must never flash
    /// the compact native `.bottomBar` (Back + 简介/评论 switcher) during fullscreen exit or layout transitions.
    nonisolated static func suppressesBottomToolbar(
        isHidden: Bool, isTwoColumnSplit: Bool, isVerticalRightRail: Bool
    ) -> Bool {
        isHidden || (isTwoColumnSplit && !isVerticalRightRail)
    }
    nonisolated struct ToolbarGeometry: Equatable, Sendable {
        let usesVerticalRightRail: Bool
        let isTwoColumnSplit: Bool
    }
    nonisolated static func resolveToolbarGeometry(
        input: AdaptiveGeometryInput, windowSize: CGSize?, windowUsesVerticalRail: Bool,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> ToolbarGeometry {
        let verticalRail = windowUsesVerticalRail || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
            containerSize: input.size, safeAreaInsets: input.safeAreaInsets)
        let referenceSize: CGSize = {
            guard let windowSize,
                windowSize.width > 0, windowSize.height > 0,
                abs(windowSize.width - input.size.width) <= 96
            else {
                return input.size
            }
            return CGSize(width: max(input.size.width, windowSize.width), height: max(input.size.height, windowSize.height))
        }()
        let split = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: referenceSize, horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: false, adaptiveEnabled: true) == .twoColumnSplit
        return ToolbarGeometry(usesVerticalRightRail: verticalRail, isTwoColumnSplit: split)
    }
    @ViewBuilder func body(content: Content) -> some View {
        if isEnabled {
            let isVerticalRightRail = !disablesDuoVerticalBar && (envUsesDuoVerticalBar || usesVerticalRightRail)
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let windowSize = window?.bounds.size
            let windowUsesVerticalRail = AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window)
            let sizeClass = horizontalSizeClass
            let effectiveTwoColumnSplit: Bool = {
                if isTwoColumnSplit { return true }
                guard let windowSize,
                    windowSize.width > 0, windowSize.height > 0
                else { return false }
                return AdaptiveLayoutPolicy.videoDetailMode(
                    containerSize: windowSize, horizontalSizeClass: horizontalSizeClass,
                    isFullscreenActive: false, adaptiveEnabled: true) == .twoColumnSplit
            }()
            let effectiveBottomBarHidden = Self.suppressesBottomToolbar(
                isHidden: isHidden,
                isTwoColumnSplit: effectiveTwoColumnSplit,
                isVerticalRightRail: isVerticalRightRail)
            let showsSplitToolbarBack = Self.showsSplitToolbarBackButton(
                isHidden: isHidden,
                isTwoColumnSplit: effectiveTwoColumnSplit,
                isVerticalRightRail: isVerticalRightRail,
                isPausedCollapsedToolbarVisible: isPausedCollapsedToolbarVisible,
                allowsWhenImmersiveSplit: allowsSplitToolbarBackWhenImmersive)
            content.onGeometryChange(for: ToolbarGeometry.self) { proxy in
                Self.resolveToolbarGeometry(
                    input: AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets),
                    windowSize: windowSize, windowUsesVerticalRail: windowUsesVerticalRail,
                    horizontalSizeClass: sizeClass)
            } action: { nextValue in
                usesVerticalRightRail = nextValue.usesVerticalRightRail
                isTwoColumnSplit = nextValue.isTwoColumnSplit
            }.onChange(of: envUsesDuoVerticalBar) { _, nextValue in
                usesVerticalRightRail = nextValue
            }.onChange(of: disablesDuoVerticalBar) { _, isDisabled in
                if isDisabled { usesVerticalRightRail = false }
            }.toolbar {
                if isPausedCollapsedToolbarVisible, !isHidden {
                    if let onResumeFromCollapsedToolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(action: onResumeFromCollapsedToolbar) { Image(systemName: "play.fill") }
                                .foregroundStyle(.primary).tint(.primary).accessibilityLabel("继续播放")
                                .accessibilityIdentifier("video.detail.collapsedBar.resume")
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        VideoDetailCollapsedToolbarTitleView(
                            store: collapsedToolbarTitleStore,
                            fallbackTitle: collapsedToolbarFallbackTitle,
                            playbackClock: collapsedToolbarPlaybackClock,
                            onExpand: onExpandFromCollapsedToolbar)
                    }.sharedBackgroundVisibility(.hidden)
                    if let onExpandFromCollapsedToolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(action: onExpandFromCollapsedToolbar) { Image(systemName: "chevron.down") }
                                .foregroundStyle(.primary).tint(.primary).accessibilityLabel("展开视频")
                                .accessibilityIdentifier("video.detail.collapsedBar.expand")
                        }
                    }
                } else if showsSplitToolbarBack {
                    if let navigationHistory {
                        ToolbarItem(placement: .bottomBar) {
                            VideoDetailHistoryBackMenu(
                                history: navigationHistory,
                                onBack: returnToPortraitSwipeFeedAction ?? navigationHistoryBackAction?.action)
                        }
                    } else if let backAction = returnToPortraitSwipeFeedAction ?? navigationHistoryBackAction?.action {
                        ToolbarItem(placement: .bottomBar) {
                            Button(action: backAction) {
                                Image(systemName: "chevron.backward").frame(width: 38, height: 38).contentShape(
                                    Rectangle())
                            }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("返回")
                                .accessibilityIdentifier("video.detail.history-back")
                        }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
                if !effectiveBottomBarHidden {
                    let backSymbol =
                        returnToPortraitSwipeFeedAction != nil
                        ? HomePageOption.portraitStream.systemImage : "chevron.backward"
                    let backLabel = returnToPortraitSwipeFeedAction != nil ? "返回视频流" : "返回"
                    if let navigationHistory {
                        ToolbarItem(placement: .bottomBar) {
                            VideoDetailHistoryBackMenu(
                                history: navigationHistory,
                                onBack: returnToPortraitSwipeFeedAction,
                                systemImage: backSymbol,
                                accessibilityLabel: backLabel)
                        }
                    } else if let backAction = returnToPortraitSwipeFeedAction ?? navigationHistoryBackAction?.action {
                        ToolbarItem(placement: .bottomBar) {
                            Button(action: backAction) {
                                Image(systemName: backSymbol).frame(width: 38, height: 38).contentShape(
                                    Circle())
                            }.tint(.primary).foregroundStyle(.primary).accessibilityLabel(backLabel)
                                .accessibilityIdentifier("video.detail.history-back")
                        }
                    }
                    let orderedTabs = VideoDetailTabSwipeNavigationPolicy.orderedTabs(
                        defaultContentTab: defaultContentTab)
                    let showsDanmakuAction = Self.showsToolbarDanmakuButton(
                        hasHandler: onOpenDanmakuComposer != nil,
                        isVerticalRightRail: isVerticalRightRail,
                        hidesVerticalRailDanmakuButton: hidesVerticalRailDanmakuButton
                    )
                    if isVerticalRightRail {
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                        if effectiveTwoColumnSplit {
                            if let onOpenCommentComposer {
                                ToolbarItem(placement: .bottomBar) {
                                    VideoDetailToolbarCommentAction(onComment: onOpenCommentComposer)
                                }.sharedBackgroundVisibility(.automatic)
                            }
                            if showsDanmakuAction, let onOpenDanmakuComposer {
                                ToolbarItem(placement: .bottomBar) {
                                    VideoDetailToolbarDanmakuAction(onOpenDanmaku: onOpenDanmakuComposer)
                                }.sharedBackgroundVisibility(.automatic)
                            }
                        } else {
                            let firstTab = orderedTabs[0]
                            let secondTab = orderedTabs[1]
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailVerticalToolbarTabButton(tab: firstTab, isSelected: selection == firstTab) {
                                    selection = firstTab
                                }
                            }
                            ToolbarItem(placement: .bottomBar) {
                                VideoDetailVerticalToolbarTabButton(tab: secondTab, isSelected: selection == secondTab) {
                                    selection = secondTab
                                }
                            }
                            if showsDanmakuAction, let onOpenDanmakuComposer {
                                ToolbarSpacer(.fixed, placement: .bottomBar)
                                ToolbarItem(placement: .bottomBar) {
                                    VideoDetailToolbarDanmakuAction(onOpenDanmaku: onOpenDanmakuComposer)
                                }.sharedBackgroundVisibility(.automatic)
                            }
                        }
                    } else if showsDanmakuAction, let onOpenDanmakuComposer {
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                        ToolbarItem(placement: .bottomBar) {
                            VideoDetailToolbarSegmentedPickerView(selection: $selection, tabs: orderedTabs).frame(
                                width: VideoDetailToolbarSegmentedPickerView.toolbarWidth)
                        }.sharedBackgroundVisibility(.hidden)
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                        ToolbarItem(placement: .bottomBar) {
                            VideoDetailToolbarDanmakuAction(onOpenDanmaku: onOpenDanmakuComposer)
                        }.sharedBackgroundVisibility(.automatic)
                    } else {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Spacer(minLength: 0)
                            VideoDetailToolbarSegmentedPickerView(selection: $selection, tabs: orderedTabs).frame(
                                width: VideoDetailToolbarSegmentedPickerView.toolbarWidth)
                            Spacer(minLength: 0)
                        }.sharedBackgroundVisibility(.hidden)
                    }
                }
            }.toolbarBackground(
                preservesExternalBottomBar || showsSplitToolbarBack ? .hidden : .automatic, for: .bottomBar
            ).toolbarVisibility(
                preservesExternalBottomBar
                    ? .visible
                    : ((effectiveBottomBarHidden && !showsSplitToolbarBack) ? .hidden : .automatic),
                for: .bottomBar)
        } else {
            content
        }
    }
}

nonisolated enum VideoDetailCollapsedHeaderFormatter {
    static func progressSubtitle(currentTime: TimeInterval, duration: TimeInterval?) -> String? {
        guard let duration, duration.isFinite, duration > 0, currentTime.isFinite, currentTime >= 0.5 else {
            return nil
        }
        let clampedCurrent = Int(min(max(currentTime, 0), duration).rounded())
        let total = max(1, Int(duration.rounded()))
        return "已看至 \(PlayerProgressAccessibilityFormatter.formatTimestamp(clampedCurrent)) / \(PlayerProgressAccessibilityFormatter.formatTimestamp(total))"
    }
}

private struct VideoDetailCollapsedToolbarTitleView: View {
    let store: VideoDetailDescriptionRenderStore?
    let fallbackTitle: String
    var playbackClock: PlayerPlaybackClock? = nil
    var onExpand: (() -> Void)? = nil
    var body: some View {
        if let store {
            Observed(store: store, fallbackTitle: fallbackTitle, playbackClock: playbackClock, onExpand: onExpand)
        } else {
            TitleContent(titleText: fallbackTitle, playbackClock: playbackClock, onExpand: onExpand)
        }
    }
    private struct Observed: View {
        @ObservedObject var store: VideoDetailDescriptionRenderStore
        let fallbackTitle: String
        let playbackClock: PlayerPlaybackClock?
        let onExpand: (() -> Void)?
        var body: some View {
            let resolved = store.titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            TitleContent(
                titleText: resolved.isEmpty ? fallbackTitle : resolved,
                playbackClock: playbackClock,
                onExpand: onExpand)
        }
    }
    private struct ClockSubtitle: View {
        @ObservedObject var clock: PlayerPlaybackClock
        var body: some View {
            if let subtitle = VideoDetailCollapsedHeaderFormatter.progressSubtitle(
                currentTime: clock.displayCurrentTime, duration: clock.duration)
            {
                Text(subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
    private struct TitleContent: View {
        let titleText: String
        let playbackClock: PlayerPlaybackClock?
        let onExpand: (() -> Void)?
        private var resolvedTitle: String {
            let trimmed = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "视频详情" : trimmed
        }
        private var labelStack: some View {
            VStack(spacing: 1) {
                Text(resolvedTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let playbackClock {
                    ClockSubtitle(clock: playbackClock)
                }
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        var body: some View {
            if let onExpand {
                Button {
                    Haptics.light()
                    onExpand()
                } label: {
                    labelStack
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("video.detail.collapsedBar.title")
                .accessibilityHint("轻点展开视频画面")
            } else {
                labelStack
                    .accessibilityIdentifier("video.detail.collapsedBar.title")
            }
        }
    }
}

extension EnvironmentValues { @Entry var videoDetailHasOuterBottomBar = false }
