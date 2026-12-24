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

@MainActor final class VideoDetailPausedCollapsedBarView: UIView, VideoDetailPausedHeaderSyncing, UIGestureRecognizerDelegate {
    private let contentContainer = UIView()
    private let resumeButton = UIButton(type: .system)
    private let expandButton = UIButton(type: .system)
    private let titleButton = UIButton(type: .custom)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let titleStack = UIStackView()
    private var downwardPanGesture: UIPanGestureRecognizer?

    weak var driver: VideoDetailContentSheetDriver?
    private weak var titleStore: VideoDetailDescriptionRenderStore?
    private weak var playbackClock: PlayerPlaybackClock?
    private var titleCancellable: AnyCancellable?
    private var clockCancellables = Set<AnyCancellable>()

    private var fallbackTitle = ""
    private var pageColorScheme: ColorScheme?
    private var topSafeArea: CGFloat = 0
    private var currentRatio: CGFloat = -1
    private var lastSubtitleText: String?

    var onResumePlayback: (() -> Void)?
    var onExpandPausedPlayer: (() -> Void)?

    var contentAlphaForTesting: CGFloat { alpha }
    var isBarInteractiveForTesting: Bool { isUserInteractionEnabled }
    var titleBackdropForTesting: UIColor? { contentContainer.backgroundColor }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        contentContainer.backgroundColor = .clear
        contentContainer.isOpaque = false
        addSubview(contentContainer)

        resumeButton.accessibilityLabel = "继续播放"
        resumeButton.accessibilityIdentifier = "video.detail.collapsedBar.resume"
        resumeButton.addTarget(self, action: #selector(handleResumeTap), for: .touchUpInside)
        contentContainer.addSubview(resumeButton)

        expandButton.accessibilityLabel = "展开视频"
        expandButton.accessibilityIdentifier = "video.detail.collapsedBar.expand"
        expandButton.addTarget(self, action: #selector(handleExpandTap), for: .touchUpInside)
        contentContainer.addSubview(expandButton)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.numberOfLines = 1
        titleLabel.isUserInteractionEnabled = false

        subtitleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        subtitleLabel.textAlignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.numberOfLines = 1
        subtitleLabel.isHidden = true
        subtitleLabel.isUserInteractionEnabled = false

        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = 1.5
        titleStack.isUserInteractionEnabled = false
        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subtitleLabel)

        titleButton.accessibilityIdentifier = "video.detail.collapsedBar.title"
        titleButton.accessibilityHint = "轻点展开视频画面"
        titleButton.addTarget(self, action: #selector(handleExpandTap), for: .touchUpInside)
        titleButton.addSubview(titleStack)
        contentContainer.addSubview(titleButton)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDownwardPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        downwardPanGesture = pan

        updateResolvedColors()
        applyRatioAppearance(0, isAnimatedStep: false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        driver: VideoDetailContentSheetDriver,
        pageColorScheme: ColorScheme,
        topSafeArea: CGFloat,
        titleStore: VideoDetailDescriptionRenderStore?,
        fallbackTitle: String,
        playbackClock: PlayerPlaybackClock?,
        onResumePlayback: @escaping () -> Void,
        onExpandPausedPlayer: @escaping () -> Void
    ) {
        self.onResumePlayback = onResumePlayback
        self.onExpandPausedPlayer = onExpandPausedPlayer
        if self.fallbackTitle != fallbackTitle {
            self.fallbackTitle = fallbackTitle
            syncTitleText()
        }
        if abs(self.topSafeArea - topSafeArea) > 0.25 {
            self.topSafeArea = topSafeArea
            setNeedsLayout()
        }
        if self.pageColorScheme != pageColorScheme {
            self.pageColorScheme = pageColorScheme
            updateResolvedColors()
        }
        if self.titleStore !== titleStore {
            titleCancellable?.cancel()
            titleCancellable = nil
            self.titleStore = titleStore
            syncTitleText()
            if let titleStore {
                titleCancellable = titleStore.objectWillChange
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _ in self?.syncTitleText() }
            }
        }
        if self.playbackClock !== playbackClock {
            clockCancellables.removeAll()
            self.playbackClock = playbackClock
            syncSubtitleText()
            if let playbackClock {
                playbackClock.$currentTime
                    .combineLatest(playbackClock.$duration)
                    .receive(on: RunLoop.main)
                    .sink { [weak self] _, _ in
                        guard let self, self.currentRatio > 0.5 else { return }
                        self.syncSubtitleText()
                    }
                    .store(in: &clockCancellables)
            }
        }
        attach(to: driver)
    }

    func attach(to driver: VideoDetailContentSheetDriver?) {
        guard self.driver !== driver else { return }
        self.driver?.unregisterHeaderObserver(self)
        self.driver?.unregisterTopEdgeContainerView(self)
        self.driver = driver
        driver?.registerHeaderObserver(self)
        driver?.registerTopEdgeContainerView(self)
    }

    func detach() {
        driver?.unregisterHeaderObserver(self)
        driver?.unregisterTopEdgeContainerView(self)
        driver = nil
        titleCancellable?.cancel()
        titleCancellable = nil
        clockCancellables.removeAll()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            driver?.refreshTopEdgeBindings(force: true)
        }
    }

