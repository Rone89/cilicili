import Combine
import OSLog
import QuartzCore
import SwiftUI
import UIKit

struct PlaybackDetailChromeHiddenPreferenceKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct PlaybackDetailStatusBarHiddenPreferenceKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

nonisolated enum PlaybackDetailSystemChromePolicy {
    static func propagatesStatusBarHiddenToRoot(
        isDuoInnerDisplay: Bool,
        isDuoFoldedCover: Bool,
        isPadDisplay: Bool = false
    ) -> Bool {
        isDuoInnerDisplay || isDuoFoldedCover || isPadDisplay
    }
}

private struct PlaybackDetailViewChrome: ViewModifier {
    let navigationBarVisibility: Visibility?
    let hidesBackButton: Bool
    let navigationBarColorScheme: ColorScheme?
    let navigationBarBackgroundVisibility: Visibility
    @ViewBuilder func body(content: Content) -> some View {
        let base = content.navigationTitle("")
            .navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden(hidesBackButton)
            .toolbarBackground(navigationBarBackgroundVisibility, for: .navigationBar)
            .toolbarColorScheme(navigationBarColorScheme, for: .navigationBar)
        if let navigationBarVisibility {
            base.toolbar(navigationBarVisibility, for: .navigationBar)
        } else { base }
    }
}

private struct PlaybackDetailSystemChrome: ViewModifier {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoInnerDisplay
    @Environment(\.isDuoFoldedCoverDisplay) private var envIsDuoFoldedCover
    @Environment(\.disablesDuoVerticalBar) private var envDisablesDuoVerticalBar
    let isHidden: Bool
    var allowsDuoVerticalBarWhileHidden = false
    var forcesDarkToolbarAppearance = false
    let statusBarStyle: UIStatusBarStyle
    var onContrastActiveChange: ((Bool) -> Void)? = nil
    @State private var isDuoFoldedCover = false
    func body(content: Content) -> some View {
        let isPadDisplay = UIDevice.current.userInterfaceIdiom == .pad
        let disablesVerticalBar = (isHidden && !allowsDuoVerticalBarWhileHidden) || envDisablesDuoVerticalBar
        let hidesOverlays = isHidden || isDuoInnerDisplay
        let effectiveStatusBarHidden = hidesOverlays || envIsDuoFoldedCover || isDuoFoldedCover || isPadDisplay
        let propagatesStatusBarHiddenToRoot = PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
            isDuoInnerDisplay: isDuoInnerDisplay,
            isDuoFoldedCover: envIsDuoFoldedCover || isDuoFoldedCover,
            isPadDisplay: isPadDisplay
        )
        content.onGeometryChange(for: AdaptiveGeometryInput.self) { proxy in
            AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
        } action: { input in
            let nextValue =
                AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                    containerSize: input.size, safeAreaInsets: input.safeAreaInsets)
                || AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                    for: UIApplication.shared.playbackDetailForegroundKeyWindow)
            if isDuoFoldedCover != nextValue { isDuoFoldedCover = nextValue }
        }.adaptiveDuoFullscreenChrome(
            isHidden: disablesVerticalBar, statusBarHidden: effectiveStatusBarHidden,
            persistentOverlaysHidden: hidesOverlays
        ).preference(key: PlaybackDetailStatusBarHiddenPreferenceKey.self, value: propagatesStatusBarHiddenToRoot)
            .background {
                StatusBarStyleBridge(
                    style: statusBarStyle, isHidden: effectiveStatusBarHidden, disablesVerticalBar: disablesVerticalBar,
                    hidesHomeIndicator: hidesOverlays, forcesDarkToolbarAppearance: forcesDarkToolbarAppearance,
                    onContrastActiveChange: onContrastActiveChange
                ).frame(width: 0, height: 0).allowsHitTesting(false)
            }
    }
}

extension View {
    @ViewBuilder func playbackUnderTransparentNavigationBar(_ enabled: Bool) -> some View {
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        if AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window) {
            ignoresSafeArea(.container, edges: .top)
        } else if enabled {
            safeAreaPadding(.top, window?.safeAreaInsets.top ?? 0)
                .ignoresSafeArea(.container, edges: .top)
        } else { self }
    }
    func playbackDetailViewChrome(navigationBarVisibility: Visibility? = nil, hidesBackButton: Bool = false,
        navigationBarColorScheme: ColorScheme? = .dark, navigationBarBackgroundVisibility: Visibility = .hidden
    ) -> some View {
        modifier(PlaybackDetailViewChrome(
                navigationBarVisibility: navigationBarVisibility, hidesBackButton: hidesBackButton,
                navigationBarColorScheme: navigationBarColorScheme,
                navigationBarBackgroundVisibility: navigationBarBackgroundVisibility))
    }
    func playbackDetailSystemChrome(
        isHidden: Bool, allowsDuoVerticalBarWhileHidden: Bool = false, forcesDarkToolbarAppearance: Bool = false,
        statusBarStyle: UIStatusBarStyle = .lightContent,
        onContrastActiveChange: ((Bool) -> Void)? = nil
    ) -> some View {
        modifier(
            PlaybackDetailSystemChrome(
                isHidden: isHidden, allowsDuoVerticalBarWhileHidden: allowsDuoVerticalBarWhileHidden,
                forcesDarkToolbarAppearance: forcesDarkToolbarAppearance, statusBarStyle: statusBarStyle,
                onContrastActiveChange: onContrastActiveChange))
    }
}

