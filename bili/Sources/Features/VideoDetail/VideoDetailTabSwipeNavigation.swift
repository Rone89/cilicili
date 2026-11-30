import CoreGraphics
import UIKit

/// Pure arbitration & threshold rules for horizontal swipe switching between
/// the Video Detail `简介` (`.detail`) and `评论` (`.comments`) tabs, together
/// with iOS 26/27 global swipe-back gating.
nonisolated enum VideoDetailTabSwipeNavigationPolicy {
    /// Horizontal velocity must dominate vertical velocity by this factor before
    /// claiming a touch from vertical scroll views (`简介` scroll / `评论` table).
    static let horizontalAxisBias: CGFloat = 1.25
    /// Minimum horizontal drag distance fraction of content width to commit a tab switch.
    static let commitDistanceFraction: CGFloat = 0.25
    /// Minimum flick speed (pt/s) in the target direction to commit even with a short drag.
    static let commitVelocityThreshold: CGFloat = 380
    /// Opposite flick speed (pt/s) that cancels a drag even if past `commitDistanceFraction`.
    static let cancelOppositeVelocityThreshold: CGFloat = 180
    /// Horizontal screen-coordinate travel (pt) beyond which a touch is treated as a swipe/drag
    /// rather than a tap, preventing accidental activation of full-width related video rows.
    static let tapCancelHorizontalTravelThreshold: CGFloat = 10
    /// Total screen-coordinate travel (pt) beyond which a touch can no longer fire a content tap.
    static let tapCancelTotalTravelThreshold: CGFloat = 14
    /// Cooldown window (seconds) after a suppressed drag or ended back gesture so a trailing
    /// `touchesEnded` dispatch on the same gesture cannot slip through as a tap.
    static let postDragTapSuppressionDuration: TimeInterval = 0.25

    /// Whether the navigation controller's system back gestures (global content pop &
    /// left-edge pop) are allowed on `selectedTab`.
    /// When the swipe-tab feature is enabled, ONLY `.detail` (`简介`) permits swipe-back;
    /// `.comments` reserves rightward swipes for returning to `.detail`.
    static func allowsSystemBackGesture(
        swipeTabSwitchEnabled: Bool,
        selectedTab: VideoDetailContentTab
    ) -> Bool {
        guard swipeTabSwitchEnabled else { return true }
        return selectedTab == .detail
    }

    /// Evaluates `gestureRecognizerShouldBegin` for system back pan gestures.
    /// Rejects leftward and predominantly vertical pans so swiping left to `.comments`
    /// and scrolling vertically never compete with system back gestures.
    /// Prefers cumulative `translation` over noisy low-speed `velocity` on deliberate drags,
    /// and allows unpopulated zero initial samples from UIKit's rightward-only back pan
    /// recognizers (`interactivePopGestureRecognizer` / `interactiveContentPopGestureRecognizer`).
    static func shouldBeginSystemBackGesture(
        swipeTabSwitchEnabled: Bool,
        selectedTab: VideoDetailContentTab,
        velocity: CGPoint?,
        translation: CGPoint? = nil,
        isEdgeBackGesture: Bool = false
    ) -> Bool {
        guard allowsSystemBackGesture(
            swipeTabSwitchEnabled: swipeTabSwitchEnabled,
            selectedTab: selectedTab
        ) else {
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
            // On iOS 26/27, `_UIParallaxTransitionPanGestureRecognizer` (backing both edge and
            // global content pop) filters for rightward movement internally and may query
            // `gestureRecognizerShouldBegin` while public translation/velocity are still `.zero`.
            return true
        }
        if isEdgeBackGesture {
            return dx >= 0 && abs(dx) >= abs(dy)
        }
        return dx > 0 && abs(dx) > abs(dy)
    }

    /// Resolves the destination tab for a horizontal pan gesture starting on `currentTab`.
    /// Returns `nil` when the pan is mostly vertical or moving in an unavailable direction
    /// (e.g. rightward on `.detail`, which must yield to global swipe-back, or leftward on `.comments`).
    static func targetTab(
        forSwipeFrom currentTab: VideoDetailContentTab,
        velocity: CGPoint,
        translation: CGPoint
    ) -> VideoDetailContentTab? {
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        guard abs(dx) > abs(dy) * horizontalAxisBias else {
            return nil
        }

        switch currentTab {
        case .detail:
            return dx < 0 ? .comments : nil
        case .comments:
            return dx > 0 ? .detail : nil
        }
    }

    /// Clamps live drag translation so pages never overscroll past `[0, width]` or `[-width, 0]`.
    static func clampedDragOffset(
        for rawTranslationX: CGFloat,
        from currentTab: VideoDetailContentTab,
        containerWidth: CGFloat
    ) -> CGFloat {
        let width = max(containerWidth, 1)
        switch currentTab {
        case .detail:
            return min(max(rawTranslationX, -width), 0)
        case .comments:
            return min(max(rawTranslationX, 0), width)
        }
    }

    /// Decides whether releasing a horizontal drag should commit switching to the opposite tab.
    static func shouldCommitTabSwitch(
        from currentTab: VideoDetailContentTab,
        translationX: CGFloat,
        velocityX: CGFloat,
        containerWidth: CGFloat
    ) -> Bool {
        let width = max(containerWidth, 1)
        switch currentTab {
        case .detail:
            if velocityX <= -commitVelocityThreshold {
                return true
            }
            if velocityX >= cancelOppositeVelocityThreshold {
                return false
            }
            return translationX <= -width * commitDistanceFraction
        case .comments:
            if velocityX >= commitVelocityThreshold {
                return true
            }
            if velocityX <= -cancelOppositeVelocityThreshold {
                return false
            }
            return translationX >= width * commitDistanceFraction
        }
    }

    /// Computes horizontal page X translation during an interactive swipe or spring settle.
    static func pageOffsetX(
        for tab: VideoDetailContentTab,
        selection: VideoDetailContentTab,
        dragOffset: CGFloat,
        isTransitionActive: Bool,
        containerWidth: CGFloat
    ) -> CGFloat {
        guard isTransitionActive else { return 0 }
        let width = max(containerWidth, 1)
        let baseOffset: CGFloat
        if tab == selection {
            baseOffset = 0
        } else if tab == .detail {
            baseOffset = -width
        } else {
            baseOffset = width
        }
        return baseOffset + dragOffset
    }
}

