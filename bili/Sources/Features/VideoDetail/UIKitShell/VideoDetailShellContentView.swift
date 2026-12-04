import Combine
import SwiftUI
import UIKit

@MainActor protocol VideoDetailPausedHeaderSyncing: AnyObject {
    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration)
    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration)
}

@MainActor final class VideoDetailContentSheetDriver {
    private final class WeakHeaderObserver {
        weak var value: (any VideoDetailPausedHeaderSyncing)?
        init(_ value: any VideoDetailPausedHeaderSyncing) { self.value = value }
    }
    private(set) var configuration = VideoDetailContentSheetConfiguration()
    private(set) var outerOffset: CGFloat = 0
    private(set) var hasConfiguredLayout = false
    private(set) var isAnimating = false
    private(set) var isScrollInteracting = false
    var isActivelyTransitioning: Bool { isScrollInteracting || isAnimating }
    private var chromes: [ObjectIdentifier: VideoDetailNestedSheetChrome] = [:]
    private var headerObservers: [ObjectIdentifier: WeakHeaderObserver] = [:]
    private var activeAnimator: UIViewPropertyAnimator?
    private var activeAnimationCompletion: (() -> Void)?
    private var pendingPostAnimationConfiguration: (config: VideoDetailContentSheetConfiguration, offset: CGFloat)?
    private var headerDragStartOffset: CGFloat = 0
    var onOuterOffsetChange: ((CGFloat, VideoDetailContentSheetConfiguration) -> Void)?
    var onInteractionSettled: ((CGFloat, VideoDetailContentSheetConfiguration) -> Void)?
    func setScrollInteracting(_ interacting: Bool) {
        guard isScrollInteracting != interacting else { return }
        isScrollInteracting = interacting
        if !interacting, !isAnimating {
            notifyHeaderObservers(outerOffset: outerOffset, configuration: configuration, animatedStep: false)
            onInteractionSettled?(outerOffset, configuration)
        }
    }
    var sheetTopY: CGFloat { configuration.sheetTopY(forOuterOffset: outerOffset) }
    var coverOffset: CGFloat { configuration.coverOffset(forOuterOffset: outerOffset) }
    func register(chrome: VideoDetailNestedSheetChrome) {
        chromes[ObjectIdentifier(chrome)] = chrome
        chrome.apply(configuration: configuration, outerOffset: outerOffset)
    }
    func unregister(chrome: VideoDetailNestedSheetChrome) { chromes.removeValue(forKey: ObjectIdentifier(chrome)) }
    func registerHeaderObserver(_ observer: any VideoDetailPausedHeaderSyncing) {
        headerObservers[ObjectIdentifier(observer)] = WeakHeaderObserver(observer)
        observer.applyPausedHeaderState(outerOffset: outerOffset, configuration: configuration)
    }
    func unregisterHeaderObserver(_ observer: any VideoDetailPausedHeaderSyncing) {
        headerObservers.removeValue(forKey: ObjectIdentifier(observer))
    }
    func refreshTopEdgeBindings(force: Bool = false) {
        for chrome in chromes.values { chrome.refreshTopEdgeEffectBinding(force: force) }
    }
    func refreshBottomEdgeBindings(force: Bool = false) {
        for chrome in chromes.values { chrome.refreshBottomEdgeEffectBinding(force: force) }
    }
    func flushPendingInactiveChromes() { for chrome in chromes.values { chrome.flushDeferredInactiveSyncIfNeeded() } }
    func configureInitialLayoutIfNeeded(_ next: VideoDetailContentSheetConfiguration) {
        guard !hasConfiguredLayout else { return }
        hasConfiguredLayout = true
        configuration = next
        outerOffset = 0
        for chrome in chromes.values { chrome.apply(configuration: next, outerOffset: 0) }
        notifyHeaderObservers(outerOffset: 0, configuration: next, animatedStep: false)
    }
    func updateConfiguration(_ next: VideoDetailContentSheetConfiguration, targetOuterOffset: CGFloat? = nil) {
        hasConfiguredLayout = true
        let resolvedOffset = min(max(targetOuterOffset ?? outerOffset, 0), next.maxTravel)
        let configChanged = next != configuration
        let offsetChanged = abs(resolvedOffset - outerOffset) > 0.01
        guard configChanged || offsetChanged else { return }
        configuration = next
        outerOffset = resolvedOffset
        for chrome in chromes.values { chrome.apply(configuration: next, outerOffset: resolvedOffset) }
        notifyHeaderObservers(outerOffset: resolvedOffset, configuration: next, animatedStep: false)
        onOuterOffsetChange?(resolvedOffset, next)
    }
    func outerDidScroll(from source: VideoDetailNestedSheetChrome, offset: CGFloat) {
        let clamped = min(max(offset, 0), configuration.maxTravel)
        let sourceID = ObjectIdentifier(source)
        outerOffset = clamped
        for (id, chrome) in chromes where id != sourceID {
            chrome.syncExternalOuterOffset(clamped, deferInactiveLayout: true)
        }
        notifyHeaderObservers(outerOffset: clamped, configuration: configuration, animatedStep: false)
        onOuterOffsetChange?(clamped, configuration)
    }
    func beginHeaderDrag() {
        cancelActiveAnimation()
        setScrollInteracting(true)
        headerDragStartOffset = outerOffset
        for chrome in chromes.values { chrome.setSheetHeightPinnedToMaxTravel(true) }
    }
    func updateHeaderDrag(translationY: CGFloat) {
        guard configuration.isPausedCoverMode, configuration.maxTravel > 0.5 else { return }
        let clamped = min(max(headerDragStartOffset - translationY, 0), configuration.maxTravel)
        guard abs(clamped - outerOffset) > 0.01 else { return }
        outerOffset = clamped
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for chrome in chromes.values { chrome.syncExternalOuterOffset(clamped, deferInactiveLayout: true) }
        notifyHeaderObservers(outerOffset: clamped, configuration: configuration, animatedStep: false)
        CATransaction.commit()
        onOuterOffsetChange?(clamped, configuration)
    }
    func endHeaderDrag(translationY: CGFloat, velocityY: CGFloat) {
        guard configuration.isPausedCoverMode, configuration.maxTravel > 0.5 else {
            for chrome in chromes.values { chrome.setSheetHeightPinnedToMaxTravel(false) }
            flushPendingInactiveChromes()
            setScrollInteracting(false)
            return
        }
        let current = min(max(headerDragStartOffset - translationY, 0), configuration.maxTravel)
        outerOffset = current
        let target = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: current, velocityY: -velocityY / 1000, maxTravel: configuration.maxTravel,
            isPausedCoverMode: true)
        animate(to: target, duration: 0.24)
    }
    func enqueuePostAnimationConfiguration(
        _ nextConfiguration: VideoDetailContentSheetConfiguration, targetOuterOffset: CGFloat
    ) -> Bool {
        guard isAnimating else { return false }
        pendingPostAnimationConfiguration = (nextConfiguration, targetOuterOffset)
        return true
    }
    func cancelActiveAnimation() {
        guard let animator = activeAnimator else { return }
        let completion = activeAnimationCompletion
        activeAnimator = nil
        activeAnimationCompletion = nil
        isAnimating = false
        animator.stopAnimation(true)
        completion?()
    }
    func animate(
        to targetOffset: CGFloat, nextConfiguration: VideoDetailContentSheetConfiguration? = nil,
        nextConfigurationOffset: CGFloat? = nil, duration: TimeInterval = 0.24, onCompletion: (() -> Void)? = nil
    ) {
        cancelActiveAnimation()
        let clampedTarget = min(max(targetOffset, 0), configuration.maxTravel)
        guard !chromes.isEmpty, abs(clampedTarget - outerOffset) > 0.5 else {
            if let nextConfiguration {
                updateConfiguration(nextConfiguration, targetOuterOffset: nextConfigurationOffset ?? clampedTarget)
            } else {
                outerOffset = clampedTarget
                for chrome in chromes.values {
                    chrome.setSheetHeightPinnedToMaxTravel(false)
                    chrome.syncExternalOuterOffset(clampedTarget)
                }
                notifyHeaderObservers(outerOffset: clampedTarget, configuration: configuration, animatedStep: false)
                onOuterOffsetChange?(clampedTarget, configuration)
            }
            onCompletion?()
            return
        }
        isAnimating = true
        if configuration.isPausedCoverMode,
            !configuration.usesCollapsedToolbar(forOuterOffset: clampedTarget, currentlyVisible: true)
        {
            onOuterOffsetChange?(clampedTarget, configuration)
        }
        for chrome in chromes.values { chrome.setSheetHeightPinnedToMaxTravel(true) }
        pendingPostAnimationConfiguration = nextConfiguration.map { ($0, nextConfigurationOffset ?? clampedTarget) }
        let finish: () -> Void = { [weak self] in
            guard let self else {
                onCompletion?()
                return
            }
            let pendingConfig = self.pendingPostAnimationConfiguration
            self.pendingPostAnimationConfiguration = nil
            self.isAnimating = false
            self.isScrollInteracting = false
            self.outerOffset = clampedTarget
            if let pendingConfig {
                self.configuration = pendingConfig.config
                let finalOffset = min(max(pendingConfig.offset, 0), pendingConfig.config.maxTravel)
                self.outerOffset = finalOffset
                for chrome in self.chromes.values {
                    chrome.setSheetHeightPinnedToMaxTravel(false)
                    chrome.apply(configuration: pendingConfig.config, outerOffset: finalOffset)
                }
                self.notifyHeaderObservers(
                    outerOffset: finalOffset, configuration: pendingConfig.config, animatedStep: false)
                self.onOuterOffsetChange?(finalOffset, pendingConfig.config)
            } else {
                for chrome in self.chromes.values {
                    chrome.setSheetHeightPinnedToMaxTravel(false)
                    chrome.syncExternalOuterOffset(clampedTarget)
                }
                self.notifyHeaderObservers(
                    outerOffset: clampedTarget, configuration: self.configuration, animatedStep: false)
                self.onOuterOffsetChange?(clampedTarget, self.configuration)
            }
            self.onInteractionSettled?(self.outerOffset, self.configuration)
            onCompletion?()
        }
        activeAnimationCompletion = finish
        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.92) { [weak self] in
            guard let self else { return }
            self.outerOffset = clampedTarget
            for chrome in self.chromes.values { chrome.animateOuterOffsetStep(clampedTarget) }
            self.notifyHeaderObservers(
                outerOffset: clampedTarget, configuration: self.configuration, animatedStep: true)
        }
        animator.addCompletion { [weak self] position in
            guard let self else { return }
            self.activeAnimator = nil
            self.activeAnimationCompletion = nil
            guard position == .end else { return }
            finish()
        }
        activeAnimator = animator
        animator.startAnimation()
    }
    private func notifyHeaderObservers(
        outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration, animatedStep: Bool
    ) {
        var staleIDs: [ObjectIdentifier] = []
        for (id, box) in headerObservers {
            guard let observer = box.value else {
                staleIDs.append(id)
                continue
            }
            if animatedStep {
                observer.animatePausedHeaderStep(outerOffset: outerOffset, configuration: configuration)
            } else {
                observer.applyPausedHeaderState(outerOffset: outerOffset, configuration: configuration)
            }
        }
        for id in staleIDs { headerObservers.removeValue(forKey: id) }
    }
}

