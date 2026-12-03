import Combine
import SwiftUI

/// 详情页 UIKit 外壳：竖屏内容区。
///
/// 复用现有 SwiftUI 内容组件（`VideoDetailNativeContentTabView` + 每个 tab 的
/// `VideoDetailContentPage`），不重写。由容器 VC 用 `UIHostingController` 承载。
///
/// 布局对齐原项目「叠放」结构：内容区始终全屏高度，顶部用 `topInset` 留白，
/// 播放器盖在上层收缩。滚动时只有播放器高度变、内容区尺寸不变 → 无反馈抽搐。
/// 接收 120Hz 外层头部滚动进度的纯 UIKit 同步协议（播放器裁剪容器与顶部 44pt 收起栏共用）。
@MainActor
protocol VideoDetailPausedHeaderSyncing: AnyObject {
    func applyPausedHeaderState(
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    )
    func animatePausedHeaderStep(
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    )
}

/// 详情页头部联动驱动（纯 UIKit，非 `ObservableObject`）。
///
/// 借鉴 PiliPlus 播放页「单一外层联动 + 播放器原比例上滑推出 + 顶部 44pt 继续播放栏」模型，
/// 同帧同步驱动：
/// 1. 简介与评论双侧的内容区垂直联动（`VideoDetailNestedSheetChrome`），平移期间列表自身 `contentOffset` 严格不动；
/// 2. 顶部播放器裁剪与原比例上移（`VideoDetailShellSurfaceHost`），120Hz 零 SwiftUI 重建、零画面压扁缩放；
/// 3. 顶部安全区背景色插值与 44pt「▶ 继续播放」收起栏（`VideoDetailPausedCollapsedHeaderView`）。
@MainActor
final class VideoDetailContentSheetDriver {
    private final class WeakHeaderObserver {
        weak var value: (any VideoDetailPausedHeaderSyncing)?
        init(_ value: any VideoDetailPausedHeaderSyncing) {
            self.value = value
        }
    }

    private(set) var configuration = VideoDetailContentSheetConfiguration()
    private(set) var outerOffset: CGFloat = 0
    private(set) var hasConfiguredLayout = false
    private(set) var isAnimating = false
    private(set) var isScrollInteracting = false

    var isActivelyTransitioning: Bool {
        isScrollInteracting || isAnimating
    }

    private var chromes: [ObjectIdentifier: VideoDetailNestedSheetChrome] = [:]
    private var headerObservers: [ObjectIdentifier: WeakHeaderObserver] = [:]
    private var activeAnimator: UIViewPropertyAnimator?
    private var activeAnimationCompletion: (() -> Void)?
    private var pendingPostAnimationConfiguration: (config: VideoDetailContentSheetConfiguration, offset: CGFloat)?
    private var headerDragStartOffset: CGFloat = 0

    /// 外层滚动偏移变化回调：`(outerOffset, configuration)`。
    var onOuterOffsetChange: ((CGFloat, VideoDetailContentSheetConfiguration) -> Void)?
    /// 手势拖拽/减速/动画完全停稳后的回调，用于延后提交 SwiftUI 工具栏与状态栏样式切换。
    var onInteractionSettled: ((CGFloat, VideoDetailContentSheetConfiguration) -> Void)?

    func setScrollInteracting(_ interacting: Bool) {
        guard isScrollInteracting != interacting else { return }
        isScrollInteracting = interacting
        if !interacting, !isAnimating {
            notifyHeaderObservers(outerOffset: outerOffset, configuration: configuration, animatedStep: false)
            onInteractionSettled?(outerOffset, configuration)
        }
    }

    var sheetTopY: CGFloat {
        configuration.sheetTopY(forOuterOffset: outerOffset)
    }

    var coverOffset: CGFloat {
        configuration.coverOffset(forOuterOffset: outerOffset)
    }

    func register(chrome: VideoDetailNestedSheetChrome) {
        chromes[ObjectIdentifier(chrome)] = chrome
        chrome.apply(configuration: configuration, outerOffset: outerOffset)
    }

    func unregister(chrome: VideoDetailNestedSheetChrome) {
        chromes.removeValue(forKey: ObjectIdentifier(chrome))
    }

    func registerHeaderObserver(_ observer: any VideoDetailPausedHeaderSyncing) {
        let id = ObjectIdentifier(observer)
        headerObservers[id] = WeakHeaderObserver(observer)
        observer.applyPausedHeaderState(outerOffset: outerOffset, configuration: configuration)
    }

    func unregisterHeaderObserver(_ observer: any VideoDetailPausedHeaderSyncing) {
        headerObservers.removeValue(forKey: ObjectIdentifier(observer))
    }