/// Pure UIKit GPU transform driver for 120Hz zero-SwiftUI-redraw horizontal swiping
/// between the `简介` and `评论` UIKit page slide layers.
///
/// Intentionally NOT an `ObservableObject`: dragging updates `CGAffineTransform` directly
/// on the two registered child `slideView` layers (`0` SwiftUI `body` evaluations, `0` `updateUIView`
/// calls per frame), and releasing runs a velocity-matched `UIViewPropertyAnimator` on the
/// CoreAnimation render server before syncing SwiftUI `selection` on completion.
///
/// Both registered views MUST be child subviews inside their `UIViewRepresentable` root
/// containers so SwiftUI's `PlatformViewHost` never overwrites our `isHidden` or `transform`.
@MainActor
final class VideoDetailTabSwipeDriver {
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

    /// Returns the logically active tab, including during the spring settle tail after
    /// lifting a finger to commit a tab switch or while SwiftUI is catching up with the
    /// committed selection. Prevents immediate follow-up global swipe-back gestures from
    /// being rejected at `touchDown` right after swiping from `评论` back to `简介`.
    func effectiveSelectedTab(fallback: VideoDetailContentTab) -> VideoDetailContentTab {
        if activeAnimator != nil, let pendingFinalTab {
            return pendingFinalTab
        }
        if let pendingCommittedTab {
            return pendingCommittedTab
        }
        return fallback
    }