@MainActor final class VideoDetailSheetOuterScrollView: UIScrollView, UIGestureRecognizerDelegate {
    weak var sheetView: UIView?
    weak var innerScrollView: UIScrollView?
    var interactiveTopInset: CGFloat = 0
    var isSheetInteractive: (() -> Bool)?
    var shouldClaimVerticalPan: ((CGFloat) -> Bool)?
    var onDidMoveToWindowOrLayout: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        bounces = false
        alwaysBounceVertical = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        topEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
        panGestureRecognizer.delegate = self
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private var lastLayoutBoundsSize: CGSize = .zero
    override func didMoveToWindow() {
        super.didMoveToWindow()
        onDidMoveToWindowOrLayout?()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastLayoutBoundsSize else { return }
        lastLayoutBoundsSize = bounds.size
        onDidMoveToWindowOrLayout?()
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isSheetInteractive?() ?? true else { return nil }
        guard let sheetView, point.y >= sheetView.frame.minY + interactiveTopInset else { return nil }
        return super.hitTest(point, with: event)
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            let translation = panGestureRecognizer.translation(in: self)
            guard VideoDetailContentSheetPolicy.shouldBeginVerticalPan(velocity: velocity, translation: translation)
            else { return false }
            let dy = abs(velocity.y) > 1 ? velocity.y : translation.y
            if let shouldClaimVerticalPan, !shouldClaimVerticalPan(dy) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { false }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, let innerScrollView,
            otherGestureRecognizer === innerScrollView.panGestureRecognizer
        else { return false }
        return true
    }
}

