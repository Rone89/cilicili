import SwiftUI
import UIKit

enum RootTabBarPlacementPolicy {
    static func usesCompactBottomTabBar(userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        userInterfaceIdiom == .pad
    }

    /// Forces SwiftUI to rebuild `UITabBarController` when `Tab(role: .search)` is added or removed,
    /// preventing UIKit's floating tab bar from keeping a stale trailing detached-capsule slot and
    /// splitting the new last plain tab (e.g. `历史`) on scroll-down minimization.
    static func usesSearchTabRole(in displayedTabs: [AppTab]) -> Bool {
        displayedTabs.contains(.search)
    }

    static func syncPadBottomTabBarPlacement(
        on tabBarController: UITabBarController, window: UIWindow?
    ) {
        guard let window,
            usesCompactBottomTabBar(userInterfaceIdiom: window.traitCollection.userInterfaceIdiom)
        else { return }
        let hasCompactOverride =
            tabBarController.traitOverrides.contains(UITraitHorizontalSizeClass.self)
            && tabBarController.traitOverrides.horizontalSizeClass == .compact
        if !hasCompactOverride {
            UIView.performWithoutAnimation {
                tabBarController.traitOverrides.horizontalSizeClass = .compact
                tabBarController.updateTraitsIfNeeded()
            }
        }
        let windowSizeClass = window.traitCollection.horizontalSizeClass
        var seen = Set<ObjectIdentifier>()
        var childControllers: [UIViewController] = []
        for candidate in (tabBarController.viewControllers ?? [])
            + tabBarController.tabs.compactMap(\.viewController)
        {
            if seen.insert(ObjectIdentifier(candidate)).inserted {
                childControllers.append(candidate)
            }
        }
        for child in childControllers {
            if windowSizeClass == .regular {
                let hasRegularOverride =
                    child.traitOverrides.contains(UITraitHorizontalSizeClass.self)
                    && child.traitOverrides.horizontalSizeClass == .regular
                if !hasRegularOverride {
                    child.traitOverrides.horizontalSizeClass = .regular
                }
            } else if child.traitOverrides.contains(UITraitHorizontalSizeClass.self) {
                child.traitOverrides.remove(UITraitHorizontalSizeClass.self)
            }
        }
    }
}

extension View {
    /// Coordinates root `UITabBar` push/pop visibility via `UITabBarController.setTabBarHidden`.
    ///
    /// IMPORTANT: Do NOT add `.toolbarVisibility(.hidden, for: .tabBar)` or `.toolbar(.hidden, for: .tabBar)`
    /// on pushed secondary/detail views. Mixing declarative `.toolbarVisibility(.hidden, for: .tabBar)` with
    /// `setTabBarHidden` detaches `UITabBarController._observingScrollView` on pop (breaking scroll-minimization),
    /// while relying on `.toolbarVisibility(.hidden, for: .tabBar)` alone causes the TabBar to flash in abruptly
    /// after the pop transition completes.
    @ViewBuilder func coordinatesRootTabBarTransitions(
        isDetailPresented: Bool, isEnabled: Bool = true, hidesRootTabBar: Bool = false,
        tabBarColorScheme: ColorScheme? = nil,
        displayedTabs: [AppTab] = [], showsTabBarLabels: Bool? = nil,
        onRootTabTap: (() -> Void)? = nil, capturesSelectedTabTap: Bool = false, isSearchTab: Bool = false
    ) -> some View {
        if isEnabled {
            background(
                NativeRootTabBarTransitionSource(
                    isDetailPresented: isDetailPresented, hidesRootTabBar: hidesRootTabBar,
                    tabBarColorScheme: tabBarColorScheme,
                    displayedTabs: displayedTabs, showsTabBarLabels: showsTabBarLabels,
                    onRootTabTap: onRootTabTap,
                    capturesSelectedTabTap: capturesSelectedTabTap, isSearchTab: isSearchTab))
        } else { self }
    }
}