    func registerDetailViews(
        slideView: UIView,
        scrollView: UIScrollView,
        hostingView: UIView?,
        isActive: Bool,
        alignScrollOffset: ((CGFloat) -> Void)? = nil
    ) {
        detailSlideView = slideView
        detailScrollView = scrollView
        detailHostingView = hostingView
        detailAlignScrollOffset = alignScrollOffset
        let effectiveActive = resolvedActiveState(for: .detail, reportedIsActive: isActive)
        if effectiveActive {
            lastAppliedSelectedTab = .detail
        }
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
        slideView: UIView,
        tableView: UIScrollView,
        isActive: Bool,
        alignScrollOffset: ((CGFloat) -> Void)? = nil
    ) {
        commentsSlideView = slideView
        commentsTableView = tableView
        commentsAlignScrollOffset = alignScrollOffset
        let effectiveActive = resolvedActiveState(for: .comments, reportedIsActive: isActive)
        if effectiveActive {
            lastAppliedSelectedTab = .comments
        }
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
            // An external tab change (e.g., tapping the bottom segmented picker) supersedes
            // any in-flight swipe commit shield.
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
        case .detail, .comments:
            return detailSlideView != nil && commentsSlideView != nil
        }
    }

    /// Starts an interactive horizontal drag with pure UIKit transforms (0 SwiftUI rebuilds).
    func beginInteractiveDrag(
        from startTab: VideoDetailContentTab,
        to targetTab: VideoDetailContentTab,
        containerWidth: CGFloat,
        targetScrollOffset: CGFloat?
    ) {
        finalizeActiveAnimatorImmediatelyIfNeeded()
        pendingCommittedTab = nil
        pendingConfirmationTabs.removeAll()
        isTransitionActive = true

        if let targetScrollOffset {
            alignIncomingScrollOffsetDirectly(
                targetScrollOffset,
                for: targetTab
            )
        }

        // Unhide both UIKit slide layers and disable inner scroll hit-testing while sliding.
        // Force synchronous cell/content layout on the newly unhidden incoming page before
        // frame 0 commits so the opposite tab is immediately visible from the first drag pixel.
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
            offset: 0,
            from: startTab,
            containerWidth: containerWidth
        )
    }

    /// 120Hz hot path: writes two GPU translation matrices only (~0.03ms CPU, 0 SwiftUI work).
    func updateInteractiveDrag(
        offset: CGFloat,
        from startTab: VideoDetailContentTab,
        containerWidth: CGFloat
    ) {
        let detailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail,
            selection: startTab,
            dragOffset: offset,
            isTransitionActive: true,
            containerWidth: containerWidth
        )
        let commentsX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .comments,
            selection: startTab,
            dragOffset: offset,
            isTransitionActive: true,
            containerWidth: containerWidth
        )
        detailSlideView?.transform = CGAffineTransform(translationX: detailX, y: 0)
        commentsSlideView?.transform = CGAffineTransform(translationX: commentsX, y: 0)
    }

    /// Runs a velocity-matched native CoreAnimation spring to settle on `finalTab`, then
    /// reconciles SwiftUI `selection` after the GPU glide finishes so frame 0 never hitches.
    func finishInteractiveDrag(
        shouldCommit: Bool,
        from startTab: VideoDetailContentTab,
        to targetTab: VideoDetailContentTab,
        currentOffset: CGFloat,
        velocityX: CGFloat,
        containerWidth: CGFloat,
        commitSelection: @escaping () -> Void
    ) {
        let width = max(containerWidth, 1)
        let finalTab = shouldCommit ? targetTab : startTab
        let finalDetailX: CGFloat = (finalTab == .detail) ? 0 : -width
        let finalCommentsX: CGFloat = (finalTab == .comments) ? 0 : width

        let currentDetailX = VideoDetailTabSwipeNavigationPolicy.pageOffsetX(
            for: .detail,
            selection: startTab,
            dragOffset: currentOffset,
            isTransitionActive: true,
            containerWidth: width
        )
        let signedDelta = finalDetailX - currentDetailX
        guard abs(signedDelta) > 0.5 else {
            completeTransition(
                finalTab: finalTab,
                commitCallback: shouldCommit ? commitSelection : nil
            )
            return
        }

        let unitVelocity = min(max(velocityX / signedDelta, 0), 18)
        let timing = UISpringTimingParameters(
            dampingRatio: 1.0,
            initialVelocity: CGVector(dx: unitVelocity, dy: 0)
        )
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
            self.completeTransition(
                finalTab: finalTab,
                commitCallback: shouldCommit ? commitSelection : nil
            )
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

    private func resolvedActiveState(
        for tab: VideoDetailContentTab,
        reportedIsActive: Bool
    ) -> Bool {
        guard let pendingCommittedTab else {
            return reportedIsActive
        }
        let expectedActive = (pendingCommittedTab == tab)
        if reportedIsActive == expectedActive {
            pendingConfirmationTabs.remove(tab)
            if pendingConfirmationTabs.isEmpty {
                self.pendingCommittedTab = nil
            }
            return reportedIsActive
        }
        return expectedActive
    }

    private func completeTransition(
        finalTab: VideoDetailContentTab,
        commitCallback: (() -> Void)?
    ) {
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

    private func applySteadyStateToDetail(isActive: Bool) {
        detailSlideView?.transform = .identity
        detailSlideView?.isHidden = !isActive
        detailSlideView?.isUserInteractionEnabled = isActive
        detailSlideView?.accessibilityElementsHidden = !isActive
        detailScrollView?.accessibilityElementsHidden = !isActive
        detailHostingView?.isHidden = !isActive
        detailHostingView?.accessibilityElementsHidden = !isActive
    }

    private func applySteadyStateToComments(isActive: Bool) {
        commentsSlideView?.transform = .identity
        commentsSlideView?.isHidden = !isActive
        commentsSlideView?.isUserInteractionEnabled = isActive
        commentsSlideView?.accessibilityElementsHidden = !isActive
        commentsTableView?.isHidden = !isActive
        commentsTableView?.isUserInteractionEnabled = isActive
        commentsTableView?.accessibilityElementsHidden = !isActive
    }

    private func alignIncomingScrollOffsetDirectly(
        _ virtualOffset: CGFloat,
        for tab: VideoDetailContentTab
    ) {
        let normalized = max(virtualOffset, 0)
        switch tab {
        case .detail:
            if let detailAlignScrollOffset {
                detailAlignScrollOffset(normalized)
                return
            }
            guard let scrollView = detailScrollView else { return }
            if abs(scrollView.contentOffset.y - normalized) > 0.5 {
                scrollView.setContentOffset(
                    CGPoint(x: scrollView.contentOffset.x, y: normalized),
                    animated: false
                )
            }
        case .comments:
            if let commentsAlignScrollOffset {
                commentsAlignScrollOffset(normalized)
                return
            }
            guard let tableView = commentsTableView else { return }
            let targetY = normalized - tableView.contentInset.top
            if abs(tableView.contentOffset.y - targetY) > 0.5 {
                tableView.setContentOffset(
                    CGPoint(x: tableView.contentOffset.x, y: targetY),
                    animated: false
                )
            }
        }
    }
}

/// UIKit pan gesture coordinator attached to the Video Detail host view for 120Hz
/// finger-tracking horizontal tab switches with deterministic scroll/back arbitration.
@MainActor
final class VideoDetailHorizontalTabSwipeController: NSObject, UIGestureRecognizerDelegate {
    let panGestureRecognizer: UIPanGestureRecognizer

    private let driver: VideoDetailTabSwipeDriver
    private let isEnabled: () -> Bool
    private let currentTab: () -> VideoDetailContentTab
    private let playerFrame: () -> CGRect
    private let contentFrame: () -> CGRect
    private let onPrepareTargetScrollOffset: (VideoDetailContentTab) -> CGFloat?
    private let onCommitTab: (VideoDetailContentTab) -> Void

    private var activeDragStartTab: VideoDetailContentTab?
    private var activeDragTargetTab: VideoDetailContentTab?
    private var activeDragCurrentOffset: CGFloat = 0

    init(
        driver: VideoDetailTabSwipeDriver,
        isEnabled: @escaping () -> Bool,
        currentTab: @escaping () -> VideoDetailContentTab,
        playerFrame: @escaping () -> CGRect,
        contentFrame: @escaping () -> CGRect,
        onPrepareTargetScrollOffset: @escaping (VideoDetailContentTab) -> CGFloat?,
        onCommitTab: @escaping (VideoDetailContentTab) -> Void
    ) {
        self.driver = driver
        self.isEnabled = isEnabled
        self.currentTab = currentTab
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

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              isEnabled(),
              let hostView = panGestureRecognizer.view
        else {
            return false
        }

        let location = touch.location(in: hostView)
        if playerFrame().contains(location) {
            return false
        }
        let contentBounds = contentFrame()
        if !contentBounds.isEmpty, !contentBounds.contains(location) {
            return false
        }
        if Self.shouldIgnoreTouch(on: touch.view, within: hostView) {
            return false
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              isEnabled(),
              let hostView = panGestureRecognizer.view
        else {
            return false
        }

        driver.finalizeActiveAnimatorImmediatelyIfNeeded()
        let startTab = currentTab()
        let velocity = panGestureRecognizer.velocity(in: hostView)
        let translation = panGestureRecognizer.translation(in: hostView)
        guard let targetTab = VideoDetailTabSwipeNavigationPolicy.targetTab(
            forSwipeFrom: startTab,
            velocity: velocity,
            translation: translation
        ) else {
            return false
        }

        activeDragStartTab = startTab
        activeDragTargetTab = targetTab
        activeDragCurrentOffset = 0
        return true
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
              isEnabled(),
              let hostView = panGestureRecognizer.view,
              let scrollView = otherGestureRecognizer.view as? UIScrollView,
              otherGestureRecognizer === scrollView.panGestureRecognizer,
              scrollView.isDescendant(of: hostView),
              !Self.isHorizontallyScrollable(scrollView)
        else {
            return false
        }
        return true
    }

    // MARK: - Pan Handling

    @objc
    private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let width = resolvedContainerWidth(in: gesture.view)

        switch gesture.state {
        case .began:
            guard let startTab = activeDragStartTab, let targetTab = activeDragTargetTab else {
                return
            }
            guard driver.canAnimateInteractiveSwipe(to: targetTab) else {
                activeDragStartTab = nil
                activeDragTargetTab = nil
                onCommitTab(targetTab)
                return
            }
            let targetScrollOffset = onPrepareTargetScrollOffset(targetTab)
            driver.beginInteractiveDrag(
                from: startTab,
                to: targetTab,
                containerWidth: width,
                targetScrollOffset: targetScrollOffset
            )
            let clamped = VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: gesture.translation(in: gesture.view).x,
                from: startTab,
                containerWidth: width
            )
            activeDragCurrentOffset = clamped
            driver.updateInteractiveDrag(
                offset: clamped,
                from: startTab,
                containerWidth: width
            )

        case .changed:
            guard let startTab = activeDragStartTab else { return }
            let clamped = VideoDetailTabSwipeNavigationPolicy.clampedDragOffset(
                for: gesture.translation(in: gesture.view).x,
                from: startTab,
                containerWidth: width
            )
            activeDragCurrentOffset = clamped
            driver.updateInteractiveDrag(
                offset: clamped,
                from: startTab,
                containerWidth: width
            )

        case .ended, .cancelled, .failed:
            guard let startTab = activeDragStartTab, let targetTab = activeDragTargetTab else {
                driver.resetImmediately()
                return
            }
            let currentOffset = activeDragCurrentOffset
            activeDragStartTab = nil
            activeDragTargetTab = nil
            activeDragCurrentOffset = 0

            let rawX = gesture.translation(in: gesture.view).x
            let velocityX = gesture.velocity(in: gesture.view).x
            let shouldCommit = gesture.state == .ended
                && VideoDetailTabSwipeNavigationPolicy.shouldCommitTabSwitch(
                    from: startTab,
                    translationX: rawX,
                    velocityX: velocityX,
                    containerWidth: width
                )
            driver.finishInteractiveDrag(
                shouldCommit: shouldCommit,
                from: startTab,
                to: targetTab,
                currentOffset: currentOffset,
                velocityX: velocityX,
                containerWidth: width
            ) { [weak self] in
                self?.onCommitTab(targetTab)
            }

        default:
            break
        }
    }

    private func resolvedContainerWidth(in view: UIView?) -> CGFloat {
        let frameWidth = contentFrame().width
        if frameWidth > 1 {
            return frameWidth
        }
        return max(view?.bounds.width ?? 390, 1)
    }

    static func isHorizontallyScrollable(_ scrollView: UIScrollView) -> Bool {
        let visibleWidth = scrollView.bounds.width
            - scrollView.adjustedContentInset.left
            - scrollView.adjustedContentInset.right
        return scrollView.contentSize.width > max(visibleWidth, 0) + 1
    }

    private static func shouldIgnoreTouch(on view: UIView?, within hostView: UIView) -> Bool {
        var cursor = view
        while let current = cursor, current !== hostView {
            if current is UISlider
                || current is UISegmentedControl
                || current is UIToolbar
                || current is UINavigationBar {
                return true
            }
            if let scrollView = current as? UIScrollView,
               isHorizontallyScrollable(scrollView) {
                return true
            }
            cursor = current.superview
        }
        return false
    }
}