@MainActor final class VideoDetailPausedStatusBarScrimView: UIView, VideoDetailPausedHeaderSyncing {
    let statusBarBackgroundView = UIView()
    private let blackOverlayView = UIView()
    weak var driver: VideoDetailContentSheetDriver?
    private var currentRatio: CGFloat = -1
    private var pageColorScheme: ColorScheme?
    var blackOverlayViewForTesting: UIView { blackOverlayView }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        updateResolvedBackgroundColor()
        statusBarBackgroundView.isUserInteractionEnabled = false
        addSubview(statusBarBackgroundView)
        blackOverlayView.backgroundColor = .black
        blackOverlayView.isUserInteractionEnabled = false
        statusBarBackgroundView.addSubview(blackOverlayView)
        applyRatioAppearance(0, isAnimatedStep: false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setPageColorScheme(_ colorScheme: ColorScheme) {
        guard pageColorScheme != colorScheme else { return }
        pageColorScheme = colorScheme
        updateResolvedBackgroundColor()
    }
    private func updateResolvedBackgroundColor() {
        let style: UIUserInterfaceStyle =
            pageColorScheme.map { $0 == .dark ? .dark : .light } ?? traitCollection.userInterfaceStyle
        statusBarBackgroundView.backgroundColor = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: style))
    }
    func attach(to driver: VideoDetailContentSheetDriver?) {
        guard self.driver !== driver else { return }
        self.driver?.unregisterHeaderObserver(self)
        self.driver = driver
        driver?.registerHeaderObserver(self)
    }
    func detach() {
        driver?.unregisterHeaderObserver(self)
        driver = nil
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if statusBarBackgroundView.frame != bounds {
            statusBarBackgroundView.frame = bounds
            blackOverlayView.frame = statusBarBackgroundView.bounds
        }
    }
    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: false)
    }
    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: true)
    }
    private func applyRatioAppearance(_ ratio: CGFloat, isAnimatedStep: Bool) {
        let clamped = min(max(ratio, 0), 1)
        let shouldHide = !isAnimatedStep && clamped >= 0.99
        let boundaryChanged =
            shouldHide != statusBarBackgroundView.isHidden || (clamped >= 1 && currentRatio < 1)
            || (clamped <= 0 && currentRatio > 0)
        guard isAnimatedStep || boundaryChanged || abs(clamped - currentRatio) > 0.002 else { return }
        currentRatio = clamped
        if statusBarBackgroundView.isHidden != shouldHide { statusBarBackgroundView.isHidden = shouldHide }
        if statusBarBackgroundView.alpha != 1 { statusBarBackgroundView.alpha = 1 }
        let normalized = min(max(clamped / 0.98, 0), 1)
        let targetBlackAlpha = 1 - normalized * normalized
        if abs(blackOverlayView.alpha - targetBlackAlpha) > 0.002
            || (targetBlackAlpha == 0 && blackOverlayView.alpha != 0)
            || (targetBlackAlpha == 1 && blackOverlayView.alpha != 1)
        {
            blackOverlayView.alpha = targetBlackAlpha
        }
    }
}