private struct NativeRootTabBarTransitionSource: UIViewControllerRepresentable {
    let isDetailPresented, hidesRootTabBar: Bool
    let tabBarColorScheme: ColorScheme?
    let displayedTabs: [AppTab]
    let showsTabBarLabels: Bool?
    let onRootTabTap: (() -> Void)?
    let capturesSelectedTabTap, isSearchTab: Bool
    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            isDetailPresented: isDetailPresented, hidesRootTabBar: hidesRootTabBar,
            tabBarColorScheme: tabBarColorScheme,
            displayedTabs: displayedTabs, showsTabBarLabels: showsTabBarLabels,
            onRootTabTap: onRootTabTap,
            capturesSelectedTabTap: capturesSelectedTabTap, isSearchTab: isSearchTab)
    }
    func updateUIViewController(_ controller: Controller, context _: Context) {
        controller.onRootTabTap = onRootTabTap
        controller.capturesSelectedTabTap = capturesSelectedTabTap
        controller.isSearchTab = isSearchTab
        controller.installRootTabTap()
        controller.update(
            isDetailPresented: isDetailPresented, hidesRootTabBar: hidesRootTabBar,
            tabBarColorScheme: tabBarColorScheme,
            displayedTabs: displayedTabs, showsTabBarLabels: showsTabBarLabels)
    }
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { controller.cleanup() }
    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var onRootTabTap: (() -> Void)?
        var capturesSelectedTabTap, isSearchTab: Bool
        private lazy var rootTabTap: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleRootTabTap))
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            return recognizer
        }()
        private var hidesRootTabBar, isDetailPresented: Bool
        private var tabBarColorScheme: ColorScheme?
        private var displayedTabs: [AppTab]
        private var showsTabBarLabels: Bool?
        private var isRevealingForPopTransition = false
        private var reconcileTask: Task<Void, Never>?
        private var settleCheckTask: Task<Void, Never>?
        private var traitChangeRegistration: (any UITraitChangeRegistration)?
        init(
            isDetailPresented: Bool, hidesRootTabBar: Bool, tabBarColorScheme: ColorScheme?,
            displayedTabs: [AppTab], showsTabBarLabels: Bool?,
            onRootTabTap: (() -> Void)?, capturesSelectedTabTap: Bool, isSearchTab: Bool
        ) {
            self.isDetailPresented = isDetailPresented
            self.hidesRootTabBar = hidesRootTabBar
            self.tabBarColorScheme = tabBarColorScheme
            self.displayedTabs = displayedTabs
            self.showsTabBarLabels = showsTabBarLabels
            self.onRootTabTap = onRootTabTap
            self.capturesSelectedTabTap = capturesSelectedTabTap
            self.isSearchTab = isSearchTab
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable) required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }
        override func viewDidLoad() {
            super.viewDidLoad()
            traitChangeRegistration = registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
                (self: Controller, _) in
                self.reconcileAfterEnvironmentTransition()
            }
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                syncPadBottomTabBarPlacementIfNeeded()
                reconcileAfterEnvironmentTransition()
            }
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if let tabBarController = enclosingTabBarController() {
                syncPadBottomTabBarPlacementIfNeeded(on: tabBarController)
                syncTabBarInterfaceStyle(on: tabBarController)
            }
            // Reveal the root TabBar inside `transitionCoordinator.animate(alongsideTransition:)`
            // rather than directly inside `viewWillAppear` (where UIKit suppresses animations
            // during pre-transition layout) so `UISearchTab` keeps its search bar docked in the
            // bottom TabBar while playing the official system reveal animation.
            guard !hidesRootTabBar, let nav = selectedNavigationController(),
                let coordinator = transitionCoordinator ?? nav.transitionCoordinator,
                let toVC = coordinator.viewController(forKey: .to), isDescendant(of: toVC),
                nav.viewControllers.first === toVC, let tabBarController = enclosingTabBarController(),
                tabBarController.isTabBarHidden
            else { return }
            reconcileTask?.cancel()
            isRevealingForPopTransition = true
            let shouldAnimate = animated || coordinator.isAnimated
            coordinator.animate(
                alongsideTransition: { [weak self] _ in
                    guard let self else { return }
                    self.setRootTabBarHidden(false, animated: shouldAnimate)
                },
                completion: { [weak self] context in
                    guard let self else { return }
                    self.isRevealingForPopTransition = false
                    if context.isCancelled {
                        self.setRootTabBarHidden(self.isDetailPresented || self.hidesRootTabBar, animated: false)
                    } else { self.reconcile(animated: false) }
                })
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            syncPadBottomTabBarPlacementIfNeeded()
            reconcile(animated: false)
            installRootTabTap()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            syncPadBottomTabBarPlacementIfNeeded()
            enforceHiddenTabBarIfNeeded()
        }
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(
                alongsideTransition: { [weak self] _ in self?.enforceHiddenTabBarIfNeeded() },
                completion: { [weak self] _ in self?.reconcileAfterEnvironmentTransition() })
        }
        func installRootTabTap() {
            guard onRootTabTap != nil, let controller = enclosingTabBarController(),
                controller.traitCollection.horizontalSizeClass != .regular
            else {
                removeRootTabTap()
                return
            }
            let tabBar = controller.tabBar
            if rootTabTap.view !== tabBar { tabBar.addGestureRecognizer(rootTabTap) }
        }
        func update(
            isDetailPresented: Bool, hidesRootTabBar: Bool, tabBarColorScheme: ColorScheme?,
            displayedTabs: [AppTab], showsTabBarLabels: Bool?
        ) {
            let appearanceChanged =
                self.tabBarColorScheme != tabBarColorScheme
                || self.displayedTabs != displayedTabs
                || self.showsTabBarLabels != showsTabBarLabels
            self.tabBarColorScheme = tabBarColorScheme
            self.displayedTabs = displayedTabs
            self.showsTabBarLabels = showsTabBarLabels
            if let tabBarController = enclosingTabBarController() {
                syncPadBottomTabBarPlacementIfNeeded(on: tabBarController)
                syncTabBarInterfaceStyle(on: tabBarController)
            }
            guard self.isDetailPresented != isDetailPresented || self.hidesRootTabBar != hidesRootTabBar else {
                if appearanceChanged, let tabBarController = enclosingTabBarController() {
                    syncTabBarInterfaceStyle(on: tabBarController)
                }
                return
            }
            self.isDetailPresented = isDetailPresented
            self.hidesRootTabBar = hidesRootTabBar
            let shouldHide = isDetailPresented || hidesRootTabBar
            if !shouldHide, viewIfLoaded?.window != nil,
                let tabBarController = enclosingTabBarController(),
                isInSelectedTab(of: tabBarController),
                let navigationController = selectedNavigationController(),
                let coordinator = navigationController.transitionCoordinator
            {
                reconcileTask?.cancel()
                settleCheckTask?.cancel()
                setRootTabBarHidden(false, animated: true)
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.reconcile(animated: false)
                }
                return
            }
            if shouldHide, viewIfLoaded?.window != nil,
                let tabBarController = enclosingTabBarController(),
                isInSelectedTab(of: tabBarController),
                let navigationController = selectedNavigationController(),
                navigationController.transitionCoordinator == nil,
                hidesRootTabBar || navigationController.viewControllers.count > 1
            {
                reconcileTask?.cancel()
                settleCheckTask?.cancel()
                setRootTabBarHidden(true, animated: false)
                if !hidesRootTabBar { schedulePostPushSettleCheck() }
                return
            }
            reconcileSoon()
        }
        func cleanup() {
            reconcileTask?.cancel()
            reconcileTask = nil
            settleCheckTask?.cancel()
            settleCheckTask = nil
            if let traitChangeRegistration {
                unregisterForTraitChanges(traitChangeRegistration)
                self.traitChangeRegistration = nil
            }
            removeRootTabTap()
        }
        func removeRootTabTap() { rootTabTap.view?.removeGestureRecognizer(rootTabTap) }
        // A minimized tab is a menu button with a non-nil accessibility value:
        // let its first tap only expand the tab bar without triggering scroll-to-top.
        // Once expanded, capture taps that leave a menu-only page or would
        // activate a Search field instead of reselecting the tab.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard onRootTabTap != nil, !isDetailPresented, !hidesRootTabBar, viewIfLoaded?.window != nil,
                (selectedNavigationController()?.viewControllers.count ?? 1) <= 1,
                let controller = enclosingTabBarController()
            else { return false }
            guard
                let selectedTitle = [
                    controller.selectedTab?.accessibilityLabel,
                    controller.selectedTab?.title,
                    controller.selectedViewController?.tabBarItem.accessibilityLabel,
                    controller.selectedViewController?.tabBarItem.title,
                    controller.tabBar.selectedItem?.accessibilityLabel,
                    controller.tabBar.selectedItem?.title,
                ].compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty })
            else { return false }
            let tabBar = controller.tabBar
            var touchedView = touch.view
            while let candidate = touchedView, candidate !== tabBar {
                if candidate.accessibilityLabel == selectedTitle, candidate.accessibilityTraits.contains(.button) {
                    let isCollapsed = candidate.accessibilityValue != nil
                    if isCollapsed {
                        guard isSearchTab else { return false }
                        rootTabTap.cancelsTouchesInView = true
                        return true
                    }
                    guard capturesSelectedTabTap else { return false }
                    rootTabTap.cancelsTouchesInView = true
                    return true
                }
                touchedView = candidate.superview
            }
            return false
        }
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }
        @objc private func handleRootTabTap() {
            guard !isDetailPresented, !hidesRootTabBar else { return }
            onRootTabTap?()
        }
        private func reconcileSoon() {
            reconcileTask?.cancel()
            settleCheckTask?.cancel()
            reconcileTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled, let self, self.viewIfLoaded?.window != nil,
                    let tabBarController = self.enclosingTabBarController(),
                    self.isInSelectedTab(of: tabBarController),
                    let navigationController = self.selectedNavigationController()
                else { return }
                let coordinator = navigationController.transitionCoordinator
                let animated = coordinator != nil
                let shouldHide = self.isDetailPresented || self.hidesRootTabBar
                self.setRootTabBarHidden(shouldHide, animated: animated)
                if let coordinator {
                    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                        self?.reconcileSettledState()
                    }
                } else if shouldHide && !self.hidesRootTabBar {
                    self.schedulePostPushSettleCheck()
                }
            }
        }
        private func schedulePostPushSettleCheck() {
            settleCheckTask?.cancel()
            settleCheckTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, let self else { return }
                self.reconcileSettledState()
            }
        }
        private func reconcileAfterEnvironmentTransition() {
            guard viewIfLoaded?.window != nil, let tabBarController = enclosingTabBarController()
            else { return }
            syncPadBottomTabBarPlacementIfNeeded(on: tabBarController)
            guard isInSelectedTab(of: tabBarController) else { return }
            reconcileSettledState()
        }
        private func syncPadBottomTabBarPlacementIfNeeded(on tabBarController: UITabBarController? = nil) {
            guard let resolvedController = tabBarController ?? enclosingTabBarController() else { return }
            let resolvedWindow = viewIfLoaded?.window ?? resolvedController.viewIfLoaded?.window
            RootTabBarPlacementPolicy.syncPadBottomTabBarPlacement(
                on: resolvedController, window: resolvedWindow)
        }
        private func reconcileSettledState() {
            guard !isRevealingForPopTransition, viewIfLoaded?.window != nil,
                let tabBarController = enclosingTabBarController(),
                isInSelectedTab(of: tabBarController),
                let navigationController = selectedNavigationController()
            else { return }
            if let coordinator = navigationController.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.reconcileSettledState()
                }
                return
            }
            let actuallyHasDetail = navigationController.viewControllers.count > 1
            let shouldHide = hidesRootTabBar || (isDetailPresented && actuallyHasDetail)
            setRootTabBarHidden(shouldHide, animated: false)
        }
        private func reconcile(animated: Bool) {
            guard viewIfLoaded?.window != nil, let tabBarController = enclosingTabBarController(),
                isInSelectedTab(of: tabBarController),
                let navigationController = selectedNavigationController()
            else { return }
            if !hidesRootTabBar && navigationController.transitionCoordinator == nil
                && navigationController.viewControllers.count <= 1
            {
                setRootTabBarHidden(false, animated: animated)
                return
            }
            setRootTabBarHidden(isDetailPresented || hidesRootTabBar, animated: animated)
        }
        private func setRootTabBarHidden(_ hidden: Bool, animated: Bool) {
            guard let tabBarController = enclosingTabBarController() else { return }
            syncTabBarInterfaceStyle(on: tabBarController)
            if tabBarController.isTabBarHidden != hidden {
                tabBarController.setTabBarHidden(hidden, animated: animated)
            }
        }
        /// Pins the root `UITabBar`'s interface style to the app's resolved content appearance so temporary dark
        /// window overrides on video/portrait-feed routes never turn the hidden `UITabBar` dark and cause a
        /// black-to-white flash when popping back to Light Mode Home.
        private static let highContrastUnselectedTabTintColor = UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.88)
                : UIColor(white: 0.0, alpha: 0.86)
        }
        private func syncTabBarInterfaceStyle(on tabBarController: UITabBarController) {
            let targetStyle: UIUserInterfaceStyle
            switch tabBarColorScheme {
            case .dark: targetStyle = .dark
            case .light: targetStyle = .light
            case nil: targetStyle = .unspecified
            @unknown default: targetStyle = .unspecified
            }
            let tabBar = tabBarController.tabBar
            if tabBar.tintColor != UIColor.label {
                tabBar.tintColor = .label
            }
            if tabBar.unselectedItemTintColor !== Self.highContrastUnselectedTabTintColor {
                tabBar.unselectedItemTintColor = Self.highContrastUnselectedTabTintColor
            }
            let nonSearchTabs = displayedTabs.filter { $0 != .search }
            let effectiveShowsLabels = showsTabBarLabels ?? true
            var nonSearchIndex = 0
            for uiTab in tabBarController.tabs {
                if uiTab is UISearchTab { continue }
                let matchedByText = AppTab.allCases.first {
                    $0 != .search && ($0.title == uiTab.title || $0.title == uiTab.accessibilityLabel)
                }
                let positionalTab = nonSearchIndex < nonSearchTabs.count ? nonSearchTabs[nonSearchIndex] : nil
                nonSearchIndex += 1
                guard let appTab = matchedByText ?? positionalTab else {
                    continue
                }
                if uiTab.accessibilityLabel != appTab.title {
                    uiTab.accessibilityLabel = appTab.title
                }
                if let showsTabBarLabels {
                    let targetTitle = showsTabBarLabels ? appTab.title : ""
                    if uiTab.title != targetTitle {
                        uiTab.title = targetTitle
                    }
                }
                let unselected = appTab.tabBarIconImage(isSelected: false, showsLabel: effectiveShowsLabels)
                let selected = appTab.tabBarIconImage(isSelected: true, showsLabel: effectiveShowsLabels)
                if uiTab.image !== unselected {
                    uiTab.image = unselected
                }
                if uiTab.selectedImage !== selected {
                    uiTab.selectedImage = selected
                }
            }
            if tabBar.overrideUserInterfaceStyle != targetStyle {
                UIView.performWithoutAnimation {
                    tabBar.overrideUserInterfaceStyle = targetStyle
                    tabBar.updateTraitsIfNeeded()
                }
            } else if targetStyle != .unspecified, tabBar.traitCollection.userInterfaceStyle != targetStyle {
                UIView.performWithoutAnimation {
                    tabBar.updateTraitsIfNeeded()
                }
            }
        }
        private func enforceHiddenTabBarIfNeeded() {
            guard !isRevealingForPopTransition, viewIfLoaded?.window != nil,
                let tabBarController = enclosingTabBarController(),
                isInSelectedTab(of: tabBarController),
                let navigationController = selectedNavigationController()
            else { return }
            let hasDetailOrTransition =
                navigationController.viewControllers.count > 1 || navigationController.transitionCoordinator != nil
            if hidesRootTabBar || (isDetailPresented && hasDetailOrTransition) {
                if !tabBarController.isTabBarHidden { tabBarController.setTabBarHidden(true, animated: false) }
            } else if !isDetailPresented, !hidesRootTabBar, tabBarController.isTabBarHidden,
                navigationController.transitionCoordinator == nil,
                navigationController.viewControllers.count <= 1
            {
                tabBarController.setTabBarHidden(false, animated: false)
            }
        }
        private func isInSelectedTab(of tabBarController: UITabBarController) -> Bool {
            guard let selected = tabBarController.selectedViewController else { return true }
            return isDescendant(of: selected)
        }
        private func isDescendant(of ancestor: UIViewController) -> Bool {
            var current: UIViewController? = self
            while let candidate = current {
                if candidate === ancestor { return true }
                current = candidate.parent
            }
            return false
        }
        private func enclosingTabBarController() -> UITabBarController? {
            if let tabBarController { return tabBarController }
            var responder: UIResponder? = view
            while let current = responder {
                if let tabBarController = current as? UITabBarController { return tabBarController }
                responder = current.next
            }
            return nil
        }
        private func selectedNavigationController() -> UINavigationController? {
            guard let selected = enclosingTabBarController()?.selectedViewController else { return nil }
            return navigationController(in: selected)
        }
        private func navigationController(in controller: UIViewController) -> UINavigationController? {
            if let navigationController = controller as? UINavigationController { return navigationController }
            for child in controller.children {
                if let navigationController = navigationController(in: child) { return navigationController }
            }
            return nil
        }
    }
}