    func refreshTopEdgeBindings(force: Bool = false) {
        for chrome in chromes.values {
            chrome.refreshTopEdgeEffectBinding(force: force)
        }
    }

    func refreshBottomEdgeBindings(force: Bool = false) {
        for chrome in chromes.values {
            chrome.refreshBottomEdgeEffectBinding(force: force)
        }
    }

    func flushPendingInactiveChromes() {
        for chrome in chromes.values {
            chrome.flushDeferredInactiveSyncIfNeeded()
        }
    }

    func configureInitialLayoutIfNeeded(_ next: VideoDetailContentSheetConfiguration) {
        guard !hasConfiguredLayout else { return }
        hasConfiguredLayout = true
        configuration = next
        outerOffset = 0
        for chrome in chromes.values {
            chrome.apply(configuration: next, outerOffset: 0)
        }
        notifyHeaderObservers(outerOffset: 0, configuration: next, animatedStep: false)
    }

    func updateConfiguration(
        _ next: VideoDetailContentSheetConfiguration,
        targetOuterOffset: CGFloat? = nil
    ) {
        hasConfiguredLayout = true
        let resolvedOffset = min(max(targetOuterOffset ?? outerOffset, 0), next.maxTravel)
        let configChanged = next != configuration
        let offsetChanged = abs(resolvedOffset - outerOffset) > 0.01
        guard configChanged || offsetChanged else { return }
        configuration = next
        outerOffset = resolvedOffset
        for chrome in chromes.values {
            chrome.apply(configuration: next, outerOffset: resolvedOffset)
        }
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

    /// 供顶部收起栏的下拉手势直接驱动外层联动（即使评论已深滚动至第 50 条，也可直接把播放器丝滑拉回）。
    func beginHeaderDrag() {
        cancelActiveAnimation()
        setScrollInteracting(true)
        headerDragStartOffset = outerOffset
        for chrome in chromes.values {
            chrome.setSheetHeightPinnedToMaxTravel(true)
        }
    }

    func updateHeaderDrag(translationY: CGFloat) {
        guard configuration.isPausedCoverMode, configuration.maxTravel > 0.5 else { return }
        let clamped = min(max(headerDragStartOffset - translationY, 0), configuration.maxTravel)
        guard abs(clamped - outerOffset) > 0.01 else { return }
        outerOffset = clamped
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for chrome in chromes.values {
            chrome.syncExternalOuterOffset(clamped, deferInactiveLayout: true)
        }
        notifyHeaderObservers(outerOffset: clamped, configuration: configuration, animatedStep: false)
        CATransaction.commit()
        onOuterOffsetChange?(clamped, configuration)
    }

    func endHeaderDrag(translationY: CGFloat, velocityY: CGFloat) {
        guard configuration.isPausedCoverMode, configuration.maxTravel > 0.5 else {
            for chrome in chromes.values {
                chrome.setSheetHeightPinnedToMaxTravel(false)
            }
            flushPendingInactiveChromes()
            setScrollInteracting(false)
            return
        }
        let current = min(max(headerDragStartOffset - translationY, 0), configuration.maxTravel)
        outerOffset = current
        // 手指向下拉（velocityY > 0）对应 outerOffset 减小（scroll velocity < 0）。
        let scrollVelocityY = -velocityY / 1000
        let target = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: current,
            velocityY: scrollVelocityY,
            maxTravel: configuration.maxTravel,
            isPausedCoverMode: true
        )
        animate(to: target, duration: 0.24)
    }

