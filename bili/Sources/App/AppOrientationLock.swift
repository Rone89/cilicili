import Combine
import SwiftUI
import UIKit
import UserNotifications

@MainActor final class PlayerHostWindow: UIWindow {}

@MainActor enum AppOrientationLock {
    private(set) static var supportedOrientations: UIInterfaceOrientationMask = .portrait
    static func update(
        to orientations: UIInterfaceOrientationMask, in scene: UIWindowScene?, requestsGeometryUpdate: Bool = false
    ) {
        let didChange = supportedOrientations != orientations
        supportedOrientations = orientations
        let targetScenes = scenes(matching: scene)
        guard didChange || requestsGeometryUpdate else { return }
        requestInterfaceUpdates(in: targetScenes)
        if requestsGeometryUpdate { requestGeometryUpdate(to: orientations, in: targetScenes) }
    }
    static func resolvedSupportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
        if let scene = window?.windowScene,
           let leaseMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: scene)
        {
            return leaseMask
        }
        if supportedOrientations != .portrait { return supportedOrientations }
        if AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: window) {
            return window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
        }
        return .portrait
    }
    static func resolvedSupportedOrientations(for scene: UIWindowScene) -> UIInterfaceOrientationMask {
        if let leaseMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: scene) {
            return leaseMask
        }
        if supportedOrientations != .portrait { return supportedOrientations }
        if let window = primaryOrientationWindow(in: scene),
           AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: window)
        {
            return window.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
        }
        return .portrait
    }
    static func restorePortrait(in scene: UIWindowScene? = nil) {
        let targetScenes = scenes(matching: scene)
        let compactPortraitScenes = targetScenes.filter {
            !AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: primaryOrientationWindow(in: $0))
        }
        let needsGeometryUpdate = compactPortraitScenes.contains {
            !$0.effectiveGeometry.interfaceOrientation.isPortrait
        }
        guard supportedOrientations != .portrait || needsGeometryUpdate else { return }
        supportedOrientations = .portrait
        requestInterfaceUpdates(in: targetScenes)
        if needsGeometryUpdate { requestGeometryUpdate(to: .portrait, in: compactPortraitScenes) }
    }
    nonisolated static func shouldSnapSceneToPortraitOnDisplayTransition(
        supportedOrientations: UIInterfaceOrientationMask, allowsUnrestrictedRootOrientation: Bool,
        isScenePortrait: Bool
    ) -> Bool { supportedOrientations == .portrait && !allowsUnrestrictedRootOrientation && !isScenePortrait }
    static func reconcileDisplayOrientation(in scene: UIWindowScene? = nil) {
        let targetScenes = scenes(matching: scene)
        guard !targetScenes.isEmpty else { return }
        requestInterfaceUpdates(in: targetScenes)
        let scenesToSnapPortrait = targetScenes.filter { candidateScene in
            shouldSnapSceneToPortraitOnDisplayTransition(
                supportedOrientations: supportedOrientations,
                allowsUnrestrictedRootOrientation: AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(
                    for: primaryOrientationWindow(in: candidateScene)),
                isScenePortrait: candidateScene.effectiveGeometry.interfaceOrientation.isPortrait)
        }
        if !scenesToSnapPortrait.isEmpty { requestGeometryUpdate(to: .portrait, in: scenesToSnapPortrait) }
    }
    static func requestGeometryUpdate(
        to orientations: UIInterfaceOrientationMask, in scene: UIWindowScene?,
        onError: (@MainActor (Error) -> Void)? = nil
    ) { requestGeometryUpdate(to: orientations, in: scenes(matching: scene), onError: onError) }
    private static func primaryOrientationWindow(in scene: UIWindowScene) -> UIWindow? {
        scene.windows.first { $0.isKeyWindow && $0.participatesInAppOrientationChrome }
            ?? scene.windows.first(where: \.participatesInAppOrientationChrome)
    }
    private static func scenes(matching scene: UIWindowScene?) -> [UIWindowScene] {
        scene.map { [$0] } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    }
    private static func requestInterfaceUpdates(in scenes: [UIWindowScene]) {
        for controller in scenes.flatMap(\.windows).filter(\.participatesInAppOrientationChrome).compactMap(
            \.rootViewController)
        {
            var cursor: UIViewController? = controller
            while let current = cursor {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                current.setNeedsUpdateOfHomeIndicatorAutoHidden()
                cursor = current.presentedViewController
            }
        }
    }
    private static func requestGeometryUpdate(
        to orientations: UIInterfaceOrientationMask, in scenes: [UIWindowScene],
        onError: (@MainActor (Error) -> Void)? = nil
    ) {
        for scene in scenes {
            scene.requestGeometryUpdate(UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: orientations)) {
                error in if let onError { Task { @MainActor in onError(error) } }
            }
        }
    }
}