/// Zero-SwiftUI-redraw synchronous tap guard shared between the Video Detail UIKit
/// gesture layer (`VideoDetailRotationBridgeViewController`, `VideoDetailInteractiveScrollHost`)
/// and SwiftUI link/action closures (`VideoRouteLink`, `VideoOwnerRouteLink`, comment reply).
///
/// Intentionally NOT an `ObservableObject`: updating touch travel or system-back state
/// causes zero SwiftUI `body` evaluations during 120Hz scrolling, swiping, or interactive pops.
@MainActor
final class VideoDetailContentTapGuard {
    private let now: () -> TimeInterval
    private weak var tabSwipeDriver: VideoDetailTabSwipeDriver?

    private(set) var isSystemBackGestureActive = false
    private var isTouchActive = false
    private var didCurrentTouchExceedTapSlop = false
    private var lastSuppressedTouchEndTimestamp: TimeInterval?
    private var lastSystemBackGestureEndTimestamp: TimeInterval?

    init(now: @escaping () -> TimeInterval = { CACurrentMediaTime() }) {
        self.now = now
    }

    func attach(tabSwipeDriver: VideoDetailTabSwipeDriver) {
        self.tabSwipeDriver = tabSwipeDriver
    }

    func beginTouch() {
        isTouchActive = true
        didCurrentTouchExceedTapSlop = false
        lastSuppressedTouchEndTimestamp = nil
        if !isSystemBackGestureActive {
            lastSystemBackGestureEndTimestamp = nil
        }
    }

