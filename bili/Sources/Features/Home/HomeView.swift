import CoreGraphics
import Foundation
import SwiftUI
import UIKit

/// Customizable options shown in the Home top-left switcher menu and selectable as the default launch page.
nonisolated enum HomePageOption: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case recommend
    case dailyPicks
    case popular
    case live
    case portraitStream

    static let defaultOrder: [Self] = [.recommend, .dailyPicks, .popular, .live, .portraitStream]
    static let defaultDefaultPage: Self = .recommend

    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommend: "推荐"
        case .dailyPicks: "每日必看"
        case .popular: "热门"
        case .live: "直播"
        case .portraitStream: "视频流"
        }
    }
    var systemImage: String {
        switch self {
        case .recommend: "wand.and.stars.inverse"
        case .dailyPicks: "sparkles"
        case .popular: "chart.line.uptrend.xyaxis"
        case .live: "dot.radiowaves.left.and.right"
        case .portraitStream: "play.square.stack"
        }
    }
    /// Base inline feed pages that back the Home tab itself; at least one must remain enabled.
    var isBaseFeedPage: Bool { self != .portraitStream }
    var asPageSelection: HomePageSelection? {
        switch self {
        case .recommend: .feed(.recommend)
        case .dailyPicks: .dailyPicks
        case .popular: .feed(.popular)
        case .live: .live
        case .portraitStream: nil
        }
    }

    static func normalizedVisibleOptions(_ rawValues: [String]?) -> [Self] {
        guard let rawValues else { return defaultOrder }
        var seen = Set<Self>()
        var result: [Self] = []
        for raw in rawValues {
            guard let option = Self(rawValue: raw), seen.insert(option).inserted else { continue }
            result.append(option)
        }
        if !result.contains(where: \.isBaseFeedPage) {
            result.insert(.recommend, at: 0)
        }
        return result
    }

    static func normalizedDefaultPage(_ rawValue: String?, visibleOptions: [Self]) -> Self {
        let normalizedVisible = normalizedVisibleOptions(visibleOptions.map(\.rawValue))
        if let rawValue, let option = Self(rawValue: rawValue), normalizedVisible.contains(option) {
            return option
        }
        return normalizedVisible.first(where: \.isBaseFeedPage) ?? normalizedVisible.first ?? defaultDefaultPage
    }

    static func fallbackBaseFeedPage(for visibleOptions: [Self], defaultPage: Self) -> HomePageSelection {
        if visibleOptions.contains(defaultPage), let selection = defaultPage.asPageSelection {
            return selection
        }
        return visibleOptions.compactMap(\.asPageSelection).first ?? .feed(.recommend)
    }

    static func homeMenuOptions(from visibleOptions: [Self], allowsPortraitStream: Bool) -> [Self] {
        let normalized = normalizedVisibleOptions(visibleOptions.map(\.rawValue))
        return allowsPortraitStream ? normalized : normalized.filter { $0 != .portraitStream }
    }

    init(pageSelection: HomePageSelection) {
        switch pageSelection {
        case .feed(.recommend): self = .recommend
        case .dailyPicks: self = .dailyPicks
        case .feed(.popular): self = .popular
        case .live: self = .live
        }
    }
}

nonisolated enum DefaultPortraitStreamLaunchDecision: Equatable, Sendable {
    case skipAndConsume
    case waitForActiveWindow
    case launchNow
}

nonisolated enum DefaultPortraitStreamLaunchPolicy {
    static func shouldShowColdLaunchCurtain(
        hasLaunchOverride: Bool,
        isPhoneIdiom: Bool,
        defaultPage: HomePageOption,
        visibleOptions: [HomePageOption]
    ) -> Bool {
        guard !hasLaunchOverride, isPhoneIdiom else { return false }
        return defaultPage == .portraitStream && visibleOptions.contains(.portraitStream)
    }

    static func decision(
        didConsume: Bool,
        hasLaunchOverride: Bool,
        isOnHomeRoot: Bool,
        defaultPage: HomePageOption,
        visibleOptions: [HomePageOption],
        isSceneActive: Bool,
        hasForegroundKeyWindow: Bool
    ) -> DefaultPortraitStreamLaunchDecision {
        guard !didConsume else { return .skipAndConsume }
        guard !hasLaunchOverride,
            defaultPage == .portraitStream,
            visibleOptions.contains(.portraitStream)
        else { return .skipAndConsume }
        guard isOnHomeRoot else { return .skipAndConsume }
        guard isSceneActive, hasForegroundKeyWindow else { return .waitForActiveWindow }
        return .launchNow
    }
}