    private func resolvedUserInterfaceStyle() -> UIUserInterfaceStyle {
        pageColorScheme.map { $0 == .dark ? .dark : .light } ?? traitCollection.userInterfaceStyle
    }

    private func resolvedTraits() -> UITraitCollection {
        UITraitCollection(userInterfaceStyle: resolvedUserInterfaceStyle())
    }

    private func updateResolvedColors() {
        let style = resolvedUserInterfaceStyle()
        if overrideUserInterfaceStyle != style {
            overrideUserInterfaceStyle = style
        }
        let traits = UITraitCollection(userInterfaceStyle: style)
        let labelColor = UIColor.label.resolvedColor(with: traits)
        let secondaryColor = UIColor.secondaryLabel.resolvedColor(with: traits)
        let buttonFill = UIColor.secondarySystemFill.resolvedColor(with: traits)

        titleLabel.textColor = labelColor
        subtitleLabel.textColor = secondaryColor

        applyButtonAppearance(resumeButton, symbolName: "play.fill", foreground: labelColor, fill: buttonFill)
        applyButtonAppearance(expandButton, symbolName: "chevron.down", foreground: labelColor, fill: buttonFill)
    }

    private func applyButtonAppearance(_ button: UIButton, symbolName: String, foreground: UIColor, fill: UIColor) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let image = UIImage(systemName: symbolName, withConfiguration: symbolConfig)
        if #available(iOS 26.0, *) {
            var config = UIButton.Configuration.glass()
            config.image = image
            config.baseForegroundColor = foreground
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        } else {
            var config = UIButton.Configuration.filled()
            config.image = image
            config.baseForegroundColor = foreground
            config.baseBackgroundColor = fill
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            button.configuration = config
        }
    }

    private func syncTitleText() {
        let raw = titleStore?.titleText ?? fallbackTitle
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = cleaned.isEmpty ? fallbackTitle : cleaned
        if titleLabel.text != resolved {
            titleLabel.text = resolved
            titleButton.accessibilityLabel = resolved
        }
    }

    private func syncSubtitleText() {
        let subtitle: String? = if let clock = playbackClock {
            VideoDetailCollapsedHeaderFormatter.progressSubtitle(
                currentTime: clock.displayCurrentTime, duration: clock.duration)
        } else {
            nil
        }
        guard subtitle != lastSubtitleText else { return }
        lastSubtitleText = subtitle
        if let subtitle {
            subtitleLabel.text = subtitle
            subtitleLabel.isHidden = false
            titleButton.accessibilityValue = subtitle
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            titleButton.accessibilityValue = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barTop = min(max(topSafeArea, 0), bounds.height)
        let barHeight = max(bounds.height - barTop, 0)
        let savedTransform = contentContainer.transform
        contentContainer.transform = .identity
        contentContainer.frame = CGRect(x: 0, y: barTop, width: bounds.width, height: barHeight)

        let sideMargin: CGFloat = 14
        let buttonDiameter: CGFloat = 40
        let buttonY = max((barHeight - buttonDiameter) / 2, 0)
        resumeButton.frame = CGRect(x: sideMargin, y: buttonY, width: buttonDiameter, height: buttonDiameter)
        expandButton.frame = CGRect(
            x: max(bounds.width - sideMargin - buttonDiameter, sideMargin + buttonDiameter + 12),
            y: buttonY, width: buttonDiameter, height: buttonDiameter)

        let titleMinX = resumeButton.frame.maxX + 12
        let titleMaxX = expandButton.frame.minX - 12
        let titleWidth = max(titleMaxX - titleMinX, 40)
        titleButton.frame = CGRect(x: titleMinX, y: 0, width: titleWidth, height: barHeight)
        titleStack.frame = CGRect(x: 0, y: max((barHeight - 36) / 2, 0), width: titleWidth, height: min(36, barHeight))
        contentContainer.transform = savedTransform
    }

    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: false)
    }

    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        applyRatioAppearance(configuration.collapsedHeaderRatio(forOuterOffset: outerOffset), isAnimatedStep: true)
    }

    private func applyRatioAppearance(_ ratio: CGFloat, isAnimatedStep: Bool) {
        let clamped = min(max(ratio, 0), 1)
        let raw = min(max((clamped - 0.72) / 0.26, 0), 1)
        let targetAlpha = raw * raw * (3 - 2 * raw)
        let interactive = !isAnimatedStep && clamped >= 0.94
        let shouldHide = !isAnimatedStep && targetAlpha <= 0.002
        let boundaryChanged =
            shouldHide != isHidden || interactive != isUserInteractionEnabled
            || (clamped >= 1 && currentRatio < 1) || (clamped <= 0 && currentRatio > 0)
        guard isAnimatedStep || boundaryChanged || abs(clamped - currentRatio) > 0.002 else { return }
        let becameVisible = currentRatio <= 0.5 && clamped > 0.5
        let hiddenChanged = isHidden != shouldHide
        currentRatio = clamped
        if becameVisible { syncSubtitleText() }
        if hiddenChanged { isHidden = shouldHide }
        if abs(alpha - targetAlpha) > 0.002 || (targetAlpha == 0 && alpha != 0) || (targetAlpha >= 1 && alpha != 1) {
            alpha = targetAlpha
        }
        let targetTy = UIAccessibility.isReduceMotionEnabled ? 0 : (1 - targetAlpha) * -6
        let targetTransform = abs(targetTy) <= 0.05 ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: targetTy)
        if abs(contentContainer.transform.ty - targetTy) > 0.05 {
            contentContainer.transform = targetTransform
        }
        if isUserInteractionEnabled != interactive { isUserInteractionEnabled = interactive }
        if accessibilityElementsHidden != !interactive { accessibilityElementsHidden = !interactive }
        if hiddenChanged, !shouldHide {
            driver?.refreshTopEdgeBindings(force: false)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === downwardPanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
    }

    @objc private func handleDownwardPan(_ gesture: UIPanGestureRecognizer) {
        guard let driver else { return }
        let translationY = gesture.translation(in: self).y
        switch gesture.state {
        case .began:
            driver.beginHeaderDrag()
            driver.updateHeaderDrag(translationY: translationY)
        case .changed:
            driver.updateHeaderDrag(translationY: translationY)
        case .ended, .cancelled, .failed:
            let velocityY = gesture.state == .ended ? gesture.velocity(in: self).y : 0
            driver.endHeaderDrag(translationY: translationY, velocityY: velocityY)
        default:
            break
        }
    }

    @objc private func handleResumeTap() {
        Haptics.light()
        onResumePlayback?()
    }

    @objc private func handleExpandTap() {
        Haptics.light()
        onExpandPausedPlayer?()
    }
}