    func recordTouchMovement(maxHorizontalTravel: CGFloat, maxTotalTravel: CGFloat) {
        if maxHorizontalTravel > VideoDetailTabSwipeNavigationPolicy.tapCancelHorizontalTravelThreshold
            || maxTotalTravel > VideoDetailTabSwipeNavigationPolicy.tapCancelTotalTravelThreshold {
            didCurrentTouchExceedTapSlop = true
        }
    }

    func endTouch() {
        isTouchActive = false
        if didCurrentTouchExceedTapSlop {
            lastSuppressedTouchEndTimestamp = now()
        }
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
            if wasActive {
                lastSystemBackGestureEndTimestamp = now()
            }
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
        if isSystemBackGestureActive {
            return false
        }
        if tabSwipeDriver?.isTransitionActive == true {
            return false
        }
        if isTouchActive, didCurrentTouchExceedTapSlop {
            return false
        }
        let currentTime = now()
        let suppressionDuration = VideoDetailTabSwipeNavigationPolicy.postDragTapSuppressionDuration
        if let suppressedAt = lastSuppressedTouchEndTimestamp,
           currentTime - suppressedAt <= suppressionDuration {
            return false
        }
        if let backEndedAt = lastSystemBackGestureEndTimestamp,
           currentTime - backEndedAt <= suppressionDuration {
            return false
        }
        return true
    }
}

/// Passive UIKit gesture observer that tracks physical window-space touch displacement
/// without ever claiming, delaying, or cancelling touches. Always ends in `.failed` so
/// it never interferes with scrolls, taps, context menus, tab swipes, or system back pops.
@MainActor
final class VideoDetailTouchTravelObserverGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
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
        // Measure in window coordinates (`in: nil`) so translation of `slideView` or
        // the navigation controller during an interactive pop never masks finger travel.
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
        tapGuard?.recordTouchMovement(
            maxHorizontalTravel: maxHorizontalTravel,
            maxTotalTravel: maxTotalTravel
        )
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