    func enqueuePostAnimationConfiguration(
        _ nextConfiguration: VideoDetailContentSheetConfiguration,
        targetOuterOffset: CGFloat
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

    /// 平滑动画切换播放器停靠位置（供点击「继续播放」/「展开视频」或恢复播放展开使用）。
    func animate(
        to targetOffset: CGFloat,
        nextConfiguration: VideoDetailContentSheetConfiguration? = nil,
        nextConfigurationOffset: CGFloat? = nil,
        duration: TimeInterval = 0.24,
        onCompletion: (() -> Void)? = nil
    ) {
        cancelActiveAnimation()
        let clampedTarget = min(max(targetOffset, 0), configuration.maxTravel)
        guard !chromes.isEmpty, abs(clampedTarget - outerOffset) > 0.5 else {
            if let nextConfiguration {
                updateConfiguration(
                    nextConfiguration,
                    targetOuterOffset: nextConfigurationOffset ?? clampedTarget
                )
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
        for chrome in chromes.values {
            chrome.setSheetHeightPinnedToMaxTravel(true)
        }
        pendingPostAnimationConfiguration = nextConfiguration.map {
            ($0, nextConfigurationOffset ?? clampedTarget)
        }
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
                let finalOffset = min(
                    max(pendingConfig.offset, 0),
                    pendingConfig.config.maxTravel
                )
                self.outerOffset = finalOffset
                for chrome in self.chromes.values {
                    chrome.setSheetHeightPinnedToMaxTravel(false)
                    chrome.apply(configuration: pendingConfig.config, outerOffset: finalOffset)
                }
                self.notifyHeaderObservers(
                    outerOffset: finalOffset,
                    configuration: pendingConfig.config,
                    animatedStep: false
                )
                self.onOuterOffsetChange?(finalOffset, pendingConfig.config)
            } else {
                for chrome in self.chromes.values {
                    chrome.setSheetHeightPinnedToMaxTravel(false)
                    chrome.syncExternalOuterOffset(clampedTarget)
                }
                self.notifyHeaderObservers(
                    outerOffset: clampedTarget,
                    configuration: self.configuration,
                    animatedStep: false
                )
                self.onOuterOffsetChange?(clampedTarget, self.configuration)
            }
            self.onInteractionSettled?(self.outerOffset, self.configuration)
            onCompletion?()
        }
        activeAnimationCompletion = finish
        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 0.92) { [weak self] in
            guard let self else { return }
            self.outerOffset = clampedTarget
            for chrome in self.chromes.values {
                chrome.animateOuterOffsetStep(clampedTarget)
            }
            self.notifyHeaderObservers(
                outerOffset: clampedTarget,
                configuration: self.configuration,
                animatedStep: true
            )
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
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration,
        animatedStep: Bool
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
        for id in staleIDs {
            headerObservers.removeValue(forKey: id)
        }
    }
}

/// 独立面板外层原生 `UIScrollView`：
/// - 上方透明区域（`point.y < sheetView.frame.minY`）直接返回 `nil`，100% 透传给底层播放器；
/// - 背景永久保持 `.clear`，绝不遮挡后台横向切页的另一页内容；
/// - 通过单向手势仲裁（`shouldClaimVerticalPan` + `shouldBeRequiredToFailBy`）独占播放器滑出/拉回行程，
///   彻底避免外层与内层 `UITableView` / `UIScrollView` 同时识别并逐帧 `pinInner` 互搏导致的 120Hz 掉帧。
@MainActor
final class VideoDetailSheetOuterScrollView: UIScrollView, UIGestureRecognizerDelegate {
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

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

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
            guard VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: velocity,
                translation: translation
            ) else {
                return false
            }
            let dy = abs(velocity.y) > 1 ? velocity.y : translation.y
            if let shouldClaimVerticalPan, !shouldClaimVerticalPan(dy) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              let innerScrollView,
              otherGestureRecognizer === innerScrollView.panGestureRecognizer
        else { return false }
        return true
    }
}

/// 详情页顶部状态栏过渡遮罩（纯 UIKit 120Hz 驱动，不拦截任何触摸）：
/// - 未收起时在 `0 .. safeAreaTop` 绘制纯黑底色，与播放器黑底无缝衔接；
/// - 暂停态上滑过渡期间将状态栏底色按 `collapsedHeaderRatio` 平滑插值到页面真实深/浅色 `VideoDetailTheme.background`，
///   全程保持容器 `alpha == 1` 且在 `0.98` 时精确过渡完毕，避免提前淡出露出黑色根底色；
/// - 完全收起后（`collapsedHeaderRatio >= 0.99`）以零色差隐藏，让系统原生 `.hard` `topEdgeEffect` 接管状态栏与导航栏整片区域。
@MainActor
final class VideoDetailPausedStatusBarScrimView: UIView, VideoDetailPausedHeaderSyncing {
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

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPageColorScheme(_ colorScheme: ColorScheme) {
        guard pageColorScheme != colorScheme else { return }
        pageColorScheme = colorScheme
        updateResolvedBackgroundColor()
    }