extension UIWindow {
    fileprivate var participatesInAppOrientationChrome: Bool { !isHidden && alpha > 0 && !(self is PlayerHostWindow) }
}

@MainActor final class AppSceneDelegate: NSObject, UIWindowSceneDelegate {
    @objc(supportedInterfaceOrientationsForWindowScene:)
    func supportedInterfaceOrientations(for windowScene: UIWindowScene) -> UIInterfaceOrientationMask {
        AppOrientationLock.resolvedSupportedOrientations(for: windowScene)
    }
    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdate coordinateSpace: any UICoordinateSpace,
        interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
        traitCollection previousTraitCollection: UITraitCollection
    ) {
        guard #unavailable(iOS 26.0) else { return }
        VideoFullscreenOrientationLease.shared.enforceActiveOrientationIfNeeded(in: windowScene)
        NativeFullscreenOrientationLease.shared.enforceActiveOrientationIfNeeded(in: windowScene)
    }
    @available(iOS 26.0, *)
    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry
    ) {
        VideoFullscreenOrientationLease.shared.enforceActiveOrientationIfNeeded(in: windowScene)
        NativeFullscreenOrientationLease.shared.enforceActiveOrientationIfNeeded(in: windowScene)
    }
}

@MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
    private var hasRegisteredSceneLifecycleObservers = false
    isolated deinit { if hasRegisteredSceneLifecycleObservers { NotificationCenter.default.removeObserver(self) } }
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowApplication {
            configuration.delegateClass = AppSceneDelegate.self
        }
        return configuration
    }
    func application(
        _ application: UIApplication,
        willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UIWindow.appearance().backgroundColor = LaunchAppearance.backgroundColor
        UINavigationBar.appearance().tintColor = .label
        UIToolbar.appearance().tintColor = .label
        return true
    }
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PlayerSystemMediaControls.clear()
        LaunchAppearance.applyToConnectedWindows()
        if !hasRegisteredSceneLifecycleObservers {
            hasRegisteredSceneLifecycleObservers = true
            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(handleSceneDidEnterBackgroundNotification(_:)),
                name: UIScene.didEnterBackgroundNotification, object: nil)
            center.addObserver(
                self, selector: #selector(handleSceneWillEnterForegroundNotification(_:)),
                name: UIScene.willEnterForegroundNotification, object: nil)
        }
        AppMemoryPressureMonitor.shared.start()
        let retiredDailyPicksReminderIDs = ["cc.bili.dailyPicks.dailyReminder"]
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.removePendingNotificationRequests(withIdentifiers: retiredDailyPicksReminderIDs)
        notificationCenter.removeDeliveredNotifications(withIdentifiers: retiredDailyPicksReminderIDs)
        return true
    }
    @objc private func handleSceneDidEnterBackgroundNotification(_ notification: Notification) {
        _ = handleSceneDidEnterBackground(notification)
    }
    @objc private func handleSceneWillEnterForegroundNotification(_ notification: Notification) {
        handleSceneWillEnterForeground(notification)
    }
    @discardableResult func handleSceneDidEnterBackground(_ notification: Notification) -> Bool {
        let app = UIApplication.shared
        let context = Self.makeSceneLifecycleEvaluationContext(
            for: notification, activePlayerWindowScene: ActivePlaybackCoordinator.shared.activePlayerWindowScene,
            connectedScenes: app.connectedScenes, applicationState: app.applicationState)
        guard Self.shouldPauseActivePlaybackForSceneDidEnterBackground(context) else {
            let role = (notification.object as? UIWindowScene)?.session.role.rawValue ?? "none"
            PlayerMetricsLog.diagnostic(
                "appLifecycle ignoreSceneBackground role=\(role) matchingPlayer=\(context.matchesActivePlayerWindowScene) hasActiveScene=\(context.hasActivePlayerWindowScene) otherFG=\(context.hasOtherForegroundApplicationScene) appState=\(context.applicationState.rawValue)"
            )
            return false
        }
        return ActivePlaybackCoordinator.shared.pauseActivePlaybackForAppBackground()
    }
    func handleSceneWillEnterForeground(_ notification: Notification) {
        if AppOrientationLock.supportedOrientations == .portrait {
            AppOrientationLock.reconcileDisplayOrientation(in: notification.object as? UIWindowScene)
        }
        let app = UIApplication.shared
        let context = Self.makeSceneLifecycleEvaluationContext(
            for: notification, activePlayerWindowScene: ActivePlaybackCoordinator.shared.activePlayerWindowScene,
            connectedScenes: app.connectedScenes, applicationState: app.applicationState)
        if Self.shouldRestoreActivePlaybackForSceneWillEnterForeground(context) {
            ActivePlaybackCoordinator.shared.restoreActivePlaybackForAppForeground()
        }
    }
    struct SceneLifecycleEvaluationContext {
        let hasNotificationObject, isWindowScene, isApplicationWindowScene, hasPrimaryAppWindow: Bool
        let matchesActivePlayerWindowScene, hasActivePlayerWindowScene, hasOtherForegroundApplicationScene: Bool
        let applicationState: UIApplication.State
    }
    static func makeSceneLifecycleEvaluationContext(
        for notification: Notification, activePlayerWindowScene: UIWindowScene?, connectedScenes: Set<UIScene>,
        applicationState: UIApplication.State
    ) -> SceneLifecycleEvaluationContext {
        let object = notification.object
        let windowScene = object as? UIWindowScene
        let isAppScene = windowScene?.session.role == .windowApplication
        let hasPrimaryWindow = windowScene?.windows.contains { !($0 is PlayerHostWindow) } ?? false
        let matchesActive =
            (windowScene != nil && activePlayerWindowScene != nil) && (windowScene === activePlayerWindowScene)
        let hasOtherFG = connectedScenes.compactMap { $0 as? UIWindowScene }.contains { candidate in
            candidate !== windowScene && candidate.session.role == .windowApplication
                && (candidate.activationState == .foregroundActive || candidate.activationState == .foregroundInactive)
                && candidate.windows.contains { !($0 is PlayerHostWindow) }
        }
        return SceneLifecycleEvaluationContext(
            hasNotificationObject: object != nil, isWindowScene: windowScene != nil,
            isApplicationWindowScene: isAppScene, hasPrimaryAppWindow: hasPrimaryWindow,
            matchesActivePlayerWindowScene: matchesActive, hasActivePlayerWindowScene: activePlayerWindowScene != nil,
            hasOtherForegroundApplicationScene: hasOtherFG, applicationState: applicationState)
    }
    static func shouldPauseActivePlaybackForSceneDidEnterBackground(_ context: SceneLifecycleEvaluationContext) -> Bool
    {
        guard context.hasNotificationObject else {
            return context.applicationState != .active && !context.hasOtherForegroundApplicationScene
        }
        guard context.isWindowScene, context.isApplicationWindowScene else { return false }
        return context.hasActivePlayerWindowScene
            ? context.matchesActivePlayerWindowScene
            : (context.hasPrimaryAppWindow && !context.hasOtherForegroundApplicationScene)
    }
    static func shouldRestoreActivePlaybackForSceneWillEnterForeground(_ context: SceneLifecycleEvaluationContext)
        -> Bool
    {
        guard context.hasNotificationObject else { return true }
        guard context.isWindowScene, context.isApplicationWindowScene else { return false }
        return context.hasActivePlayerWindowScene ? context.matchesActivePlayerWindowScene : context.hasPrimaryAppWindow
    }
    func applicationWillTerminate(_ application: UIApplication) {
        ActivePlaybackCoordinator.shared.stopActivePlayback()
        PlayerSystemMediaControls.clear()
    }
    func applicationDidEnterBackground(_ application: UIApplication) {
        ActivePlaybackCoordinator.shared.pauseActivePlaybackForAppBackground()
    }
    func applicationProtectedDataWillBecomeUnavailable(_ application: UIApplication) {
        ActivePlaybackCoordinator.shared.pauseActivePlaybackForAppBackground(pausesActivePictureInPicture: true)
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask
    { AppOrientationLock.resolvedSupportedOrientations(for: window) }
    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        RemoteImageDisplayMemoryCache.shared.clear()
        BiliEmoteMemoryCache.clear()
        DynamicAttributedTextLabel.clearRenderCache()
        VideoDetailSelectionDataCache.clearMemoryCache()
        HomeFeedNativeLayoutCalculator.clearCaches()
        Task {
            await RemoteImageCache.shared.clearMemoryCache(cancelInFlight: true)
            await VideoRangeCache.shared.clearHotMemoryCache()
            await PlayURLCache.shared.clearMemoryCache()
            await DanmakuResourceCache.shared.clear()
            await BiliAPIResponseMemoryCache.shared.clearMemoryOnly()
            await ProgressiveMediaSegmentCache.shared.clear()
        }
    }
}