@MainActor struct VideoDetailPausedStatusBarScrimRepresentable: UIViewRepresentable {
    let sheetDriver: VideoDetailContentSheetDriver
    let pageColorScheme: ColorScheme
    func makeUIView(context _: Context) -> VideoDetailPausedStatusBarScrimView {
        let view = VideoDetailPausedStatusBarScrimView(frame: .zero)
        view.setPageColorScheme(pageColorScheme)
        view.attach(to: sheetDriver)
        return view
    }
    func updateUIView(_ uiView: VideoDetailPausedStatusBarScrimView, context _: Context) {
        uiView.setPageColorScheme(pageColorScheme)
        uiView.attach(to: sheetDriver)
    }
    static func dismantleUIView(_ uiView: VideoDetailPausedStatusBarScrimView, coordinator _: ()) { uiView.detach() }
}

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
    private weak var cachedNavigationBar: UINavigationBar?
    private weak var cachedToolbar: UIToolbar?
    private var isSyncingOuter = false
    private var isSyncingInner = false
    private var outerPinnedAtTopForInnerScroll = false
    private var lockedInnerVirtualOffsetY: CGFloat?
    var isSyncingInnerScroll: Bool { isSyncingInner }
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
        outerScrollView.shouldClaimVerticalPan = { [weak self] dy in self?.shouldOuterClaimVerticalPan(dy: dy) ?? false
        }
        outerScrollView.onDidMoveToWindowOrLayout = { [weak self] in self?.refreshBottomEdgeEffectBinding(force: false)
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
            if !shouldEnable {
                bottomEdgeBinding.detach()
                cachedToolbar = nil
                lastBottomEdgeEnabled = false
                lastBottomEdgeActiveTab = isActiveTab
            }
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
        cachedNavigationBar = nil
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
        needsDeferredInactiveSync = false
        if next.maxTravel <= 0.5 { isSheetHeightPinnedToMaxTravel = false }
        resetGestureTracking()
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
            configuration.isCompactStacked && configuration.isPausedCoverMode
            && (lastTopEdgeEnabled ? ratio >= 0.85 : ratio >= 0.98)
        if outerScrollView.backgroundColor != .clear { outerScrollView.backgroundColor = .clear }
        let needsNavBarRefresh =
            shouldEnable && isActiveTab
            && (cachedNavigationBar == nil || cachedNavigationBar?.isHidden == true
                || cachedNavigationBar?.window == nil)
        guard force || shouldEnable != lastTopEdgeEnabled || isActiveTab != lastTopEdgeActiveTab || needsNavBarRefresh
        else { return }
        lastTopEdgeEnabled = shouldEnable
        lastTopEdgeActiveTab = isActiveTab
        let navBar: UINavigationBar?
        if shouldEnable, isActiveTab {
            if !force, let cached = cachedNavigationBar, cached.window != nil, !cached.isHidden {
                navBar = cached
            } else {
                let resolved = VideoDetailTopEdgeEffectBinding.navigationBarTarget(from: outerScrollView)
                cachedNavigationBar = resolved
                navBar = resolved
            }
        } else {
            navBar = nil
        }
        topEdgeBinding.update(
            scrollView: outerScrollView, navigationBar: navBar, enabled: shouldEnable, isActiveContent: isActiveTab)
    }
    private func shouldOuterClaimVerticalPan(dy: CGFloat) -> Bool {
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return false }
        let outerO = outerScrollView.contentOffset.y
        let innerVirtualY = max(0, (innerScrollView?.contentOffset.y ?? 0) + (innerScrollView?.contentInset.top ?? 0))
        if outerO <= 0.5 { return dy < 0 }
        if outerO >= maxTravel - 0.5 { return dy > 0 && innerVirtualY <= 0.5 }
        return true
    }
    @discardableResult func coordinateInnerDidScroll(_ scrollView: UIScrollView) -> Bool {
        guard !isSyncingInner else { return true }
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return false }
        let outerO = outerScrollView.contentOffset.y
        let innerVirtualY = scrollView.contentOffset.y + scrollView.contentInset.top
        if outerPinnedAtTopForInnerScroll {
            if innerVirtualY < 0, scrollView.isDragging || outerScrollView.isDragging {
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
        guard !outerScrollView.isDragging, !outerScrollView.isDecelerating else { return }
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        driver?.flushPendingInactiveChromes()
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
            lockedInnerVirtualOffsetY = nil
        } else if clampedO > 0.5, clampedO < maxTravel - 0.5, let innerScrollView,
            let locked = lockedInnerVirtualOffsetY
        {
            let innerVirtualY = innerScrollView.contentOffset.y + innerScrollView.contentInset.top
            if abs(innerVirtualY - locked) > 0.01 { pinInner(innerScrollView, toVirtualY: locked) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !isSheetHeightPinnedToMaxTravel { updateSheetGeometry(forOuterOffset: clampedO) }
        driver?.outerDidScroll(from: self, offset: clampedO)
        CATransaction.commit()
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
        targetContentOffset.pointee.y = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: scrollView.contentOffset.y, velocityY: velocity.y, maxTravel: maxTravel,
            isPausedCoverMode: configuration.isPausedCoverMode)
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        finishOuterScrollInteraction()
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { finishOuterScrollInteraction() }
    private func finishOuterScrollInteraction() {
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        refreshTopEdgeEffectBinding(force: false)
        driver?.flushPendingInactiveChromes()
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
        innerScrollView.contentInset.top = targetTopInset
        innerScrollView.verticalScrollIndicatorInsets.top = targetTopInset
        innerScrollView.contentOffset.y = preservedVirtualY - targetTopInset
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

struct VideoDetailShellContentView: View {
    @MainActor final class State: ObservableObject {
        @Published var topInset: CGFloat = 0
        @Published var bottomInset: CGFloat = 0
        @Published var scrollAdjustment: VideoDetailScrollAdjustment?
        @Published var suppressesInteractiveContentActions = false
        @Published var mountsSecondaryContent = false
        @Published var hidesBottomToolbar = false
        let tabSwipeDriver = VideoDetailTabSwipeDriver()
        let contentTapGuard = VideoDetailContentTapGuard()
        let sheetDriver = VideoDetailContentSheetDriver()
        private var scrollAdjustmentToken = 0
        init() { contentTapGuard.attach(tabSwipeDriver: tabSwipeDriver) }
        func requestScrollAdjustment(tab: VideoDetailContentTab, offset: CGFloat) {
            scrollAdjustmentToken += 1
            scrollAdjustment = VideoDetailScrollAdjustment(tab: tab, offset: offset, token: scrollAdjustmentToken)
        }
    }
    let viewModel: VideoDetailViewModel
    @ObservedObject var updateGate: VideoDetailContentUpdateGate
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: State
    let layoutWidth: CGFloat
    let placesTopInsetInScrollContent: Bool
    let standardHorizontalInset, interactiveMinimumPlayerHeight: CGFloat
    @Binding var selectedContentTab: VideoDetailContentTab
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onSelectedTabChange: (VideoDetailContentTab) -> Void
    let onSelectionWillChange: (VideoDetailContentTab) -> Void
    let onScrollOffsetChange: (VideoDetailContentTab, CGFloat) -> Void
    let onScrollPhaseChange: (VideoDetailContentTab, ScrollPhase) -> Void
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let contentRevision = updateGate.revision
        let contentActionsSuppressed = state.suppressesInteractiveContentActions
        let guardedReply: (Comment) -> Void = { comment in
            guard allowsContentTap else { return }
            onReply(comment)
        }
        let guardedReplyInThread: (Comment, Comment) -> Void = { rootComment, targetReply in
            guard allowsContentTap else { return }
            if let onReplyInThread { onReplyInThread(rootComment, targetReply) } else { onReply(rootComment) }
        }
        let guardedOpenRootComposer: () -> Void = {
            guard allowsContentTap else { return }
            onOpenCommentComposer(nil)
        }
        VideoDetailNativeContentTabView(
            selection: $selectedContentTab, layoutWidth: layoutWidth, topInset: state.topInset,
            standardHorizontalInset: standardHorizontalInset, bottomInset: state.bottomInset,
            scrollAdjustment: state.scrollAdjustment,
            mountsSecondaryContent: !runtimeSettings.defersVideoDetailSecondaryContent || state.mountsSecondaryContent,
            hidesBottomToolbar: state.hidesBottomToolbar, managesBottomToolbar: false,
            placesTopInsetInScrollContent: placesTopInsetInScrollContent,
            interactiveMinimumPlayerHeight: interactiveMinimumPlayerHeight, contentRevision: contentRevision,
            swipeTabSwitchEnabled: runtimeSettings.swipeTabSwitchEnabled,
            tabSwipeDriver: runtimeSettings.swipeTabSwitchEnabled ? state.tabSwipeDriver : nil,
            contentTapGuard: state.contentTapGuard, sheetDriver: state.sheetDriver,
            onOpenCommentComposer: { onOpenCommentComposer(nil) }, onSelectionWillChange: onSelectionWillChange,
            onScrollOffsetChange: onScrollOffsetChange, onScrollPhaseChange: onScrollPhaseChange,
            summary: AnyView(
                VideoDetailLoadedDetailContentPage(
                    viewModel: viewModel, detail: viewModel.detail, layoutWidth: layoutWidth,
                    mountsSecondaryContent: false, runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker, showsRecommendations: false
                ).accessibilityIdentifier("video.detail.summary")),
            commentsPage: { pageContext in
                let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
                return AnyView(
                    VideoDetailCommentsUIKitPage(
                        viewModel: viewModel, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                        onComposeReply: { onOpenCommentComposer($0) }, onOpenCommentComposer: guardedOpenRootComposer,
                        context: pageContext
                    ).commentLikeTarget(
                        oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type,
                        referer: bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
                    ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                        \.commentModerationContext, viewModel.makeCommentModerationContext()
                    ).environment(\.commentActionCoordinator, viewModel.commentActionCoordinator))
            },
            content: { tab, mountsSecondaryContent in
                VideoDetailContentPage(
                    viewModel: viewModel, layoutWidth: layoutWidth, tab: tab,
                    mountsSecondaryContent: mountsSecondaryContent, runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                    showsSummary: false, onComposeReply: { onOpenCommentComposer($0) },
                    onOpenCommentComposer: guardedOpenRootComposer)
            }
        ).allowsHitTesting(!contentActionsSuppressed).environment(\.shouldAllowVideoRouteTap, { allowsContentTap })
            .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute).environment(
                \.commentContentOwnerMID, viewModel.detail.owner?.mid
            ).onChange(of: selectedContentTab) { _, tab in onSelectedTabChange(tab) }.background(
                VideoDetailTheme.background)
    }
}

struct VideoDetailShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var hidesSystemChrome: Bool
    @Binding var hidesBottomToolbarForInlineOverlay: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isShowingDanmakuSettings: Bool
    @Binding var isShowingFavoriteFolders: Bool
    @Binding var isShowingCoinPicker: Bool
    @Binding var isShowingNetworkDiagnostics: Bool
    let collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onOpenDanmakuComposer: () -> Void
    let onNavigateBack: () -> Void
    func makeUIViewController(context: Context) -> VideoDetailRotationBridgeViewController {
        runtimeSettings.bind(dependencies.libraryStore)
        let systemChromeVisibility = $hidesSystemChrome
        let inlineOverlayBottomToolbarHidden = $hidesBottomToolbarForInlineOverlay
        let adaptiveStatusBarStyle = $usesAdaptiveStatusBarStyle
        let pausedCollapsedToolbarVisible = $isPausedCollapsedToolbarVisible
        func syncAsync(_ binding: Binding<Bool>, _ value: Bool) {
            DispatchQueue.main.async { if binding.wrappedValue != value { binding.wrappedValue = value } }
        }
        let controller = VideoDetailRotationBridgeViewController(
            initialVideo: seedVideo, viewModel: viewModel, runtimeSettings: runtimeSettings, dependencies: dependencies,
            openVideoOwnerRoute: openVideoOwnerRoute, selectedContentTab: $selectedContentTab, sheetRoute: $sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply,
            onShowNetworkDiagnostics: { isShowingNetworkDiagnostics = true },
            onShowFavoriteFolders: { isShowingFavoriteFolders = true },
            onShowCoinPicker: { isShowingCoinPicker = true }, onOpenCommentComposer: onOpenCommentComposer,
            onOpenDanmakuComposer: onOpenDanmakuComposer, onShowDanmakuSettings: { isShowingDanmakuSettings = true },
            onPresentPlayerMoreControls: { playerViewModel, onDismiss in
                guard sheetRoute == nil else {
                    onDismiss()
                    return
                }
                sheetRoute = .moreControls(
                    VideoDetailMoreControlsSheetPresentation(playerViewModel: playerViewModel, onDismiss: onDismiss))
            },
            onDismissPlayerMoreControls: {
                guard case .some(.moreControls(let presentation)) = sheetRoute else { return }
                presentation.finish()
                sheetRoute = nil
            },
            onReply: { comment in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(rootComment: comment, secondaryID: nil))
            },
            onReplyInThread: { rootComment, targetReply in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(
                        rootComment: rootComment, secondaryID: targetReply.id, targetReply: targetReply,
                        opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.canShowDialog(
                            for: targetReply, rootComment: rootComment)))
            }, onSystemChromeVisibilityChange: { systemChromeVisibility.wrappedValue = $0 },
            onInlineOverlayBottomToolbarHiddenChange: { syncAsync(inlineOverlayBottomToolbarHidden, $0) },
            onStatusBarCoveredBySheetChange: { syncAsync(adaptiveStatusBarStyle, $0) },
            onPausedCollapsedToolbarVisibilityChange: { syncAsync(pausedCollapsedToolbarVisible, $0) },
            collapsedHeaderBridge: collapsedHeaderBridge, usesTransparentNavigationBar: usesTransparentNavigationBar,
            onNavigateBack: onNavigateBack)
        controller.updateNavigationHistory(navigationHistory)
        return controller
    }
    func updateUIViewController(_ controller: VideoDetailRotationBridgeViewController, context _: Context) {
        controller.updateNavigateBackAction(onNavigateBack)
        controller.updateSelectedContentTab($selectedContentTab)
        controller.updateSheetRoute($sheetRoute)
        controller.scheduleNavigationHistoryUpdate(navigationHistory)
    }
    static func dismantleUIViewController(
        _ uiViewController: VideoDetailRotationBridgeViewController, coordinator _: Void
    ) { uiViewController.prepareForDismantle() }
}

