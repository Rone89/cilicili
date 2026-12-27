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
    private(set) weak var topEdgeContainerView: UIView?
    private(set) var pageColorScheme: ColorScheme?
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
        chrome.setPageColorScheme(pageColorScheme)
        chrome.apply(configuration: configuration, outerOffset: outerOffset)
    }
    func unregister(chrome: VideoDetailNestedSheetChrome) { chromes.removeValue(forKey: ObjectIdentifier(chrome)) }
    func registerTopEdgeContainerView(_ view: UIView) {
        guard topEdgeContainerView !== view else { return }
        topEdgeContainerView = view
        refreshTopEdgeBindings(force: true)
    }
    func unregisterTopEdgeContainerView(_ view: UIView) {
        guard topEdgeContainerView === view else { return }
        topEdgeContainerView = nil
        refreshTopEdgeBindings(force: true)
    }
    func setPageColorScheme(_ colorScheme: ColorScheme?) {
        guard pageColorScheme != colorScheme else { return }
        pageColorScheme = colorScheme
        for chrome in chromes.values { chrome.setPageColorScheme(colorScheme) }
    }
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
    func configureInitialLayoutIfNeeded(
        _ next: VideoDetailContentSheetConfiguration, initialOuterOffset: CGFloat = 0
    ) {
        guard !hasConfiguredLayout else { return }
        hasConfiguredLayout = true
        let resolvedOffset = min(max(initialOuterOffset, 0), next.maxTravel)
        configuration = next
        outerOffset = resolvedOffset
        for chrome in chromes.values { chrome.apply(configuration: next, outerOffset: resolvedOffset) }
        notifyHeaderObservers(outerOffset: resolvedOffset, configuration: next, animatedStep: false)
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
            setScrollInteracting(false)
            return
        }
        let current = min(max(headerDragStartOffset - translationY, 0), configuration.maxTravel)
        outerOffset = current
        let outerVelocityPtsPerSec = -velocityY
        let target = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: current, velocityY: outerVelocityPtsPerSec / 1000, maxTravel: configuration.maxTravel,
            isPausedCoverMode: true)
        animate(to: target, duration: 0.28, initialVelocity: outerVelocityPtsPerSec)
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
        nextConfigurationOffset: CGFloat? = nil, duration: TimeInterval = 0.26,
        initialVelocity: CGFloat = 0, onCompletion: (() -> Void)? = nil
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
                    chrome.syncExternalOuterOffset(clampedTarget, deferInactiveLayout: true)
                }
                notifyHeaderObservers(outerOffset: clampedTarget, configuration: configuration, animatedStep: false)
                onOuterOffsetChange?(clampedTarget, configuration)
            }
            isScrollInteracting = false
            onInteractionSettled?(outerOffset, configuration)
            onCompletion?()
            return
        }
        isAnimating = true
        for chrome in chromes.values { chrome.setSheetHeightPinnedToMaxTravel(true) }
        pendingPostAnimationConfiguration = nextConfiguration.map { ($0, nextConfigurationOffset ?? clampedTarget) }
        let remainingDistance = clampedTarget - outerOffset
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
                    chrome.syncExternalOuterOffset(clampedTarget, deferInactiveLayout: true)
                }
                self.notifyHeaderObservers(
                    outerOffset: clampedTarget, configuration: self.configuration, animatedStep: false)
                self.onOuterOffsetChange?(clampedTarget, self.configuration)
            }
            self.onInteractionSettled?(self.outerOffset, self.configuration)
            onCompletion?()
        }
        activeAnimationCompletion = finish
        let animator: UIViewPropertyAnimator
        if UIAccessibility.isReduceMotionEnabled {
            animator = UIViewPropertyAnimator(duration: min(duration, 0.16), curve: .easeOut) { [weak self] in
                guard let self else { return }
                self.outerOffset = clampedTarget
                for chrome in self.chromes.values { chrome.animateOuterOffsetStep(clampedTarget) }
                self.notifyHeaderObservers(
                    outerOffset: clampedTarget, configuration: self.configuration, animatedStep: true)
            }
        } else {
            let unitVelocity = VideoDetailContentSheetPolicy.normalizedSpringInitialVelocity(
                velocityPointsPerSecond: initialVelocity, remainingDistance: remainingDistance)
            let timing = UISpringTimingParameters(
                dampingRatio: 0.94, initialVelocity: CGVector(dx: 0, dy: unitVelocity))
            animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
            animator.addAnimations { [weak self] in
                guard let self else { return }
                self.outerOffset = clampedTarget
                for chrome in self.chromes.values { chrome.animateOuterOffsetStep(clampedTarget) }
                self.notifyHeaderObservers(
                    outerOffset: clampedTarget, configuration: self.configuration, animatedStep: true)
            }
        }
        animator.isInterruptible = true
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
    var allowsSimultaneousNestedScroll: (() -> Bool)?
    var onDidMoveToWindowOrLayout: (() -> Void)?
    private var hasJoinedWindow = false
    var hasLeftWindow: Bool { hasJoinedWindow && window == nil }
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
        if window != nil { hasJoinedWindow = true }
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
            guard allowsSimultaneousNestedScroll?() == true else { return false }
            let velocity = panGestureRecognizer.velocity(in: self)
            let translation = panGestureRecognizer.translation(in: self)
            guard VideoDetailContentSheetPolicy.shouldBeginVerticalPan(velocity: velocity, translation: translation)
            else { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              allowsSimultaneousNestedScroll?() == true,
              let innerScrollView,
              otherGestureRecognizer === innerScrollView.panGestureRecognizer
        else { return false }
        return true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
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