extension UIView {
    func playbackSafeAreaInsets(underTransparentNavigationBar enabled: Bool) -> UIEdgeInsets {
        var insets = safeAreaInsets
        if AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window)
            || AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
        {
            insets.top = 0
            return insets
        }
        if enabled, let window {
            let windowSafeTop = convert(window.safeAreaLayoutGuide.layoutFrame, from: window).minY
            insets.top = min(insets.top, max(0, windowSafeTop))
        }
        return insets
    }
}

@MainActor private final class PlaybackNavigationBarTouchPassthroughCoordinator {
    private final class WeakOwner {
        weak var value: PlaybackNavigationBarTouchPassthrough?
        init(_ value: PlaybackNavigationBarTouchPassthrough) { self.value = value }
    }
    private struct Entry {
        weak var bar: UINavigationBar?
        var owners: [ObjectIdentifier: WeakOwner]
        let savedInteraction: Bool
        let savedAccessibilityElementsHidden: Bool
    }
    static let shared = PlaybackNavigationBarTouchPassthroughCoordinator()
    private var entries: [ObjectIdentifier: Entry] = [:]

    func acquire(bar: UINavigationBar, owner: PlaybackNavigationBarTouchPassthrough) {
        let barID = ObjectIdentifier(bar)
        let ownerID = ObjectIdentifier(owner)
        if var entry = entries[barID] {
            pruneDeadOwners(in: &entry)
            entry.owners[ownerID] = WeakOwner(owner)
            entries[barID] = entry
        } else {
            entries[barID] = Entry(
                bar: bar,
                owners: [ownerID: WeakOwner(owner)],
                savedInteraction: bar.isUserInteractionEnabled,
                savedAccessibilityElementsHidden: bar.accessibilityElementsHidden)
        }
        reapply(bar: bar)
    }

    func reapply(bar: UINavigationBar) {
        let barID = ObjectIdentifier(bar)
        guard var entry = entries[barID] else { return }
        pruneDeadOwners(in: &entry)
        if entry.owners.isEmpty {
            restoreAndRemove(barID: barID, entry: entry)
            return
        }
        entries[barID] = entry
        if bar.isUserInteractionEnabled { bar.isUserInteractionEnabled = false }
        if !bar.accessibilityElementsHidden { bar.accessibilityElementsHidden = true }
    }

    func release(bar: UINavigationBar, owner: PlaybackNavigationBarTouchPassthrough) {
        let barID = ObjectIdentifier(bar)
        guard var entry = entries[barID] else { return }
        pruneDeadOwners(in: &entry)
        entry.owners.removeValue(forKey: ObjectIdentifier(owner))
        if entry.owners.isEmpty {
            restoreAndRemove(barID: barID, entry: entry)
        } else {
            entries[barID] = entry
        }
    }

    private func pruneDeadOwners(in entry: inout Entry) {
        entry.owners = entry.owners.filter { $0.value.value != nil }
    }

    private func restoreAndRemove(barID: ObjectIdentifier, entry: Entry) {
        entries.removeValue(forKey: barID)
        guard let bar = entry.bar else { return }
        bar.isUserInteractionEnabled = entry.savedInteraction
        bar.accessibilityElementsHidden = entry.savedAccessibilityElementsHidden
    }
}

@MainActor final class PlaybackNavigationBarTouchPassthrough {
    private weak var navigationBar: UINavigationBar?
    func begin(in navigationController: UINavigationController?) {
        guard let bar = navigationController?.navigationBar else { return }
        if navigationBar !== bar {
            end()
            navigationBar = bar
        }
        PlaybackNavigationBarTouchPassthroughCoordinator.shared.acquire(bar: bar, owner: self)
    }
    func reapplyIfNeeded() {
        guard let bar = navigationBar else { return }
        PlaybackNavigationBarTouchPassthroughCoordinator.shared.reapply(bar: bar)
    }
    func end() {
        guard let bar = navigationBar else { return }
        navigationBar = nil
        PlaybackNavigationBarTouchPassthroughCoordinator.shared.release(bar: bar, owner: self)
    }
}

extension UIApplication {
    var playbackDetailForegroundKeyWindow: UIWindow? {
        connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows).first { $0.isPlaybackDetailPrimaryKeyWindow }
    }
}

extension UIWindow {
    var isPlaybackDetailPrimaryKeyWindow: Bool { isKeyWindow && !isHidden && alpha > 0 && !(self is PlayerHostWindow) }
}

@MainActor private final class PlaybackNavigationBarStyleCoordinator {
    struct Entry {
        weak var owner: StatusBarStyleBridge.Controller?
        let savedBarStyle: UIBarStyle
        let savedBarInterfaceStyle: UIUserInterfaceStyle
    }

    static let shared = PlaybackNavigationBarStyleCoordinator()
    private var entries: [ObjectIdentifier: Entry] = [:]

    func acquire(bar: UINavigationBar, owner: StatusBarStyleBridge.Controller) {
        let id = ObjectIdentifier(bar)
        let savedBarStyle: UIBarStyle
        let savedBarInterfaceStyle: UIUserInterfaceStyle
        if let existing = entries[id] {
            savedBarStyle = existing.savedBarStyle
            savedBarInterfaceStyle = existing.savedBarInterfaceStyle
        } else {
            savedBarStyle = bar.barStyle
            savedBarInterfaceStyle = bar.overrideUserInterfaceStyle
        }
        entries[id] = Entry(
            owner: owner,
            savedBarStyle: savedBarStyle,
            savedBarInterfaceStyle: savedBarInterfaceStyle
        )
        if bar.barStyle != .black { bar.barStyle = .black }
        if bar.overrideUserInterfaceStyle != .dark {
            UIView.performWithoutAnimation {
                bar.overrideUserInterfaceStyle = .dark
                bar.updateTraitsIfNeeded()
            }
        }
    }