    private func updateResolvedBackgroundColor() {
        let style: UIUserInterfaceStyle
        if let pageColorScheme {
            style = pageColorScheme == .dark ? .dark : .light
        } else {
            style = traitCollection.userInterfaceStyle
        }
        statusBarBackgroundView.backgroundColor = UIColor(VideoDetailTheme.background)
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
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

    // MARK: - VideoDetailPausedHeaderSyncing

    func applyPausedHeaderState(
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    ) {
        let ratio = configuration.collapsedHeaderRatio(forOuterOffset: outerOffset)
        applyRatioAppearance(ratio, isAnimatedStep: false)
    }

    func animatePausedHeaderStep(
        outerOffset: CGFloat,
        configuration: VideoDetailContentSheetConfiguration
    ) {
        let ratio = configuration.collapsedHeaderRatio(forOuterOffset: outerOffset)
        applyRatioAppearance(ratio, isAnimatedStep: true)
    }

    private func applyRatioAppearance(_ ratio: CGFloat, isAnimatedStep: Bool) {
        let clamped = min(max(ratio, 0), 1)
        let shouldHide = !isAnimatedStep && clamped >= 0.99
        let boundaryChanged = shouldHide != statusBarBackgroundView.isHidden
            || (clamped >= 1 && currentRatio < 1)
            || (clamped <= 0 && currentRatio > 0)
        guard isAnimatedStep || boundaryChanged || abs(clamped - currentRatio) > 0.002 else { return }
        currentRatio = clamped

        if statusBarBackgroundView.isHidden != shouldHide {
            statusBarBackgroundView.isHidden = shouldHide
        }
        if statusBarBackgroundView.alpha != 1 {
            statusBarBackgroundView.alpha = 1
        }
        // 二次缓入保持滑动前中段状态栏深色对比（白字清晰），在 0.98 抵顶触发系统顶栏与反色前精确抵达页面底色。
        let normalized = min(max(clamped / 0.98, 0), 1)
        let targetBlackAlpha = 1 - normalized * normalized
        if abs(blackOverlayView.alpha - targetBlackAlpha) > 0.002
            || (targetBlackAlpha == 0 && blackOverlayView.alpha != 0)
            || (targetBlackAlpha == 1 && blackOverlayView.alpha != 1) {
            blackOverlayView.alpha = targetBlackAlpha
        }
    }
}

@MainActor
struct VideoDetailPausedStatusBarScrimRepresentable: UIViewRepresentable {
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

    static func dismantleUIView(_ uiView: VideoDetailPausedStatusBarScrimView, coordinator _: ()) {
        uiView.detach()
    }
}

/// 嵌套内容区联动容器（外层原生 `UIScrollView` + `sheetView` + 全铺 `slideView`）：
///
/// 简介页与评论页共同挂载同一套容器；外层只负责与顶部播放器/44pt 收起栏做 1:1 垂直联动，
/// 内层列表自身 `contentInset.top` 保持稳定不变，彻底消除相对滑动与交接跳动。
@MainActor
final class VideoDetailNestedSheetChrome: NSObject, UIScrollViewDelegate {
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
    private var lastUsesSurfaceBacking = false
    private weak var cachedNavigationBar: UINavigationBar?
    private weak var cachedToolbar: UIToolbar?

    private var isSyncingOuter = false
    private var isSyncingInner = false
    private var outerPinnedAtTopForInnerScroll = false
    private var lockedInnerVirtualOffsetY: CGFloat?

    var isSyncingInnerScroll: Bool {
        isSyncingInner
    }