@MainActor struct VideoDetailPausedCollapsedBarRepresentable: UIViewRepresentable {
    let sheetDriver: VideoDetailContentSheetDriver
    let pageColorScheme: ColorScheme
    let topSafeArea: CGFloat
    let titleStore: VideoDetailDescriptionRenderStore?
    let fallbackTitle: String
    let playbackClock: PlayerPlaybackClock?
    let onResumePlayback: () -> Void
    let onExpandPausedPlayer: () -> Void

    func makeUIView(context _: Context) -> VideoDetailPausedCollapsedBarView {
        let view = VideoDetailPausedCollapsedBarView(frame: .zero)
        view.configure(
            driver: sheetDriver, pageColorScheme: pageColorScheme, topSafeArea: topSafeArea,
            titleStore: titleStore, fallbackTitle: fallbackTitle, playbackClock: playbackClock,
            onResumePlayback: onResumePlayback, onExpandPausedPlayer: onExpandPausedPlayer)
        return view
    }

    func updateUIView(_ uiView: VideoDetailPausedCollapsedBarView, context _: Context) {
        uiView.configure(
            driver: sheetDriver, pageColorScheme: pageColorScheme, topSafeArea: topSafeArea,
            titleStore: titleStore, fallbackTitle: fallbackTitle, playbackClock: playbackClock,
            onResumePlayback: onResumePlayback, onExpandPausedPlayer: onExpandPausedPlayer)
    }

    static func dismantleUIView(_ uiView: VideoDetailPausedCollapsedBarView, coordinator _: ()) { uiView.detach() }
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
    let standardHorizontalInset: CGFloat
    var commentsTrailingInset: CGFloat? = nil
    let interactiveMinimumPlayerHeight: CGFloat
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
            standardHorizontalInset: standardHorizontalInset,
            commentsTrailingInset: commentsTrailingInset ?? standardHorizontalInset, bottomInset: state.bottomInset,
            scrollAdjustment: state.scrollAdjustment,
            mountsSecondaryContent: !runtimeSettings.defersVideoDetailSecondaryContent || state.mountsSecondaryContent,
            hidesBottomToolbar: state.hidesBottomToolbar, managesBottomToolbar: false,
            placesTopInsetInScrollContent: placesTopInsetInScrollContent,
            interactiveMinimumPlayerHeight: interactiveMinimumPlayerHeight, contentRevision: contentRevision,
            swipeTabSwitchEnabled: runtimeSettings.swipeTabSwitchEnabled,
            defaultContentTab: runtimeSettings.defaultContentTab,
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
            detailPage: { pageContext in
                let summaryView = AnyView(
                    VStack(alignment: .leading, spacing: PlaybackDetailContentMetrics.spacing) {
                        VideoDetailLoadedDetailContentPage(
                            viewModel: viewModel, detail: viewModel.detail, layoutWidth: pageContext.layoutWidth,
                            mountsSecondaryContent: false, runtimeSettings: runtimeSettings.snapshot,
                            onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                            onShowFavoriteFolders: onShowFavoriteFolders,
                            onShowCoinPicker: onShowCoinPicker, showsRecommendations: false)
                    }
                    .frame(width: pageContext.layoutWidth, alignment: .leading)
                    .accessibilityIdentifier("video.detail.summary"))
                return AnyView(
                    VideoDetailDetailUIKitPage(
                        viewModel: viewModel, runtimeSettings: runtimeSettings.snapshot,
                        summaryContent: summaryView, context: pageContext,
                        retryRelated: { await viewModel.retryRelated() }))
            },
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
            ).onChange(of: selectedContentTab) { _, tab in
                if tab == .comments { viewModel.beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false) }
                onSelectedTabChange(tab)
            }.background(
                VideoDetailTheme.background)
    }
}