struct VideoDetailToolbarSegmentedPickerView: View {
    static let toolbarWidth: CGFloat = 180
    @Binding var selection: VideoDetailContentTab
    var body: some View {
        Picker("内容", selection: $selection) {
            Text("简介").tag(VideoDetailContentTab.detail)
            Text("评论").tag(VideoDetailContentTab.comments)
        }.pickerStyle(.segmented).frame(width: Self.toolbarWidth).accessibilityIdentifier("video.detail.toolbar-picker")
    }
}

struct VideoDetailVerticalToolbarTabButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tab: VideoDetailContentTab
    let isSelected: Bool
    let action: () -> Void
    private var symbolName: String { tab == .detail ? "info.circle" : "text.bubble" }
    private var symbolFontSize: CGFloat { tab == .detail ? 18 : 16 }
    private var accessibilityID: String {
        tab == .detail ? "video.detail.toolbar-picker.detail" : "video.detail.toolbar-picker.comments"
    }
    var body: some View {
        Button {
            if reduceMotion { action() } else { withAnimation(.easeInOut(duration: 0.2)) { action() } }
        } label: {
            Image(systemName: symbolName).font(.system(size: symbolFontSize, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.72)).frame(width: 38, height: 38)
                .background { Circle().fill(Color.primary.opacity(isSelected ? 0.11 : 0)) }
        }.tint(.primary).accessibilityLabel(tab.title).accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier(accessibilityID)
    }
}

struct VideoDetailSplitColumnBottomToolbar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace
    let navigationHistory: NavigationHistoryContext?
    let onNavigateBack: () -> Void
    @Binding var selection: VideoDetailContentTab
    let onOpenDanmakuComposer: (() -> Void)?
    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if let navigationHistory {
                    VideoDetailHistoryBackMenu(
                        history: navigationHistory, onBack: onNavigateBack, circularControlSize: 44
                    ).glassEffect(.regular.interactive(), in: .circle)
                } else {
                    Button(action: onNavigateBack) {
                        Image(systemName: "chevron.backward").font(.system(size: 17, weight: .medium)).frame(
                            width: 44, height: 44
                        ).contentShape(Circle())
                    }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("返回")
                        .accessibilityIdentifier("video.detail.history-back").glassEffect(
                            .regular.interactive(), in: .circle)
                }
                Spacer(minLength: 8)
                segmentedControl
                Spacer(minLength: 8)
                if let onOpenDanmakuComposer {
                    Button(action: onOpenDanmakuComposer) {
                        Image("DanmakuCompose").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("发弹幕")
                        .accessibilityIdentifier("video.detail.toolbar-danmaku").glassEffect(
                            .regular.interactive(), in: .circle)
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
    }
    private var segmentedControl: some View {
        HStack(spacing: 0) {
            ForEach(VideoDetailContentTab.allCases) { tab in
                let isSelected = selection == tab
                let segmentTitle = tab == .detail ? "简介" : "评论"
                Button {
                    guard selection != tab else { return }
                    if reduceMotion {
                        selection = tab
                    } else {
                        withAnimation(.snappy(duration: 0.24, extraBounce: 0)) { selection = tab }
                    }
                } label: {
                    Text(segmentTitle).font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.75)).frame(
                            maxWidth: .infinity, maxHeight: .infinity
                        ).background {
                            if isSelected {
                                Capsule().fill(Color.primary.opacity(0.11)).matchedGeometryEffect(
                                    id: "video.detail.split.segment.thumb", in: selectionNamespace)
                            }
                        }.contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(segmentTitle).accessibilityAddTraits(
                    isSelected ? .isSelected : [])
            }
        }.padding(4).frame(width: VideoDetailToolbarSegmentedPickerView.toolbarWidth, height: 44).glassEffect(
            .regular.interactive(), in: .capsule
        ).accessibilityElement(children: .contain).accessibilityIdentifier("video.detail.toolbar-picker")
    }
}

struct VideoDetailSplitSelectionSheetPayload: Identifiable {
    let id = UUID()
    let sectionTitle: String
    let items: [VideoDetailCompactSelectionItem]
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
}