    func install(
        in container: UIView,
        wrapping slideView: UIView,
        innerScrollView: UIScrollView
    ) {
        self.containerView = container
        self.slideView = slideView
        self.innerScrollView = innerScrollView
        // iOS 26/27 上嵌套在内层的 UIScrollView 不会渲染边缘模糊，由始终贴齐视口上下沿的
        // `outerScrollView` 统一拥有顶部 `.hard` 与底部 `.soft` 边缘效果。
        innerScrollView.topEdgeEffect.isHidden = true
        innerScrollView.bottomEdgeEffect.isHidden = true

        outerScrollView.delegate = self
        outerScrollView.sheetView = sheetView
        outerScrollView.innerScrollView = innerScrollView
        outerScrollView.isSheetInteractive = { [weak slideView] in
            guard let slideView else { return false }
            return !slideView.isHidden && slideView.isUserInteractionEnabled
        }
        outerScrollView.shouldClaimVerticalPan = { [weak self] dy in
            self?.shouldOuterClaimVerticalPan(dy: dy) ?? false
        }
        outerScrollView.onDidMoveToWindowOrLayout = { [weak self] in
            self?.refreshBottomEdgeEffectBinding(force: false)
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
        if !isActive {
            resetGestureTracking()
        } else {
            flushDeferredInactiveSyncIfNeeded()
        }
        if changed {
            refreshTopEdgeEffectBinding(force: true)
            refreshBottomEdgeEffectBinding(force: true)
        }
    }

    func configureBottomEdgeEffect(enabled: Bool, isActiveContent: Bool) {
        let stateChanged = bottomEdgeBlurEnabled != enabled || isActiveTab != isActiveContent
        bottomEdgeBlurEnabled = enabled
        if isActiveTab != isActiveContent {
            setActiveTab(isActiveContent)
        }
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
        let needsInactiveStyleRestore = shouldEnable
            && !isActiveTab
            && (outerScrollView.bottomEdgeEffect.style != .soft || outerScrollView.bottomEdgeEffect.isHidden)
        guard force
            || shouldEnable != lastBottomEdgeEnabled
            || isActiveTab != lastBottomEdgeActiveTab
            || needsActiveRebind
            || needsInactiveStyleRestore
        else { return }

        lastBottomEdgeEnabled = shouldEnable
        lastBottomEdgeActiveTab = isActiveTab

        guard shouldEnable else {
            bottomEdgeBinding.detach()
            cachedToolbar = nil
            return
        }

        let toolbar: UIToolbar?
        if !force,
           let cached = cachedToolbar,
           cached.window != nil,
           !cached.isHidden {
            toolbar = cached
        } else {
            let resolved = VideoDetailBottomEdgeEffectBinding.toolbarTarget(from: outerScrollView)?.toolbar
            cachedToolbar = resolved
            toolbar = resolved
        }
        bottomEdgeBinding.update(
            scrollView: outerScrollView,
            container: toolbar,
            enabled: toolbar != nil,
            isActiveContent: isActiveTab
        )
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
        lastUsesSurfaceBacking = false
        outerScrollView.onDidMoveToWindowOrLayout = nil
        driver?.unregister(chrome: self)
        driver = nil
        outerScrollView.delegate = nil
    }

    func layoutDidChange(bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if outerScrollView.frame != bounds {
            outerScrollView.frame = bounds
        }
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
        if next.maxTravel <= 0.5 {
            isSheetHeightPinnedToMaxTravel = false
        }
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
        if !isSheetHeightPinnedToMaxTravel {
            updateSheetGeometry(forOuterOffset: clamped)
        }
    }

    func refreshTopEdgeEffectBinding(force: Bool = false) {
        let ratio = configuration.collapsedHeaderRatio(forOuterOffset: currentOuterOffset)
        let shouldEnable = configuration.isCompactStacked
            && configuration.isPausedCoverMode
            && (lastTopEdgeEnabled ? ratio >= 0.85 : ratio >= 0.98)
        // `outerScrollView` 永久保持透明，确保横向左右滑切换简介/评论时前台 `zIndex(1)` 容器
        // 绝不遮挡后台 `zIndex(0)` 的另一页内容（底色由根宿主与各自 `slideView` 提供）。
        if outerScrollView.backgroundColor != .clear {
            outerScrollView.backgroundColor = .clear
        }
        let needsNavBarRefresh = shouldEnable
            && isActiveTab
            && (cachedNavigationBar == nil || cachedNavigationBar?.isHidden == true || cachedNavigationBar?.window == nil)
        guard force
            || shouldEnable != lastTopEdgeEnabled
            || isActiveTab != lastTopEdgeActiveTab
            || needsNavBarRefresh
        else { return }
        lastTopEdgeEnabled = shouldEnable
        lastTopEdgeActiveTab = isActiveTab
        let navBar: UINavigationBar?
        if shouldEnable, isActiveTab {
            if !force,
               let cached = cachedNavigationBar,
               cached.window != nil,
               !cached.isHidden {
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
            scrollView: outerScrollView,
            navigationBar: navBar,
            enabled: shouldEnable,
            isActiveContent: isActiveTab
        )
    }

    private func shouldOuterClaimVerticalPan(dy: CGFloat) -> Bool {
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return false }
        let outerO = outerScrollView.contentOffset.y
        let innerVirtualY = max(
            0,
            (innerScrollView?.contentOffset.y ?? 0) + (innerScrollView?.contentInset.top ?? 0)
        )
        if outerO <= 0.5 {
            // 播放器完整展开态：仅向上拖（dy < 0）由外层收起播放器；向下拖立即让给内层滚动回顶。
            return dy < 0
        }
        if outerO >= maxTravel - 0.5 {
            // 播放器完全收起态：仅当内层已在顶部且向下拖（dy > 0）时由外层拉回播放器；其余全归内层原生滚动。
            return dy > 0 && innerVirtualY <= 0.5
        }
        // 半收起中间态：上下拖动均由外层独占驱动播放器显隐，内层保持完全静止零重排。
        return true
    }

    /// 供内部简介 `UIScrollView` 或评论 `UITableView` 在 `scrollViewDidScroll` 开头调用。
    /// 返回 `true` 表示当前滚动已被外层头部联动消费（内部列表已锁稳，无需额外上报）。
    @discardableResult
    func coordinateInnerDidScroll(_ scrollView: UIScrollView) -> Bool {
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

        let isUserInteraction = scrollView.isTracking
            || scrollView.isDecelerating
            || outerScrollView.isTracking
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
            if abs(innerVirtualY - target) > 0.01 {
                pinInner(scrollView, toVirtualY: target)
            }
            return true
        }

        return false
    }