struct VideoDetailShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    var explicitPageColorScheme: ColorScheme? = nil
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var hidesSystemChrome: Bool
    @Binding var hidesBottomToolbarForInlineOverlay: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isPortraitFeedDarkChromeActive: Bool
    @Binding var isSplitToolbarBackAllowed: Bool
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
        let libraryStore = dependencies.libraryStore
        let settingsStore = runtimeSettings
        DispatchQueue.main.async { settingsStore.bind(libraryStore) }
        let systemChromeVisibility = $hidesSystemChrome
        let inlineOverlayBottomToolbarHidden = $hidesBottomToolbarForInlineOverlay
        let adaptiveStatusBarStyle = $usesAdaptiveStatusBarStyle
        let pausedCollapsedToolbarVisible = $isPausedCollapsedToolbarVisible
        let portraitFeedDarkChromeActive = $isPortraitFeedDarkChromeActive
        let splitToolbarBackAllowed = $isSplitToolbarBackAllowed
        let favoriteFolders = $isShowingFavoriteFolders
        let coinPicker = $isShowingCoinPicker
        func syncAsync(_ binding: Binding<Bool>, _ value: Bool) {
            DispatchQueue.main.async { if binding.wrappedValue != value { binding.wrappedValue = value } }
        }
        let controller = VideoDetailRotationBridgeViewController(
            initialVideo: seedVideo, viewModel: viewModel, runtimeSettings: runtimeSettings, dependencies: dependencies,
            openVideoOwnerRoute: openVideoOwnerRoute, selectedContentTab: $selectedContentTab, sheetRoute: $sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply,
            onShowNetworkDiagnostics: { isShowingNetworkDiagnostics = true },
            onShowFavoriteFolders: { favoriteFolders.wrappedValue = true },
            onShowCoinPicker: { coinPicker.wrappedValue = true }, onOpenCommentComposer: onOpenCommentComposer,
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
                        opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.opensDialogDirectly(
                            for: targetReply, rootComment: rootComment,
                            viewMode: libraryStore.defaultCommentReplySheetViewMode)))
            }, onSystemChromeVisibilityChange: { syncAsync(systemChromeVisibility, $0) },
            onInlineOverlayBottomToolbarHiddenChange: { syncAsync(inlineOverlayBottomToolbarHidden, $0) },
            onStatusBarCoveredBySheetChange: { syncAsync(adaptiveStatusBarStyle, $0) },
            onPausedCollapsedToolbarVisibilityChange: { syncAsync(pausedCollapsedToolbarVisible, $0) },
            onPortraitFeedDarkChromeActiveChange: { syncAsync(portraitFeedDarkChromeActive, $0) },
            onSplitToolbarBackAllowedChange: { syncAsync(splitToolbarBackAllowed, $0) },
            collapsedHeaderBridge: collapsedHeaderBridge, usesTransparentNavigationBar: usesTransparentNavigationBar,
            onNavigateBack: onNavigateBack)
        controller.updatePageColorScheme(explicitPageColorScheme ?? appContentColorScheme ?? inheritedColorScheme)
        controller.scheduleNavigationHistoryUpdate(navigationHistory)
        return controller
    }
    func updateUIViewController(_ controller: VideoDetailRotationBridgeViewController, context _: Context) {
        controller.updatePageColorScheme(explicitPageColorScheme ?? appContentColorScheme ?? inheritedColorScheme)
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
    var tabs: [VideoDetailContentTab] = VideoDetailContentTab.allCases
    var body: some View {
        Picker("内容", selection: $selection) {
            ForEach(tabs) { tab in
                Text(tab.pickerTitle).tag(tab)
            }
        }.pickerStyle(.segmented).id(tabs.map(\.rawValue).joined(separator: "-"))
            .frame(width: Self.toolbarWidth).accessibilityIdentifier("video.detail.toolbar-picker")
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

@MainActor private struct VideoDetailSplitVerticalScrollHost<Content: View>: UIViewRepresentable {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    func makeCoordinator() -> Coordinator { Coordinator(rootView: content) }
    func makeUIView(context: Context) -> VideoDetailEdgeEffectScrollView {
        let scrollView = VideoDetailEdgeEffectScrollView(frame: .zero)
        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.topEdgeEffect.style = .automatic
        scrollView.topEdgeEffect.isHidden = false
        let hostedView = context.coordinator.hostingController.view!
        hostedView.backgroundColor = .clear
        hostedView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hostedView)
        NSLayoutConstraint.activate([
            hostedView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hostedView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hostedView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hostedView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hostedView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        return scrollView
    }
    func updateUIView(_ scrollView: VideoDetailEdgeEffectScrollView, context: Context) {
        context.coordinator.hostingController.rootView = content
        context.coordinator.hostingController.view.invalidateIntrinsicContentSize()
    }
    static func dismantleUIView(_ scrollView: VideoDetailEdgeEffectScrollView, coordinator: Coordinator) {
        coordinator.hostingController.view.removeFromSuperview()
    }
    @MainActor final class Coordinator {
        let hostingController: UIHostingController<Content>
        init(rootView: Content) {
            let controller = UIHostingController(rootView: rootView)
            controller.sizingOptions = [.intrinsicContentSize]
            controller.safeAreaRegions = []
            controller.view.backgroundColor = .clear
            self.hostingController = controller
        }
    }
}

struct VideoDetailSplitDetailPane: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    @Environment(\.showsVideoDetailActionCounts) private var showsActionCounts
    @Environment(\.markRelatedVideoNavigation) private var markRelatedVideoNavigation
    @Environment(\.openAppURLAction) private var openAppURL
    let dependencies: AppDependencies
    let viewModel: VideoDetailViewModel
    @ObservedObject var updateGate: VideoDetailContentUpdateGate
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: VideoDetailShellContentView.State
    let layoutWidth: CGFloat
    let standardHorizontalInset: CGFloat
    let bottomInset: CGFloat
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let _ = updateGate.revision
        let mountsSecondaryContent =
            !runtimeSettings.defersVideoDetailSecondaryContent || state.mountsSecondaryContent
        let summaryView = AnyView(
            VStack(alignment: .leading, spacing: PlaybackDetailContentMetrics.spacing) {
                VideoDetailLoadedDetailContentPage(
                    viewModel: viewModel, detail: viewModel.detail, layoutWidth: layoutWidth,
                    mountsSecondaryContent: false, runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                    onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                    showsSummary: true, showsRecommendations: false,
                    onOpenDanmakuComposer: onOpenDanmakuComposer)
            }
            .frame(width: layoutWidth, alignment: .leading)
            .accessibilityIdentifier("video.detail.summary"))
        VideoDetailDetailUIKitPage(
            viewModel: viewModel, runtimeSettings: runtimeSettings.snapshot,
            summaryContent: summaryView,
            context: VideoDetailDetailPageContext(
                tab: .detail, layoutWidth: layoutWidth, topInset: 0, bottomInset: max(bottomInset, 20) + 12,
                minimumPlayerHeight: 0, standardHorizontalInset: standardHorizontalInset,
                topContentPadding: PlaybackDetailContentMetrics.topPadding, isActive: true,
                mountsSecondaryContent: mountsSecondaryContent, contentRevision: updateGate.revision,
                tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil, showsBottomEdgeEffect: false,
                showsTopEdgeEffect: true, showsVerticalScrollIndicator: true, usesSheetChrome: false,
                scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil),
            retryRelated: { [weak viewModel] in await viewModel?.retryRelated() }
        )
            .environmentObject(dependencies)
            .environmentObject(dependencies.libraryStore)
            .environmentObject(dependencies.sessionStore)
            .environment(\.colorScheme, appContentColorScheme ?? colorScheme)
            .environment(\.appContentColorScheme, appContentColorScheme)
            .environment(\.appThemeTintColor, appThemeTintColor)
            .environment(\.videoDetailActionButtonStyle, actionButtonStyle)
            .environment(\.showsVideoDetailActionCounts, showsActionCounts)
            .environment(\.markRelatedVideoNavigation, markRelatedVideoNavigation)
            .environment(\.openAppURLAction, openAppURL)
            .environment(\.videoDetailStandardHorizontalInset, standardHorizontalInset)
            .environment(\.videoCoverAspectRatio, dependencies.libraryStore.videoCoverAspectRatio)
            .environment(\.shouldAllowVideoRouteTap, { allowsContentTap })
            .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute)
            .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
        .background(VideoDetailTheme.background)
        .allowsHitTesting(!state.suppressesInteractiveContentActions)
        .accessibilityIdentifier("video.detail.split.detailPane")
    }
}

private struct VideoDetailSplitCommentsHeaderBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let horizontalPadding: CGFloat
    let topSafeArea: CGFloat
    let selectSort: (CommentSort) -> Void
    var body: some View {
        let countText = CommentComposerAccessPolicy.normalizedActiveCountText(store.replyCountText)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("评论")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let countText {
                        Text(countText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                }
                Spacer(minLength: 8)
                CommentSortControl(
                    selectedSort: store.selectedSort, isInteractive: true, style: .compact,
                    selectSort: selectSort)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, max(topSafeArea, 0) + 10)
            .padding(.bottom, 10)
            Divider()
        }
        .background(VideoDetailTheme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("video.detail.split.commentsHeader")
    }
}

struct VideoDetailSplitCommentsPane: View {
    let viewModel: VideoDetailViewModel
    @ObservedObject var state: VideoDetailShellContentView.State
    let standardHorizontalInset: CGFloat
    let topSafeArea: CGFloat
    let bottomInset: CGFloat
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    private var allowsContentTap: Bool {
        !state.suppressesInteractiveContentActions && state.contentTapGuard.shouldAllowContentTap()
    }
    var body: some View {
        let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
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
        VStack(spacing: 0) {
            VideoDetailSplitCommentsHeaderBar(
                store: viewModel.commentsRenderStore, horizontalPadding: standardHorizontalInset,
                topSafeArea: topSafeArea,
                selectSort: { [weak viewModel] sort in Task { await viewModel?.selectCommentSort(sort) } })
            VideoDetailCommentsUIKitPage(
                viewModel: viewModel, onReply: guardedReply, onReplyInThread: guardedReplyInThread,
                onComposeReply: { onOpenCommentComposer($0) }, onOpenCommentComposer: guardedOpenRootComposer,
                context: VideoDetailCommentsPageContext(
                    tab: .comments, topInset: 4, bottomInset: bottomInset, minimumPlayerHeight: 0,
                    standardHorizontalInset: standardHorizontalInset, isActive: true, showsInlineHeader: false,
                    tabSwipeDriver: nil, sheetDriver: nil, showsBottomEdgeEffect: false, scrollAdjustment: nil,
                    onScrollOffsetChange: nil, onScrollPhaseChange: nil)
            ).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(VideoDetailTheme.background)
        .allowsHitTesting(!state.suppressesInteractiveContentActions)
        .commentLikeTarget(oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: referer)
        .environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext)
        .environment(\.commentModerationContext, viewModel.makeCommentModerationContext())
        .environment(\.commentActionCoordinator, viewModel.commentActionCoordinator)
        .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute)
        .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
        .environment(\.shouldAllowVideoRouteTap, { allowsContentTap })
        .accessibilityIdentifier("video.detail.split.commentsPane")
    }
}