struct VideoDetailSplitCommentDialogPayload: Identifiable {
    let id = UUID()
    let rootComment, focusReply: Comment
    let store: VideoDetailCommentThreadRenderStore
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    var composerExtras: RichCommentComposerExtras? = nil
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    var submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )? = nil
}

struct VideoDetailSplitInlineComposerPayload {
    let ownerID: ObjectIdentifier
    let targetID: String
    let content: AnyView
    let onDismiss: () -> Void
}

struct VideoDetailSplitUtilitySheetPayload: Identifiable {
    let id: UUID
    let content: AnyView
    let onDismiss: () -> Void
    init(id: UUID = UUID(), content: AnyView, onDismiss: @escaping () -> Void) {
        self.id = id
        self.content = content
        self.onDismiss = onDismiss
    }
}

@MainActor final class VideoDetailSplitColumnOverlayController: ObservableObject {
    @Published var isSplitColumnMode = false
    @Published var selectionSheet: VideoDetailSplitSelectionSheetPayload?
    @Published var commentDialogSheet: VideoDetailSplitCommentDialogPayload?
    @Published var utilitySheet: VideoDetailSplitUtilitySheetPayload?
    @Published var inlineComposer: VideoDetailSplitInlineComposerPayload?
    private(set) var stackedBelowPlayerSheetMaxHeight: CGFloat?
    var hasActiveOverlay: Bool {
        selectionSheet != nil || commentDialogSheet != nil || utilitySheet != nil || inlineComposer != nil
    }
    func updateStackedBelowPlayerSheetMaxHeight(_ height: CGFloat?) { stackedBelowPlayerSheetMaxHeight = height }
    func setSplitColumnMode(_ active: Bool) {
        guard isSplitColumnMode != active else { return }
        isSplitColumnMode = active
        if !active { dismissAll() }
    }
    func presentInlineComposer(
        ownerID: ObjectIdentifier, targetID: String, content: AnyView, onDismiss: @escaping () -> Void
    ) {
        inlineComposer = VideoDetailSplitInlineComposerPayload(
            ownerID: ownerID, targetID: targetID, content: content, onDismiss: onDismiss)
    }
    func dismissInlineComposerIfOwned(by ownerID: ObjectIdentifier) {
        guard inlineComposer?.ownerID == ownerID else { return }
        inlineComposer = nil
    }
    func dismissAll() {
        selectionSheet = nil
        commentDialogSheet = nil
        if let utility = utilitySheet {
            utilitySheet = nil
            utility.onDismiss()
        }
        if let composer = inlineComposer {
            inlineComposer = nil
            composer.onDismiss()
        }
    }
}

extension EnvironmentValues {
    @Entry var videoDetailSplitColumnOverlay: VideoDetailSplitColumnOverlayController? = nil
    @Entry var videoDetailSplitSheetDismiss: (() -> Void)? = nil
}