nonisolated enum RootDefaultPortraitStreamTabPolicy {
    /// When Home is the first root tab and its default page is set to 「视频流」 on iPhone, hide the bottom TabBar
    /// across all root pages and surface all root pages in the unified top-left switcher menu.
    static func hidesRootTabBar(
        storedVisibleTabs: [AppTab] = AppTab.defaultVisibleTabs,
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption],
        isPhoneIdiom: Bool
    ) -> Bool {
        isPhoneIdiom
            && AppTab.normalizedVisibleTabs(storedVisibleTabs).first == .home
            && defaultHomePage == .portraitStream
            && visibleHomeOptions.contains(.portraitStream)
    }

    static func effectiveVisibleRootTabs(
        storedVisibleTabs: [AppTab],
        defaultHomePage: HomePageOption,
        visibleHomeOptions: [HomePageOption],
        isPhoneIdiom: Bool
    ) -> [AppTab] {
        if hidesRootTabBar(
            storedVisibleTabs: storedVisibleTabs,
            defaultHomePage: defaultHomePage, visibleHomeOptions: visibleHomeOptions, isPhoneIdiom: isPhoneIdiom)
        {
            return [.home]
        }
        return storedVisibleTabs
    }

    /// The visible root tab slot that hosts hidden root pages opened from the top-left switcher menu.
    static func hiddenPageHostTab(in displayedTabs: [AppTab]) -> AppTab {
        if displayedTabs.contains(.home) { return .home }
        return displayedTabs.first ?? .home
    }

    /// Root pages displayed in the top-left switcher menu (all default hidden root pages plus any extra
    /// tabs the user previously enabled on the bottom TabBar when suppressed).
    static func menuRootPages(storedVisibleTabs: [AppTab], effectiveVisibleTabs: [AppTab]) -> [AppTab] {
        var result = AppTab.hiddenDefaultRootPages(visibleTabs: effectiveVisibleTabs)
        if effectiveVisibleTabs == [.home] {
            for tab in AppTab.normalizedVisibleTabs(storedVisibleTabs)
            where tab.canHideFromRootTabBar && !effectiveVisibleTabs.contains(tab) && !result.contains(tab) {
                if let mineIndex = result.firstIndex(of: .mine) {
                    result.insert(tab, at: mineIndex)
                } else {
                    result.append(tab)
                }
            }
        }
        return result
    }

    /// Pages listed inside `RootHiddenPageTitleSwitcherMenu` (non-home pages plus `.home` when represented via Home options).
    static func switcherPages(hostTab: AppTab, hiddenPages: [AppTab]) -> [AppTab] {
        var result: [AppTab] = []
        if hostTab == .home || hiddenPages.contains(.home) {
            result.append(.home)
        }
        if hostTab != .home {
            result.append(hostTab)
        }
        for page in hiddenPages where !result.contains(page) {
            result.append(page)
        }
        return result
    }

    /// Non-home root pages listed below Home options inside `HomeTitleSwitcherMenu` and `PortraitFeedHomeSwitcherMenu`.
    static func homeMenuRootPages(hostTab: AppTab, hiddenPages: [AppTab]) -> [AppTab] {
        var result: [AppTab] = []
        if hostTab != .home {
            result.append(hostTab)
        }
        for page in hiddenPages where page != .home && !result.contains(page) {
            result.append(page)
        }
        return result
    }
}