@MainActor enum LaunchAppearance {
    static let backgroundColor =
        UIColor(named: "CiliciliDynamicLaunchBackground")
        ?? UIColor { UIColor.systemBackground.resolvedColor(with: $0) }
    static func apply(to window: UIWindow?) { window?.backgroundColor = backgroundColor }
    static func applyToConnectedWindows() {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).forEach(apply(to:))
    }
}

struct NavigationHistoryEntry: Identifiable, Equatable {
    let id: ObjectIdentifier
    let depth: Int
    let title: String
}

@MainActor final class NavigationHistoryController: ObservableObject {
    @Published private(set) var entries: [NavigationHistoryEntry] = []
    weak var navigationController: UINavigationController?
    private weak var observedTransitionCoordinator: UIViewControllerTransitionCoordinator?
    private var titles: [ObjectIdentifier: String] = [:]
    private var latestPathDepth = 0
    private var latestRootTitle = ""
    func register(title: String, controller: UIViewController, in navigation: UINavigationController) {
        guard navigationController == nil || navigationController === navigation else { return }
        navigationController = navigation
        titles[ObjectIdentifier(controller)] = title
    }
    func scheduleRefresh(pathDepth: Int, rootTitle: String) {
        latestPathDepth = pathDepth
        latestRootTitle = rootTitle
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refresh(pathDepth: self.latestPathDepth, rootTitle: self.latestRootTitle)
        }
    }
    func refresh(pathDepth: Int, rootTitle: String) {
        latestPathDepth = pathDepth
        latestRootTitle = rootTitle
        observeActiveTransitionIfNeeded()
        guard let controllers = navigationController?.viewControllers, controllers.count >= pathDepth + 1 else {
            if !entries.isEmpty { entries = [] }
            return
        }
        let liveIDs = Set(controllers.map(ObjectIdentifier.init))
        titles = titles.filter { liveIDs.contains($0.key) }
        let history = controllers.dropLast().enumerated().reversed().map { depth, controller in
            NavigationHistoryEntry(
                id: ObjectIdentifier(controller), depth: depth,
                title: depth == 0
                    ? rootTitle
                    : Self.nonEmptyTitle(titles[ObjectIdentifier(controller)])
                        ?? Self.nonEmptyTitle(Self.pageTitle(in: controller))
                        ?? Self.nonEmptyTitle(controller.navigationItem.title)
                        ?? Self.nonEmptyTitle(controller.title)
                        ?? "页面")
        }
        if entries != history { entries = history }
    }
    private func observeActiveTransitionIfNeeded() {
        guard let coordinator = navigationController?.transitionCoordinator,
            observedTransitionCoordinator !== coordinator
        else { return }
        observedTransitionCoordinator = coordinator
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.observedTransitionCoordinator === coordinator {
                    self.observedTransitionCoordinator = nil
                }
                self.scheduleRefresh(pathDepth: self.latestPathDepth, rootTitle: self.latestRootTitle)
            }
        }
    }
    private static func nonEmptyTitle(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
    private static func pageTitle(in controller: UIViewController) -> String? {
        var children = controller.children
        while let child = children.first {
            children.removeFirst()
            if let probe = child as? NavigationHistoryTitleProbe.Controller { return probe.historyTitle }
            children.append(contentsOf: child.children)
        }
        return nil
    }
    func removalCount(to entry: NavigationHistoryEntry, pathDepth: Int) -> Int? {
        guard let navigationController, navigationController.transitionCoordinator == nil,
            navigationController.viewControllers.count >= pathDepth + 1, entry.depth >= 0, entry.depth < pathDepth,
            ObjectIdentifier(navigationController.viewControllers[entry.depth]) == entry.id
        else { return nil }
        return pathDepth - entry.depth
    }
    func popTargetViewController(for entry: NavigationHistoryEntry, pathDepth: Int) -> UIViewController? {
        guard let navigationController, navigationController.transitionCoordinator == nil else { return nil }
        let controllers = navigationController.viewControllers
        guard controllers.count > pathDepth + 1, entry.depth >= pathDepth, entry.depth < controllers.count - 1 else {
            return nil
        }
        let target = controllers[entry.depth]
        guard ObjectIdentifier(target) == entry.id else { return nil }
        return target
    }
}