    func release(bar: UINavigationBar, owner: StatusBarStyleBridge.Controller) {
        let id = ObjectIdentifier(bar)
        guard let existing = entries[id] else { return }
        guard existing.owner === owner || existing.owner == nil else { return }
        if bar.barStyle != existing.savedBarStyle { bar.barStyle = existing.savedBarStyle }
        if bar.overrideUserInterfaceStyle != existing.savedBarInterfaceStyle {
            UIView.performWithoutAnimation {
                bar.overrideUserInterfaceStyle = existing.savedBarInterfaceStyle
                bar.updateTraitsIfNeeded()
            }
        }
        entries.removeValue(forKey: id)
    }
}

struct StatusBarStyleBridge: UIViewControllerRepresentable {
    let style: UIStatusBarStyle
    let isHidden: Bool
    var disablesVerticalBar: Bool? = nil
    var hidesHomeIndicator: Bool? = nil
    var forcesDarkToolbarAppearance = false
    var onContrastActiveChange: ((Bool) -> Void)? = nil
    private var effectiveDisablesVerticalBar: Bool { disablesVerticalBar ?? isHidden }
    private var effectiveHidesHomeIndicator: Bool { hidesHomeIndicator ?? isHidden }
    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            style: style, isHidden: isHidden, disablesVerticalBar: effectiveDisablesVerticalBar,
            hidesHomeIndicator: effectiveHidesHomeIndicator,
            forcesDarkToolbarAppearance: forcesDarkToolbarAppearance,
            onContrastActiveChange: onContrastActiveChange)
    }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.onContrastActiveChange = onContrastActiveChange
        uiViewController.performSwiftUIUpdate {
            uiViewController.update(
                style: style, isHidden: isHidden, disablesVerticalBar: effectiveDisablesVerticalBar,
                hidesHomeIndicator: effectiveHidesHomeIndicator,
                forcesDarkToolbarAppearance: forcesDarkToolbarAppearance)
        }
    }
    final class Controller: UIViewController {
        private(set) var style: UIStatusBarStyle
        private(set) var isHidden: Bool
        private(set) var disablesVerticalBar: Bool
        private(set) var hidesHomeIndicator: Bool
        private(set) var forcesDarkToolbarAppearance: Bool
        var onContrastActiveChange: ((Bool) -> Void)?
        private var isChromeActive = false
        private var isUpdatingFromSwiftUI = false
        private var lastReportedContrastActive: Bool?
        private weak var styledNavigationBar: UINavigationBar?
        private weak var darkHeldToolbar: UIToolbar?
        private weak var darkHeldDestinationView: UIView?
        init(
            style: UIStatusBarStyle, isHidden: Bool, disablesVerticalBar: Bool, hidesHomeIndicator: Bool,
            forcesDarkToolbarAppearance: Bool = false,
            onContrastActiveChange: ((Bool) -> Void)? = nil
        ) {
            self.style = style
            self.isHidden = isHidden
            self.disablesVerticalBar = disablesVerticalBar
            self.hidesHomeIndicator = hidesHomeIndicator
            self.forcesDarkToolbarAppearance = forcesDarkToolbarAppearance
            self.onContrastActiveChange = onContrastActiveChange
            super.init(nibName: nil, bundle: nil)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var preferredStatusBarStyle: UIStatusBarStyle { style }
        override var prefersStatusBarHidden: Bool { isHidden }
        override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
        override var prefersHomeIndicatorAutoHidden: Bool { hidesHomeIndicator }
        override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { hidesHomeIndicator ? .bottom : [] }
        #if compiler(>=6.4)
            @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
                disablesVerticalBar ? .disabled : .automatic
            }
        #endif
        private var activeTransitionCoordinator: UIViewControllerTransitionCoordinator? {
            if let transitionCoordinator { return transitionCoordinator }
            var cursor = parent
            while let controller = cursor {
                if let coordinator = controller.transitionCoordinator { return coordinator }
                if controller is UINavigationController || controller is UITabBarController { break }
                cursor = controller.parent
            }
            return navigationController?.transitionCoordinator
        }
        private var isStillTopOfNavigationStack: Bool {
            guard let nav = navigationController else { return false }
            var cursor: UIViewController? = self
            while let controller = cursor {
                if controller.parent === nav {
                    return nav.topViewController === controller
                        && !controller.isMovingFromParent
                        && !controller.isBeingDismissed
                        && !nav.isBeingDismissed
                }
                if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
                cursor = controller.parent
            }
            return false
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setChromeActive(true, coordinator: activeTransitionCoordinator)
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if !isChromeActive {
                setChromeActive(true, coordinator: nil)
            }
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard !isStillTopOfNavigationStack else { return }
            let coordinator = activeTransitionCoordinator
            setChromeActive(false, coordinator: coordinator)
            if let coordinator {
                if coordinator.isInteractive {
                    coordinator.notifyWhenInteractionChanges { [weak self] context in
                        if context.isCancelled {
                            self?.setChromeActive(true, coordinator: nil)
                        }
                    }
                }
                coordinator.animate(alongsideTransition: nil) { [weak self] context in
                    if context.isCancelled {
                        self?.setChromeActive(true, coordinator: nil)
                    }
                }
            }
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil {
                setChromeActive(false, coordinator: nil)
            } else {
                if forcesDarkToolbarAppearance && isStillTopOfNavigationStack {
                    applyDarkToolbarStyleIfNeeded(requireActiveChrome: false)
                }
                if isChromeActive {
                    if style == .lightContent {
                        applyNavigationBarStyleIfNeeded()
                    } else {
                        restoreNavigationBarStyle()
                    }
                }
            }
        }
        func update(
            style: UIStatusBarStyle, isHidden: Bool, disablesVerticalBar: Bool, hidesHomeIndicator: Bool,
            forcesDarkToolbarAppearance: Bool = false
        ) {
            let styleChanged = self.style != style
            let hiddenChanged = self.isHidden != isHidden
            let homeIndicatorChanged = self.hidesHomeIndicator != hidesHomeIndicator
            let verticalBarChanged = self.disablesVerticalBar != disablesVerticalBar
            self.style = style
            self.isHidden = isHidden
            self.disablesVerticalBar = disablesVerticalBar
            self.hidesHomeIndicator = hidesHomeIndicator
            self.forcesDarkToolbarAppearance = forcesDarkToolbarAppearance
            reportContrastIfNeeded()
            if isChromeActive && style == .lightContent {
                applyNavigationBarStyleIfNeeded()
            } else {
                restoreNavigationBarStyle()
            }
            if forcesDarkToolbarAppearance && (isChromeActive || isStillTopOfNavigationStack) {
                applyDarkToolbarStyleIfNeeded(requireActiveChrome: false)
            } else {
                releaseDarkToolbarStyle()
            }
            let coordinator = activeTransitionCoordinator
            if styleChanged {
                requestChromeUpdate(
                    statusBar: true,
                    homeIndicator: homeIndicatorChanged,
                    verticalBar: verticalBarChanged,
                    coordinator: coordinator,
                    includeAncestors: true
                )
            } else if hiddenChanged {
                if coordinator == nil {
                    requestChromeUpdate(
                        statusBar: true,
                        homeIndicator: homeIndicatorChanged,
                        verticalBar: verticalBarChanged,
                        coordinator: nil,
                        includeAncestors: false
                    )
                } else if homeIndicatorChanged || verticalBarChanged {
                    requestChromeUpdate(
                        statusBar: false,
                        homeIndicator: homeIndicatorChanged,
                        verticalBar: verticalBarChanged,
                        coordinator: coordinator,
                        includeAncestors: true
                    )
                }
            } else if homeIndicatorChanged || verticalBarChanged {
                requestChromeUpdate(
                    statusBar: false,
                    homeIndicator: homeIndicatorChanged,
                    verticalBar: verticalBarChanged,
                    coordinator: coordinator,
                    includeAncestors: true
                )
            }
        }
        func performSwiftUIUpdate(_ body: () -> Void) {
            isUpdatingFromSwiftUI = true
            defer { isUpdatingFromSwiftUI = false }
            body()
        }
        private func reportContrastIfNeeded() {
            let active = isChromeActive && style == .lightContent
            guard lastReportedContrastActive != active else { return }
            lastReportedContrastActive = active
            if isUpdatingFromSwiftUI {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.lastReportedContrastActive == active else { return }
                    self.onContrastActiveChange?(active)
                }
            } else {
                onContrastActiveChange?(active)
            }
        }
        private func setChromeActive(_ active: Bool, coordinator: UIViewControllerTransitionCoordinator?) {
            isChromeActive = active
            reportContrastIfNeeded()
            if active && style == .lightContent {
                applyNavigationBarStyleIfNeeded()
            } else {
                restoreNavigationBarStyle()
            }
            if active && forcesDarkToolbarAppearance {
                applyDarkToolbarStyleIfNeeded(requireActiveChrome: true)
            } else {
                releaseDarkToolbarStyle()
            }
            requestChromeUpdate(
                statusBar: true,
                homeIndicator: true,
                verticalBar: true,
                coordinator: coordinator,
                includeAncestors: true
            )
        }
        private func applyNavigationBarStyleIfNeeded() {
            guard isChromeActive, style == .lightContent, let bar = navigationController?.navigationBar else { return }
            if let currentBar = styledNavigationBar, currentBar !== bar {
                PlaybackNavigationBarStyleCoordinator.shared.release(bar: currentBar, owner: self)
            }
            styledNavigationBar = bar
            PlaybackNavigationBarStyleCoordinator.shared.acquire(bar: bar, owner: self)
        }
        private func restoreNavigationBarStyle() {
            guard let bar = styledNavigationBar else { return }
            PlaybackNavigationBarStyleCoordinator.shared.release(bar: bar, owner: self)
            styledNavigationBar = nil
        }
        /// Locks the shared `UIToolbar` and destination hosting view to `.dark` from the very first push frame
        /// (before `PortraitFeedTopToolbarModifier` mounts bottom-bar items), preventing Light Mode Liquid Glass
        /// from flashing white before `VideoDetailRotationBridgeViewController` loads asynchronously.
        private func applyDarkToolbarStyleIfNeeded(requireActiveChrome: Bool) {
            guard forcesDarkToolbarAppearance,
                requireActiveChrome ? isChromeActive : (isChromeActive || isStillTopOfNavigationStack),
                let nav = navigationController
            else { return }
            if let toolbar = nav.toolbar {
                if let old = darkHeldToolbar, old !== toolbar {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: self)
                }
                darkHeldToolbar = toolbar
                VideoDetailEdgeEffectContainerAppearance.shared.hold(toolbar, style: .dark, for: self)
            }
            if let destinationView = resolveDestinationHostView(in: nav) {
                if let old = darkHeldDestinationView, old !== destinationView {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: self)
                }
                darkHeldDestinationView = destinationView
                VideoDetailEdgeEffectContainerAppearance.shared.hold(destinationView, style: .dark, for: self)
            }
        }
        private func releaseDarkToolbarStyle() {
            if let toolbar = darkHeldToolbar {
                VideoDetailEdgeEffectContainerAppearance.shared.release(toolbar, for: self)
                darkHeldToolbar = nil
            }
            if let destinationView = darkHeldDestinationView {
                VideoDetailEdgeEffectContainerAppearance.shared.release(destinationView, for: self)
                darkHeldDestinationView = nil
            }
        }
        private func resolveDestinationHostView(in nav: UINavigationController) -> UIView? {
            var cursor: UIViewController? = self
            while let controller = cursor {
                if controller.parent === nav { return controller.viewIfLoaded }
                cursor = controller.parent
            }
            return nav.topViewController?.viewIfLoaded
        }
        private func requestChromeUpdate(
            statusBar: Bool,
            homeIndicator: Bool,
            verticalBar: Bool,
            coordinator: UIViewControllerTransitionCoordinator?,
            includeAncestors: Bool
        ) {
            var controllers = [UIViewController]()
            var current: UIViewController? = self
            while let controller = current {
                controllers.append(controller)
                if !includeAncestors, controller === parent { break }
                current = controller.parent
            }
            if includeAncestors {
                if let navigationController { controllers.append(navigationController) }
                if let tabBarController { controllers.append(tabBarController) }
                if let root = view.window?.rootViewController { controllers.append(root) }
            }
            var seen = Set<ObjectIdentifier>()
            let uniqueControllers = controllers.filter { seen.insert(ObjectIdentifier($0)).inserted }
            if statusBar {
                let applyStatusBarUpdate = {
                    for controller in uniqueControllers {
                        controller.setNeedsStatusBarAppearanceUpdate()
                    }
                }
                if let coordinator {
                    coordinator.animate(alongsideTransition: { _ in applyStatusBarUpdate() })
                } else {
                    UIView.animate(
                        withDuration: 0.20,
                        delay: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction],
                        animations: applyStatusBarUpdate
                    )
                }
            }
            if homeIndicator {
                for controller in uniqueControllers {
                    controller.setNeedsUpdateOfHomeIndicatorAutoHidden()
                    controller.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                }
            }
            if verticalBar {
                #if compiler(>=6.4)
                    if #available(iOS 27.1, *) {
                        for controller in uniqueControllers {
                            controller.setNeedsUpdateOfVerticalBarConfiguration()
                        }
                    }
                #endif
            }
        }
    }
}