nonisolated enum HomePageSelection: Equatable {
    case feed(HomeFeedMode)
    case dailyPicks
    case live
    static var menuOrder: [Self] { [.feed(.recommend), .dailyPicks, .feed(.popular), .live] }
    var title: String {
        switch self {
        case .feed(let mode): mode.title
        case .dailyPicks: "每日必看"
        case .live: "直播"
        }
    }
    var menuSystemImage: String {
        switch self {
        case .feed(let mode): mode.systemImage
        case .dailyPicks: "sparkles"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
    var toolbarSystemImage: String {
        switch self {
        case .feed(.recommend): "square.grid.2x2"
        case .dailyPicks: "sparkles"
        case .feed(.popular): "chart.line.uptrend.xyaxis"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}

nonisolated enum HomeTopBannerPresentationPolicy {
    static let minimumHitHeight: CGFloat = 44
    static func autoDismissSeconds(canUndo: Bool, isAssistiveTechnologyRunning: Bool) -> Double {
        if isAssistiveTechnologyRunning { return 7.0 }
        return canUndo ? 4.5 : 3.2
    }
}

nonisolated enum HomePageSwipeNavigationPolicy {
    static let horizontalAxisBias: CGFloat = 1.35
    static let dragDampingFactor: CGFloat = 0.42
    static let maxInteractiveDragOffset: CGFloat = 128
    static let commitDistanceFraction: CGFloat = 0.20
    static let minimumCommitDistance: CGFloat = 56
    static let commitVelocityThreshold: CGFloat = 360
    static let minimumFlickTranslation: CGFloat = 18
    static let cancelOppositeVelocityThreshold: CGFloat = 180
    static let incomingSlideOffset: CGFloat = 44
    static let duoVerticalRailTouchClearance: CGFloat = 76

    /// Ordered inline Home tab pages matching the user's configured order in `首页自定义` (excluding modal `视频流`).
    static func orderedPages(from visibleOptions: [HomePageOption]) -> [HomePageSelection] {
        HomePageOption.normalizedVisibleOptions(visibleOptions.map(\.rawValue)).compactMap(\.asPageSelection)
    }

    static func isSwipeActive(
        isEnabled: Bool,
        isDetailPathEmpty: Bool,
        orderedPages: [HomePageSelection]
    ) -> Bool {
        isEnabled && isDetailPathEmpty && orderedPages.count > 1
    }

    static func targetPage(
        from current: HomePageSelection,
        in orderedPages: [HomePageSelection],
        velocity: CGPoint,
        translation: CGPoint
    ) -> HomePageSelection? {
        let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
        let dx = useVelocity ? velocity.x : translation.x
        let dy = useVelocity ? velocity.y : translation.y
        guard abs(dx) > abs(dy) * horizontalAxisBias,
            let index = orderedPages.firstIndex(of: current)
        else { return nil }
        if dx < 0 {
            return index + 1 < orderedPages.count ? orderedPages[index + 1] : nil
        }
        if dx > 0 {
            return index > 0 ? orderedPages[index - 1] : nil
        }
        return nil
    }

    static func isMovingToNext(
        from current: HomePageSelection,
        to target: HomePageSelection,
        in orderedPages: [HomePageSelection]
    ) -> Bool {
        guard let currentIndex = orderedPages.firstIndex(of: current),
            let targetIndex = orderedPages.firstIndex(of: target)
        else { return true }
        return targetIndex > currentIndex
    }

    static func interactiveDragOffset(
        for rawTranslationX: CGFloat,
        movingToNext: Bool,
        containerWidth: CGFloat
    ) -> CGFloat {
        let directional = movingToNext ? min(0, rawTranslationX) : max(0, rawTranslationX)
        let maxTravel = min(max(containerWidth, 1) * 0.34, maxInteractiveDragOffset)
        let damped = directional * dragDampingFactor
        return min(max(damped, -maxTravel), maxTravel)
    }

    static func shouldCommitSwitch(
        movingToNext: Bool,
        translationX: CGFloat,
        velocityX: CGFloat,
        containerWidth: CGFloat
    ) -> Bool {
        let distanceThreshold = max(minimumCommitDistance, max(containerWidth, 1) * commitDistanceFraction)
        if movingToNext {
            if velocityX >= cancelOppositeVelocityThreshold { return false }
            if velocityX <= -commitVelocityThreshold, translationX <= -minimumFlickTranslation { return true }
            return translationX <= -distanceThreshold
        }
        if velocityX <= -cancelOppositeVelocityThreshold { return false }
        if velocityX >= commitVelocityThreshold, translationX >= minimumFlickTranslation { return true }
        return translationX >= distanceThreshold
    }
}

@MainActor final class HomePageSwipeDriver {
    private(set) var pendingCommittedSelection: HomePageSelection?
    private weak var activeHostView: UIView?
    private weak var activeSnapshotView: UIView?
    private weak var activeBackdropView: UIView?
    private var activeAnimator: UIViewPropertyAnimator?
    private var animationGeneration: UInt64 = 0

    func resolvedCurrentSelection(reported: HomePageSelection) -> HomePageSelection {
        if pendingCommittedSelection == reported {
            pendingCommittedSelection = nil
            return reported
        }
        return pendingCommittedSelection ?? reported
    }

    func syncReportedSelection(_ reported: HomePageSelection) {
        if pendingCommittedSelection == reported {
            pendingCommittedSelection = nil
        }
    }

    func recordCommittedSelection(_ selection: HomePageSelection) {
        pendingCommittedSelection = selection
    }

    func beginInteractiveDrag(on hostView: UIView, offsetX: CGFloat, reduceMotion: Bool) {
        stopActiveTransition(on: hostView)
        guard !reduceMotion else { return }
        activeHostView = hostView
        ensureBackdropView(behind: hostView)
        hostView.transform = CGAffineTransform(translationX: offsetX, y: 0)
    }

    func updateInteractiveDrag(on hostView: UIView, offsetX: CGFloat, reduceMotion: Bool) {
        guard !reduceMotion else { return }
        activeHostView = hostView
        ensureBackdropView(behind: hostView)
        hostView.transform = CGAffineTransform(translationX: offsetX, y: 0)
    }

    func cancelInteractiveDrag(on hostView: UIView?, velocityX: CGFloat, reduceMotion: Bool) {
        guard let hostView else {
            resetImmediately(on: nil)
            return
        }
        guard !reduceMotion else {
            resetImmediately(on: hostView)
            return
        }
        let currentX = hostView.transform.tx
        guard abs(currentX) > 0.5 else {
            resetImmediately(on: hostView)
            return
        }
        animationGeneration &+= 1
        let generation = animationGeneration
        let unitVelocity = min(max(-velocityX / currentX, 0), 12)
        let timing = UISpringTimingParameters(dampingRatio: 1.0, initialVelocity: CGVector(dx: unitVelocity, dy: 0))
        let animator = UIViewPropertyAnimator(duration: 0.22, timingParameters: timing)
        animator.isInterruptible = true
        activeAnimator = animator
        animator.addAnimations {
            hostView.transform = .identity
        }
        animator.addCompletion { [weak self, weak hostView] _ in
            guard let self, self.animationGeneration == generation else { return }
            self.cleanupTransitionArtifacts(hostView: hostView)
        }
        animator.startAnimation()
    }

    func commitSwitch(
        on hostView: UIView? = nil,
        to target: HomePageSelection,
        movingToNext: Bool,
        velocityX: CGFloat = 0,
        reduceMotion: Bool,
        onSelect: (HomePageSelection) -> Void
    ) {
        pendingCommittedSelection = target
        Haptics.light()
        if reduceMotion || hostView == nil {
            resetImmediately(on: hostView)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { onSelect(target) }
            return
        }
        guard let hostView else { return }
        stopActiveTransition(on: hostView)
        activeHostView = hostView
        let width = max(hostView.bounds.width, 1)
        let currentTransform = hostView.transform
        ensureBackdropView(behind: hostView)

        let snapshot: UIView?
        if let superview = hostView.superview, let captured = hostView.snapshotView(afterScreenUpdates: false) {
            captured.isUserInteractionEnabled = false
            captured.bounds = hostView.bounds
            captured.center = hostView.center
            captured.transform = currentTransform
            superview.insertSubview(captured, aboveSubview: hostView)
            activeSnapshotView = captured
            snapshot = captured
        } else {
            snapshot = nil
        }

        let incomingOffset: CGFloat = movingToNext ? width * 0.20 : -width * 0.20
        hostView.transform = CGAffineTransform(translationX: incomingOffset, y: 0)

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            onSelect(target)
        }

        animationGeneration &+= 1
        let generation = animationGeneration
        let exitX: CGFloat = movingToNext ? -width * 0.42 : width * 0.42
        let directionalVelocity = movingToNext ? max(0, -velocityX) : max(0, velocityX)
        let unitVelocity = min(directionalVelocity / max(abs(incomingOffset), 1), 10)

        // Defer the CoreAnimation spring by 1 runloop tick so SwiftUI finishes mounting the incoming tab
        // while the opaque GPU snapshot smoothly covers the swap—keeping every animation frame locked at 120Hz.
        DispatchQueue.main.async { [weak self, weak hostView, weak snapshot] in
            guard let self, self.animationGeneration == generation, let hostView else {
                snapshot?.removeFromSuperview()
                return
            }
            let timing = UISpringTimingParameters(
                dampingRatio: 1.0,
                initialVelocity: CGVector(dx: unitVelocity, dy: 0))
            let animator = UIViewPropertyAnimator(duration: 0.24, timingParameters: timing)
            animator.isInterruptible = true
            self.activeAnimator = animator
            animator.addAnimations {
                hostView.transform = .identity
                snapshot?.transform = CGAffineTransform(translationX: exitX, y: 0)
                snapshot?.alpha = 0
            }
            animator.addCompletion { [weak self, weak hostView, weak snapshot] _ in
                snapshot?.removeFromSuperview()
                guard let self, self.animationGeneration == generation else { return }
                self.cleanupTransitionArtifacts(hostView: hostView)
            }
            animator.startAnimation()
        }
    }

    func resetImmediately(on hostView: UIView? = nil) {
        animationGeneration &+= 1
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        activeSnapshotView?.removeFromSuperview()
        activeSnapshotView = nil
        activeBackdropView?.removeFromSuperview()
        activeBackdropView = nil
        (hostView ?? activeHostView)?.transform = .identity
    }

    private func stopActiveTransition(on hostView: UIView) {
        if activeAnimator != nil || activeSnapshotView != nil {
            animationGeneration &+= 1
            activeAnimator?.stopAnimation(true)
            activeAnimator = nil
            activeSnapshotView?.removeFromSuperview()
            activeSnapshotView = nil
            hostView.transform = .identity
        }
    }

    private func ensureBackdropView(behind hostView: UIView) {
        guard let superview = hostView.superview else { return }
        if let backdrop = activeBackdropView, backdrop.superview === superview {
            backdrop.frame = hostView.bounds
            return
        }
        activeBackdropView?.removeFromSuperview()
        let backdrop = UIView(frame: hostView.bounds)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.isUserInteractionEnabled = false
        backdrop.backgroundColor = .systemBackground
        superview.insertSubview(backdrop, belowSubview: hostView)
        activeBackdropView = backdrop
    }

    private func cleanupTransitionArtifacts(hostView: UIView?) {
        activeAnimator = nil
        activeSnapshotView?.removeFromSuperview()
        activeSnapshotView = nil
        activeBackdropView?.removeFromSuperview()
        activeBackdropView = nil
        (hostView ?? activeHostView)?.transform = .identity
    }
}

private struct HomePageSwipeGestureInstaller: UIViewRepresentable {
    let driver: HomePageSwipeDriver
    let isSwipeActive: Bool
    let currentSelection: HomePageSelection
    let orderedPages: [HomePageSelection]
    let usesDuoVerticalBar: Bool
    let reduceMotion: Bool
    let onSelect: (HomePageSelection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.attachOrDetachIfNeeded(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.driver.syncReportedSelection(currentSelection)
        context.coordinator.attachOrDetachIfNeeded(from: uiView)
        context.coordinator.syncEnabledState()
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: Coordinator) {
        uiView.onWindowChange = nil
        coordinator.detach()
    }

    final class ProbeView: UIView {
        var onWindowChange: (() -> Void)?
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?()
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private struct DragSession {
            let targetSelection: HomePageSelection
            let movingToNext: Bool
        }

        var parent: HomePageSwipeGestureInstaller
        var driver: HomePageSwipeDriver { parent.driver }
        private weak var attachedHostView: UIView?
        private weak var hostViewController: UIViewController?
        private lazy var panGesture: UIPanGestureRecognizer = {
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            gesture.maximumNumberOfTouches = 1
            gesture.cancelsTouchesInView = true
            gesture.delegate = self
            return gesture
        }()
        private var activeDragSession: DragSession?

        init(parent: HomePageSwipeGestureInstaller) {
            self.parent = parent
            super.init()
        }

        func attachOrDetachIfNeeded(from probeView: UIView) {
            guard probeView.window != nil,
                let hostVC = Self.resolveNavigationChildViewController(from: probeView),
                let hostView = hostVC.view
            else {
                detach()
                return
            }
            hostViewController = hostVC
            if attachedHostView !== hostView {
                detach()
                hostView.addGestureRecognizer(panGesture)
                attachedHostView = hostView
            }
            syncEnabledState()
        }

        func syncEnabledState() {
            panGesture.isEnabled = parent.isSwipeActive
            if !parent.isSwipeActive {
                activeDragSession = nil
                driver.resetImmediately(on: attachedHostView)
            }
        }

        func detach() {
            activeDragSession = nil
            let previousHostView = attachedHostView
            if let previousHostView {
                previousHostView.removeGestureRecognizer(panGesture)
            }
            attachedHostView = nil
            hostViewController = nil
            driver.resetImmediately(on: previousHostView)
        }

        private var isHostTopAndUnpresented: Bool {
            guard let hostVC = hostViewController else { return false }
            if let nav = hostVC.navigationController, nav.topViewController !== hostVC {
                return false
            }
            if hostVC.presentedViewController != nil
                || hostVC.navigationController?.presentedViewController != nil
                || hostVC.tabBarController?.presentedViewController != nil
            {
                return false
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard parent.isSwipeActive, isHostTopAndUnpresented, let hostView = attachedHostView else {
                return false
            }
            if parent.usesDuoVerticalBar {
                let loc = touch.location(in: hostView)
                if loc.x >= hostView.bounds.width - HomePageSwipeNavigationPolicy.duoVerticalRailTouchClearance {
                    return false
                }
            }
            var current: UIView? = touch.view
            while let view = current, view !== hostView {
                if view is UINavigationBar || view is UITabBar || view is UIToolbar {
                    return false
                }
                if view is UISegmentedControl || view is UISlider || view is UISwitch
                    || view is UITextField || view is UITextView
                {
                    return false
                }
                if let scrollView = view as? UIScrollView, scrollView.isScrollEnabled,
                    scrollView.contentSize.width > scrollView.bounds.width + 2 || scrollView.alwaysBounceHorizontal
                {
                    return false
                }
                current = view.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === panGesture,
                parent.isSwipeActive,
                isHostTopAndUnpresented,
                let hostView = attachedHostView
            else { return false }
            let coordinateView = hostView.superview ?? hostView
            let velocity = panGesture.velocity(in: coordinateView)
            let translation = panGesture.translation(in: coordinateView)
            let effectiveCurrent = driver.resolvedCurrentSelection(reported: parent.currentSelection)
            return HomePageSwipeNavigationPolicy.targetPage(
                from: effectiveCurrent,
                in: parent.orderedPages,
                velocity: velocity,
                translation: translation) != nil
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let hostView = attachedHostView else { return }
            // Read translation/velocity in hostView.superview so translating hostView itself never creates feedback jitter!
            let coordinateView = hostView.superview ?? hostView
            let containerWidth = max(hostView.bounds.width, 1)
            let translation = gesture.translation(in: coordinateView)
            let velocity = gesture.velocity(in: coordinateView)

            switch gesture.state {
            case .began:
                let effectiveCurrent = driver.resolvedCurrentSelection(reported: parent.currentSelection)
                guard
                    let target = HomePageSwipeNavigationPolicy.targetPage(
                        from: effectiveCurrent,
                        in: parent.orderedPages,
                        velocity: velocity,
                        translation: translation)
                else {
                    activeDragSession = nil
                    driver.resetImmediately(on: hostView)
                    return
                }
                let movingToNext = HomePageSwipeNavigationPolicy.isMovingToNext(
                    from: effectiveCurrent, to: target, in: parent.orderedPages)
                activeDragSession = DragSession(targetSelection: target, movingToNext: movingToNext)
                let offset = HomePageSwipeNavigationPolicy.interactiveDragOffset(
                    for: translation.x, movingToNext: movingToNext, containerWidth: containerWidth)
                driver.beginInteractiveDrag(on: hostView, offsetX: offset, reduceMotion: parent.reduceMotion)

            case .changed:
                guard let session = activeDragSession else { return }
                let offset = HomePageSwipeNavigationPolicy.interactiveDragOffset(
                    for: translation.x, movingToNext: session.movingToNext, containerWidth: containerWidth)
                driver.updateInteractiveDrag(on: hostView, offsetX: offset, reduceMotion: parent.reduceMotion)

            case .ended:
                guard let session = activeDragSession else {
                    driver.cancelInteractiveDrag(on: hostView, velocityX: velocity.x, reduceMotion: parent.reduceMotion)
                    return
                }
                activeDragSession = nil
                let shouldCommit =
                    parent.isSwipeActive
                    && isHostTopAndUnpresented
                    && parent.orderedPages.contains(session.targetSelection)
                    && HomePageSwipeNavigationPolicy.shouldCommitSwitch(
                        movingToNext: session.movingToNext,
                        translationX: translation.x,
                        velocityX: velocity.x,
                        containerWidth: containerWidth)
                if shouldCommit {
                    driver.commitSwitch(
                        on: hostView,
                        to: session.targetSelection,
                        movingToNext: session.movingToNext,
                        velocityX: velocity.x,
                        reduceMotion: parent.reduceMotion,
                        onSelect: parent.onSelect)
                } else {
                    driver.cancelInteractiveDrag(on: hostView, velocityX: velocity.x, reduceMotion: parent.reduceMotion)
                }

            case .cancelled, .failed:
                activeDragSession = nil
                driver.cancelInteractiveDrag(on: hostView, velocityX: velocity.x, reduceMotion: parent.reduceMotion)

            default:
                break
            }
        }

        private static func resolveNavigationChildViewController(from startView: UIView) -> UIViewController? {
            var responder: UIResponder? = startView
            var firstVC: UIViewController?
            while let current = responder {
                if let vc = current as? UIViewController {
                    if firstVC == nil { firstVC = vc }
                    if vc.parent is UINavigationController {
                        return vc
                    }
                }
                responder = current.next
            }
            return firstVC
        }
    }
}

nonisolated enum HomeFeedMode: String, CaseIterable, Hashable, Identifiable, Sendable {
    case recommend, popular
    var id: String { rawValue }
    var title: String { self == .recommend ? "推荐" : "热门" }
    var systemImage: String { self == .recommend ? "wand.and.stars.inverse" : "chart.line.uptrend.xyaxis" }
    func requiresRefreshAfterSwitch(from previousMode: HomeFeedMode, restoredContent: Bool) -> Bool {
        !(previousMode == .popular && self == .recommend && restoredContent)
    }
}

struct HomeFeedLaunchConfiguration {
    let autoOpenDetail: Bool
    let startVideo: VideoItem?
    let onVideoSelect: ((VideoItem) -> Void)?
    /// Card taps only: lets the root honor the home video playback mode for the current feed (Issue #78).
    /// Startup auto-open keeps `onVideoSelect`.
    var onFeedVideoSelect: ((VideoItem, HomeFeedMode) -> Void)? = nil
    /// Opens the dedicated 「视频流」 vertical swipe-feed mode from the Home switcher menu.
    var onOpenPortraitStream: (() -> Void)? = nil
}

@MainActor final class HomeFeedModeSwitcher {
    private var switchTask: Task<Void, Never>?
    var didAutoOpenDetail = false
    func switchMode(
        _ mode: HomeFeedMode, viewModel: HomeViewModel, scrollActions: HomeFeedScrollActions,
        nativeRefreshActionStore: HomeNativeRefreshActionStore
    ) {
        guard viewModel.mode != mode else { return }
        switchTask?.cancel()
        scrollActions.requestScrollToTop(animated: false)
        let nativeRefreshAction = nativeRefreshActionStore.action
        switchTask = Task { @MainActor in await viewModel.switchMode(mode, using: nativeRefreshAction) }
    }
    func openDetail(for video: VideoItem, onVideoSelect: ((VideoItem) -> Void)?, appendDetailPath: (VideoItem) -> Void)
    { if let onVideoSelect { onVideoSelect(video) } else { appendDetailPath(video) } }
    func openFirstDetailIfNeeded(
        launch: HomeFeedLaunchConfiguration, detailPathIsEmpty: Bool, videos: [VideoItem],
        appendDetailPath: (VideoItem) -> Void
    ) {
        guard launch.autoOpenDetail, !didAutoOpenDetail, detailPathIsEmpty,
            let video = launch.startVideo ?? videos.first
        else { return }
        didAutoOpenDetail = true
        openDetail(for: video, onVideoSelect: launch.onVideoSelect, appendDetailPath: appendDetailPath)
    }
    deinit { switchTask?.cancel() }
}

@MainActor struct HomeFeedScreenActionStore {
    let preload = HomeFeedPreloadActions()
    let mode = HomeFeedModeSwitcher()
    let scroll = HomeFeedScrollActions()
    let nativeRefresh = HomeNativeRefreshActionStore()
}

struct HomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.homeTopBarActions) private var topBarActions
    @Environment(\.visibleRootTabs) private var visibleRootTabs
    @Environment(\.hiddenRootMenuPages) private var hiddenRootMenuPages
    @Environment(\.visibleHomePageOptions) private var visibleHomePageOptions
    @Environment(\.defaultHomePageOption) private var defaultHomePageOption
    @Environment(\.homePageSwipeSwitchEnabled) private var homePageSwipeSwitchEnabled
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    let launchConfiguration: HomeFeedLaunchConfiguration
    let actionStore: HomeFeedScreenActionStore
    @ObservedObject private var viewModel: HomeViewModel
    @Binding var detailPath: NavigationPath
    @Binding var pageSelection: HomePageSelection
    @StateObject private var titleState = FeedChromeTitleState()
    @StateObject private var liveFeedHolder = LiveViewModelHolder()
    @StateObject private var dailyPicksHolder = DailyPicksViewModelHolder()
    @State private var pageSwipeDriver = HomePageSwipeDriver()
    init(
        viewModel: HomeViewModel, detailPath: Binding<NavigationPath>, pageSelection: Binding<HomePageSelection>,
        actionStore: HomeFeedScreenActionStore, launchConfiguration: HomeFeedLaunchConfiguration
    ) {
        self.viewModel = viewModel
        _detailPath = detailPath
        _pageSelection = pageSelection
        self.actionStore = actionStore
        self.launchConfiguration = launchConfiguration
    }
    var body: some View {
        let activeSelection: HomePageSelection =
            switch pageSelection {
            case .live: .live
            case .dailyPicks: .dailyPicks
            case .feed: .feed(viewModel.mode)
            }
        let hiddenTabs = hiddenRootMenuPages ?? AppTab.hiddenDefaultRootPages(visibleTabs: visibleRootTabs)
        let usesDuoVerticalInnerOverlay = HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay, usesDuoVerticalBar: usesDuoVerticalBar)
        let duoOverlayMenuOptions = HomePageOption.homeMenuOptions(
            from: visibleHomePageOptions, allowsPortraitStream: launchConfiguration.onOpenPortraitStream != nil)
        let orderedSwipePages = HomePageSwipeNavigationPolicy.orderedPages(from: visibleHomePageOptions)
        let isPageSwipeActive = HomePageSwipeNavigationPolicy.isSwipeActive(
            isEnabled: homePageSwipeSwitchEnabled,
            isDetailPathEmpty: detailPath.isEmpty,
            orderedPages: orderedSwipePages)
        Group {
            switch pageSelection {
            case .live:
                LiveFeedScreenContent(holder: liveFeedHolder)
            case .dailyPicks:
                DailyPicksScreenContent(
                    holder: dailyPicksHolder, detailPath: $detailPath, actionStore: actionStore,
                    launchConfiguration: launchConfiguration)
            case .feed:
                HomeFeedScreenContent(
                    viewModel: viewModel, detailPath: $detailPath, actionStore: actionStore,
                    launchConfiguration: launchConfiguration)
            }
        }
        .background(
            HomePageSwipeGestureInstaller(
                driver: pageSwipeDriver,
                isSwipeActive: isPageSwipeActive,
                currentSelection: activeSelection,
                orderedPages: orderedSwipePages,
                usesDuoVerticalBar: usesDuoVerticalBar,
                reduceMotion: reduceMotion,
                onSelect: selectPage)
        )
        .environment(\.feedChromeTitleState, titleState).contentMargins(.top, 12, for: .scrollContent)
            .safeAreaPadding(
                .top,
                (usesDuoVerticalBar && !usesDuoVerticalInnerOverlay)
                    ? RootFloatingFeedTitleLayout.inlineTopSafeAreaPadding : 0
            )
            .safeAreaBar(edge: .top, spacing: 0) {
                if usesDuoVerticalInnerOverlay {
                    ZStack {
                        HStack {
                            HomeTopBarProfileToolbarButton(actions: topBarActions, usesVerticalBar: false)
                                .frame(
                                    width: HomeTopBarAvatarLayoutPolicy.glassDiameter,
                                    height: HomeTopBarAvatarLayoutPolicy.glassDiameter)
                                .biliGlassEffect(interactive: true, in: Circle())
                            Spacer()
                        }
                        .padding(.leading, AdaptiveLayoutPolicy.expandedHorizontalInset)
                        if duoOverlayMenuOptions.count > 1 {
                            HomePadPageSwitcherToolbarControl(
                                selection: activeSelection, menuOptions: duoOverlayMenuOptions,
                                wrapsInGlassCapsule: true,
                                onSelect: selectPage,
                                onOpenPortraitStream: launchConfiguration.onOpenPortraitStream)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: HomeTopBarAvatarLayoutPolicy.glassDiameter)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topLeading) {
                if usesDuoVerticalBar && !usesDuoVerticalInnerOverlay {
                    HomeTitleSwitcherMenu(
                        selection: activeSelection, titleState: titleState, hiddenTabs: hiddenTabs,
                        visibleOptions: visibleHomePageOptions,
                        onSelect: selectPage, onOpenPortraitStream: launchConfiguration.onOpenPortraitStream,
                        onOpenRootPage: topBarActions.onOpenRootPage
                    )
                    .padding(.leading, AdaptiveLayoutPolicy.compactHorizontalInset)
                }
            }.toolbar {
                HomeTopBar(
                    selection: activeSelection, titleState: titleState,
                    hiddenTabs: hiddenTabs, visibleOptions: visibleHomePageOptions,
                    actions: topBarActions, liveViewModel: pageSelection == .live ? liveFeedHolder.viewModel : nil,
                    dailyPicksViewModel: pageSelection == .dailyPicks ? dailyPicksHolder.viewModel : nil,
                    usesDuoVerticalBar: usesDuoVerticalBar,
                    isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
                    onRefreshLive: { Task { await liveFeedHolder.refresh() } }, onSelect: selectPage,
                    onOpenPortraitStream: launchConfiguration.onOpenPortraitStream)
            }.toolbarVisibility(.visible, for: .navigationBar).onChange(of: pageSelection) { _, _ in titleState.reset()
            }.onChange(of: visibleHomePageOptions) { _, nextOptions in
                let allowedSelections = nextOptions.compactMap(\.asPageSelection)
                if !allowedSelections.contains(activeSelection) {
                    selectPage(HomePageOption.fallbackBaseFeedPage(for: nextOptions, defaultPage: defaultHomePageOption))
                }
            }
    }
    private func selectPage(_ selection: HomePageSelection) {
        pageSwipeDriver.recordCommittedSelection(selection)
        pageSelection = selection
        if case .feed(let mode) = selection {
            actionStore.mode.switchMode(
                mode, viewModel: viewModel, scrollActions: actionStore.scroll,
                nativeRefreshActionStore: actionStore.nativeRefresh)
        }
    }
}

struct HomeFeedScreenContent: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    @Environment(\.padGridColumnDensity) private var padGridColumnDensity
    @StateObject private var runtimeSettings = HomeRuntimeSettingsStore()
    @ObservedObject var viewModel: HomeViewModel
    @Binding var detailPath: NavigationPath
    let actionStore: HomeFeedScreenActionStore
    let launchConfiguration: HomeFeedLaunchConfiguration
    private var effectiveLayout: HomeFeedLayout {
        let base = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            runtimeSettings.homeFeedLayout, restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid)
        guard dynamicTypeSize.isAccessibilitySize else { return base }
        switch base {
        case .doubleColumn, .borderedDoubleColumn: return .singleColumn
        case .singleColumn, .borderedSingleColumn: return base
        }
    }
    private var preloadContext: HomeFeedPreloadContext {
        HomeFeedPreloadContext.current(from: dependencies)
    }
    private var contentActions: HomeFeedContentActions {
        let dependencies = self.dependencies
        let feedVideoSelect: ((VideoItem) -> Void)? = launchConfiguration.onFeedVideoSelect.map { select in
            { [viewModel, actionStore, dependencies] video in
                actionStore.preload.pauseVisiblePreload()
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies),
                    startsStandbyPrewarm: false)
                viewModel.recordRecommendClick(video)
                select(video, viewModel.mode)
            }
        }
        return HomeFeedContentActions(
            onVideoSelect: feedVideoSelect ?? launchConfiguration.onVideoSelect,
            onVideoTap: { video in
                actionStore.preload.pauseVisiblePreload()
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies),
                    startsStandbyPrewarm: false)
                viewModel.recordRecommendClick(video)
                actionStore.mode.openDetail(
                    for: video, onVideoSelect: launchConfiguration.onVideoSelect,
                    appendDetailPath: { detailPath.append($0) })
            }, onVideoPress: { video in
                actionStore.preload.beginPressedPreloadIfNeeded(
                    for: video, context: HomeFeedPreloadContext.current(from: dependencies))
            },
            onCardAppear: { video, index in
                viewModel.recordRecommendExposure(video, index: index)
                viewModel.scheduleImageLookahead(visibleIndex: index)
                actionStore.preload.recordVisibleCard(
                    video, index: index, allVideos: viewModel.videos,
                    context: HomeFeedPreloadContext.current(from: dependencies))
            }, onCardDisappear: { video in actionStore.preload.recordCardDisappearance(video) },
            onLoadMore: { video in await viewModel.loadMoreIfNeeded(current: video) },
            onRetryLoadMore: { await viewModel.retryLoadMore() },
            onRefreshFromLastSeenMarker: { actionStore.scroll.requestProgrammaticRefresh() },
            cardMenuActions: HomeVideoCardMenuActions(
                canAddWatchLater: dependencies.sessionStore.isLoggedIn,
                addToWatchLater: { video in await viewModel.addVideoToWatchLater(video) },
                openOwnerSpace: { owner in
                    if let openVideoOwnerRoute {
                        openVideoOwnerRoute(owner)
                    } else {
                        detailPath.append(owner)
                    }
                },
                onCopyText: { text, toast in
                    UIPasteboard.general.string = text
                    Haptics.success()
                    viewModel.presentTransientSuccessNotice(toast)
                }),
            recommendationFeedback: HomeRecommendationFeedbackPolicy.isAvailable(mode: viewModel.mode)
                ? HomeRecommendationFeedbackActions(
                    canSubmit: viewModel.canSubmitRecommendationFeedback,
                    canSynchronizeBlock: viewModel.canSynchronizeRecommendationBlock,
                    isBusy: viewModel.isSubmittingRecommendationFeedback,
                    submit: viewModel.performRecommendationFeedback, block: viewModel.blockRecommendationUP) : nil)
    }
    var body: some View {
        let layout = effectiveLayout
        HomeFeedNativeCollectionViewHost(
            viewModel: viewModel,
            scrollActions: actionStore.scroll,
            layout: layout,
            coverAspectRatio: videoCoverAspectRatio,
            padGridColumnDensity: padGridColumnDensity,
            actions: contentActions
        )
        .ignoresSafeArea()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .duoCoverFullWidthContainer()
        .background(layout.homeFeedBackground)
        .toolbarBackground(.hidden, for: .navigationBar)
        .overlay(alignment: .top) { topBannerOverlay }
        .task {
            runtimeSettings.bind(dependencies.libraryStore)
            await viewModel.loadInitial()
            actionStore.mode.openFirstDetailIfNeeded(
                launch: launchConfiguration, detailPathIsEmpty: detailPath.isEmpty, videos: viewModel.videos,
                appendDetailPath: { detailPath.append($0) })
        }
        .onChange(of: viewModel.videos.first?.id) { _, _ in
            actionStore.mode.openFirstDetailIfNeeded(
                launch: launchConfiguration, detailPathIsEmpty: detailPath.isEmpty, videos: viewModel.videos,
                appendDetailPath: { detailPath.append($0) })
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            StageOneBaselineMetricsStore.shared.markHomeFirstInteractive()
            actionStore.preload.resumeVisiblePreloadIfNeeded(context: preloadContext)
        }
    }
    private var topBannerOverlay: some View {
        let bannerTransition: AnyTransition =
            reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
        return Group {
            if let notice = viewModel.recommendationFeedbackNotice {
                HomeRecommendationFeedbackNoticeView(
                    notice: notice, isUndoing: viewModel.isSubmittingRecommendationFeedback,
                    onUndo: viewModel.canUndoRecommendationFeedback
                        ? { Task { await viewModel.undoLastRecommendationFeedback() } } : nil,
                    onDismiss: {
                        Haptics.light()
                        viewModel.clearRecommendationFeedbackNotice()
                    }
                ).transition(bannerTransition).accessibilityIdentifier(
                    "home.recommendation.feedbackMessage")
            } else if viewModel.pendingColdStartFreshCount > 0 {
                Button {
                    Haptics.light()
                    viewModel.applyPendingColdStartFreshVideos()
                    actionStore.scroll.requestScrollToTop(animated: !reduceMotion)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up").font(.caption.weight(.bold)).foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Text("有 \(viewModel.pendingColdStartFreshCount) 条新推荐")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                    }.foregroundStyle(.primary).padding(.horizontal, 16)
                        .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).padding(.top, 10).transition(bannerTransition)
                    .accessibilityIdentifier("home.coldStart.freshFeedBanner")
            }
        }.animation(reduceMotion ? nil : .smooth(duration: 0.24), value: viewModel.recommendationFeedbackNotice)
            .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: viewModel.pendingColdStartFreshCount > 0)
            .onChange(of: viewModel.pendingColdStartFreshCount) { oldCount, newCount in
                if oldCount == 0, newCount > 0 {
                    AccessibilityNotification.Announcement("有 \(newCount) 条新推荐，可轻点查看").post()
                }
            }
            .task(id: viewModel.recommendationFeedbackNotice) {
                guard let notice = viewModel.recommendationFeedbackNotice else { return }
                AccessibilityNotification.Announcement(notice.message).post()
                let isAssistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
                let delaySeconds = HomeTopBannerPresentationPolicy.autoDismissSeconds(
                    canUndo: viewModel.canUndoRecommendationFeedback, isAssistiveTechnologyRunning: isAssistive)
                try? await Task.sleep(for: .seconds(delaySeconds))
                if !Task.isCancelled {
                    viewModel.clearRecommendationFeedbackNotice()
                }
            }
    }
}

