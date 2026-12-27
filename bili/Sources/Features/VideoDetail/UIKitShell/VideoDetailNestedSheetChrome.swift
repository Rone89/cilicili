import SwiftUI
import UIKit

@MainActor final class VideoDetailNestedSheetChrome: NSObject, UIScrollViewDelegate {
    let outerScrollView = VideoDetailSheetOuterScrollView(frame: .zero)
    let sheetView = UIView()
    private weak var containerView: UIView?
    private weak var slideView: UIView?
    private weak var innerScrollView: UIScrollView?
    weak var driver: VideoDetailContentSheetDriver?
    private let topEdgeBinding = VideoDetailTopEdgeEffectBinding()
    private let bottomEdgeBinding = VideoDetailBottomEdgeEffectBinding()
    private(set) var configuration = VideoDetailContentSheetConfiguration()
    private var currentOuterOffset: CGFloat = 0
    private var lastBoundsSize: CGSize = .zero
    private var lastAppliedSheetFrame: CGRect = .zero
    private var isActiveTab = true
    private var bottomEdgeBlurEnabled = false
    private var isSheetHeightPinnedToMaxTravel = false
    private var needsDeferredInactiveSync = false
    private var lastTopEdgeEnabled = false
    private var lastTopEdgeActiveTab = false
    private var lastBottomEdgeEnabled = false
    private var lastBottomEdgeActiveTab = false
    private weak var cachedTopEdgeContainer: UIView?
    private weak var cachedToolbar: UIToolbar?
    private var pageColorScheme: ColorScheme?
    private var isSyncingOuter = false
    private var isSyncingInner = false
    private var outerPinnedAtTopForInnerScroll = false
    private var lockedInnerVirtualOffsetY: CGFloat?
    var isSyncingInnerScroll: Bool { isSyncingInner }
    var boundTopEdgeContainerViewForTesting: UIView? { topEdgeBinding.boundContainerView }
    func setPageColorScheme(_ colorScheme: ColorScheme?) {
        let changed = pageColorScheme != colorScheme
        pageColorScheme = colorScheme
        let style: UIUserInterfaceStyle =
            colorScheme.map { $0 == .dark ? .dark : .light } ?? .unspecified
        if outerScrollView.overrideUserInterfaceStyle != style {
            outerScrollView.overrideUserInterfaceStyle = style
        }
        if sheetView.overrideUserInterfaceStyle != style {
            sheetView.overrideUserInterfaceStyle = style
        }
        guard changed else { return }
        refreshTopEdgeEffectBinding(force: false)
        refreshBottomEdgeEffectBinding(force: true)
    }
    func install(in container: UIView, wrapping slideView: UIView, innerScrollView: UIScrollView) {
        self.containerView = container
        self.slideView = slideView
        self.innerScrollView = innerScrollView
        innerScrollView.topEdgeEffect.isHidden = true
        innerScrollView.bottomEdgeEffect.isHidden = true
        outerScrollView.delegate = self
        outerScrollView.sheetView = sheetView
        outerScrollView.innerScrollView = innerScrollView
        outerScrollView.isSheetInteractive = { [weak slideView] in
            guard let slideView else { return false }
            return !slideView.isHidden && slideView.isUserInteractionEnabled
        }
        outerScrollView.allowsSimultaneousNestedScroll = { [weak self] in
            guard let self else { return false }
            return self.configuration.maxTravel > 0.5
        }
        outerScrollView.onDidMoveToWindowOrLayout = { [weak self] in
            self?.refreshBottomEdgeEffectBinding(force: false)
            self?.refreshTopEdgeEffectBinding(force: false)
        }
        container.addSubview(outerScrollView)
        sheetView.backgroundColor = .clear
        sheetView.isOpaque = false
        sheetView.clipsToBounds = true
        outerScrollView.addSubview(sheetView)
        slideView.translatesAutoresizingMaskIntoConstraints = true
        sheetView.addSubview(slideView)
    }
    func setActiveTab(_ isActive: Bool) {
        let changed = isActiveTab != isActive
        isActiveTab = isActive
        if outerScrollView.accessibilityElementsHidden != !isActive {
            outerScrollView.accessibilityElementsHidden = !isActive
        }
        if !isActive { resetGestureTracking() } else { flushDeferredInactiveSyncIfNeeded() }
        if changed {
            refreshTopEdgeEffectBinding(force: true)
            refreshBottomEdgeEffectBinding(force: true)
        }
    }
    func configureBottomEdgeEffect(enabled: Bool, isActiveContent: Bool) {
        let stateChanged = bottomEdgeBlurEnabled != enabled || isActiveTab != isActiveContent
        bottomEdgeBlurEnabled = enabled
        if isActiveTab != isActiveContent { setActiveTab(isActiveContent) }
        if stateChanged || (enabled && isActiveContent && !bottomEdgeBinding.isBoundToVisibleContainer) {
            refreshBottomEdgeEffectBinding(force: stateChanged)
        }
    }
    func refreshBottomEdgeEffectBinding(force: Bool = false) {
        let shouldEnable = bottomEdgeBlurEnabled
        guard outerScrollView.window != nil else {
            // A pushed page can reuse this toolbar. Drop the interaction as well as the appearance override,
            // and resolve the current navigation controller again when we return.
            bottomEdgeBinding.detach()
            cachedToolbar = nil
            lastBottomEdgeEnabled = false
            lastBottomEdgeActiveTab = isActiveTab
            return
        }
        let needsActiveRebind = shouldEnable && isActiveTab && !bottomEdgeBinding.isBoundToVisibleContainer
        let needsInactiveStyleRestore =
            shouldEnable && !isActiveTab
            && (outerScrollView.bottomEdgeEffect.style != .soft || outerScrollView.bottomEdgeEffect.isHidden)
        guard
            force || shouldEnable != lastBottomEdgeEnabled || isActiveTab != lastBottomEdgeActiveTab
                || needsActiveRebind || needsInactiveStyleRestore
        else { return }
        lastBottomEdgeEnabled = shouldEnable
        lastBottomEdgeActiveTab = isActiveTab
        guard shouldEnable else {
            bottomEdgeBinding.detach()
            cachedToolbar = nil
            return
        }
        let toolbar: UIToolbar?
        if !force, let cached = cachedToolbar, cached.window != nil, !cached.isHidden {
            toolbar = cached
        } else {
            let resolved = VideoDetailBottomEdgeEffectBinding.toolbarTarget(from: outerScrollView)?.toolbar
            cachedToolbar = resolved
            toolbar = resolved
        }
        bottomEdgeBinding.update(
            scrollView: outerScrollView, container: toolbar, enabled: toolbar != nil, isActiveContent: isActiveTab)
    }
    func setSheetHeightPinnedToMaxTravel(_ pinned: Bool) {
        let effectivePinned = pinned && configuration.maxTravel > 0.5
        guard isSheetHeightPinnedToMaxTravel != effectivePinned else { return }
        isSheetHeightPinnedToMaxTravel = effectivePinned
        guard isActiveTab else {
            needsDeferredInactiveSync = true
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateSheetGeometry(forOuterOffset: currentOuterOffset)
        CATransaction.commit()
    }
    func flushDeferredInactiveSyncIfNeeded() {
        guard needsDeferredInactiveSync else { return }
        needsDeferredInactiveSync = false
        syncInnerTopInset(configuration.pausedTopBarContentInset)
        applyLayout(outerOffset: currentOuterOffset, forceContentOffsetSync: true)
        refreshTopEdgeEffectBinding(force: false)
    }
    func attach(to driver: VideoDetailContentSheetDriver?) {
        if self.driver !== driver {
            self.driver?.unregister(chrome: self)
            self.driver = driver
            driver?.register(chrome: self)
        }
    }
    func detach() {
        topEdgeBinding.detach()
        bottomEdgeBinding.detach()
        cachedTopEdgeContainer = nil
        cachedToolbar = nil
        lastTopEdgeEnabled = false
        lastTopEdgeActiveTab = false
        lastBottomEdgeEnabled = false
        lastBottomEdgeActiveTab = false
        outerScrollView.onDidMoveToWindowOrLayout = nil
        driver?.unregister(chrome: self)
        driver = nil
        outerScrollView.delegate = nil
    }
    func layoutDidChange(bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if outerScrollView.frame != bounds { outerScrollView.frame = bounds }
        if bounds.size != lastBoundsSize {
            lastBoundsSize = bounds.size
            applyLayout(outerOffset: currentOuterOffset, forceContentOffsetSync: true)
            refreshTopEdgeEffectBinding(force: false)
        }
    }
    func apply(configuration next: VideoDetailContentSheetConfiguration, outerOffset: CGFloat) {
        let clamped = min(max(outerOffset, 0), next.maxTravel)
        configuration = next
        currentOuterOffset = clamped
        if next.maxTravel <= 0.5 { isSheetHeightPinnedToMaxTravel = false }
        resetGestureTracking()
        if !isActiveTab, lastBoundsSize != .zero {
            needsDeferredInactiveSync = true
            return
        }
        needsDeferredInactiveSync = false
        syncInnerTopInset(next.pausedTopBarContentInset)
        applyLayout(outerOffset: clamped, forceContentOffsetSync: true)
        refreshTopEdgeEffectBinding(force: false)
    }
    func syncExternalOuterOffset(_ offset: CGFloat, deferInactiveLayout: Bool = false) {
        let clamped = min(max(offset, 0), configuration.maxTravel)
        currentOuterOffset = clamped
        if deferInactiveLayout, !isActiveTab {
            needsDeferredInactiveSync = true
            return
        }
        needsDeferredInactiveSync = false
        applyLayout(outerOffset: clamped, forceContentOffsetSync: true)
        refreshTopEdgeEffectBinding(force: false)
    }
    func animateOuterOffsetStep(_ targetOffset: CGFloat) {
        let clamped = min(max(targetOffset, 0), configuration.maxTravel)
        currentOuterOffset = clamped
        if !isActiveTab {
            needsDeferredInactiveSync = true
            return
        }
        isSyncingOuter = true
        outerScrollView.contentOffset = CGPoint(x: 0, y: clamped)
        isSyncingOuter = false
        if !isSheetHeightPinnedToMaxTravel { updateSheetGeometry(forOuterOffset: clamped) }
    }
    func refreshTopEdgeEffectBinding(force: Bool = false) {
        let ratio = configuration.collapsedHeaderRatio(forOuterOffset: currentOuterOffset)
        let shouldEnable =
            !outerScrollView.hasLeftWindow && configuration.isCompactStacked && configuration.isPausedCoverMode
            && (lastTopEdgeEnabled ? ratio >= 0.85 : ratio >= 0.98)
        if outerScrollView.backgroundColor != .clear { outerScrollView.backgroundColor = .clear }
        let preferredContainer: UIView?
        if shouldEnable, isActiveTab {
            if let customBar = driver?.topEdgeContainerView, !customBar.isHidden {
                preferredContainer = customBar
            } else if !force, let cached = cachedTopEdgeContainer, cached.window != nil, !cached.isHidden {
                preferredContainer = cached
            } else {
                preferredContainer = VideoDetailTopEdgeEffectBinding.navigationBarTarget(from: outerScrollView)
            }
        } else {
            preferredContainer = nil
        }
        let containerChanged =
            shouldEnable && isActiveTab && topEdgeBinding.boundContainerView !== preferredContainer
        guard force || shouldEnable != lastTopEdgeEnabled || isActiveTab != lastTopEdgeActiveTab || containerChanged
        else { return }
        lastTopEdgeEnabled = shouldEnable
        lastTopEdgeActiveTab = isActiveTab
        cachedTopEdgeContainer = preferredContainer
        topEdgeBinding.update(
            scrollView: outerScrollView, container: preferredContainer, enabled: shouldEnable,
            isActiveContent: isActiveTab)
    }
    var isOuterPinnedAtTopForInnerScrollForTesting: Bool { outerPinnedAtTopForInnerScroll }
    @discardableResult func coordinateInnerDidScroll(_ scrollView: UIScrollView) -> Bool {
        guard !isSyncingInner else { return true }
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return false }
        if driver?.isAnimating == true {
            let target = lockedInnerVirtualOffsetY ?? max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
            lockedInnerVirtualOffsetY = target
            let innerVirtualY = scrollView.contentOffset.y + scrollView.contentInset.top
            if abs(innerVirtualY - target) > 0.01 { pinInner(scrollView, toVirtualY: target) }
            return true
        }
        let outerO = outerScrollView.contentOffset.y
        let innerVirtualY = scrollView.contentOffset.y + scrollView.contentInset.top
        if outerPinnedAtTopForInnerScroll {
            if innerVirtualY < -0.01, scrollView.isDragging || outerScrollView.isDragging {
                pinInner(scrollView, toVirtualY: 0)
                outerPinnedAtTopForInnerScroll = false
                lockedInnerVirtualOffsetY = 0
                return true
            }
            return false
        }
        let isUserInteraction =
            scrollView.isTracking || scrollView.isDecelerating || outerScrollView.isTracking
            || outerScrollView.isDecelerating
        guard isUserInteraction else { return false }
        if outerO <= 0.5 {
            if let locked = lockedInnerVirtualOffsetY {
                if innerVirtualY < locked {
                    lockedInnerVirtualOffsetY = max(0, innerVirtualY)
                    return false
                }
                if innerVirtualY > locked + 0.01 {
                    pinInner(scrollView, toVirtualY: locked)
                    return true
                }
            }
            return false
        }
        if outerO < maxTravel - 0.5 {
            let target = lockedInnerVirtualOffsetY ?? max(0, innerVirtualY)
            lockedInnerVirtualOffsetY = target
            if abs(innerVirtualY - target) > 0.01 { pinInner(scrollView, toVirtualY: target) }
            return true
        }
        outerPinnedAtTopForInnerScroll = true
        lockedInnerVirtualOffsetY = nil
        return false
    }
    private func beginScrollTracking(outerOffsetY: CGFloat, innerScrollView: UIScrollView?) {
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else {
            resetGestureTracking()
            return
        }
        setSheetHeightPinnedToMaxTravel(true)
        let innerVirtualY = max(0, (innerScrollView?.contentOffset.y ?? 0) + (innerScrollView?.contentInset.top ?? 0))
        if outerOffsetY >= maxTravel - 0.5, innerVirtualY > 0.5 {
            outerPinnedAtTopForInnerScroll = true
            lockedInnerVirtualOffsetY = nil
        } else {
            outerPinnedAtTopForInnerScroll = false
            lockedInnerVirtualOffsetY = innerVirtualY
        }
    }
    func handleInnerWillBeginDragging(_ scrollView: UIScrollView) {
        driver?.cancelActiveAnimation()
        beginScrollTracking(outerOffsetY: outerScrollView.contentOffset.y, innerScrollView: scrollView)
    }
    func handleInnerDidEndScroll() {
        guard !outerScrollView.isDragging, !outerScrollView.isDecelerating, driver?.isAnimating != true else { return }
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        refreshTopEdgeEffectBinding(force: false)
        driver?.setScrollInteracting(false)
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        driver?.cancelActiveAnimation()
        driver?.setScrollInteracting(true)
        beginScrollTracking(outerOffsetY: scrollView.contentOffset.y, innerScrollView: innerScrollView)
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isSyncingOuter else { return }
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else {
            if abs(scrollView.contentOffset.y) > 0.01 {
                isSyncingOuter = true
                scrollView.contentOffset.y = 0
                isSyncingOuter = false
            }
            return
        }
        if outerPinnedAtTopForInnerScroll {
            if abs(scrollView.contentOffset.y - maxTravel) > 0.01 {
                isSyncingOuter = true
                scrollView.contentOffset.y = maxTravel
                isSyncingOuter = false
            }
            return
        }
        let clampedO = min(max(scrollView.contentOffset.y, 0), maxTravel)
        currentOuterOffset = clampedO
        if clampedO >= maxTravel - 0.5 {
            // Seamless single-gesture UP handoff: release inner scroll immediately with zero finger lift!
            outerPinnedAtTopForInnerScroll = true
            lockedInnerVirtualOffsetY = nil
            if abs(scrollView.contentOffset.y - maxTravel) > 0.01 {
                isSyncingOuter = true
                scrollView.contentOffset.y = maxTravel
                isSyncingOuter = false
            }
            currentOuterOffset = maxTravel
        } else if clampedO > 0.5, clampedO < maxTravel - 0.5, let innerScrollView,
            let locked = lockedInnerVirtualOffsetY
        {
            let innerVirtualY = innerScrollView.contentOffset.y + innerScrollView.contentInset.top
            if abs(innerVirtualY - locked) > 0.01 { pinInner(innerScrollView, toVirtualY: locked) }
        }
        if !isSheetHeightPinnedToMaxTravel { updateSheetGeometry(forOuterOffset: currentOuterOffset) }
        driver?.outerDidScroll(from: self, offset: currentOuterOffset)
        refreshTopEdgeEffectBinding(force: false)
    }
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return }
        if outerPinnedAtTopForInnerScroll {
            targetContentOffset.pointee.y = maxTravel
            return
        }
        let currentO = min(max(scrollView.contentOffset.y, 0), maxTravel)
        if currentO <= 0.5, velocity.y <= 0 {
            targetContentOffset.pointee.y = 0
            return
        }
        if currentO >= maxTravel - 0.5, velocity.y >= 0 {
            targetContentOffset.pointee.y = maxTravel
            return
        }
        let target = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: currentO, velocityY: velocity.y, maxTravel: maxTravel,
            isPausedCoverMode: configuration.isPausedCoverMode)
        if VideoDetailContentSheetPolicy.usesNativeDecelerationForMidTravelFlick(
            currentOffset: currentO, targetOffset: target, velocityY: velocity.y)
        {
            targetContentOffset.pointee.y = target
        } else {
            // Take over with a velocity-inherited spring instead of sluggish or impossible UIScrollView deceleration.
            targetContentOffset.pointee.y = currentO
            let velocityPtsPerSec = velocity.y * 1000
            DispatchQueue.main.async { [weak self] in
                guard let self, self.driver?.isAnimating != true else { return }
                let latestO = min(max(self.outerScrollView.contentOffset.y, 0), self.configuration.maxTravel)
                guard abs(latestO - target) > 0.5 else {
                    self.finishOuterScrollInteraction()
                    return
                }
                self.driver?.animate(to: target, duration: 0.28, initialVelocity: velocityPtsPerSec)
            }
        }
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        if driver?.isAnimating == true { return }
        let maxTravel = configuration.maxTravel
        let currentO = min(max(scrollView.contentOffset.y, 0), maxTravel)
        if configuration.isPausedCoverMode, maxTravel > 0.5, currentO > 0.5, currentO < maxTravel - 0.5 {
            let target = VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: currentO, velocityY: 0, maxTravel: maxTravel, isPausedCoverMode: true)
            driver?.animate(to: target, duration: 0.28, initialVelocity: 0)
            return
        }
        finishOuterScrollInteraction()
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if driver?.isAnimating == true { return }
        let maxTravel = configuration.maxTravel
        let currentO = min(max(scrollView.contentOffset.y, 0), maxTravel)
        if configuration.isPausedCoverMode, maxTravel > 0.5, currentO > 0.5, currentO < maxTravel - 0.5 {
            let target = VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: currentO, velocityY: 0, maxTravel: maxTravel, isPausedCoverMode: true)
            driver?.animate(to: target, duration: 0.28, initialVelocity: 0)
            return
        }
        finishOuterScrollInteraction()
    }
    private func finishOuterScrollInteraction() {
        if let innerScrollView, innerScrollView.isDragging || innerScrollView.isDecelerating {
            driver?.setScrollInteracting(false)
            return
        }
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        refreshTopEdgeEffectBinding(force: false)
        driver?.setScrollInteracting(false)
    }
    private func resetGestureTracking() {
        outerPinnedAtTopForInnerScroll = false
        lockedInnerVirtualOffsetY = nil
    }
    private func syncInnerTopInset(_ targetTopInset: CGFloat) {
        guard let innerScrollView else { return }
        let currentTopInset = innerScrollView.contentInset.top
        guard abs(currentTopInset - targetTopInset) > 0.25 else { return }
        let preservedVirtualY = max(0, innerScrollView.contentOffset.y + currentTopInset)
        isSyncingInner = true
        UIView.performWithoutAnimation {
            innerScrollView.contentInset.top = targetTopInset
            innerScrollView.verticalScrollIndicatorInsets.top = targetTopInset
            innerScrollView.contentOffset.y = preservedVirtualY - targetTopInset
        }
        isSyncingInner = false
    }
    private func pinInner(_ scrollView: UIScrollView, toVirtualY virtualY: CGFloat) {
        isSyncingInner = true
        scrollView.contentOffset.y = virtualY - scrollView.contentInset.top
        isSyncingInner = false
    }
    private func applyLayout(outerOffset: CGFloat, forceContentOffsetSync: Bool) {
        guard let containerView else { return }
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        if outerScrollView.frame != bounds { outerScrollView.frame = bounds }
        let targetContentSize = CGSize(width: bounds.width, height: bounds.height + configuration.maxTravel)
        let shouldEnableOuterScroll = configuration.maxTravel > 0.5
        if outerScrollView.isScrollEnabled != shouldEnableOuterScroll {
            outerScrollView.isScrollEnabled = shouldEnableOuterScroll
        }
        if abs(outerScrollView.contentSize.width - targetContentSize.width) > 0.5
            || abs(outerScrollView.contentSize.height - targetContentSize.height) > 0.5
        {
            isSyncingOuter = true
            outerScrollView.contentSize = targetContentSize
            isSyncingOuter = false
        }
        if forceContentOffsetSync, abs(outerScrollView.contentOffset.y - outerOffset) > 0.01 {
            isSyncingOuter = true
            outerScrollView.contentOffset = CGPoint(x: 0, y: outerOffset)
            isSyncingOuter = false
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateSheetGeometry(forOuterOffset: outerOffset)
        CATransaction.commit()
    }
    private func updateSheetGeometry(forOuterOffset outerOffset: CGFloat) {
        let bounds = outerScrollView.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let topBarInset = configuration.pausedTopBarContentInset
        let restingOriginY = configuration.topSafeArea + configuration.restingTopY
        let sheetMinY = max(restingOriginY - topBarInset, 0)
        let effectiveOffset: CGFloat =
            configuration.isCompactStacked && configuration.maxTravel > 0.5
            ? configuration.maxTravel : (isSheetHeightPinnedToMaxTravel ? configuration.maxTravel : outerOffset)
        let sheetHeight = max(bounds.height - sheetMinY + effectiveOffset, 0)
        let targetSheetFrame = CGRect(x: 0, y: sheetMinY, width: bounds.width, height: sheetHeight)
        if abs(outerScrollView.interactiveTopInset - topBarInset) > 0.01 {
            outerScrollView.interactiveTopInset = topBarInset
        }
        guard targetSheetFrame != lastAppliedSheetFrame else { return }
        lastAppliedSheetFrame = targetSheetFrame
        sheetView.frame = targetSheetFrame
        if let slideView {
            slideView.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: sheetHeight)
            slideView.center = CGPoint(x: bounds.width / 2, y: sheetHeight / 2)
        }
    }
}