@MainActor final class VideoDetailSplitColumnSheetContainerController: UIViewController {
    private let overlay: VideoDetailSplitColumnOverlayController
    private let viewModel: VideoDetailViewModel
    private let dependencies: AppDependencies
    private let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    private let onDismissCommentThreadRoute: () -> Void
    private var cancellables = Set<AnyCancellable>()
    private var selectionSheetPresenter, commentThreadPresenter, commentDialogPresenter: SplitLiquidGlassSheetPresenter?
    private var utilitySheetPresenter: SplitLiquidGlassSheetPresenter?
    private var inlineComposerHost: UIHostingController<AnyView>?
    private var activeSelectionID, activeCommentThreadID, activeCommentDialogID, activeUtilitySheetID: UUID?
    private var activeInlineComposerTargetID: String?
    private var currentCommentThreadPresentation: VideoDetailCommentThreadSheetPresentation?
    private var currentSheetHeightFraction: CGFloat = 0.94
    private var lastReportedOverlayVisible = false
    var onOverlayVisibilityChange: ((Bool) -> Void)?
    private var allPresenters: [SplitLiquidGlassSheetPresenter?] {
        [selectionSheetPresenter, commentThreadPresenter, commentDialogPresenter, utilitySheetPresenter]
    }
    var hasVisibleOverlay: Bool { allPresenters.contains { $0 != nil } || inlineComposerHost != nil }
    private func notifyOverlayVisibilityIfNeeded() {
        let visible = hasVisibleOverlay
        viewIfLoaded?.isUserInteractionEnabled = visible
        guard visible != lastReportedOverlayVisible else { return }
        lastReportedOverlayVisible = visible
        onOverlayVisibilityChange?(visible)
    }
    init(
        overlay: VideoDetailSplitColumnOverlayController, viewModel: VideoDetailViewModel,
        dependencies: AppDependencies,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        onDismissCommentThreadRoute: @escaping () -> Void
    ) {
        self.overlay = overlay
        self.viewModel = viewModel
        self.dependencies = dependencies
        self.submitReply = submitReply
        self.onDismissCommentThreadRoute = onDismissCommentThreadRoute
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() {
        let passthroughView = PassthroughSplitOverlayView()
        passthroughView.backgroundColor = .clear
        passthroughView.clipsToBounds = true
        passthroughView.isUserInteractionEnabled = false
        view = passthroughView
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        bindOverlayState()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        for presenter in allPresenters { presenter?.layout(in: bounds) }
        inlineComposerHost?.view.frame = bounds
    }
    func updateGeometry(frame: CGRect, isSplitActive: Bool, sheetHeightFraction: CGFloat = 0.94) {
        let fractionChanged = abs(currentSheetHeightFraction - sheetHeightFraction) > 0.005
        currentSheetHeightFraction = sheetHeightFraction
        if view.frame != frame || fractionChanged {
            view.frame = frame
            for presenter in allPresenters { presenter?.updateHeightFraction(sheetHeightFraction) }
            view.setNeedsLayout()
        }
        view.isHidden = !isSplitActive
        overlay.setSplitColumnMode(isSplitActive)
        syncCommentThreadIfNeeded()
    }
    func updateCommentThreadPresentation(_ presentation: VideoDetailCommentThreadSheetPresentation?) {
        currentCommentThreadPresentation = presentation
        syncCommentThreadIfNeeded()
    }
    private func bindOverlayState() {
        overlay.$selectionSheet.receive(on: RunLoop.main).sink { [weak self] in self?.syncSelectionSheet($0) }.store(
            in: &cancellables)
        overlay.$commentDialogSheet.receive(on: RunLoop.main).sink { [weak self] in self?.syncCommentDialog($0) }.store(
            in: &cancellables)
        overlay.$utilitySheet.receive(on: RunLoop.main).sink { [weak self] in self?.syncUtilitySheet($0) }.store(
            in: &cancellables)
        overlay.$inlineComposer.receive(on: RunLoop.main).sink { [weak self] in self?.syncInlineComposer($0) }.store(
            in: &cancellables)
        overlay.$isSplitColumnMode.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncCommentThreadIfNeeded() }
            .store(in: &cancellables)
    }
    private var videoReferer: String {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        return bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
    }
    private func wrappedEnvironment<V: View>(_ content: V, onDismiss: @escaping () -> Void) -> AnyView {
        AnyView(
            content.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environmentObject(
                dependencies.sessionStore
            ).environment(\.appThemeTintColor, dependencies.libraryStore.appTintColor).environment(
                \.commentBodyCollapseLineLimit, dependencies.libraryStore.commentBodyCollapseLineLimit
            ).environment(
                \.commentInlineReplyExpandThreshold, dependencies.libraryStore.commentInlineReplyExpandThreshold
            ).environment(\.videoDetailSplitColumnOverlay, overlay).environment(
                \.videoDetailSplitSheetDismiss, onDismiss
            ).environment(\.videoDetailStandardHorizontalInset, dependencies.libraryStore.standardPageHorizontalInset)
                .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid).commentLikeTarget(
                    oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: videoReferer
                ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                    \.commentModerationContext, viewModel.makeCommentModerationContext()
                ).softTopScrollEdgeContainer())
    }
    private func syncSheetPresenter(
        id: UUID?,
        activeID: ReferenceWritableKeyPath<VideoDetailSplitColumnSheetContainerController, UUID?>,
        presenter: ReferenceWritableKeyPath<
            VideoDetailSplitColumnSheetContainerController, SplitLiquidGlassSheetPresenter?
        >,
        build: () -> (root: AnyView, onDismiss: () -> Void)
    ) {
        guard overlay.isSplitColumnMode, let id else {
            self[keyPath: activeID] = nil
            self[keyPath: presenter]?.dismiss(animated: true)
            self[keyPath: presenter] = nil
            notifyOverlayVisibilityIfNeeded()
            return
        }
        guard id != self[keyPath: activeID] else { return }
        self[keyPath: activeID] = id
        self[keyPath: presenter]?.dismiss(animated: false)
        let built = build()
        let nextPresenter = SplitLiquidGlassSheetPresenter(
            parent: self, rootView: built.root, heightFraction: currentSheetHeightFraction,
            extendsContentUnderGrabber: true, onDismissRequest: built.onDismiss)
        self[keyPath: presenter] = nextPresenter
        nextPresenter.present(in: view, animated: true)
        reorderOverlayLayers()
    }
    private func syncSelectionSheet(_ payload: VideoDetailSplitSelectionSheetPayload?) {
        syncSheetPresenter(id: payload?.id, activeID: \.activeSelectionID, presenter: \.selectionSheetPresenter) {
            let onDismiss: () -> Void = { [weak self] in self?.overlay.selectionSheet = nil }
            let root = wrappedEnvironment(
                VideoDetailCompactSelectionSheet(
                    sectionTitle: payload!.sectionTitle, items: payload!.items, selectItem: payload!.selectItem),
                onDismiss: onDismiss)
            return (root, onDismiss)
        }
    }
    private func syncCommentThreadIfNeeded() {
        let presentation = currentCommentThreadPresentation
        syncSheetPresenter(id: presentation?.id, activeID: \.activeCommentThreadID, presenter: \.commentThreadPresenter)
        {
            let presentation = presentation!
            let onDismiss: () -> Void = { [weak self] in
                guard let self else { return }
                self.overlay.commentDialogSheet = nil
                self.viewModel.clearDeepLinkCommentThreadAnchor()
                self.onDismissCommentThreadRoute()
            }
            let submitWithMetadata:
                (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata)
                    async throws -> Void = { [weak viewModel] target, message, pictures, metadata in
                        guard let viewModel else { throw CancellationError() }
                        try await viewModel.submitCommentDraft(
                            target: target, message: message, pictures: pictures, metadata: metadata)
                    }
            let inner = wrappedEnvironment(
                viewModel.makeCommentRepliesSheet(
                    presentation: presentation, submitReply: submitReply, submitReplyWithMetadata: submitWithMetadata),
                onDismiss: onDismiss)
            return (inner, onDismiss)
        }
    }
    private func syncCommentDialog(_ payload: VideoDetailSplitCommentDialogPayload?) {
        syncSheetPresenter(id: payload?.id, activeID: \.activeCommentDialogID, presenter: \.commentDialogPresenter) {
            let payload = payload!
            let onDismiss: () -> Void = { [weak self] in self?.overlay.commentDialogSheet = nil }
            let root = wrappedEnvironment(
                CommentDialogSheet(
                    rootComment: payload.rootComment, focusReply: payload.focusReply, store: payload.store,
                    loadDialog: payload.loadDialog, reloadDialog: payload.reloadDialog,
                    loadMoreDialog: payload.loadMoreDialog,
                    composerExtras: payload.composerExtras ?? viewModel.makeRichCommentComposerExtras(),
                    submitReply: payload.submitReply, submitReplyWithMetadata: payload.submitReplyWithMetadata),
                onDismiss: onDismiss)
            return (root, onDismiss)
        }
    }
    private func syncUtilitySheet(_ payload: VideoDetailSplitUtilitySheetPayload?) {
        syncSheetPresenter(id: payload?.id, activeID: \.activeUtilitySheetID, presenter: \.utilitySheetPresenter) {
            let payload = payload!
            let onDismiss: () -> Void = { [weak self] in
                guard let self else { return }
                let current = self.overlay.utilitySheet
                self.overlay.utilitySheet = nil
                current?.onDismiss()
            }
            return (wrappedEnvironment(payload.content, onDismiss: onDismiss), onDismiss)
        }
    }
    private func syncInlineComposer(_ payload: VideoDetailSplitInlineComposerPayload?) {
        guard overlay.isSplitColumnMode, let payload else {
            activeInlineComposerTargetID = nil
            removeInlineComposerHost()
            return
        }
        let wrapped = wrappedEnvironment(payload.content, onDismiss: payload.onDismiss)
        if let existing = inlineComposerHost, activeInlineComposerTargetID == payload.targetID {
            existing.rootView = wrapped
            reorderOverlayLayers()
            return
        }
        removeInlineComposerHost()
        activeInlineComposerTargetID = payload.targetID
        let host = UIHostingController(rootView: wrapped)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        inlineComposerHost = host
        reorderOverlayLayers()
    }
    private func removeInlineComposerHost() {
        guard let host = inlineComposerHost else { return }
        inlineComposerHost = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        notifyOverlayVisibilityIfNeeded()
    }
    private func reorderOverlayLayers() {
        for presenter in allPresenters {
            if let container = presenter?.containerView { view.bringSubviewToFront(container) }
        }
        if let composerView = inlineComposerHost?.view { view.bringSubviewToFront(composerView) }
        notifyOverlayVisibilityIfNeeded()
    }
}

private final class PassthroughSplitOverlayView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, !subviews.isEmpty else { return nil }
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