struct NavigationHistoryContext {
    let controller: NavigationHistoryController
    let path: Binding<NavigationPath>
    let rootTitle: String
    func refresh() { controller.refresh(pathDepth: path.wrappedValue.count, rootTitle: rootTitle) }
    func scheduleRefresh() { controller.scheduleRefresh(pathDepth: path.wrappedValue.count, rootTitle: rootTitle) }
    func pop(to entry: NavigationHistoryEntry) {
        let pathDepth = path.wrappedValue.count
        if let count = controller.removalCount(to: entry, pathDepth: pathDepth) {
            path.wrappedValue.removeLast(count)
            return
        }
        if let target = controller.popTargetViewController(for: entry, pathDepth: pathDepth),
            let navigation = controller.navigationController
        {
            let shouldAnimate = navigation.viewIfLoaded?.window != nil
            navigation.popToViewController(target, animated: shouldAnimate)
            controller.scheduleRefresh(pathDepth: path.wrappedValue.count, rootTitle: rootTitle)
        }
    }
    func popOne() {
        let pathDepth = path.wrappedValue.count
        if let navigation = controller.navigationController,
            navigation.transitionCoordinator == nil,
            navigation.viewControllers.count > pathDepth + 1
        {
            let shouldAnimate = navigation.viewIfLoaded?.window != nil
            navigation.popViewController(animated: shouldAnimate)
            controller.scheduleRefresh(pathDepth: path.wrappedValue.count, rootTitle: rootTitle)
            return
        }
        if !path.wrappedValue.isEmpty { path.wrappedValue.removeLast() }
    }
}