nonisolated enum PlaybackDetailContentMetrics {
    static let horizontalPadding: CGFloat = 20
    static let spacing: CGFloat = 10
    static let topPadding: CGFloat = 20
    static func horizontalPadding(for standardInset: CGFloat) -> CGFloat { standardInset }
    static func contentWidth(for layoutWidth: CGFloat, horizontalInset: CGFloat? = nil) -> CGFloat {
        max(layoutWidth - (horizontalInset ?? horizontalPadding) * 2, 0)
    }
}

struct PlaybackDetailContentPage<Content: View>: View {
    let layoutWidth: CGFloat
    var horizontalPadding: CGFloat = 0
    let topPadding: CGFloat
    var bottomPadding: CGFloat = 0
    let spacing: CGFloat
    var background: Color = Color(.systemGroupedBackground)
    @ViewBuilder let content: (CGFloat) -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content(contentWidth).padding(.horizontal, horizontalPadding) }
            .padding(.top, topPadding).padding(.bottom, bottomPadding).frame(width: layoutWidth, alignment: .top)
            .background(background)
    }
    private var contentWidth: CGFloat { max(layoutWidth - horizontalPadding * 2, 0) }
}

struct PlaybackDetailFullscreenGeometry: Equatable {
    let size, offset: CGSize
    static func resolve(containerSize: CGSize, safeAreaInsets: EdgeInsets, localFrame: CGRect, window: UIWindow?,
        resolveSize: (_ window: UIWindow, _ rootView: UIView) -> CGSize) -> PlaybackDetailFullscreenGeometry {
        if let window, let rootView = window.rootViewController?.view {
            let frameInWindow = rootView.convert(localFrame, from: nil)
            return PlaybackDetailFullscreenGeometry(size: resolveSize(window, rootView),
                offset: CGSize(width: -frameInWindow.minX, height: -frameInWindow.minY))
        }
        let expandedSize = CGSize(width: containerSize.width + safeAreaInsets.leading + safeAreaInsets.trailing,
            height: containerSize.height + safeAreaInsets.top + safeAreaInsets.bottom)
        return PlaybackDetailFullscreenGeometry(
            size: expandedSize, offset: CGSize(width: -safeAreaInsets.leading, height: -safeAreaInsets.top))
    }
}