    func handleInnerWillBeginDragging(_ scrollView: UIScrollView) {
        driver?.cancelActiveAnimation()
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else {
            resetGestureTracking()
            return
        }
        setSheetHeightPinnedToMaxTravel(true)
        let innerVirtualY = max(0, scrollView.contentOffset.y + scrollView.contentInset.top)
        let outerO = outerScrollView.contentOffset.y
        if outerO >= maxTravel - 0.5, innerVirtualY > 0.5 {
            outerPinnedAtTopForInnerScroll = true
            lockedInnerVirtualOffsetY = nil
        } else {
            outerPinnedAtTopForInnerScroll = false
            lockedInnerVirtualOffsetY = innerVirtualY
        }
    }

    func handleInnerDidEndScroll() {
        guard !outerScrollView.isDragging, !outerScrollView.isDecelerating else { return }
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        driver?.flushPendingInactiveChromes()
    }

    // MARK: - UIScrollViewDelegate (Outer ScrollView)

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        driver?.cancelActiveAnimation()
        driver?.setScrollInteracting(true)
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else {
            resetGestureTracking()
            return
        }
        setSheetHeightPinnedToMaxTravel(true)
        let innerVirtualY = max(
            0,
            (innerScrollView?.contentOffset.y ?? 0) + (innerScrollView?.contentInset.top ?? 0)
        )
        if scrollView.contentOffset.y >= maxTravel - 0.5, innerVirtualY > 0.5 {
            outerPinnedAtTopForInnerScroll = true
            lockedInnerVirtualOffsetY = nil
        } else {
            outerPinnedAtTopForInnerScroll = false
            lockedInnerVirtualOffsetY = innerVirtualY
        }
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
        } else if clampedO > 0.5, clampedO < maxTravel - 0.5,
                  let innerScrollView,
                  let locked = lockedInnerVirtualOffsetY {
            let innerVirtualY = innerScrollView.contentOffset.y + innerScrollView.contentInset.top
            if abs(innerVirtualY - locked) > 0.01 {
                pinInner(innerScrollView, toVirtualY: locked)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !isSheetHeightPinnedToMaxTravel {
            updateSheetGeometry(forOuterOffset: clampedO)
        }
        driver?.outerDidScroll(from: self, offset: clampedO)
        CATransaction.commit()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        let maxTravel = configuration.maxTravel
        guard maxTravel > 0.5 else { return }
        if outerPinnedAtTopForInnerScroll {
            targetContentOffset.pointee.y = maxTravel
            return
        }
        let target = VideoDetailContentSheetPolicy.snapTargetOffset(
            currentOffset: scrollView.contentOffset.y,
            velocityY: velocity.y,
            maxTravel: maxTravel,
            isPausedCoverMode: configuration.isPausedCoverMode
        )
        targetContentOffset.pointee.y = target
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        refreshTopEdgeEffectBinding(force: false)
        driver?.flushPendingInactiveChromes()
        driver?.setScrollInteracting(false)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        resetGestureTracking()
        setSheetHeightPinnedToMaxTravel(false)
        refreshTopEdgeEffectBinding(force: false)
        driver?.flushPendingInactiveChromes()
        driver?.setScrollInteracting(false)
    }

    // MARK: - Helpers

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

        if outerScrollView.frame != bounds {
            outerScrollView.frame = bounds
        }
        let targetContentSize = CGSize(
            width: bounds.width,
            height: bounds.height + configuration.maxTravel
        )
        let shouldEnableOuterScroll = configuration.maxTravel > 0.5
        if outerScrollView.isScrollEnabled != shouldEnableOuterScroll {
            outerScrollView.isScrollEnabled = shouldEnableOuterScroll
        }
        if abs(outerScrollView.contentSize.width - targetContentSize.width) > 0.5
            || abs(outerScrollView.contentSize.height - targetContentSize.height) > 0.5 {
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
        // 对标 PiliPlus `ExtendedNestedScrollView` 固定 body 视口高度：
        // 当存在垂直收起行程（暂停态或竖屏播放态折叠）时，面板高度常驻为满行程高度（`bounds.height`），
        // 拖拽首帧、120Hz 滑动全程及静置均零尺寸变更，彻底消除 `UITableView`/`LazyVStack` 同步建行掉帧。
        let effectiveOffset: CGFloat = configuration.isCompactStacked && configuration.maxTravel > 0.5
            ? configuration.maxTravel
            : (isSheetHeightPinnedToMaxTravel ? configuration.maxTravel : outerOffset)
        let sheetHeight = max(bounds.height - sheetMinY + effectiveOffset, 0)
        let targetSheetFrame = CGRect(
            x: 0,
            y: sheetMinY,
            width: bounds.width,
            height: sheetHeight
        )

        if abs(outerScrollView.interactiveTopInset - topBarInset) > 0.01 {
            outerScrollView.interactiveTopInset = topBarInset
        }
        guard targetSheetFrame != lastAppliedSheetFrame else { return }
        lastAppliedSheetFrame = targetSheetFrame
        sheetView.frame = targetSheetFrame

        if let slideView {
            slideView.bounds = CGRect(
                x: 0,
                y: 0,
                width: bounds.width,
                height: sheetHeight
            )
            slideView.center = CGPoint(
                x: bounds.width / 2,
                y: sheetHeight / 2
            )
        }
    }
}

struct VideoDetailShellContentView: View {
    @MainActor
    final class State: ObservableObject {
        /// 内容顶部留白 = 播放器最大（expanded）高度。仅在旋转/比例变化时更新，
        /// 滚动时不变（滚动只改播放器实际高度或覆盖裁剪位置，不动内容区）。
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