extension EnvironmentValues {
    @Entry var navigationHistoryBackAction: EnvironmentVoidAction? = nil
    @Entry var navigationHistoryContext: NavigationHistoryContext? = nil
}

extension View {
    func navigationHistoryStack(path: Binding<NavigationPath>, rootTitle: String) -> some View {
        modifier(NavigationHistoryStackModifier(path: path, rootTitle: rootTitle))
    }
    func navigationHistoryTitle(_ title: String) -> some View { modifier(NavigationHistoryTitleModifier(title: title)) }
}

private struct NavigationHistoryStackModifier: ViewModifier {
    let path: Binding<NavigationPath>
    let rootTitle: String
    @StateObject private var controller = NavigationHistoryController()
    func body(content: Content) -> some View {
        content.environment(
            \.navigationHistoryContext,
            NavigationHistoryContext(controller: controller, path: path, rootTitle: rootTitle)
        ).onChange(of: path.wrappedValue.count) { _, newCount in
            controller.scheduleRefresh(pathDepth: newCount, rootTitle: rootTitle)
        }.onAppear { controller.scheduleRefresh(pathDepth: path.wrappedValue.count, rootTitle: rootTitle) }
    }
}

private struct NavigationHistoryTitleModifier: ViewModifier {
    let title: String
    @Environment(\.navigationHistoryContext) private var history
    func body(content: Content) -> some View {
        content.background { NavigationHistoryTitleProbe(title: title, history: history).allowsHitTesting(false) }
    }
}