extension GeometryProxy {
    func playbackDetailFullscreenGeometry(
        window: UIWindow?, resolveSize: (_ window: UIWindow, _ rootView: UIView) -> CGSize
    ) -> PlaybackDetailFullscreenGeometry {
        PlaybackDetailFullscreenGeometry.resolve(
            containerSize: size, safeAreaInsets: safeAreaInsets, localFrame: frame(in: .global), window: window,
            resolveSize: resolveSize)
    }
}

struct PlaybackDetailLoadedStatePage<Value, LoadedContent: View, InitialContent: View>: View {
    let value: Value?
    let performanceContext: PlaybackDetailPerformanceContext?
    let loadedContent: (Value) -> LoadedContent
    let initialContent: () -> InitialContent
    @State private var keepsInitialContent: Bool
    init(_ value: Value?, performanceContext: PlaybackDetailPerformanceContext? = nil,
        @ViewBuilder loadedContent: @escaping (Value) -> LoadedContent,
        @ViewBuilder initialContent: @escaping () -> InitialContent) {
        self.value = value
        self.performanceContext = performanceContext
        self.loadedContent = loadedContent
        self.initialContent = initialContent
        _keepsInitialContent = State(initialValue: value == nil)
    }
    var body: some View {
        ZStack {
            if keepsInitialContent {
                initialContent().opacity(isLoaded ? 0 : 1).allowsHitTesting(!isLoaded).accessibilityHidden(isLoaded)
                    .onAppear { mark(.initialContentAppeared) }
                    .onDisappear { if isLoaded { mark(.initialContentRemoved) } }
            }
            if let value { loadedContent(value).zIndex(1).onAppear { mark(.loadedContentAppeared) } }
        }.task(id: isLoaded) {
            guard isLoaded else {
                keepsInitialContent = true
                return }
            await Task.yield()
            keepsInitialContent = false
        }
    }
    private var isLoaded: Bool { value != nil }
    private func mark(_ milestone: PlaybackDetailPerformanceMilestone) {
        guard let performanceContext else { return }
        PlaybackDetailPerformanceMonitor.shared.mark(milestone, context: performanceContext)
    }
}