        init() {
            contentTapGuard.attach(tabSwipeDriver: tabSwipeDriver)
        }

        func requestScrollAdjustment(tab: VideoDetailContentTab, offset: CGFloat) {
            scrollAdjustmentToken += 1
            scrollAdjustment = VideoDetailScrollAdjustment(
                tab: tab,
                offset: offset,
                token: scrollAdjustmentToken
            )
        }
    }

    let viewModel: VideoDetailViewModel
    @ObservedObject var updateGate: VideoDetailContentUpdateGate
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: State
    let layoutWidth: CGFloat
    let placesTopInsetInScrollContent: Bool
    let standardHorizontalInset: CGFloat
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

    var body: some View {
        let _ = updateGate.revision
        VideoDetailShellContentBody(
            viewModel: viewModel,
            runtimeSettings: runtimeSettings,
            state: state,
            layoutWidth: layoutWidth,
            placesTopInsetInScrollContent: placesTopInsetInScrollContent,
            standardHorizontalInset: standardHorizontalInset,
            interactiveMinimumPlayerHeight: interactiveMinimumPlayerHeight,
            contentRevision: updateGate.revision,
            selectedContentTab: $selectedContentTab,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics,
            onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker,
            onOpenCommentComposer: onOpenCommentComposer,
            onReply: onReply,
            onReplyInThread: onReplyInThread,
            openVideoOwnerRoute: openVideoOwnerRoute,
            onSelectedTabChange: onSelectedTabChange,
            onSelectionWillChange: onSelectionWillChange,
            onScrollOffsetChange: onScrollOffsetChange,
            onScrollPhaseChange: onScrollPhaseChange
        )
    }
}

private struct VideoDetailShellContentBody: View {
    let viewModel: VideoDetailViewModel
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var state: VideoDetailShellContentView.State
    let layoutWidth: CGFloat
    let placesTopInsetInScrollContent: Bool
    let standardHorizontalInset: CGFloat
    let interactiveMinimumPlayerHeight: CGFloat
    let contentRevision: Int
    @Binding var selectedContentTab: VideoDetailContentTab
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    let onReplyInThread: ((Comment, Comment) -> Void)?
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onSelectedTabChange: (VideoDetailContentTab) -> Void
    let onSelectionWillChange: (VideoDetailContentTab) -> Void
    let onScrollOffsetChange: (VideoDetailContentTab, CGFloat) -> Void
    let onScrollPhaseChange: (VideoDetailContentTab, ScrollPhase) -> Void