enum HomeRecommendationFeedbackNotice: Equatable {
    case success(String)
    case failure(String)
    var message: String {
        switch self {
        case .success(let message), .failure(let message): message
        }
    }
}

struct HomeRecommendationFeedbackNoticeView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    let notice: HomeRecommendationFeedbackNotice
    var isUndoing = false
    var onUndo: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    private var forcesOpaqueSurface: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        Group {
            switch notice {
            case .success(let message):
                HStack(spacing: 10) {
                    Button {
                        onDismiss?()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary).accessibilityHidden(true)
                            Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                            if onUndo == nil {
                                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }.frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if let onUndo {
                        Divider().frame(height: 16)
                        Button(action: onUndo) {
                            Text("撤销").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .padding(.horizontal, 12).frame(minHeight: 36).background(
                                    Color(.tertiarySystemFill), in: Capsule()
                                ).padding(.vertical, 4).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(isUndoing).accessibilityIdentifier("home.recommendation.undo")
                    }
                }.padding(.leading, 14).padding(.trailing, onUndo == nil ? 14 : 6)
                    .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                    .background {
                        if forcesOpaqueSurface {
                            Capsule().fill(Color(.secondarySystemGroupedBackground))
                        }
                    }
                    .biliGlassEffect(interactive: true, in: Capsule())
                    .overlay {
                        if forcesOpaqueSurface {
                            Capsule().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 1)
                        }
                    }
                    .accessibilityElement(children: .contain).accessibilityLabel(message)
                    .accessibilityAction(named: Text("关闭提示")) { onDismiss?() }
            case .failure(let message):
                Button {
                    onDismiss?()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange).accessibilityHidden(true)
                        Text(message).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                        Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }.padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(minHeight: HomeTopBannerPresentationPolicy.minimumHitHeight)
                        .background {
                            if forcesOpaqueSurface {
                                Capsule().fill(Color(.secondarySystemGroupedBackground))
                            }
                        }
                        .biliGlassEffect(interactive: true, in: Capsule())
                        .overlay {
                            if forcesOpaqueSurface {
                                Capsule().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 1)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(message).accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: Text("关闭提示")) { onDismiss?() }
            }
        }.padding(.top, 10).padding(.horizontal, 16)
    }
}