struct PlaybackDetailOwnerAvatarImage: View {
    @Environment(\.colorScheme) private var colorScheme
    let urlString: String?
    let side: CGFloat
    let pixelSize: Int
    let showsShadow, showsBorder: Bool
    var body: some View {
        Group {
            if showsShadow {
                avatarSurface.shadow(color: .black.opacity(0.24), radius: 5, x: 0, y: 2.2)
                    .shadow(color: .black.opacity(0.10), radius: 1.2, x: 0, y: 0.6)
            } else { avatarSurface }
        }.frame(width: side, height: side).contentShape(Circle())
    }
    private var avatarSurface: some View {
        AvatarRemoteImage(urlString: urlString, pixelSize: pixelSize) {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
        }.frame(width: side, height: side).clipShape(Circle()).overlay {
            if showsBorder {
                Circle().strokeBorder(colorScheme == .dark ? .white.opacity(0.22) : .black.opacity(0.12), lineWidth: 1)
            }
        }.overlay {
            if showsBorder {
                Circle().inset(by: 1).strokeBorder(
                    colorScheme == .dark ? .white.opacity(0.12) : .white.opacity(0.46), lineWidth: 0.6)
            }
        }
    }
}

struct PlaybackDetailPageLifecycleActions {
    var onAppear: () -> Void = {}
    var onScenePhaseChanged: (ScenePhase) -> Void = { _ in }
    var onDisappear: () -> Void = {}
    func handleAppear() { onAppear() }
    func handleScenePhaseChanged(_ phase: ScenePhase) { onScenePhaseChanged(phase) }
    func handleDisappear() { onDisappear() }
}

struct PlaybackDetailPageHost<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Binding var hidesSystemChrome: Bool
    var allowsDuoVerticalBarWhileChromeHidden = false
    var forcesDarkToolbarAppearance = false
    var background: Color = Color(.systemGroupedBackground)
    var navigationBarVisibility: Visibility? = nil
    var navigationBarBackgroundVisibility: Visibility = .hidden
    var hidesBackButton = false
    var statusBarStyle: UIStatusBarStyle = .lightContent
    var performanceContext: PlaybackDetailPerformanceContext? = nil
    var lifecycleActions = PlaybackDetailPageLifecycleActions()
    @ViewBuilder let content: () -> Content
    @State private var isStatusBarContrastActive = false
    var body: some View {
        content().playbackDetailViewChrome(
            navigationBarVisibility: navigationBarVisibility, hidesBackButton: hidesBackButton,
            navigationBarColorScheme: statusBarStyle == .lightContent ? .dark : colorScheme,
            navigationBarBackgroundVisibility: navigationBarBackgroundVisibility).background(background)
            .playbackDetailSystemChrome(
                isHidden: hidesSystemChrome,
                allowsDuoVerticalBarWhileHidden: allowsDuoVerticalBarWhileChromeHidden,
                forcesDarkToolbarAppearance: forcesDarkToolbarAppearance,
                statusBarStyle: statusBarStyle,
                onContrastActiveChange: { active in
                    if isStatusBarContrastActive != active { isStatusBarContrastActive = active }
                }
            ).preference(
                key: VideoDetailStatusBarContrastPreferenceKey.self,
                value: statusBarStyle == .lightContent && isStatusBarContrastActive).onAppear {
                if let performanceContext {
                    PlaybackDetailPerformanceMonitor.shared.begin(performanceContext)
                    PlaybackDetailPerformanceMonitor.shared.mark(.pageAppeared, context: performanceContext)
                }
                lifecycleActions.handleAppear()
            }.onChange(of: scenePhase) { _, phase in lifecycleActions.handleScenePhaseChanged(phase) }.onDisappear {
                lifecycleActions.handleDisappear()
                if let performanceContext { PlaybackDetailPerformanceMonitor.shared.end(performanceContext) }
            }
    }
}