nonisolated enum VideoDetailSplitSheetHeaderMetrics {
    static let grabberAreaHeight: CGFloat = 22
    static let standardHostingTopOffset: CGFloat = 18
    static let floatingHeaderTopPadding: CGFloat = 22
    static let floatingHeaderBottomPadding: CGFloat = 8
    static let floatingHeaderHorizontalPadding: CGFloat = 14
}

@MainActor private final class SplitLiquidGlassSheetPresenter: NSObject, UIGestureRecognizerDelegate {
    private weak var parent: UIViewController?
    private var heightFraction: CGFloat
    private let extendsContentUnderGrabber: Bool
    private let onDismissRequest: () -> Void
    let containerView = UIView()
    private let backdropView = UIView()
    private let shadowWrapperView = UIView()
    private let glassView: UIVisualEffectView
    private let grabberHandleView = UIView()
    private let grabberPillView = UIView()
    private let hostingController: UIHostingController<AnyView>
    private var activeAnimator: UIViewPropertyAnimator?
    private var isDismissing = false
    private var cardHeight: CGFloat = 320
    init(
        parent: UIViewController, rootView: AnyView, heightFraction: CGFloat, extendsContentUnderGrabber: Bool = false,
        onDismissRequest: @escaping () -> Void
    ) {
        self.parent = parent
        self.heightFraction = heightFraction
        self.extendsContentUnderGrabber = extendsContentUnderGrabber
        self.onDismissRequest = onDismissRequest
        self.hostingController = UIHostingController(rootView: rootView)
        let glassEffect = UIGlassEffect(style: .regular)
        glassEffect.isInteractive = false
        self.glassView = UIVisualEffectView(effect: glassEffect)
        super.init()
        configureViews()
    }
    private func configureViews() {
        containerView.backgroundColor = .clear
        containerView.accessibilityIdentifier = "video.detail.splitSheet"
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        backdropView.alpha = 0
        backdropView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap)))
        containerView.addSubview(backdropView)
        shadowWrapperView.backgroundColor = .clear
        shadowWrapperView.layer.shadowColor = UIColor.black.cgColor
        shadowWrapperView.layer.shadowOpacity = 0.20
        shadowWrapperView.layer.shadowRadius = 22
        shadowWrapperView.layer.shadowOffset = CGSize(width: 0, height: -4)
        containerView.addSubview(shadowWrapperView)
        glassView.clipsToBounds = true
        glassView.layer.cornerRadius = 28
        glassView.layer.cornerCurve = .continuous
        glassView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        shadowWrapperView.addSubview(glassView)
        hostingController.view.backgroundColor = .clear
        hostingController.safeAreaRegions = []
        glassView.contentView.addSubview(hostingController.view)
        grabberHandleView.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        grabberHandleView.addGestureRecognizer(pan)
        glassView.contentView.addSubview(grabberHandleView)
        grabberPillView.backgroundColor = UIColor.label.withAlphaComponent(0.26)
        grabberPillView.layer.cornerRadius = 2.5
        grabberPillView.isUserInteractionEnabled = false
        grabberHandleView.addSubview(grabberPillView)
    }
    func present(in hostView: UIView, animated: Bool) {
        guard let parent else { return }
        parent.addChild(hostingController)
        containerView.frame = hostView.bounds
        hostView.addSubview(containerView)
        hostingController.didMove(toParent: parent)
        layout(in: hostView.bounds)
        if animated {
            shadowWrapperView.transform = CGAffineTransform(translationX: 0, y: cardHeight + 24)
            backdropView.alpha = 0
            let animator = UIViewPropertyAnimator(duration: 0.36, dampingRatio: 0.88) { [weak self] in
                guard let self else { return }
                self.shadowWrapperView.transform = .identity
                self.backdropView.alpha = 1
            }
            activeAnimator = animator
            animator.startAnimation()
        } else {
            shadowWrapperView.transform = .identity
            backdropView.alpha = 1
        }
    }
    func updateHeightFraction(_ fraction: CGFloat) { heightFraction = fraction }
    func layout(in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        containerView.frame = bounds
        let topMargin: CGFloat = heightFraction >= 0.99 ? 0 : 12
        let maxAvailable = max(bounds.height - topMargin, 0)
        let targetHeight = (bounds.height * heightFraction).rounded()
        cardHeight = min(maxAvailable, max(min(220, maxAvailable), targetHeight))
        let topY = max(0, bounds.height - cardHeight)
        backdropView.frame = bounds
        let previousTransform = shadowWrapperView.transform
        shadowWrapperView.transform = .identity
        shadowWrapperView.frame = CGRect(x: 0, y: topY, width: bounds.width, height: cardHeight)
        glassView.frame = shadowWrapperView.bounds
        grabberHandleView.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: VideoDetailSplitSheetHeaderMetrics.grabberAreaHeight)
        grabberPillView.frame = CGRect(x: (bounds.width - 36) * 0.5, y: 8, width: 36, height: 5)
        let hostingTopY: CGFloat =
            extendsContentUnderGrabber ? 0 : VideoDetailSplitSheetHeaderMetrics.standardHostingTopOffset
        hostingController.view.frame = CGRect(
            x: 0, y: hostingTopY, width: bounds.width, height: max(0, cardHeight - hostingTopY))
        shadowWrapperView.transform = previousTransform
    }
    func dismiss(animated: Bool) {
        guard !isDismissing else { return }
        isDismissing = true
        for v in [containerView, backdropView, shadowWrapperView, glassView] { v.isUserInteractionEnabled = false }
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        let container = containerView
        let host = hostingController
        let shadowWrapper = shadowWrapperView
        let backdrop = backdropView
        let teardown: () -> Void = {
            host.willMove(toParent: nil)
            container.removeFromSuperview()
            host.removeFromParent()
        }
        guard animated else {
            teardown()
            return
        }
        let targetOffset = cardHeight + 32
        UIView.animate(
            withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.94, initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            shadowWrapper.transform = CGAffineTransform(translationX: 0, y: targetOffset)
            backdrop.alpha = 0
        } completion: { _ in
            teardown()
        }
    }
    @objc private func handleBackdropTap() { onDismissRequest() }
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let translationY = max(0, gesture.translation(in: containerView).y)
        let velocityY = gesture.velocity(in: containerView).y
        switch gesture.state {
        case .began:
            activeAnimator?.stopAnimation(true)
            activeAnimator = nil
        case .changed:
            shadowWrapperView.transform = CGAffineTransform(translationX: 0, y: translationY)
            let progress = min(1, translationY / max(cardHeight, 1))
            backdropView.alpha = max(0.15, 1 - progress * 0.85)
        case .ended, .cancelled:
            if translationY > 96 || velocityY > 650 {
                onDismissRequest()
            } else {
                let animator = UIViewPropertyAnimator(duration: 0.28, dampingRatio: 0.86) { [weak self] in
                    guard let self else { return }
                    self.shadowWrapperView.transform = .identity
                    self.backdropView.alpha = 1
                }
                activeAnimator = animator
                animator.startAnimation()
            }
        default: break
        }
    }
}