private struct NavigationHistoryTitleProbe: UIViewControllerRepresentable {
    let title: String
    let history: NavigationHistoryContext?
    func makeUIViewController(context: Context) -> Controller { Controller(title: title, history: history) }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.historyTitle = title
        controller.history = history
        controller.scheduleRefresh()
    }
    final class Controller: UIViewController {
        var historyTitle: String
        var history: NavigationHistoryContext?
        init(title: String, history: NavigationHistoryContext?) {
            historyTitle = title
            self.history = history
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func loadView() { view = ClearPassthroughView() }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            scheduleRefresh()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleRefresh()
        }
        func scheduleRefresh() {
            guard history != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
        private func refresh() {
            guard let history, let navigation = navigationController else { return }
            var ancestor = parent
            while let controller = ancestor {
                if navigation.viewControllers.contains(where: { $0 === controller }) {
                    history.controller.register(title: historyTitle, controller: controller, in: navigation)
                    history.refresh()
                    return
                }
                ancestor = controller.parent
            }
        }
    }
}

@MainActor final class SystemBackGestureDelegateLease {
    private weak var navigationController: UINavigationController?
    private weak var ownerObject: AnyObject?
    private var inheritedEdgePopDelegate, inheritedContentPopDelegate: UIGestureRecognizerDelegate?
    func acquire(in navigationController: UINavigationController, owner: UIGestureRecognizerDelegate) {
        let ownerObject = owner as AnyObject
        if self.navigationController !== navigationController || self.ownerObject !== ownerObject {
            release()
            self.navigationController = navigationController
            self.ownerObject = ownerObject
            inheritedEdgePopDelegate = navigationController.interactivePopGestureRecognizer?.delegate
            inheritedContentPopDelegate = navigationController.interactiveContentPopGestureRecognizer?.delegate
        }
        for recognizer in [
            navigationController.interactivePopGestureRecognizer,
            navigationController.interactiveContentPopGestureRecognizer,
        ].compactMap(\.self) {
            recognizer.isEnabled = true
            recognizer.delegate = owner
        }
    }
    func release() {
        if let navigationController, let ownerObject {
            if let edge = navigationController.interactivePopGestureRecognizer,
                edge.delegate as AnyObject === ownerObject
            {
                edge.delegate = inheritedEdgePopDelegate
            }
            if let content = navigationController.interactiveContentPopGestureRecognizer,
                content.delegate as AnyObject === ownerObject
            {
                content.delegate = inheritedContentPopDelegate
            }
        }
        navigationController = nil
        ownerObject = nil
        inheritedEdgePopDelegate = nil
        inheritedContentPopDelegate = nil
    }
}