enum PlaybackDetailPlayerMetrics { static func standardHeight(for width: CGFloat) -> CGFloat { width * 9 / 16 } }

struct PlaybackDetailPlayerSurface<Content: View>: View {
    var width: CGFloat? = nil
    let height: CGFloat
    var background: Color = .black
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().frame(width: width).frame(maxWidth: .infinity).frame(height: height).background(background).clipped()
    }
}

struct PlaybackDetailPlayerStage<Content: View, Player: View>: View {
    let screenSize: CGSize
    var showsContent = true
    var contentOpacity: Double = 1
    var allowsContentHitTesting = true
    var showsFullscreenBackdrop = false
    var background: Color = Color(.systemGroupedBackground)
    @ViewBuilder let content: () -> Content
    @ViewBuilder let player: () -> Player
    var body: some View {
        ZStack(alignment: .top) {
            background.opacity(showsFullscreenBackdrop ? 0 : 1).ignoresSafeArea()
            if showsContent {
                content().frame(width: screenSize.width, height: screenSize.height, alignment: .top)
                    .opacity(contentOpacity).allowsHitTesting(allowsContentHitTesting)
            }
            if showsFullscreenBackdrop { Color.black.ignoresSafeArea().transition(.opacity) }
            player().zIndex(1)
        }.frame(width: screenSize.width, height: screenSize.height)
    }
}

enum PlaybackDetailRotationTiming {
    static let recoverySettleDelay: TimeInterval = 0.10
    static let portraitFullscreenDuration: TimeInterval = 0.42
}

struct PlaybackDetailShellLayout {
    let playerFrame, contentFrame: CGRect
    let contentTopInset: CGFloat?
    init(bounds: CGRect, safeAreaTop: CGFloat, playerHeight: CGFloat, contentTopInset: CGFloat,
        usesFullscreenLayout: Bool) {
        if usesFullscreenLayout {
            playerFrame = bounds
            contentFrame = CGRect(x: bounds.minX, y: bounds.maxY, width: bounds.width, height: max(bounds.height, 1))
            self.contentTopInset = nil
            return }
        let topInset = min(max(safeAreaTop, 0), bounds.height)
        playerFrame = CGRect(
            x: bounds.minX, y: bounds.minY + topInset, width: bounds.width, height: max(playerHeight, 0))
        contentFrame = CGRect(
            x: bounds.minX, y: bounds.minY + topInset, width: bounds.width, height: max(bounds.height - topInset, 0))
        self.contentTopInset = max(contentTopInset, 0)
    }
    static func standardPlayerHeight(for width: CGFloat) -> CGFloat { (max(width, 0) * 9 / 16).rounded() }
}

enum PlaybackDetailStableLayout {
    static func portraitWidth(containerSize: CGSize, fullscreenSize: CGSize, windowSize: CGSize?) -> CGFloat {
        min(min(containerSize.width, containerSize.height), min(fullscreenSize.width, fullscreenSize.height),
            windowSize.map { min($0.width, $0.height) } ?? .greatestFiniteMagnitude)
    }
}

struct PlaybackDetailTitleText: View {
    let text: String
    var lineLimit: Int? = 1
    var typographyRole: AppTypography.Role = .videoDetailTitle
    var lineSpacing: CGFloat = 0
    var body: some View {
        StableVideoTitleText(
            text,
            typographyRole: typographyRole,
            textColor: .label,
            lineLimit: lineLimit,
            lineSpacing: lineSpacing
        )
    }
}

enum PlaybackDetailPageKind: String, Sendable { case video, pgc, live }

struct PlaybackDetailPerformanceContext: Equatable, Sendable {
    let kind: PlaybackDetailPageKind
    let pageID, mediaID: String
    let title: String?
    var key: String { "\(kind.rawValue)|\(pageID)" }
    static func video(_ video: VideoItem) -> PlaybackDetailPerformanceContext {
        let isPGC = video.isPGCEpisode
        let pageID = (isPGC && (video.pgcSeasonID ?? 0) > 0) ? "season-\(video.pgcSeasonID!)" : video.bvid
        return PlaybackDetailPerformanceContext(
            kind: isPGC ? .pgc : .video, pageID: pageID, mediaID: video.bvid, title: video.title)
    }
    static func live(roomID: Int, title: String?) -> PlaybackDetailPerformanceContext {
        PlaybackDetailPerformanceContext(kind: .live, pageID: String(roomID), mediaID: String(roomID), title: title)
    }
    static func live(_ room: LiveRoom) -> PlaybackDetailPerformanceContext {
        live(roomID: room.roomID, title: room.title)
    }
}

enum PlaybackDetailPerformanceMilestone: String, Hashable, Sendable {
    case navigationRequested, viewControllerLoaded, pageAppeared, viewControllerAppeared
    case initialContentAppeared, loadedContentAppeared, initialContentRemoved, playerAttached, firstFramePresented
    case navigationBackRequested, returnedPageVisible, backgroundRenderFreezeReleased
    case fullscreenTransitionStarted, fullscreenLayoutUpdated, pageDisappeared
    var recordsOnce: Bool { self != .fullscreenTransitionStarted && self != .fullscreenLayoutUpdated }
}

struct PlaybackDetailPerformanceEventRecord: Equatable, Sendable {
    let milestone: PlaybackDetailPerformanceMilestone
    let elapsedMilliseconds, deltaMilliseconds: Int
    let detail: String?
}

