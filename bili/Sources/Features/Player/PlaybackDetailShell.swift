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
        isDuoFoldedCover: Bool
    ) -> Bool {
        isDuoInnerDisplay || isDuoFoldedCover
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
    let statusBarStyle: UIStatusBarStyle
    @State private var isDuoFoldedCover = false
    func body(content: Content) -> some View {
        let disablesVerticalBar = isHidden || envDisablesDuoVerticalBar
        let hidesOverlays = isHidden || isDuoInnerDisplay
        let effectiveStatusBarHidden = hidesOverlays || envIsDuoFoldedCover || isDuoFoldedCover
        let propagatesStatusBarHiddenToRoot = PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
            isDuoInnerDisplay: isDuoInnerDisplay,
            isDuoFoldedCover: envIsDuoFoldedCover || isDuoFoldedCover
        )
        content.onGeometryChange(for: Bool.self) { proxy in
            AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                containerSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
                || AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                    for: UIApplication.shared.playbackDetailForegroundKeyWindow)
        } action: { nextValue in
            if isDuoFoldedCover != nextValue { isDuoFoldedCover = nextValue }
        }.adaptiveDuoFullscreenChrome(
            isHidden: disablesVerticalBar, statusBarHidden: effectiveStatusBarHidden,
            persistentOverlaysHidden: hidesOverlays
        ).preference(key: PlaybackDetailStatusBarHiddenPreferenceKey.self, value: propagatesStatusBarHiddenToRoot)
            .background {
                StatusBarStyleBridge(
                    style: statusBarStyle, isHidden: effectiveStatusBarHidden, disablesVerticalBar: disablesVerticalBar,
                    hidesHomeIndicator: hidesOverlays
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
    func playbackDetailSystemChrome(isHidden: Bool, statusBarStyle: UIStatusBarStyle = .lightContent) -> some View {
        modifier(PlaybackDetailSystemChrome(isHidden: isHidden, statusBarStyle: statusBarStyle))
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

@MainActor final class PlaybackNavigationBarTouchPassthrough {
    private weak var navigationBar: UINavigationBar?
    private var previousInteraction = true
    private var previousAccessibilityElementsHidden = false
    func begin(in navigationController: UINavigationController?) {
        guard let bar = navigationController?.navigationBar else { return }
        if navigationBar !== bar {
            end()
            previousInteraction = bar.isUserInteractionEnabled
            previousAccessibilityElementsHidden = bar.accessibilityElementsHidden
            navigationBar = bar
        }
        reapplyIfNeeded()
    }
    func reapplyIfNeeded() {
        guard let bar = navigationBar else { return }
        if bar.isUserInteractionEnabled { bar.isUserInteractionEnabled = false }
        if !bar.accessibilityElementsHidden { bar.accessibilityElementsHidden = true }
    }
    func end() {
        navigationBar?.isUserInteractionEnabled = previousInteraction
        navigationBar?.accessibilityElementsHidden = previousAccessibilityElementsHidden
        navigationBar = nil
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

struct StatusBarStyleBridge: UIViewControllerRepresentable {
    let style: UIStatusBarStyle
    let isHidden: Bool
    var disablesVerticalBar: Bool? = nil
    var hidesHomeIndicator: Bool? = nil
    private var effectiveDisablesVerticalBar: Bool { disablesVerticalBar ?? isHidden }
    private var effectiveHidesHomeIndicator: Bool { hidesHomeIndicator ?? isHidden }
    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            style: style, isHidden: isHidden, disablesVerticalBar: effectiveDisablesVerticalBar,
            hidesHomeIndicator: effectiveHidesHomeIndicator)
    }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.update(
            style: style, isHidden: isHidden, disablesVerticalBar: effectiveDisablesVerticalBar,
            hidesHomeIndicator: effectiveHidesHomeIndicator)
    }
    final class Controller: UIViewController {
        private(set) var style: UIStatusBarStyle
        private(set) var isHidden: Bool
        private(set) var disablesVerticalBar: Bool
        private(set) var hidesHomeIndicator: Bool
        private var isChromeActive = false
        private weak var styledNavigationBar: UINavigationBar?
        private var savedBarStyle: UIBarStyle?
        private var savedBarInterfaceStyle: UIUserInterfaceStyle?
        init(style: UIStatusBarStyle, isHidden: Bool, disablesVerticalBar: Bool, hidesHomeIndicator: Bool) {
            self.style = style
            self.isHidden = isHidden
            self.disablesVerticalBar = disablesVerticalBar
            self.hidesHomeIndicator = hidesHomeIndicator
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
        @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
            disablesVerticalBar ? .disabled : .automatic
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setChromeActive(true)
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setChromeActive(true)
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setChromeActive(false)
            transitionCoordinator?.notifyWhenInteractionChanges { [weak self] context in
                if context.isCancelled { self?.setChromeActive(true) }
            }
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil {
                setChromeActive(false)
            } else if isChromeActive { setChromeActive(true) }
        }
        func update(style: UIStatusBarStyle, isHidden: Bool, disablesVerticalBar: Bool, hidesHomeIndicator: Bool) {
            let statusBarChanged = self.style != style || self.isHidden != isHidden
            let homeIndicatorChanged = self.hidesHomeIndicator != hidesHomeIndicator
            let verticalBarChanged = self.disablesVerticalBar != disablesVerticalBar
            self.style = style
            self.isHidden = isHidden
            self.disablesVerticalBar = disablesVerticalBar
            self.hidesHomeIndicator = hidesHomeIndicator
            if isChromeActive && style == .lightContent {
                applyNavigationBarStyleIfNeeded()
            } else { restoreNavigationBarStyle() }
            if statusBarChanged || homeIndicatorChanged || verticalBarChanged {
                requestChromeUpdate(
                    statusBar: statusBarChanged,
                    homeIndicator: homeIndicatorChanged,
                    verticalBar: verticalBarChanged
                )
            }
        }
        private func setChromeActive(_ active: Bool) {
            isChromeActive = active
            if active && style == .lightContent { applyNavigationBarStyleIfNeeded() } else { restoreNavigationBarStyle() }
            requestChromeUpdate(statusBar: true, homeIndicator: true, verticalBar: true)
        }
        private func applyNavigationBarStyleIfNeeded() {
            guard isChromeActive, style == .lightContent, let bar = navigationController?.navigationBar else { return }
            if styledNavigationBar !== bar {
                restoreNavigationBarStyle()
                styledNavigationBar = bar
                savedBarStyle = bar.barStyle
                savedBarInterfaceStyle = bar.overrideUserInterfaceStyle
            }
            if bar.barStyle != .black { bar.barStyle = .black }
            if bar.overrideUserInterfaceStyle != .dark { bar.overrideUserInterfaceStyle = .dark }
        }
        private func restoreNavigationBarStyle() {
            guard let bar = styledNavigationBar else { return }
            if let savedBarStyle { bar.barStyle = savedBarStyle }
            if let savedBarInterfaceStyle { bar.overrideUserInterfaceStyle = savedBarInterfaceStyle }
            styledNavigationBar = nil
            savedBarStyle = nil
            savedBarInterfaceStyle = nil
        }
        private func requestChromeUpdate(statusBar: Bool, homeIndicator: Bool, verticalBar: Bool) {
            var controllers = [UIViewController]()
            var current: UIViewController? = self
            while let controller = current {
                controllers.append(controller)
                current = controller.parent
            }
            if let navigationController { controllers.append(navigationController) }
            if let tabBarController { controllers.append(tabBarController) }
            if let root = view.window?.rootViewController { controllers.append(root) }
            var seen = Set<ObjectIdentifier>()
            let uniqueControllers = controllers.filter { seen.insert(ObjectIdentifier($0)).inserted }
            if statusBar {
                let applyStatusBarUpdate = {
                    for controller in uniqueControllers {
                        controller.setNeedsStatusBarAppearanceUpdate()
                    }
                }
                if let coordinator = transitionCoordinator ?? parent?.transitionCoordinator
                    ?? navigationController?.transitionCoordinator
                {
                    coordinator.animate(alongsideTransition: { _ in applyStatusBarUpdate() })
                } else {
                    UIView.animate(
                        withDuration: isHidden ? 0.12 : 0.18,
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
                if #available(iOS 27.1, *) {
                    for controller in uniqueControllers {
                        controller.setNeedsUpdateOfVerticalBarConfiguration()
                    }
                }
            }
        }
    }
}

enum PlaybackDetailContentMetrics {
    static let horizontalPadding: CGFloat = 20
    static let spacing: CGFloat = 10
    static let topPadding: CGFloat = 8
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
    @State private var keepsInitialContent = true
    init(_ value: Value?, performanceContext: PlaybackDetailPerformanceContext? = nil,
        @ViewBuilder loadedContent: @escaping (Value) -> LoadedContent,
        @ViewBuilder initialContent: @escaping () -> InitialContent) {
        self.value = value
        self.performanceContext = performanceContext
        self.loadedContent = loadedContent
        self.initialContent = initialContent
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
            .playbackDetailSystemChrome(isHidden: hidesSystemChrome, statusBarStyle: statusBarStyle).preference(
                key: VideoDetailStatusBarContrastPreferenceKey.self,
                value: statusBarStyle == .lightContent && isStatusBarContrastActive).onAppear {
                isStatusBarContrastActive = true
                if let performanceContext {
                    PlaybackDetailPerformanceMonitor.shared.begin(performanceContext)
                    PlaybackDetailPerformanceMonitor.shared.mark(.pageAppeared, context: performanceContext)
                }
                lifecycleActions.handleAppear()
            }.onChange(of: scenePhase) { _, phase in lifecycleActions.handleScenePhaseChanged(phase) }.onDisappear {
                isStatusBarContrastActive = false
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
    var body: some View {
        Text(text).appTypography(typographyRole, fallback: .callout.weight(.semibold)).foregroundStyle(.primary)
            .lineLimit(lineLimit).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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