    var body: some View {
        let contentActionsSuppressed = state.suppressesInteractiveContentActions
        VideoDetailNativeContentTabView(
            selection: $selectedContentTab,
            layoutWidth: layoutWidth,
            topInset: state.topInset,
            standardHorizontalInset: standardHorizontalInset,
            bottomInset: state.bottomInset,
            scrollAdjustment: state.scrollAdjustment,
            mountsSecondaryContent: !runtimeSettings.defersVideoDetailSecondaryContent
            || state.mountsSecondaryContent,
            hidesBottomToolbar: state.hidesBottomToolbar,
            managesBottomToolbar: false,
            placesTopInsetInScrollContent: placesTopInsetInScrollContent,
            interactiveMinimumPlayerHeight: interactiveMinimumPlayerHeight,
            contentRevision: contentRevision,
            swipeTabSwitchEnabled: runtimeSettings.swipeTabSwitchEnabled,
            tabSwipeDriver: runtimeSettings.swipeTabSwitchEnabled ? state.tabSwipeDriver : nil,
            contentTapGuard: state.contentTapGuard,
            sheetDriver: state.sheetDriver,
            onOpenCommentComposer: { onOpenCommentComposer(nil) },
            onSelectionWillChange: onSelectionWillChange,
            onScrollOffsetChange: onScrollOffsetChange,
            onScrollPhaseChange: onScrollPhaseChange,
            summary: AnyView(
                VideoDetailLoadedDetailContentPage(
                    viewModel: viewModel,
                    detail: viewModel.detail,
                    layoutWidth: layoutWidth,
                    mountsSecondaryContent: false,
                    runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                    onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker,
                    showsRecommendations: false
                )
                .accessibilityIdentifier("video.detail.summary")
            ),
            commentsPage: { pageContext in
                let bvid = viewModel.detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
                return AnyView(
                    VideoDetailCommentsUIKitPage(
                        viewModel: viewModel,
                        onReply: { comment in
                            guard !state.suppressesInteractiveContentActions,
                                  state.contentTapGuard.shouldAllowContentTap()
                            else { return }
                            onReply(comment)
                        },
                        onReplyInThread: { rootComment, targetReply in
                            guard !state.suppressesInteractiveContentActions,
                                  state.contentTapGuard.shouldAllowContentTap()
                            else { return }
                            if let onReplyInThread {
                                onReplyInThread(rootComment, targetReply)
                            } else {
                                onReply(rootComment)
                            }
                        },
                        onComposeReply: { comment in
                            onOpenCommentComposer(comment)
                        },
                        onOpenCommentComposer: {
                            guard !state.suppressesInteractiveContentActions,
                                  state.contentTapGuard.shouldAllowContentTap()
                            else { return }
                            onOpenCommentComposer(nil)
                        },
                        context: pageContext
                    )
                    // 评论页绕过了 `VideoDetailContentPage`，点赞所需的 target 环境
                    // 需要在这里补上，否则行内点赞按钮会退化成不可点的角标。
                    .commentLikeTarget(
                        oid: viewModel.commentTarget?.oid,
                        type: viewModel.commentTarget?.type,
                        referer: bvid.isEmpty
                            ? "https://www.bilibili.com"
                            : "https://www.bilibili.com/video/\(bvid)"
                    )
                    .environment(
                        \.commentTimestampJumpContext,
                        viewModel.commentTimestampJumpContext
                    )
                    .environment(
                        \.commentModerationContext,
                        viewModel.makeCommentModerationContext()
                    )
                    .environment(
                        \.commentActionCoordinator,
                        viewModel.commentActionCoordinator
                    )
                )
            },
            content: { tab, mountsSecondaryContent in
                VideoDetailContentPage(
                    viewModel: viewModel,
                    layoutWidth: layoutWidth,
                    tab: tab,
                    mountsSecondaryContent: mountsSecondaryContent,
                    runtimeSettings: runtimeSettings.snapshot,
                    onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                    onShowFavoriteFolders: onShowFavoriteFolders,
                    onShowCoinPicker: onShowCoinPicker,
                    onReply: { comment in
                        guard !state.suppressesInteractiveContentActions,
                              state.contentTapGuard.shouldAllowContentTap()
                        else { return }
                        onReply(comment)
                    },
                    onReplyInThread: { rootComment, targetReply in
                        guard !state.suppressesInteractiveContentActions,
                              state.contentTapGuard.shouldAllowContentTap()
                        else { return }
                        if let onReplyInThread {
                            onReplyInThread(rootComment, targetReply)
                        } else {
                            onReply(rootComment)
                        }
                    },
                    showsSummary: false,
                    onComposeReply: { onOpenCommentComposer($0) },
                    onOpenCommentComposer: {
                        guard !state.suppressesInteractiveContentActions,
                              state.contentTapGuard.shouldAllowContentTap()
                        else { return }
                        onOpenCommentComposer(nil)
                    }
                )
            }
        )
        .allowsHitTesting(!contentActionsSuppressed)
        .environment(\.shouldAllowVideoRouteTap, {
            !state.suppressesInteractiveContentActions
                && state.contentTapGuard.shouldAllowContentTap()
        })
        .environment(\.openVideoOwnerRouteAction, openVideoOwnerRoute)
        .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
        .onChange(of: selectedContentTab) { _, tab in
            onSelectedTabChange(tab)
        }
        .background(VideoDetailTheme.background)
    }
}