struct PlaybackDetailPerformanceSnapshot: Equatable, Sendable {
    let context: PlaybackDetailPerformanceContext
    let durationMilliseconds: Int
    let events: [PlaybackDetailPerformanceEventRecord]
}

@MainActor final class PlaybackDetailPerformanceMonitor {
    static let shared = PlaybackDetailPerformanceMonitor()
    private struct Session {
        var context: PlaybackDetailPerformanceContext
        let startedAt: CFTimeInterval
        var lastEventAt: CFTimeInterval
        var recordedOnce = Set<PlaybackDetailPerformanceMilestone>()
        var events = [PlaybackDetailPerformanceEventRecord]()
    }
    private static let logger = Logger(subsystem: "cc.bili", category: "PlaybackDetailPerformance")
    private var sessions = [String: Session]()
    private var completedSnapshots = [PlaybackDetailPerformanceSnapshot]()
    private init() {}
    func begin(_ context: PlaybackDetailPerformanceContext) {
        guard sessions[context.key] == nil else {
            sessions[context.key]?.context = context
            return }
        let now = CACurrentMediaTime()
        sessions[context.key] = Session(context: context, startedAt: now, lastEventAt: now)
    }
    func beginNavigation(to context: PlaybackDetailPerformanceContext, detail: String? = nil) {
        mark(.navigationRequested, context: context, detail: detail)
    }
    func mark(_ milestone: PlaybackDetailPerformanceMilestone, context: PlaybackDetailPerformanceContext,
        detail: String? = nil) {
        begin(context)
        guard var session = sessions[context.key] else { return }
        session.context = context
        if milestone.recordsOnce, session.recordedOnce.contains(milestone) {
            sessions[context.key] = session
            return }
        let now = CACurrentMediaTime()
        let record = PlaybackDetailPerformanceEventRecord(milestone: milestone,
            elapsedMilliseconds: Self.milliseconds(from: session.startedAt, to: now),
            deltaMilliseconds: Self.milliseconds(from: session.lastEventAt, to: now), detail: detail)
        session.events.append(record)
        if session.events.count > 40 { session.events.removeFirst(session.events.count - 40) }
        session.lastEventAt = now
        if milestone.recordsOnce { session.recordedOnce.insert(milestone) }
        sessions[context.key] = session
        PlayerMetricsLog.signpostEvent("PlaybackDetailMilestone")
        Self.logger.info("\(Self.logMessage(context: context, record: record), privacy: .public)")
    }
    func end(_ context: PlaybackDetailPerformanceContext) {
        let latestContext = sessions[context.key]?.context ?? context
        mark(.pageDisappeared, context: latestContext)
        guard let session = sessions.removeValue(forKey: context.key) else { return }
        completedSnapshots.insert(Self.snapshot(from: session), at: 0)
        if completedSnapshots.count > 24 { completedSnapshots.removeLast(completedSnapshots.count - 24) }
    }
    func snapshot(for context: PlaybackDetailPerformanceContext) -> PlaybackDetailPerformanceSnapshot? {
        if let session = sessions[context.key] { return Self.snapshot(from: session) }
        return completedSnapshots.first { $0.context.key == context.key }
    }
    func recentSnapshots() -> [PlaybackDetailPerformanceSnapshot] { completedSnapshots }
    func resetForTesting() { clear() }
    func clear() {
        sessions.removeAll()
        completedSnapshots.removeAll()
    }
    private static func snapshot(from session: Session) -> PlaybackDetailPerformanceSnapshot {
        PlaybackDetailPerformanceSnapshot(context: session.context,
            durationMilliseconds: milliseconds(from: session.startedAt, to: CACurrentMediaTime()),
            events: session.events)
    }
    private static func milliseconds(from start: CFTimeInterval, to end: CFTimeInterval) -> Int {
        Int(((end - start) * 1000).rounded())
    }
    private static func logMessage(
        context: PlaybackDetailPerformanceContext, record: PlaybackDetailPerformanceEventRecord) -> String {
        let sanitizedDetail = record.detail?.replacingOccurrences(of: "\n", with: " ")
        return ["kind=\(context.kind.rawValue)", "pageID=\(context.pageID)", "mediaID=\(context.mediaID)",
            "event=\(record.milestone.rawValue)", "elapsed=\(record.elapsedMilliseconds)ms",
            "delta=\(record.deltaMilliseconds)ms",
            sanitizedDetail?.isEmpty == false ? "detail=\(sanitizedDetail!)" : nil,
            context.title.map { "title=\(PlayerMetricsLog.shortTitle($0))" }, ].compactMap { $0 }.joined(separator: " ")
    }
}

struct PlaybackDetailPlayerReadinessProbe: View {
    let playerViewModel: PlayerStateViewModel
    let context: PlaybackDetailPerformanceContext
    var body: some View {
        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true).onAppear {
            PlaybackDetailPerformanceMonitor.shared.mark(.playerAttached, context: context)
            markFirstFrameIfNeeded(playerViewModel.hasPresentedPlayback)
        }.onReceive(playerViewModel.$hasPresentedPlayback.removeDuplicates()) { hasPresentedPlayback in
            markFirstFrameIfNeeded(hasPresentedPlayback)
        }
    }
    private func markFirstFrameIfNeeded(_ hasPresentedPlayback: Bool) {
        if hasPresentedPlayback { PlaybackDetailPerformanceMonitor.shared.mark(.firstFramePresented, context: context) }
    }
}