nonisolated enum VideoDetailSplitCommentsChromePolicy: Sendable {
    static let controlHeight: CGFloat = 44
    static let topPadding: CGFloat = 8
    static let minimumBottomPadding: CGFloat = 16
    static let extraScrollClearance: CGFloat = 16
    static let scrimFadeAboveToolbar: CGFloat = 28
    static let compactComposerColumnBreakpoint: CGFloat = 380

    static func toolbarBottomPadding(bottomSafeArea: CGFloat) -> CGFloat {
        max(max(bottomSafeArea, 0), minimumBottomPadding)
    }

    static func toolbarOccupiedHeight(bottomSafeArea: CGFloat) -> CGFloat {
        topPadding + controlHeight + toolbarBottomPadding(bottomSafeArea: bottomSafeArea)
    }

    static func bottomScrimHeight(bottomSafeArea: CGFloat) -> CGFloat {
        toolbarOccupiedHeight(bottomSafeArea: bottomSafeArea) + scrimFadeAboveToolbar
    }

    static func commentsBottomInset(bottomSafeArea: CGFloat, usesVerticalRail: Bool) -> CGFloat {
        let normalizedSafeArea = max(bottomSafeArea, 0)
        if usesVerticalRail {
            return max(normalizedSafeArea, minimumBottomPadding)
        }
        return toolbarOccupiedHeight(bottomSafeArea: normalizedSafeArea) + extraScrollClearance
    }

    static func showsDanmakuInSplitDetailActionStrip(usesVerticalRail: Bool) -> Bool {
        _ = usesVerticalRail
        return false
    }

    static func showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: Bool) -> Bool {
        !usesVerticalRail
    }

    static func resolvedHorizontalPadding(for standardHorizontalInset: CGFloat) -> CGFloat {
        max(standardHorizontalInset, 16)
    }

    static func composerPlaceholder(
        replyCountText: String?, isInputDisabled: Bool = false, disabledPlaceholder: String? = nil,
        columnWidth: CGFloat
    ) -> String {
        _ = columnWidth
        if isInputDisabled {
            return CommentComposerAccessPolicy.resolvedComposerPlaceholder(
                replyCountText: replyCountText, isInputDisabled: true,
                disabledPlaceholder: disabledPlaceholder)
        }
        return CommentComposerTriggerButton.placeholder
    }
}

struct VideoDetailSplitColumnBottomToolbar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bottomScrollEdgeBlurEnabled) private var bottomScrollEdgeBlurEnabled
    @ObservedObject var commentsStore: VideoDetailCommentsRenderStore
    let navigationHistory: NavigationHistoryContext?
    var horizontalPadding: CGFloat = 16
    var bottomSafeArea: CGFloat = 0
    var columnWidth: CGFloat = 0
    var onNavigateBack: (() -> Void)? = nil
    let onOpenCommentComposer: (() -> Void)?
    var onOpenDanmakuComposer: (() -> Void)? = nil
    private var composerPlaceholder: String {
        VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
            replyCountText: commentsStore.replyCountText,
            isInputDisabled: commentsStore.inputDisable,
            disabledPlaceholder: commentsStore.inputDisableText,
            columnWidth: columnWidth)
    }
    private var resolvedHorizontalPadding: CGFloat {
        VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(for: horizontalPadding)
    }
    private var resolvedBottomPadding: CGFloat {
        VideoDetailSplitCommentsChromePolicy.toolbarBottomPadding(bottomSafeArea: bottomSafeArea)
    }
    private var scrimHeight: CGFloat {
        VideoDetailSplitCommentsChromePolicy.bottomScrimHeight(bottomSafeArea: bottomSafeArea)
    }
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if let onNavigateBack {
                    if let navigationHistory {
                        VideoDetailHistoryBackMenu(
                            history: navigationHistory, onBack: onNavigateBack,
                            circularControlSize: VideoDetailSplitCommentsChromePolicy.controlHeight
                        ).biliGlassEffect(interactive: true, in: Circle())
                    } else {
                        Button(action: onNavigateBack) {
                            Image(systemName: "chevron.backward").font(.system(size: 17, weight: .medium)).frame(
                                width: VideoDetailSplitCommentsChromePolicy.controlHeight,
                                height: VideoDetailSplitCommentsChromePolicy.controlHeight
                            ).contentShape(Circle())
                        }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("返回")
                            .accessibilityIdentifier("video.detail.history-back").biliGlassEffect(
                                interactive: true, in: Circle())
                    }
                }
                if let onOpenCommentComposer {
                    let isInputDisabled = commentsStore.inputDisable
                    Button(action: onOpenCommentComposer) {
                        HStack(spacing: 8) {
                            if isInputDisabled {
                                Image(systemName: "lock.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            Text(composerPlaceholder)
                                .font(.subheadline)
                                .foregroundStyle(isInputDisabled ? .tertiary : .secondary)
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            if !isInputDisabled {
                                Image(systemName: "square.and.pencil")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: VideoDetailSplitCommentsChromePolicy.controlHeight,
                            maxHeight: VideoDetailSplitCommentsChromePolicy.controlHeight
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isInputDisabled)
                    .tint(.primary)
                    .accessibilityLabel(composerPlaceholder)
                    .accessibilityHint(isInputDisabled ? "评论区已关闭输入" : "轻点打开评论输入弹窗")
                    .accessibilityIdentifier("comments.header")
                    .biliGlassEffect(interactive: !isInputDisabled, in: Capsule())
                } else {
                    Spacer(minLength: 8)
                }
                if let onOpenDanmakuComposer {
                    Button(action: onOpenDanmakuComposer) {
                        Image("DanmakuCompose").font(.system(size: 17, weight: .medium)).frame(
                            width: VideoDetailSplitCommentsChromePolicy.controlHeight,
                            height: VideoDetailSplitCommentsChromePolicy.controlHeight
                        ).contentShape(Circle())
                    }.buttonStyle(.plain).foregroundStyle(.primary).tint(.primary).accessibilityLabel("发弹幕")
                        .accessibilityIdentifier("video.detail.toolbar-danmaku").biliGlassEffect(
                            interactive: true, in: Circle())
                }
            }
            .padding(.horizontal, resolvedHorizontalPadding)
            .padding(.top, VideoDetailSplitCommentsChromePolicy.topPadding)
            .padding(.bottom, resolvedBottomPadding)
        }
        .background(alignment: .bottom) {
            if bottomScrollEdgeBlurEnabled {
                LinearGradient(
                    stops: [
                        .init(color: VideoDetailTheme.background.opacity(0), location: 0),
                        .init(color: VideoDetailTheme.background.opacity(0.42), location: 0.28),
                        .init(color: VideoDetailTheme.background.opacity(0.80), location: 0.60),
                        .init(color: VideoDetailTheme.background.opacity(0.94), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: scrimHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

struct VideoDetailSplitSelectionSheetPayload: Identifiable {
    let id = UUID()
    let sectionTitle: String
    let items: [VideoDetailCompactSelectionItem]
    var sections: [VideoDetailSelectionSection] = []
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
    @Published private(set) var hasActiveModalCommentComposer = false
    private var activeModalComposerOwnerIDs: Set<ObjectIdentifier> = []
    @Published private(set) var videoSheetContext: AppVideoSheetContext = .defaultCompact
    weak var splitCommentsAnchorView: UIView?
    private(set) var stackedBelowPlayerSheetMaxHeight: CGFloat?
    private var pendingVideoSheetContext: AppVideoSheetContext?
    private var isVideoSheetContextUpdateScheduled = false
    private var pendingSplitColumnMode: Bool?
    private var isSplitColumnModeUpdateScheduled = false
    var hasActiveOverlay: Bool {
        selectionSheet != nil || commentDialogSheet != nil || utilitySheet != nil || inlineComposer != nil
            || hasActiveModalCommentComposer
    }
    func updateStackedBelowPlayerSheetMaxHeight(_ height: CGFloat?) { stackedBelowPlayerSheetMaxHeight = height }
    func updateVideoSheetContext(_ context: AppVideoSheetContext, immediate: Bool = false) {
        let current = pendingVideoSheetContext ?? videoSheetContext
        let modeChanged =
            current.adaptiveMode != context.adaptiveMode
            || current.horizontalSizeClassIsRegular != context.horizontalSizeClassIsRegular
            || current.usesDuoFoldedHorizontalBounds != context.usesDuoFoldedHorizontalBounds
            || current.usesFullscreenLayout != context.usesFullscreenLayout
            || current.isPortraitVideo != context.isPortraitVideo
            || current.isDuoDisplay != context.isDuoDisplay
            || current.isPortraitFeedPresentationActive != context.isPortraitFeedPresentationActive
        let geometryChanged =
            abs((current.belowVideoDetentHeight ?? -1) - (context.belowVideoDetentHeight ?? -1)) > 1
            || abs(current.containerWidth - context.containerWidth) > 1
            || abs(current.containerHeight - context.containerHeight) > 1
            || abs(current.playerBottomY - context.playerBottomY) > 1
            || abs(current.splitCommentsWidth - context.splitCommentsWidth) > 1
            || abs(current.splitPlayerColumnWidth - context.splitPlayerColumnWidth) > 1
        guard modeChanged || geometryChanged else {
            if immediate { flushPendingVideoSheetContextIfNeeded() }
            return
        }
        if immediate {
            pendingVideoSheetContext = nil
            isVideoSheetContextUpdateScheduled = false
            if videoSheetContext != context {
                videoSheetContext = context
            }
            return
        }
        pendingVideoSheetContext = context
        guard !isVideoSheetContextUpdateScheduled else { return }
        isVideoSheetContextUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingVideoSheetContextIfNeeded()
        }
    }
    func flushPendingVideoSheetContextIfNeeded() {
        isVideoSheetContextUpdateScheduled = false
        guard let latest = pendingVideoSheetContext else { return }
        pendingVideoSheetContext = nil
        if videoSheetContext != latest {
            videoSheetContext = latest
        }
    }
    func setSplitColumnMode(_ active: Bool) {
        pendingSplitColumnMode = nil
        guard isSplitColumnMode != active else { return }
        isSplitColumnMode = active
        if !active { dismissAll() }
    }
    func scheduleSplitColumnMode(_ active: Bool) {
        let current = pendingSplitColumnMode ?? isSplitColumnMode
        guard current != active else { return }
        pendingSplitColumnMode = active
        guard !isSplitColumnModeUpdateScheduled else { return }
        isSplitColumnModeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isSplitColumnModeUpdateScheduled = false
            guard let latest = self.pendingSplitColumnMode else { return }
            self.setSplitColumnMode(latest)
        }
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
    func setModalCommentComposerActive(_ active: Bool, ownerID: ObjectIdentifier) {
        if active {
            activeModalComposerOwnerIDs.insert(ownerID)
        } else {
            activeModalComposerOwnerIDs.remove(ownerID)
        }
        let next = !activeModalComposerOwnerIDs.isEmpty
        if hasActiveModalCommentComposer != next {
            hasActiveModalCommentComposer = next
        }
    }
    func dismissAll() {
        selectionSheet = nil
        commentDialogSheet = nil
        if !activeModalComposerOwnerIDs.isEmpty {
            activeModalComposerOwnerIDs.removeAll()
            hasActiveModalCommentComposer = false
        }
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
    private var inlineComposerHost: UIHostingController<AnyView>?
    private var activeInlineComposerTargetID: String?
    private var currentCommentThreadPresentation: VideoDetailCommentThreadSheetPresentation?
    private var lastReportedOverlayVisible = false
    var onOverlayVisibilityChange: ((Bool) -> Void)?
    var hasVisibleOverlay: Bool { inlineComposerHost != nil }
    private var shouldHideUnderlyingBottomToolbar: Bool {
        inlineComposerHost != nil
            || overlay.hasActiveModalCommentComposer
            || currentCommentThreadPresentation != nil
            || overlay.commentDialogSheet != nil
    }
    private func notifyOverlayVisibilityIfNeeded() {
        viewIfLoaded?.isUserInteractionEnabled = (inlineComposerHost != nil)
        let hidesToolbar = shouldHideUnderlyingBottomToolbar
        guard hidesToolbar != lastReportedOverlayVisible else { return }
        lastReportedOverlayVisible = hidesToolbar
        onOverlayVisibilityChange?(hidesToolbar)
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
        overlay.splitCommentsAnchorView = view
        bindOverlayState()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        inlineComposerHost?.view.frame = view.bounds
    }
    func updateGeometry(frame: CGRect, isSplitActive: Bool, sheetHeightFraction _: CGFloat = 0.94) {
        if view.frame != frame {
            view.frame = frame
            view.setNeedsLayout()
        }
        view.isHidden = !isSplitActive
        overlay.scheduleSplitColumnMode(isSplitActive)
    }
    func updateCommentThreadPresentation(_ presentation: VideoDetailCommentThreadSheetPresentation?) {
        currentCommentThreadPresentation = presentation
        notifyOverlayVisibilityIfNeeded()
    }
    private func bindOverlayState() {
        overlay.$inlineComposer.receive(on: RunLoop.main).sink { [weak self] in self?.syncInlineComposer($0) }.store(
            in: &cancellables)
        overlay.$commentDialogSheet.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.notifyOverlayVisibilityIfNeeded()
        }.store(in: &cancellables)
        overlay.$hasActiveModalCommentComposer.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.notifyOverlayVisibilityIfNeeded()
        }.store(in: &cancellables)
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
                \.appVideoSheetContext, overlay.videoSheetContext
            ).environment(
                \.videoDetailSplitSheetDismiss, onDismiss
            ).environment(\.videoDetailStandardHorizontalInset, dependencies.libraryStore.standardPageHorizontalInset)
                .environment(\.videoCoverAspectRatio, dependencies.libraryStore.videoCoverAspectRatio)
                .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid).commentLikeTarget(
                    oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: videoReferer
                ).environment(\.commentTimestampJumpContext, viewModel.commentTimestampJumpContext).environment(
                    \.commentModerationContext, viewModel.makeCommentModerationContext()
                ).softTopScrollEdgeContainer())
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
