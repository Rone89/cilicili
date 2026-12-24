import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

nonisolated enum VideoDetailSurfaceChromePolicy {
    static func showsFullscreenStatusControls(usesFullscreenChrome: Bool, isPortraitFullscreen: Bool) -> Bool {
        usesFullscreenChrome && !isPortraitFullscreen
    }
}

/// Resolves whether the video detail route keeps system chrome (`hidesSystemChrome` / native `.bottomBar`) hidden,
/// including when exiting temporary fullscreen-stage overlays back into a two-column split layout (Duo landscape / iPad).
nonisolated enum VideoDetailImmersiveChromePolicy {
    static func shouldUseImmersiveChrome(
        isLandscapeFullscreen: Bool,
        isPortraitFullscreen: Bool,
        isInPlaceFullscreen: Bool,
        isPortraitFeedPresentationActive: Bool,
        ignoresTemporaryStageFullscreen: Bool = false,
        isTwoColumnSplit: Bool,
        usesDuoVerticalRailInTwoColumnSplit: Bool
    ) -> Bool {
        if isLandscapeFullscreen || isPortraitFeedPresentationActive {
            return true
        }
        if !ignoresTemporaryStageFullscreen && (isPortraitFullscreen || isInPlaceFullscreen) {
            return true
        }
        guard isTwoColumnSplit else { return false }
        return !usesDuoVerticalRailInTwoColumnSplit
    }
}

nonisolated struct VideoDetailRotationRequestCoalescer {
    private(set) var isTransitioning = false
    private(set) var pendingTarget: UIInterfaceOrientationMask?
    mutating func beginTransition() { isTransitioning = true }
    mutating func submit(_ target: UIInterfaceOrientationMask) -> UIInterfaceOrientationMask? {
        guard isTransitioning else { return target }
        pendingTarget = target
        return nil
    }
    mutating func completeTransition(currentOrientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask? {
        isTransitioning = false
        defer { pendingTarget = nil }
        guard let pendingTarget, !pendingTarget.contains(Self.mask(for: currentOrientation)) else { return nil }
        return pendingTarget
    }
    mutating func reset() {
        isTransitioning = false
        pendingTarget = nil
    }
    private static func mask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: []
        }
    }
}

nonisolated struct VideoDetailRotationPolicy: Equatable {
    func hidesContentHost(duringTransitionToLandscape _: Bool) -> Bool { false }
    var publishesContentLayoutDuringSystemTransition: Bool { false }
    var hidesPlaybackControlsDuringSystemTransition: Bool { true }
    func usesPrewarmedFastRecovery(hasPrewarmedRotationChrome: Bool) -> Bool { hasPrewarmedRotationChrome }
    func restoresPortraitAfterResolvingPortraitVideo(isCurrentlyLandscape: Bool) -> Bool { isCurrentlyLandscape }
    func preferredLandscapeInterfaceOrientation(
        currentInterfaceOrientation: UIInterfaceOrientation?, deviceOrientation: UIDeviceOrientation
    ) -> UIInterfaceOrientationMask {
        if currentInterfaceOrientation == .landscapeLeft { return .landscapeLeft }
        if currentInterfaceOrientation == .landscapeRight { return .landscapeRight }
        return deviceOrientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    }
}

nonisolated struct VideoDetailRotationRecoveryPolicy: Equatable {
    func watchdogDelay(coordinatorDuration: TimeInterval) -> TimeInterval { max(1.25, coordinatorDuration + 0.75) }
    func resolvesLandscape(interfaceOrientation: UIInterfaceOrientation?, fallbackBounds: CGSize) -> Bool {
        switch interfaceOrientation {
        case .landscapeLeft, .landscapeRight: true
        case .portrait, .portraitUpsideDown: false
        default: fallbackBounds.width > fallbackBounds.height
        }
    }
}

@MainActor enum PlaybackRotationPhase: Equatable {
    case embedded, preparingLandscape, landscape, preparingPortrait, portraitFullscreen, recovering
}

@MainActor final class PlaybackRotationCoordinator: ObservableObject {
    @Published private(set) var phase: PlaybackRotationPhase = .embedded
    @Published private(set) var isSystemRotationTransitioning = false
    @Published private(set) var isLandscape = false
    @Published private(set) var isPortraitFullscreen = false
    @Published private(set) var isInPlaceFullscreen = false
    @Published private(set) var prewarmLandscape: Bool?
    private var requestCoalescer = VideoDetailRotationRequestCoalescer()
    private(set) var isViewActive = false
    var isAnyFullscreen: Bool { isLandscape || isPortraitFullscreen || isInPlaceFullscreen }
    var isTransitioning: Bool { isSystemRotationTransitioning || requestCoalescer.isTransitioning }
    var chromeLandscape: Bool {
        if let prewarmLandscape { return prewarmLandscape }
        if isInPlaceFullscreen { return true }
        switch phase {
        case .preparingLandscape, .landscape: return true
        case .preparingPortrait, .embedded, .portraitFullscreen, .recovering: return isLandscape
        }
    }
    var layoutLandscape: Bool {
        if isInPlaceFullscreen { return true }
        switch phase {
        case .preparingLandscape: return true
        case .preparingPortrait: return false
        case .embedded, .landscape, .portraitFullscreen, .recovering: return isLandscape
        }
    }
    var pendingTarget: UIInterfaceOrientationMask? { requestCoalescer.pendingTarget }
    func activate(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        isViewActive = true
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        isSystemRotationTransitioning = false
        requestCoalescer.reset()
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func beginSystemTransition(toLandscape: Bool) {
        requestCoalescer.beginTransition()
        isSystemRotationTransitioning = true
        phase = toLandscape ? .preparingLandscape : .preparingPortrait
    }
    @discardableResult func finishSystemTransition(toLandscape: Bool, currentOrientation: UIInterfaceOrientation)
        -> UIInterfaceOrientationMask?
    {
        isSystemRotationTransitioning = false
        isLandscape = toLandscape
        prewarmLandscape = nil
        setStablePhase(isLandscape: toLandscape, isPortraitFullscreen: isPortraitFullscreen)
        return requestCoalescer.completeTransition(currentOrientation: currentOrientation)
    }
    func recover(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        phase = .recovering
        isSystemRotationTransitioning = false
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        requestCoalescer.reset()
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func reconcileStableState(isLandscape: Bool, isPortraitFullscreen: Bool = false) {
        isSystemRotationTransitioning = false
        self.isLandscape = isLandscape
        self.isPortraitFullscreen = isPortraitFullscreen
        prewarmLandscape = nil
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: isPortraitFullscreen)
    }
    func setPortraitFullscreen(_ active: Bool) {
        guard isPortraitFullscreen != active else { return }
        isLandscape = false
        isInPlaceFullscreen = false
        isPortraitFullscreen = active
        setStablePhase(isLandscape: false, isPortraitFullscreen: active)
    }
    func setInPlaceFullscreen(_ active: Bool) {
        guard isInPlaceFullscreen != active else { return }
        isPortraitFullscreen = false
        isInPlaceFullscreen = active
        if !active { isLandscape = false }
        setStablePhase(isLandscape: isLandscape, isPortraitFullscreen: false)
    }
    func beginChromePrewarm(for landscape: Bool) { prewarmLandscape = landscape }
    func endChromePrewarm() { prewarmLandscape = nil }
    @discardableResult func requestGeometryUpdate(
        to target: UIInterfaceOrientationMask, in scene: UIWindowScene?, onError: (@MainActor (Error) -> Void)? = nil
    ) -> Bool {
        guard let target = requestCoalescer.submit(target) else { return false }
        AppOrientationLock.requestGeometryUpdate(to: target, in: scene, onError: onError)
        return true
    }
    func updateOrientationLock(isPortraitVideo: Bool, isCurrentlyLandscape: Bool, in scene: UIWindowScene?) {
        if isPortraitVideo {
            AppOrientationLock.update(to: .portrait, in: scene)
            if isCurrentlyLandscape || scene?.effectiveGeometry.interfaceOrientation.isLandscape == true {
                requestGeometryUpdate(to: .portrait, in: scene)
            }
        } else {
            AppOrientationLock.update(to: .allButUpsideDown, in: scene)
        }
    }
    func allowLandscape(in scene: UIWindowScene?) { AppOrientationLock.update(to: .allButUpsideDown, in: scene) }
    func restorePortrait(in scene: UIWindowScene?) {
        isViewActive = false
        requestCoalescer.reset()
        isSystemRotationTransitioning = false
        isLandscape = false
        isPortraitFullscreen = false
        isInPlaceFullscreen = false
        prewarmLandscape = nil
        AppOrientationLock.restorePortrait(in: scene)
    }
    func deactivate(in scene: UIWindowScene?) {
        phase = .recovering
        restorePortrait(in: scene)
        phase = .embedded
    }
    private func setStablePhase(isLandscape: Bool, isPortraitFullscreen: Bool) {
        if isPortraitFullscreen {
            phase = .portraitFullscreen
        } else if isLandscape {
            phase = .landscape
        } else {
            phase = .embedded
        }
    }
}

@MainActor enum VideoDetailRotationWindowMask {
    private static weak var overlayView: UIView?
    private static weak var imageView: UIImageView?
    private static var removalTask: Task<Void, Never>?
    private static var generation = 0
    @discardableResult static func hold(snapshot: PlaybackTransitionSnapshot?, frame: CGRect? = nil) -> Bool {
        removalTask?.cancel()
        generation &+= 1
        guard
            let window = UIApplication.shared.videoDetailKeyWindow
                ?? UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return false }
        let overlay = overlayView ?? makeOverlayView()
        let image = imageView ?? makeImageView()
        if overlay.superview !== window {
            overlay.removeFromSuperview()
            overlay.frame = window.bounds
            overlay.autoresizingMask = []
            window.addSubview(overlay)
        }
        if image.superview == nil { overlay.addSubview(image) }
        overlay.frame = window.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.backgroundColor = .black
        overlay.isOpaque = true
        image.layer.removeAllAnimations()
        if let frame, frame.isUsable {
            image.frame = frame
            image.autoresizingMask = []
        } else {
            image.frame = overlay.bounds
            image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        image.image = snapshot?.image
        image.alpha = 1
        image.contentMode = .scaleAspectFit
        overlay.alpha = 1
        overlay.isHidden = false
        overlayView = overlay
        imageView = image
        PlayerMetricsLog.diagnostic(
            "rotationWindowMask hold hasImage=\(snapshot?.image != nil) snapshotVideo=\(snapshot?.isVideoFrame == true) frame=\(image.frame) window=\(window.bounds)"
        )
        return snapshot?.image != nil
    }
    static func release(after delay: UInt64, fadeDuration: UInt64) {
        guard overlayView != nil else { return }
        PlayerMetricsLog.diagnostic(
            "rotationWindowMask release delayMs=\(delay / 1_000_000) fadeMs=\(fadeDuration / 1_000_000)")
        removalTask?.cancel()
        generation &+= 1
        let releaseGeneration = generation
        removalTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, releaseGeneration == generation else { return }
            UIView.animate(
                withDuration: TimeInterval(fadeDuration) / 1_000_000_000, delay: 0,
                options: [.beginFromCurrentState, .curveLinear, .allowUserInteraction]
            ) {
                overlayView?.alpha = 0
            } completion: { _ in
                Task { @MainActor in
                    guard releaseGeneration == generation else { return }
                    remove()
                }
            }
        }
    }
    static func remove() {
        PlayerMetricsLog.diagnostic("rotationWindowMask remove hadOverlay=\(overlayView != nil)")
        removalTask?.cancel()
        removalTask = nil
        generation &+= 1
        overlayView?.removeFromSuperview()
        overlayView = nil
        imageView = nil
    }
    private static func makeOverlayView() -> UIView {
        let overlay = UIView()
        overlay.backgroundColor = .black
        overlay.isOpaque = true
        overlay.isUserInteractionEnabled = false
        overlay.clipsToBounds = true
        overlay.layer.zPosition = CGFloat.greatestFiniteMagnitude
        return overlay
    }
    private static func makeImageView() -> UIImageView {
        let imageView = UIImageView()
        imageView.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isOpaque = true
        imageView.autoresizingMask = []
        imageView.layer.magnificationFilter = .linear
        imageView.layer.minificationFilter = .trilinear
        imageView.layer.allowsEdgeAntialiasing = true
        return imageView
    }
}

extension CGRect { fileprivate var isUsable: Bool { width > 1 && height > 1 && !isNull && !isInfinite } }

extension GeometryProxy {
    var fullscreenContainerGeometry: PlaybackDetailFullscreenGeometry {
        playbackDetailFullscreenGeometry(window: UIApplication.shared.playbackDetailForegroundKeyWindow) {
            window, rootView in
            Self.resolvedFullscreenSize(
                windowSize: window.bounds.size, rootSize: rootView.bounds.size,
                orientation: window.windowScene?.effectiveGeometry.interfaceOrientation)
        }
    }
    private static func resolvedFullscreenSize(
        windowSize: CGSize, rootSize: CGSize, orientation: UIInterfaceOrientation?
    ) -> CGSize {
        let candidates = [rootSize, windowSize].filter { $0.width > 1 && $0.height > 1 }
        guard let orientation else { return candidates.first ?? windowSize }
        if orientation.isLandscape {
            if let landscapeSize = candidates.first(where: { $0.width >= $0.height }) { return landscapeSize }
            let fallback = candidates.first ?? windowSize
            return CGSize(width: max(fallback.width, fallback.height), height: min(fallback.width, fallback.height))
        }
        if orientation.isPortrait {
            if let portraitSize = candidates.first(where: { $0.height >= $0.width }) { return portraitSize }
            let fallback = candidates.first ?? windowSize
            return CGSize(width: min(fallback.width, fallback.height), height: max(fallback.width, fallback.height))
        }
        return candidates.first ?? windowSize
    }
}

struct VideoRotationFrameReportFloatingWindow: View {
    @ObservedObject private var store = VideoRotationFrameReportStore.shared
    let metricsID: String
    let contentInsets: EdgeInsets
    @State private var dismissedReportID: UUID?
    @State private var didCopy = false
    var body: some View {
        if let report = store.latestReport, report.metricsID == metricsID, dismissedReportID != report.id {
            VStack {
                HStack {
                    Spacer(minLength: 16)
                    panel(for: report).padding(.top, max(contentInsets.top + 12, 18)).padding(
                        .trailing, max(contentInsets.trailing + 12, 14))
                }
                Spacer()
            }.transition(.opacity.combined(with: .scale(scale: 0.98))).animation(
                .easeInOut(duration: 0.18), value: report.id)
        }
    }
    private func panel(for report: VideoRotationFrameReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("旋转报告", systemImage: "rotate.right").font(.caption.weight(.semibold))
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = report.copyText
                    didCopy = true
                } label: {
                    Image(systemName: didCopy ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold)).frame(
                        width: 28, height: 24)
                }.buttonStyle(.plain).accessibilityLabel(didCopy ? "已复制旋转报告" : "复制旋转报告")
                Button {
                    dismissedReportID = report.id
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 24, height: 24)
                }.buttonStyle(.plain).accessibilityLabel("关闭旋转报告")
            }
            HStack(spacing: 10) {
                metric("P95", value("p95", in: report.message))
                metric("MAX", value("max", in: report.message))
                metric("Hitch", value("hitch", in: report.message))
                metric("Drop", value("drop", in: report.message))
            }.font(.caption2.monospacedDigit())
            Text(didCopy ? "已复制完整日志" : "点复制可发送完整日志").font(.caption2).foregroundStyle(.secondary)
        }.foregroundStyle(.primary).padding(.horizontal, 12).padding(.vertical, 10).frame(
            width: 260, alignment: .leading
        ).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 0.5)
        ).shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4).onChange(of: report.id) { _, _ in didCopy = false
        }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.72)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func value(_ key: String, in message: String) -> String {
        message.split(separator: " ").first(where: { $0.hasPrefix("\(key)=") }).map {
            String($0.dropFirst(key.count + 1))
        } ?? "-"
    }
}

@MainActor final class VideoDetailSwiftUIContainerModel: ObservableObject {
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let rotationCoordinator: PlaybackRotationCoordinator
    let contentUpdateGate: VideoDetailContentUpdateGate
    let contentState = VideoDetailShellContentView.State()
    @Published private(set) var activePlayerViewModel: PlayerStateViewModel?
    @Published private(set) var surfacePlayerViewModel: PlayerStateViewModel?
    @Published private(set) var isTransferredToSystemMiniPlayer = false
    @Published private(set) var videoAspectRatio: CGFloat
    @Published private(set) var currentPlayerHeight: CGFloat?
    private(set) var lastScrollOffset: CGFloat = 0
    @Published private(set) var isCollapsedChromeActive = false
    @Published private(set) var isPlaybackActiveSnapshot = false
    @Published private(set) var isBareSurfaceTransitionActive = false
    @Published private(set) var retainsChromeDuringBareSurfaceTransition = false
    @Published private(set) var isFullscreenStageActive = false
    @Published private(set) var pageColorScheme: ColorScheme?
    weak var activeSurfaceHost: VideoDetailShellSurfaceHost?
    var onActiveSurfaceHostDismantled: ((VideoDetailShellSurfaceHost) -> Void)?
    private(set) var pausedContentCoverState = VideoDetailPausedContentCoverState()
    private(set) var isStatusBarCoveredBySheet = false
    private(set) var isPausedCollapsedToolbarVisible = false
    private(set) var collapsedNavigationBarHeight: CGFloat = VideoDetailShellLayout.pausedCollapsedBarHeight
    private var pausedPlayerHeight: CGFloat?
    private(set) var playerFrame = CGRect.zero
    private(set) var contentFrame = CGRect.zero
    private(set) var splitContentFrame = CGRect.zero
    private(set) var isTwoColumnSplitActive = false
    private(set) var inlineSheetHeightFraction: CGFloat = 0.94
    private(set) var stackedBelowPlayerSheetMaxHeight: CGFloat?
    private(set) var videoSheetContext: AppVideoSheetContext = .defaultCompact
    private var lastHorizontalSizeClass: UserInterfaceSizeClass?
    private var hasActiveInlineOverlay = false
    private var lastAdaptiveMode: VideoDetailAdaptiveMode = .compactStacked
    private var lastUsesFullscreenLayout = false
    private var lastUsesDuoFoldedHorizontalBounds = false
    private var lastHidesBottomToolbarForInlineOverlay = false
    var onSplitContentGeometryChange: ((CGRect, Bool, CGFloat, CGFloat?, AppVideoSheetContext) -> Void)?
    var onInlineOverlayBottomToolbarHiddenChange: ((Bool) -> Void)?
    var onStatusBarCoveredBySheetChange: ((Bool) -> Void)?
    var onPausedCollapsedToolbarVisibilityChange: ((Bool) -> Void)?
    #if DEBUG
        let playerFrameUpdates = CurrentValueSubject<CGRect, Never>(.zero)
        let contentCoverUpdates = CurrentValueSubject<
            (frame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat), Never
        >((.zero, 0, 0))
    #endif
    @Published private(set) var navigationHistory: NavigationHistoryContext?
    @Published private(set) var usesVerticalRailInTwoColumnSplit = false
    private var pendingUsesVerticalRailInTwoColumnSplit: Bool?
    private var isVerticalRailUpdateScheduled = false
    @Published var rootSafeAreaInsets = UIEdgeInsets.zero
    private(set) var lastEmbeddedSafeAreaInsets: UIEdgeInsets?
    private(set) var interactiveScrollOffset: CGFloat = 0
    private var cancellables = Set<AnyCancellable>()
    private var playbackStateCancellables = Set<AnyCancellable>()
    private var aspectRatioCancellables = Set<AnyCancellable>()
    private var scrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    private var interactiveScrollOffsets: [VideoDetailContentTab: CGFloat] = [:]
    private var visitedContentTabs: Set<VideoDetailContentTab>
    private var activeContentTab: VideoDetailContentTab
    private var pendingInteractiveTab: VideoDetailContentTab?
    private var pendingInteractiveTabOffset: CGFloat = 0
    private var isBackgroundRenderFreezeActive = false
    private var layoutSynchronizationScheduled = false
    private var pendingLayout: VideoDetailShellLayout?
    private var lastSynchronizedLayout: VideoDetailShellLayout?
    private var lastEmbeddedContentSize: CGSize?
    private var lastCompactStageBoundsSize: CGSize?
    private var needsInitialPortraitStandardAspectCollapse = false
    init(
        viewModel: VideoDetailViewModel, initialVideo: VideoItem, runtimeSettings: VideoDetailRuntimeSettingsStore,
        rotationCoordinator: PlaybackRotationCoordinator, initialContentTab: VideoDetailContentTab
    ) {
        self.viewModel = viewModel
        self.runtimeSettings = runtimeSettings
        self.rotationCoordinator = rotationCoordinator
        contentUpdateGate = VideoDetailContentUpdateGate()
        let isTransferred = viewModel.didTransferToSystemMiniPlayer
        let initialPlayerViewModel = isTransferred ? nil : viewModel.playbackSession.activePlayer
        videoAspectRatio =
            VideoDetailInitialVideoGeometry.metadataAspectRatio(for: initialVideo)
            ?? VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) ?? initialPlayerViewModel?
            .videoAspectRatio ?? VideoDetailInitialVideoGeometry.defaultAspectRatio
        isTransferredToSystemMiniPlayer = isTransferred
        activePlayerViewModel = initialPlayerViewModel
        surfacePlayerViewModel = initialPlayerViewModel
        visitedContentTabs = [initialContentTab]
        activeContentTab = initialContentTab
        needsInitialPortraitStandardAspectCollapse =
            runtimeSettings.portraitVideoDefaultStandardAspectEnabled
            && videoAspectRatio > 0
            && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        bind()
        bindVideoAspectRatio(to: initialPlayerViewModel)
        bindPlaybackState(to: initialPlayerViewModel)
        bindSheetDriver()
    }
    var prefersPortraitStandardAspectByDefault: Bool {
        runtimeSettings.portraitVideoDefaultStandardAspectEnabled
            && videoAspectRatio > 0
            && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
    }
    func updatePageColorScheme(_ colorScheme: ColorScheme) {
        contentState.sheetDriver.setPageColorScheme(colorScheme)
        if pageColorScheme != colorScheme { pageColorScheme = colorScheme }
    }
    func updateNavigationHistory(_ history: NavigationHistoryContext?) {
        guard navigationHistory?.controller !== history?.controller else { return }
        navigationHistory = history
    }
    var isInteractiveScrollCollapseActive: Bool {
        VideoDetailShellLayout.supportsInteractiveCollapse(
            videoAspectRatio: videoAspectRatio, isPlaybackActive: isPlaybackActiveSnapshot)
    }
    var pausedContentCoverOffset: CGFloat { pausedContentCoverState.coverOffset }
    var visiblePlayerFrame: CGRect {
        guard pausedContentCoverOffset > 0.5 else { return playerFrame }
        return CGRect(
            x: playerFrame.minX, y: playerFrame.minY, width: playerFrame.width,
            height: max(playerFrame.height - pausedContentCoverOffset, 0))
    }
    func contentVisibleTopY(for layout: VideoDetailShellLayout) -> CGFloat {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else { return 0 }
        let minimumTopY = min(layout.playerFrame.height, collapsedNavigationBarHeight)
        let maxCover = max(layout.playerFrame.height - minimumTopY, 0)
        let coverOffset = min(pausedContentCoverState.coverOffset, maxCover)
        return max(layout.playerFrame.height - coverOffset, minimumTopY)
    }
    func updateCollapsedNavigationBarHeight(_ height: CGFloat) {
        let clamped = min(max(height, 40), 64)
        guard abs(collapsedNavigationBarHeight - clamped) > 0.5 else { return }
        collapsedNavigationBarHeight = clamped
        guard lastAdaptiveMode == .compactStacked, !lastUsesFullscreenLayout, !isPlaybackActiveSnapshot,
            !contentState.sheetDriver.isAnimating
        else { return }
        let resting = pausedPlayerHeight ?? playerFrame.height
        guard resting > 0 else { return }
        let standardHeight =
            contentFrame.width > 0 ? VideoDetailShellLayout.standardPlayerHeight(forWidth: contentFrame.width) : resting
        let previousConfig = contentState.sheetDriver.configuration
        let wasFullyCollapsed =
            previousConfig.maxTravel > 0.5 && contentState.sheetDriver.outerOffset >= previousConfig.maxTravel - 1
        let nextConfig = VideoDetailContentSheetConfiguration(
            restingTopY: resting, minimumTopY: min(resting, collapsedNavigationBarHeight),
            standardPlayerHeight: standardHeight, topSafeArea: max(rootSafeAreaInsets.top, 0), isPausedCoverMode: true,
            isCompactStacked: true)
        contentState.sheetDriver.updateConfiguration(
            nextConfig, targetOuterOffset: wasFullyCollapsed ? nextConfig.maxTravel : nil)
    }
    func resumePlaybackFromCollapsedHeader() {
        let player = activePlayerViewModel ?? surfacePlayerViewModel
        player?.playFromUserInteraction()
        if !contentState.sheetDriver.isAnimating, contentState.sheetDriver.outerOffset > 0.5 {
            contentState.sheetDriver.animate(to: 0, duration: 0.24)
        }
    }
    func expandPausedPlayerFromCollapsedHeader() { contentState.sheetDriver.animate(to: 0, duration: 0.24) }
    func setSecondaryContentMounted(_ mounted: Bool) {
        guard contentState.mountsSecondaryContent != mounted else { return }
        contentState.mountsSecondaryContent = mounted
    }
    func setBackgroundRenderFreezeActive(_ active: Bool) {
        isBackgroundRenderFreezeActive = active
        setContentUpdatesDeferred(false)
    }
    private func resetPortraitEmbeddedGeometry() {
        currentPlayerHeight = nil
        pausedPlayerHeight = nil
        interactiveScrollOffset = 0
        needsInitialPortraitStandardAspectCollapse = prefersPortraitStandardAspectByDefault
        resetPausedContentCover(updatesLayout: false)
        if let lastEmbeddedSafeAreaInsets { applyRootSafeAreaInsetsWithoutAnimation(lastEmbeddedSafeAreaInsets) }
    }
    func beginSystemRotation(toLandscape: Bool) {
        isBareSurfaceTransitionActive = true
        retainsChromeDuringBareSurfaceTransition = true
        contentState.suppressesInteractiveContentActions = true
        if toLandscape { resetPausedContentCover(updatesLayout: false) } else { resetPortraitEmbeddedGeometry() }
    }
    func finishSystemRotation() { recoverStableLayout() }
    func setFullscreenStageActive(_ active: Bool) {
        guard isFullscreenStageActive != active else { return }
        isFullscreenStageActive = active
        if active {
            pausedPlayerHeight = nil
            resetPausedContentCover(updatesLayout: false)
        } else {
            resetPortraitEmbeddedGeometry()
        }
        if let lastSynchronizedLayout {
            if !active {
                synchronize(layout: lastSynchronizedLayout)
            } else {
                scheduleLayoutSynchronization(lastSynchronizedLayout)
            }
        }
    }
    func recoverStableLayout() {
        isBareSurfaceTransitionActive = false
        retainsChromeDuringBareSurfaceTransition = false
        contentState.suppressesInteractiveContentActions = false
        if !isFullscreenStageActive, videoSheetContext.usesFullscreenLayout,
            let lastSynchronizedLayout, !lastSynchronizedLayout.usesFullscreenLayout
        {
            scheduleLayoutSynchronization(lastSynchronizedLayout)
        }
    }
    func prepareForInPlaceFullscreenPortraitExit() {
        resetPortraitEmbeddedGeometry()
        if let lastSynchronizedLayout, !lastSynchronizedLayout.usesFullscreenLayout {
            scheduleLayoutSynchronization(lastSynchronizedLayout)
        }
    }
    func canApplySafeAreaInsets(_ insets: UIEdgeInsets, isPortraitContainer: Bool) -> Bool {
        guard !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen, isPortraitContainer
        else { return false }
        if rotationCoordinator.isTransitioning, insets.top <= 0,
            rootSafeAreaInsets.top > 0 || (lastEmbeddedSafeAreaInsets?.top ?? 0) > 0
        {
            return false
        }
        return true
    }
    func applySafeAreaInsetsIfAppropriate(_ insets: UIEdgeInsets, isPortraitContainer: Bool) {
        guard canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else { return }
        lastEmbeddedSafeAreaInsets = insets
        applyRootSafeAreaInsetsWithoutAnimation(insets)
    }
    private func applyRootSafeAreaInsetsWithoutAnimation(_ insets: UIEdgeInsets) {
        guard rootSafeAreaInsets != insets || contentState.bottomInset != insets.bottom else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if rootSafeAreaInsets != insets { rootSafeAreaInsets = insets }
            if contentState.bottomInset != insets.bottom { contentState.bottomInset = insets.bottom }
        }
    }
    func setContentUpdatesDeferred(_ deferred: Bool) {
        let shouldDefer = deferred || isBackgroundRenderFreezeActive
        viewModel.setContentRenderUpdatesDeferred(shouldDefer)
        viewModel.setPlaybackRenderUpdatesDeferred(shouldDefer)
        contentUpdateGate.setUpdatesDeferred(shouldDefer)
    }
    func layout(
        in size: CGSize, safeAreaTop: CGFloat, safeAreaBottom: CGFloat = 0, safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        rotationCoordinator: PlaybackRotationCoordinator
    ) -> VideoDetailShellLayout {
        lastHorizontalSizeClass = horizontalSizeClass
        let effectiveIsLandscape =
            (isFullscreenStageActive && rotationCoordinator.isInPlaceFullscreen)
            ? false
            : rotationCoordinator.layoutLandscape
        // The portrait player keeps the page laid out fullscreen even while the rotation stage borrows the
        // surface or a pop gesture runs, so it returns to the same frame it left.
        let effectiveIsPortraitFullscreen =
            viewModel.isPortraitFeedPresentationActive
            || (isFullscreenStageActive ? false : rotationCoordinator.isPortraitFullscreen)
        let targetMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: size, horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: effectiveIsLandscape || effectiveIsPortraitFullscreen,
            adaptiveEnabled: true)
        let effectiveCompactBounds = size
        let isFullscreenLayoutActive = effectiveIsLandscape || effectiveIsPortraitFullscreen || isFullscreenStageActive
        if targetMode == .compactStacked, !isFullscreenLayoutActive { lastCompactStageBoundsSize = effectiveCompactBounds }
        let effectivePlayerHeight: CGFloat?
        let appliesPendingInitialPortraitCollapse =
            targetMode == .compactStacked && !isFullscreenLayoutActive
            && needsInitialPortraitStandardAspectCollapse && prefersPortraitStandardAspectByDefault
        if targetMode == .compactStacked {
            if isPlaybackActiveForLayout {
                if isInteractiveScrollCollapseActive {
                    let resolvedOffset: CGFloat
                    if appliesPendingInitialPortraitCollapse {
                        let expanded = expandedPlayerHeight(bounds: effectiveCompactBounds)
                        let minimum = minimumPlayerHeight(forWidth: effectiveCompactBounds.width)
                        resolvedOffset = max(interactiveScrollOffset, max(expanded - minimum, 0))
                    } else {
                        resolvedOffset = interactiveScrollOffset
                    }
                    effectivePlayerHeight = interactivePlayerHeight(
                        forOffset: resolvedOffset, bounds: effectiveCompactBounds)
                } else {
                    effectivePlayerHeight = currentPlayerHeight
                }
            } else {
                let maxExpandedHeight = expandedPlayerHeight(bounds: effectiveCompactBounds)
                let defaultHeight =
                    appliesPendingInitialPortraitCollapse
                    ? minimumPlayerHeight(forWidth: effectiveCompactBounds.width) : maxExpandedHeight
                let clampedPausedHeight = pausedPlayerHeight.map { min($0, maxExpandedHeight) }
                effectivePlayerHeight = clampedPausedHeight ?? currentPlayerHeight ?? defaultHeight
            }
        } else {
            effectivePlayerHeight = currentPlayerHeight
        }
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(origin: .zero, size: size), safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom,
            safeAreaLeading: safeAreaLeading, safeAreaTrailing: safeAreaTrailing, videoAspectRatio: videoAspectRatio,
            currentPlayerHeight: effectivePlayerHeight, isPlaybackActive: isPlaybackActiveForLayout,
            isLandscape: effectiveIsLandscape,
            isPortraitFullscreen: effectiveIsPortraitFullscreen,
            fullscreenContentFrameSize: lastEmbeddedContentSize, horizontalSizeClass: horizontalSizeClass)
        if !layout.usesFullscreenLayout {
            lastEmbeddedContentSize = layout.contentFrame.size
            let initialSheetConfig = sheetConfiguration(for: layout)
            let initialOuterOffset: CGFloat =
                (appliesPendingInitialPortraitCollapse && !initialSheetConfig.isPausedCoverMode)
                ? initialSheetConfig.maxTravel : 0
            contentState.sheetDriver.configureInitialLayoutIfNeeded(
                initialSheetConfig, initialOuterOffset: initialOuterOffset)
        }
        return layout
    }
    func storedInteractiveScrollOffset(for tab: VideoDetailContentTab) -> CGFloat { interactiveScrollOffsets[tab] ?? 0 }
    func synchronize(layout: VideoDetailShellLayout) {
        lastSynchronizedLayout = layout
        #if DEBUG
            if playerFrame != layout.playerFrame {
                print(
                    "[VideoDetailGeometry] coordinates=SwiftUI-root playerFrame=\(layout.playerFrame) "
                        + "contentFrame=\(layout.contentFrame) safeArea=\(rootSafeAreaInsets)")
            }
        #endif
        if playerFrame != layout.playerFrame {
            playerFrame = layout.playerFrame
            #if DEBUG
                playerFrameUpdates.send(playerFrame)
            #endif
        }
        if contentFrame != layout.contentFrame { contentFrame = layout.contentFrame }
        let visibleTopY = contentVisibleTopY(for: layout)
        if !contentState.sheetDriver.isAnimating {
            let nextConfig = sheetConfiguration(for: layout)
            var targetOuterOffset: CGFloat?
            if layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout,
                needsInitialPortraitStandardAspectCollapse, prefersPortraitStandardAspectByDefault
            {
                if isPlaybackActiveSnapshot, isInteractiveScrollCollapseActive, nextConfig.maxTravel > 0.5 {
                    needsInitialPortraitStandardAspectCollapse = false
                    targetOuterOffset = nextConfig.maxTravel
                    if abs(interactiveScrollOffset - nextConfig.maxTravel) > 0.5 {
                        interactiveScrollOffset = nextConfig.maxTravel
                    }
                    interactiveScrollOffsets[activeContentTab] = nextConfig.maxTravel
                } else if !isPlaybackActiveSnapshot, layout.contentFrame.width > 0 {
                    pausedPlayerHeight = minimumPlayerHeight(forWidth: layout.contentFrame.width)
                }
            }
            contentState.sheetDriver.updateConfiguration(nextConfig, targetOuterOffset: targetOuterOffset)
            let nextCollapsed = nextConfig.usesCollapsedToolbar(
                forOuterOffset: contentState.sheetDriver.outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
            updateStatusBarCoveredBySheet(nextCollapsed)
            updatePausedCollapsedToolbarVisible(nextCollapsed)
        }
        #if DEBUG
            let maxCover = max(layout.playerFrame.height - collapsedNavigationBarHeight, 0)
            publishContentCoverUpdate(
                contentFrame: layout.contentFrame, coverOffset: min(pausedContentCoverState.coverOffset, maxCover),
                visibleTopY: visibleTopY)
        #endif
        let isCompactFullscreenStageSheet =
            isFullscreenStageActive && layout.adaptiveMode == .compactStacked
            && (layout.playerFrame.width > layout.playerFrame.height
                || layout.contentFrame.width > layout.contentFrame.height
                || videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold)
        let effectiveSheetUsesFullscreen = layout.usesFullscreenLayout || isCompactFullscreenStageSheet
        let containerWidth = max(layout.contentFrame.maxX, layout.playerFrame.maxX)
        let containerHeight = layout.usesFullscreenLayout ? layout.playerFrame.maxY : layout.contentFrame.maxY
        let isDuoDisplay = AdaptiveLayoutPolicy.isDuoDisplay(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom
        )
        let windowBottomSafeAreaInset =
            UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.bottom
            ?? min(max(rootSafeAreaInsets.bottom, 0), 34)
        let isPortraitFeedSheetActive =
            viewModel.isPortraitFeedPresentationActive
            && !isFullscreenStageActive
            && containerHeight > containerWidth
        let nextVideoSheetContext = AppVideoSheetContext(
            adaptiveMode: layout.adaptiveMode,
            horizontalSizeClassIsRegular: lastHorizontalSizeClass == .regular && containerWidth >= 560,
            usesDuoFoldedHorizontalBounds: layout.usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: effectiveSheetUsesFullscreen,
            containerWidth: containerWidth,
            containerHeight: containerHeight,
            playerBottomY: layout.playerFrame.maxY,
            playerCenterX: layout.playerFrame.midX,
            videoAspectRatio: videoAspectRatio,
            splitCommentsWidth: layout.adaptiveMode == .twoColumnSplit ? layout.contentFrame.width : 0,
            splitPlayerColumnWidth: layout.adaptiveMode == .twoColumnSplit ? layout.playerFrame.width : 0,
            bottomSafeAreaInset: max(windowBottomSafeAreaInset, 0),
            isDuoDisplay: isDuoDisplay,
            isPortraitFeedPresentationActive: isPortraitFeedSheetActive
        )
        let nextStackedBelowPlayerHeight = nextVideoSheetContext.belowVideoDetentHeight
        let nextInlineFrame: CGRect
        let nextInlineActive: Bool
        let nextInlineHeightFraction: CGFloat
        if layout.adaptiveMode == .twoColumnSplit, !layout.usesFullscreenLayout {
            nextInlineFrame = layout.contentFrame
            nextInlineActive = true
            nextInlineHeightFraction = 0.94
        } else {
            nextInlineFrame = .zero
            nextInlineActive = false
            nextInlineHeightFraction = 0.94
        }
        let geometryChanged =
            splitContentFrame != nextInlineFrame || isTwoColumnSplitActive != nextInlineActive
            || abs(inlineSheetHeightFraction - nextInlineHeightFraction) > 0.005
            || stackedBelowPlayerSheetMaxHeight != nextStackedBelowPlayerHeight
            || videoSheetContext != nextVideoSheetContext
        if geometryChanged {
            splitContentFrame = nextInlineFrame
            isTwoColumnSplitActive = nextInlineActive
            inlineSheetHeightFraction = nextInlineHeightFraction
            stackedBelowPlayerSheetMaxHeight = nextStackedBelowPlayerHeight
            videoSheetContext = nextVideoSheetContext
            onSplitContentGeometryChange?(
                nextInlineFrame, nextInlineActive, nextInlineHeightFraction,
                nextStackedBelowPlayerHeight, nextVideoSheetContext)
        }
        lastAdaptiveMode = layout.adaptiveMode
        lastUsesFullscreenLayout = layout.usesFullscreenLayout
        lastUsesDuoFoldedHorizontalBounds = layout.usesDuoFoldedHorizontalBounds
        updateBottomToolbarVisibility()
        let targetBottomInset =
            (layout.adaptiveMode == .twoColumnSplit && !usesVerticalRailInTwoColumnSplit)
            ? max(rootSafeAreaInsets.bottom, 20) : rootSafeAreaInsets.bottom
        if abs(contentState.bottomInset - targetBottomInset) > 0.5 { contentState.bottomInset = targetBottomInset }
        guard let contentTopInset = layout.contentTopInset else { return }
        guard abs(contentState.topInset - contentTopInset) > 0.5 else { return }
        contentState.topInset = contentTopInset
    }
    func updateUsesVerticalRailInTwoColumnSplit(_ enabled: Bool) {
        let current = pendingUsesVerticalRailInTwoColumnSplit ?? usesVerticalRailInTwoColumnSplit
        guard current != enabled else { return }
        pendingUsesVerticalRailInTwoColumnSplit = enabled
        guard !isVerticalRailUpdateScheduled else { return }
        isVerticalRailUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isVerticalRailUpdateScheduled = false
            guard let latest = self.pendingUsesVerticalRailInTwoColumnSplit else { return }
            self.pendingUsesVerticalRailInTwoColumnSplit = nil
            guard self.usesVerticalRailInTwoColumnSplit != latest else { return }
            self.usesVerticalRailInTwoColumnSplit = latest
            if self.lastAdaptiveMode == .twoColumnSplit {
                let targetBottomInset = latest ? self.rootSafeAreaInsets.bottom : max(self.rootSafeAreaInsets.bottom, 20)
                if abs(self.contentState.bottomInset - targetBottomInset) > 0.5 {
                    self.contentState.bottomInset = targetBottomInset
                }
            }
        }
    }
    func setHasActiveInlineOverlay(_ active: Bool) {
        guard hasActiveInlineOverlay != active else { return }
        hasActiveInlineOverlay = active
        updateBottomToolbarVisibility()
    }
    private func updateBottomToolbarVisibility() {
        let hidesForInlineOverlay =
            ((lastAdaptiveMode == .compactStacked && !lastUsesDuoFoldedHorizontalBounds)
                || lastAdaptiveMode == .twoColumnSplit)
            && hasActiveInlineOverlay
        let shouldHide = lastUsesFullscreenLayout || hidesForInlineOverlay
        if contentState.hidesBottomToolbar != shouldHide { contentState.hidesBottomToolbar = shouldHide }
        if lastHidesBottomToolbarForInlineOverlay != hidesForInlineOverlay {
            lastHidesBottomToolbarForInlineOverlay = hidesForInlineOverlay
            onInlineOverlayBottomToolbarHiddenChange?(hidesForInlineOverlay)
        }
    }
    func scheduleLayoutSynchronization(_ layout: VideoDetailShellLayout) {
        pendingLayout = layout
        guard !layoutSynchronizationScheduled else { return }
        layoutSynchronizationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutSynchronizationScheduled = false
            guard let layout = self.pendingLayout else { return }
            self.pendingLayout = nil
            self.synchronize(layout: layout)
        }
    }
    func handleSelectedTabChange(
        _ tab: VideoDetailContentTab, bounds: CGSize, rotationCoordinator: PlaybackRotationCoordinator
    ) {
        activeContentTab = tab
        guard !rotationCoordinator.isTransitioning, !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }
        if isInteractiveScrollCollapseActive {
            if contentState.sheetDriver.configuration.isCompactStacked {
                pendingInteractiveTab = nil
                pendingInteractiveTabOffset = 0
                visitedContentTabs.insert(tab)
                lastScrollOffset = max(scrollOffsets[tab] ?? 0, 0)
                updateCollapsedChrome(bounds: bounds)
                return
            }
            let targetOffset: CGFloat
            if pendingInteractiveTab == tab {
                targetOffset = pendingInteractiveTabOffset
            } else {
                targetOffset = prepareInteractiveTabChange(to: tab, bounds: bounds)
            }
            contentState.requestScrollAdjustment(tab: tab, offset: targetOffset)
            return
        }
        if !isPlaybackActiveSnapshot {
            visitedContentTabs.insert(tab)
            let preservedOffset = max(scrollOffsets[tab] ?? 0, 0)
            lastScrollOffset = preservedOffset
            updateCollapsedChrome(bounds: bounds)
            return
        }
        if visitedContentTabs.contains(tab) {
            if let preservedOffset = scrollOffsets[tab] {
                lastScrollOffset = preservedOffset
                if preservedOffset <= 0.5 {
                    currentPlayerHeight = nil
                } else {
                    applyPlayerHeight(forOffset: preservedOffset, bounds: bounds)
                }
                contentState.requestScrollAdjustment(tab: tab, offset: preservedOffset)
                updateCollapsedChrome(bounds: bounds)
            }
            return
        }
        visitedContentTabs.insert(tab)
        let expanded = expandedPlayerHeight(bounds: bounds)
        let current = resolvedPlayerHeight(bounds: bounds)
        let targetOffset = max(0, expanded - current)
        lastScrollOffset = targetOffset
        Task { @MainActor [weak self, weak rotationCoordinator] in
            guard let self, rotationCoordinator?.isTransitioning == false else { return }
            self.contentState.requestScrollAdjustment(tab: tab, offset: targetOffset)
        }
    }
    func prepareInteractiveSwipeTargetOffset(to tab: VideoDetailContentTab) -> CGFloat? {
        contentState.sheetDriver.flushPendingInactiveChromes()
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        if !isPlaybackActiveSnapshot || contentState.sheetDriver.configuration.isCompactStacked {
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        if isInteractiveScrollCollapseActive { return interactiveCollapseTargetOffset(to: tab, bounds: bounds) }
        if visitedContentTabs.contains(tab), let preservedOffset = scrollOffsets[tab] { return preservedOffset }
        return max(0, expandedPlayerHeight(bounds: bounds) - resolvedPlayerHeight(bounds: bounds))
    }
    private func interactiveCollapseTargetOffset(to tab: VideoDetailContentTab, bounds: CGSize) -> CGFloat {
        let currentMetrics = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: interactiveScrollOffset, expandedPlayerHeight: expandedPlayerHeight(bounds: bounds),
            minimumPlayerHeight: minimumPlayerHeight(forWidth: bounds.width))
        let storedOffset = storedInteractiveScrollOffset(for: tab)
        return storedOffset > currentMetrics.collapseDistance + 0.5 ? storedOffset : currentMetrics.collapseOffset
    }
    @discardableResult func prepareInteractiveTabChange(to tab: VideoDetailContentTab, bounds: CGSize) -> CGFloat {
        if !isPlaybackActiveSnapshot {
            activeContentTab = tab
            return max(scrollOffsets[tab] ?? 0, 0)
        }
        guard isInteractiveScrollCollapseActive else { return 0 }
        let targetOffset = interactiveCollapseTargetOffset(to: tab, bounds: bounds)
        guard pendingInteractiveTab != tab || abs(pendingInteractiveTabOffset - targetOffset) > 0.5 else {
            return targetOffset
        }
        pendingInteractiveTab = tab
        pendingInteractiveTabOffset = targetOffset
        setInteractiveScrollOffset(targetOffset, for: tab)
        updateCollapsedChrome(bounds: bounds)
        return targetOffset
    }
    func recordContentScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) {
        let normalizedOffset = max(0, offset)
        scrollOffsets[tab] = normalizedOffset
        interactiveScrollOffsets[tab] = normalizedOffset
        activeContentTab = selectedTab
        guard tab == selectedTab, !rotationCoordinator.isTransitioning, !rotationCoordinator.layoutLandscape,
            !rotationCoordinator.isPortraitFullscreen
        else { return }
        if !isPlaybackActiveSnapshot {
            lastScrollOffset = normalizedOffset
            return
        }
        if isInteractiveScrollCollapseActive {
            let effectiveOffset =
                contentState.sheetDriver.configuration.isCompactStacked
                ? contentState.sheetDriver.outerOffset + normalizedOffset : normalizedOffset
            applyInteractiveScrollOffset(
                tab: tab, offset: effectiveOffset, selectedTab: selectedTab,
                bounds: resolvedStageBounds(fallback: bounds))
        } else {
            lastScrollOffset = normalizedOffset
        }
    }
    func recordInteractiveScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) { recordContentScrollOffset(tab: tab, offset: offset, selectedTab: selectedTab, bounds: bounds) }
    private func applyInteractiveScrollOffset(
        tab: VideoDetailContentTab, offset: CGFloat, selectedTab: VideoDetailContentTab, bounds: CGSize
    ) {
        let normalizedOffset = max(0, offset)
        activeContentTab = selectedTab
        guard tab == selectedTab else {
            interactiveScrollOffsets[tab] = normalizedOffset
            return
        }
        if pendingInteractiveTab == tab {
            guard normalizedOffset + 0.5 >= pendingInteractiveTabOffset else { return }
            pendingInteractiveTab = nil
            pendingInteractiveTabOffset = 0
        }
        let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
        let nextHeight = interactivePlayerHeight(forOffset: normalizedOffset, bounds: bounds)
        setInteractiveScrollOffset(
            normalizedOffset, for: tab,
            updatesLayout: isInteractiveScrollCollapseActive && abs(previousHeight - nextHeight) > 0.5)
        updateCollapsedChrome(bounds: bounds)
    }
    func handleInteractiveScrollPhase(
        tab: VideoDetailContentTab, phase: ScrollPhase, selectedTab: VideoDetailContentTab
    ) {
        activeContentTab = selectedTab
        guard tab == selectedTab else { return }
        if phase == .tracking || phase == .interacting {
            pendingInteractiveTab = nil
            pendingInteractiveTabOffset = 0
        }
    }
    func updateCollapsedChrome(bounds _: CGSize) { if isCollapsedChromeActive { isCollapsedChromeActive = false } }
    private var isPlaybackActive: Bool { isPlaybackActiveSnapshot }
    private var isPlaybackActiveForLayout: Bool { isPlaybackActive }
    private func bind() {
        viewModel.$detail.dropFirst().receive(on: RunLoop.main).sink { [weak self] detail in
            guard let self else { return }
            let skipsHiddenDetailGate =
                self.viewModel.isPortraitFeedPresentationActive
                && self.viewModel.portraitFeed?.allowsVerticalPaging == true
            if !skipsHiddenDetailGate {
                self.contentUpdateGate.receiveUpdate()
            }
            let ratio =
                VideoDetailInitialVideoGeometry.metadataAspectRatio(for: detail)
                ?? self.surfacePlayerViewModel?.videoAspectRatio
            guard let ratio, ratio.isFinite, ratio > 0.1, abs(self.videoAspectRatio - ratio) > 0.001 else { return }
            self.applyResolvedVideoAspectRatio(ratio)
        }.store(in: &cancellables)
        runtimeSettings.$snapshot.map(\.portraitVideoDefaultStandardAspectEnabled).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] enabled in
                self?.handlePortraitDefaultStandardAspectPreferenceChange(enabled)
            }.store(in: &cancellables)
        viewModel.$selectedCID.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let skipsHiddenDetailGate =
                self.viewModel.isPortraitFeedPresentationActive
                && self.viewModel.portraitFeed?.allowsVerticalPaging == true
            if !skipsHiddenDetailGate {
                self.contentUpdateGate.receiveUpdate()
            }
        }.store(in: &cancellables)
        viewModel.playbackSession.$activePlayer.receive(on: RunLoop.main).sink { [weak self] player in
            guard let self else { return }
            self.activePlayerViewModel = player
            if let player, !self.viewModel.didTransferToSystemMiniPlayer {
                self.surfacePlayerViewModel = player
                self.isTransferredToSystemMiniPlayer = false
            } else if self.viewModel.didTransferToSystemMiniPlayer {
                self.surfacePlayerViewModel = nil
                self.isTransferredToSystemMiniPlayer = true
            }
            self.bindVideoAspectRatio(to: player)
            self.bindPlaybackState(
                to: player ?? (self.isTransferredToSystemMiniPlayer ? nil : self.surfacePlayerViewModel))
        }.store(in: &cancellables)
    }
    private func bindVideoAspectRatio(to player: PlayerStateViewModel?) {
        aspectRatioCancellables.removeAll()
        guard let player else { return }
        applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        player.$videoPresentationSize.receive(on: RunLoop.main).sink { [weak self, weak player] _ in
            guard let self, let player else { return }
            self.applyPlayerAspectRatioIfNeeded(player.videoAspectRatio)
        }.store(in: &aspectRatioCancellables)
    }
    private func applyPlayerAspectRatioIfNeeded(_ ratio: CGFloat?) {
        guard let ratio, ratio.isFinite, ratio > 0.1, abs(videoAspectRatio - ratio) > 0.001 else { return }
        let hasMetadata = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: viewModel.detail) != nil
        let orientationDisagrees = (ratio < 0.9) != (videoAspectRatio < 0.9)
        guard !hasMetadata || orientationDisagrees else { return }
        applyResolvedVideoAspectRatio(ratio)
    }

    private func applyResolvedVideoAspectRatio(_ ratio: CGFloat) {
        let wasPortrait = videoAspectRatio > 0 && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        videoAspectRatio = ratio
        let isNowPortrait = ratio > 0 && ratio < AppSheetSizingPolicy.portraitVideoAspectThreshold
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        if isNowPortrait, !wasPortrait, runtimeSettings.portraitVideoDefaultStandardAspectEnabled {
            let bounds = compactStageBoundsSize
            let minimum = bounds.width > 0 ? minimumPlayerHeight(forWidth: bounds.width) : nil
            currentPlayerHeight = minimum
            if isCompact, isPlaybackActiveSnapshot, bounds.width > 0, bounds.height > 0 {
                let expanded = expandedPlayerHeight(bounds: bounds)
                let minHeight = minimum ?? minimumPlayerHeight(forWidth: bounds.width)
                let maxTravel = max(expanded - minHeight, 0)
                needsInitialPortraitStandardAspectCollapse = maxTravel <= 0.5
                pausedPlayerHeight = nil
                let playingConfig = makeCompactSheetConfig(
                    resting: expanded, minimum: minHeight, width: bounds.width, isPausedCoverMode: false,
                    isCompact: true)
                contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: maxTravel)
                setInteractiveScrollOffset(maxTravel, for: activeContentTab, updatesLayout: true)
            } else {
                needsInitialPortraitStandardAspectCollapse = true
                pausedPlayerHeight = minimum
            }
        } else {
            currentPlayerHeight = nil
            pausedPlayerHeight = nil
            if !isNowPortrait { needsInitialPortraitStandardAspectCollapse = false }
        }
        refreshVideoSheetContextForAspectRatioChange()
    }

    private func handlePortraitDefaultStandardAspectPreferenceChange(_ enabled: Bool) {
        guard enabled else {
            needsInitialPortraitStandardAspectCollapse = false
            return
        }
        guard videoAspectRatio > 0, videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold else { return }
        guard contentState.sheetDriver.hasConfiguredLayout else {
            needsInitialPortraitStandardAspectCollapse = true
            return
        }
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        guard isCompact else { return }
        let bounds = compactStageBoundsSize
        guard bounds.width > 0, bounds.height > 0 else {
            needsInitialPortraitStandardAspectCollapse = true
            return
        }
        if isPlaybackActiveSnapshot {
            guard contentState.sheetDriver.outerOffset <= 0.5, interactiveScrollOffset <= 0.5 else { return }
            let expanded = expandedPlayerHeight(bounds: bounds)
            let minimum = minimumPlayerHeight(forWidth: bounds.width)
            let maxTravel = max(expanded - minimum, 0)
            needsInitialPortraitStandardAspectCollapse = maxTravel <= 0.5
            let playingConfig = makeCompactSheetConfig(
                resting: expanded, minimum: minimum, width: bounds.width, isPausedCoverMode: false, isCompact: true)
            contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: maxTravel)
            setInteractiveScrollOffset(maxTravel, for: activeContentTab, updatesLayout: true)
        } else if contentState.sheetDriver.outerOffset <= 0.5 {
            let minimum = minimumPlayerHeight(forWidth: bounds.width)
            needsInitialPortraitStandardAspectCollapse = true
            pausedPlayerHeight = minimum
            currentPlayerHeight = minimum
            objectWillChange.send()
        }
    }

    private func refreshVideoSheetContextForAspectRatioChange() {
        if videoSheetContext.isPortraitFeedPresentationActive,
            videoSheetContext.usesFullscreenLayout,
            videoSheetContext.containerHeight > videoSheetContext.containerWidth
        {
            return
        }
        let nextContext = AppVideoSheetContext(
            adaptiveMode: videoSheetContext.adaptiveMode,
            horizontalSizeClassIsRegular: videoSheetContext.horizontalSizeClassIsRegular,
            usesDuoFoldedHorizontalBounds: videoSheetContext.usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: videoSheetContext.usesFullscreenLayout,
            containerWidth: videoSheetContext.containerWidth,
            containerHeight: videoSheetContext.containerHeight,
            playerBottomY: videoSheetContext.playerBottomY,
            playerCenterX: videoSheetContext.playerCenterX,
            videoAspectRatio: videoAspectRatio,
            splitCommentsWidth: videoSheetContext.splitCommentsWidth,
            splitPlayerColumnWidth: videoSheetContext.splitPlayerColumnWidth,
            bottomSafeAreaInset: videoSheetContext.bottomSafeAreaInset,
            isDuoDisplay: videoSheetContext.isDuoDisplay,
            isPortraitFeedPresentationActive: videoSheetContext.isPortraitFeedPresentationActive
        )
        let nextStackedHeight = nextContext.belowVideoDetentHeight
        if videoSheetContext != nextContext || stackedBelowPlayerSheetMaxHeight != nextStackedHeight {
            videoSheetContext = nextContext
            stackedBelowPlayerSheetMaxHeight = nextStackedHeight
            onSplitContentGeometryChange?(
                splitContentFrame, isTwoColumnSplitActive, inlineSheetHeightFraction,
                nextStackedHeight, nextContext)
        }
    }
    private func bindPlaybackState(to player: PlayerStateViewModel?) {
        playbackStateCancellables.removeAll()
        guard let player else {
            updatePlaybackActivity(false)
            return
        }
        let updatePlaybackState: (Bool, Bool) -> Void = { [weak self] isPlaying, isUserSeeking in
            self?.updatePlaybackActivity(isPlaying || isUserSeeking)
        }
        updatePlaybackState(player.isPlaying, player.isUserSeeking)
        player.$isPlaying.combineLatest(player.$isUserSeeking).removeDuplicates { lhs, rhs in lhs == rhs }.sink {
            isPlaying, isUserSeeking in updatePlaybackState(isPlaying, isUserSeeking)
        }.store(in: &playbackStateCancellables)
    }
    private var compactStageBoundsSize: CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0 {
            return lastCompactStageBoundsSize
        }
        return CGSize(width: contentFrame.width, height: contentFrame.height + max(rootSafeAreaInsets.top, 0))
    }
    private func resolvedStageBounds(fallback bounds: CGSize) -> CGSize {
        if let lastCompactStageBoundsSize, lastCompactStageBoundsSize.width > 0, lastCompactStageBoundsSize.height > 0,
            abs(lastCompactStageBoundsSize.width - bounds.width) <= 1
        {
            return lastCompactStageBoundsSize
        }
        return bounds
    }
    private func expandedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.expandedPlayerHeight(bounds: bounds, videoAspectRatio: videoAspectRatio)
    }
    private func minimumPlayerHeight(forWidth width: CGFloat) -> CGFloat {
        VideoDetailShellLayout.minimumPlayerHeight(
            forWidth: width, isPlaybackActive: isPlaybackActiveForLayout, videoAspectRatio: videoAspectRatio)
    }
    private func resolvedPlayerHeight(bounds: CGSize) -> CGFloat {
        VideoDetailShellLayout.resolvedPlayerHeight(
            bounds: bounds, videoAspectRatio: videoAspectRatio, currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActiveForLayout)
    }
    func interactiveScrollContentMinimumPlayerHeight(forWidth _: CGFloat) -> CGFloat { 0 }
    private func bindSheetDriver() {
        contentState.sheetDriver.onOuterOffsetChange = { [weak self] outerOffset, config in
            self?.handleSheetOuterOffsetChange(outerOffset, configuration: config)
        }
        contentState.sheetDriver.onInteractionSettled = { [weak self] outerOffset, config in
            self?.commitPausedToolbarStateIfNeeded(outerOffset: outerOffset, configuration: config)
        }
    }
    private func updateStatusBarCoveredBySheet(_ isCovered: Bool) {
        guard isStatusBarCoveredBySheet != isCovered else { return }
        isStatusBarCoveredBySheet = isCovered
        onStatusBarCoveredBySheetChange?(isCovered)
    }
    private func updatePausedCollapsedToolbarVisible(_ isVisible: Bool) {
        guard isPausedCollapsedToolbarVisible != isVisible else { return }
        isPausedCollapsedToolbarVisible = isVisible
        onPausedCollapsedToolbarVisibilityChange?(isVisible)
    }
    private func handleSheetOuterOffsetChange(
        _ outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else {
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            return
        }
        if configuration.isPausedCoverMode {
            let coverOffset = configuration.coverOffset(forOuterOffset: outerOffset)
            pausedContentCoverState.updateCoverOffset(coverOffset, maxCoverDistance: configuration.maxTravel)
            // Never trigger heavy status bar / navigation bar / RootTabView colorScheme updates mid-120Hz scroll.
            // VideoDetailPausedStatusBarScrimView and VideoDetailPausedCollapsedBarView drive continuous GPU crossfades;
            // status bar style commits cleanly once interaction settles (or synchronously on non-interactive config updates).
            if !contentState.sheetDriver.isActivelyTransitioning {
                let nextCollapsed = configuration.usesCollapsedToolbar(
                    forOuterOffset: outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
                updateStatusBarCoveredBySheet(nextCollapsed)
                updatePausedCollapsedToolbarVisible(nextCollapsed)
            }
            #if DEBUG
                if !contentState.sheetDriver.isScrollInteracting
                    || ProcessInfo.processInfo.arguments.contains("--ui-test-video-detail")
                {
                    let logicalVisibleTopY = configuration.sheetTopY(forOuterOffset: outerOffset)
                    publishContentCoverUpdate(
                        contentFrame: contentFrame, coverOffset: coverOffset, visibleTopY: logicalVisibleTopY)
                }
            #endif
            return
        }
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        if isInteractiveScrollCollapseActive {
            if needsInitialPortraitStandardAspectCollapse, contentState.sheetDriver.isActivelyTransitioning {
                needsInitialPortraitStandardAspectCollapse = false
            }
            let bounds = compactStageBoundsSize
            let previousHeight = interactivePlayerHeight(forOffset: interactiveScrollOffset, bounds: bounds)
            let nextHeight = interactivePlayerHeight(forOffset: outerOffset, bounds: bounds)
            setInteractiveScrollOffset(
                outerOffset, for: activeContentTab, updatesLayout: abs(previousHeight - nextHeight) > 0.5)
            updateCollapsedChrome(bounds: bounds)
        }
    }
    private func commitPausedToolbarStateIfNeeded(
        outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration
    ) {
        guard configuration.isCompactStacked, configuration.isPausedCoverMode, !rotationCoordinator.isTransitioning,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen
        else { return }
        let nextCollapsed = configuration.usesCollapsedToolbar(
            forOuterOffset: outerOffset, currentlyVisible: isPausedCollapsedToolbarVisible)
        updateStatusBarCoveredBySheet(nextCollapsed)
        updatePausedCollapsedToolbarVisible(nextCollapsed)
    }
    private func makeCompactSheetConfig(
        resting: CGFloat, minimum: CGFloat, width: CGFloat, isPausedCoverMode: Bool, isCompact: Bool = true
    ) -> VideoDetailContentSheetConfiguration {
        guard isCompact else { return VideoDetailContentSheetConfiguration() }
        let standardHeight = width > 0 ? VideoDetailShellLayout.standardPlayerHeight(forWidth: width) : resting
        return VideoDetailContentSheetConfiguration(
            restingTopY: resting, minimumTopY: minimum, standardPlayerHeight: standardHeight,
            topSafeArea: max(rootSafeAreaInsets.top, 0), isPausedCoverMode: isPausedCoverMode, isCompactStacked: true)
    }
    private func sheetConfiguration(for layout: VideoDetailShellLayout) -> VideoDetailContentSheetConfiguration {
        guard layout.adaptiveMode == .compactStacked, !layout.usesFullscreenLayout else {
            return VideoDetailContentSheetConfiguration()
        }
        if !isPlaybackActiveSnapshot {
            let maxResting = layout.contentTopInset ?? layout.playerFrame.height
            let rawResting = pausedPlayerHeight ?? layout.playerFrame.height
            let resting = maxResting > 0 ? min(rawResting, maxResting) : rawResting
            return makeCompactSheetConfig(
                resting: resting, minimum: min(resting, collapsedNavigationBarHeight), width: layout.contentFrame.width,
                isPausedCoverMode: true)
        }
        let expanded = layout.contentTopInset ?? expandedPlayerHeight(bounds: compactStageBoundsSize)
        let minimum =
            isInteractiveScrollCollapseActive ? minimumPlayerHeight(forWidth: layout.contentFrame.width) : expanded
        return makeCompactSheetConfig(
            resting: expanded, minimum: minimum, width: layout.contentFrame.width, isPausedCoverMode: false)
    }
    private func resetPausedContentCover(updatesLayout _: Bool) {
        contentState.sheetDriver.cancelActiveAnimation()
        pausedContentCoverState.reset()
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        let isPausedCompact = !isPlaybackActiveSnapshot && isCompact
        let fallbackExpanded =
            compactStageBoundsSize.width > 0 ? expandedPlayerHeight(bounds: compactStageBoundsSize) : playerFrame.height
        let prefersCollapsedResting =
            isCompact && needsInitialPortraitStandardAspectCollapse && prefersPortraitStandardAspectByDefault
            && compactStageBoundsSize.width > 0
        let baseResting: CGFloat =
            if prefersCollapsedResting {
                minimumPlayerHeight(forWidth: compactStageBoundsSize.width)
            } else if fallbackExpanded > 0 {
                min(playerFrame.height > 0 ? playerFrame.height : fallbackExpanded, fallbackExpanded)
            } else {
                playerFrame.height
            }
        let resting = pausedPlayerHeight.map { fallbackExpanded > 0 ? min($0, fallbackExpanded) : $0 } ?? baseResting
        let config = makeCompactSheetConfig(
            resting: resting,
            minimum: isPausedCompact ? min(resting, collapsedNavigationBarHeight) : resting,
            width: contentFrame.width, isPausedCoverMode: isPausedCompact, isCompact: isCompact)
        contentState.sheetDriver.updateConfiguration(config, targetOuterOffset: 0)
        #if DEBUG
            publishContentCoverUpdate(
                contentFrame: contentFrame, coverOffset: 0, visibleTopY: isCompact ? playerFrame.height : 0)
        #endif
    }
    #if DEBUG
        private func publishContentCoverUpdate(contentFrame: CGRect, coverOffset: CGFloat, visibleTopY: CGFloat) {
            let coverFrame = CGRect(
                x: contentFrame.minX, y: contentFrame.minY + visibleTopY, width: contentFrame.width,
                height: max(contentFrame.height - visibleTopY, 0))
            let current = contentCoverUpdates.value
            guard
                current.frame != coverFrame || abs(current.coverOffset - coverOffset) > 0.25
                    || abs(current.visibleTopY - visibleTopY) > 0.25
            else { return }
            contentCoverUpdates.send((coverFrame, coverOffset, visibleTopY))
        }
    #endif
    private func applyPlayerHeight(forOffset offset: CGFloat, bounds: CGSize) {
        let target = interactivePlayerHeight(forOffset: offset, bounds: bounds)
        guard currentPlayerHeight.map({ abs($0 - target) > 0.5 }) ?? true else { return }
        currentPlayerHeight = target
    }
    private func interactivePlayerHeight(forOffset offset: CGFloat, bounds: CGSize) -> CGFloat {
        let expanded = expandedPlayerHeight(bounds: bounds)
        let minimum = minimumPlayerHeight(forWidth: bounds.width)
        let target = max(minimum, min(expanded, expanded - offset))
        if target - minimum <= 0.5 { return minimum }
        if expanded - target <= 0.5 { return expanded }
        return target
    }
    private func setInteractiveScrollOffset(
        _ offset: CGFloat, for tab: VideoDetailContentTab, updatesLayout: Bool = true
    ) {
        let normalizedOffset = max(0, offset)
        interactiveScrollOffsets[tab] = normalizedOffset
        guard abs(interactiveScrollOffset - normalizedOffset) > 0.5 else { return }
        if updatesLayout { objectWillChange.send() }
        interactiveScrollOffset = normalizedOffset
    }
    func updatePlaybackActivityForTesting(_ isActive: Bool) { updatePlaybackActivity(isActive) }
    private func updatePlaybackActivity(_ isActive: Bool) {
        let wasInteractive = isInteractiveScrollCollapseActive
        guard isPlaybackActiveSnapshot != isActive else { return }
        let activeOffset = max(
            scrollOffsets[activeContentTab] ?? interactiveScrollOffsets[activeContentTab] ?? lastScrollOffset, 0)
        if wasInteractive { lastScrollOffset = interactiveScrollOffset }
        let isCompact = lastAdaptiveMode == .compactStacked && !lastUsesFullscreenLayout && !isFullscreenStageActive
        if !isActive {
            contentState.sheetDriver.cancelActiveAnimation()
            updateStatusBarCoveredBySheet(false)
            updatePausedCollapsedToolbarVisible(false)
            if isCompact {
                let maxExpanded =
                    compactStageBoundsSize.width > 0
                    ? expandedPlayerHeight(bounds: compactStageBoundsSize) : playerFrame.height
                if playerFrame.height > 0 {
                    pausedPlayerHeight = maxExpanded > 0 ? min(playerFrame.height, maxExpanded) : playerFrame.height
                } else if let currentPlayerHeight {
                    pausedPlayerHeight = maxExpanded > 0 ? min(currentPlayerHeight, maxExpanded) : currentPlayerHeight
                }
            } else {
                pausedPlayerHeight = nil
            }
            pausedContentCoverState.handlePlaybackPaused()
            isPlaybackActiveSnapshot = false
            let pausedHeight = pausedPlayerHeight ?? playerFrame.height
            let pausedConfig = makeCompactSheetConfig(
                resting: pausedHeight, minimum: min(pausedHeight, collapsedNavigationBarHeight),
                width: contentFrame.width, isPausedCoverMode: true, isCompact: isCompact)
            contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
            #if DEBUG
                publishContentCoverUpdate(
                    contentFrame: contentFrame, coverOffset: 0, visibleTopY: isCompact ? pausedHeight : 0)
            #endif
            return
        }
        let previousCoverOffset = pausedContentCoverState.handlePlaybackResumed()
        let previousPausedHeight = pausedPlayerHeight
        pausedPlayerHeight = nil
        isPlaybackActiveSnapshot = true
        updateStatusBarCoveredBySheet(false)
        updatePausedCollapsedToolbarVisible(false)
        let bounds = compactStageBoundsSize
        let expanded = bounds.width > 0 ? expandedPlayerHeight(bounds: bounds) : playerFrame.height
        let minimum =
            isInteractiveScrollCollapseActive && bounds.width > 0
            ? minimumPlayerHeight(forWidth: bounds.width) : expanded
        let playingConfig = makeCompactSheetConfig(
            resting: expanded, minimum: minimum, width: bounds.width, isPausedCoverMode: false, isCompact: isCompact)
        let targetPlayingOuterOffset: CGFloat
        if isCompact, isInteractiveScrollCollapseActive {
            if activeOffset > 0.5 {
                targetPlayingOuterOffset = playingConfig.maxTravel
                if playingConfig.maxTravel > 0.5 { needsInitialPortraitStandardAspectCollapse = false }
            } else if needsInitialPortraitStandardAspectCollapse, prefersPortraitStandardAspectByDefault {
                targetPlayingOuterOffset = playingConfig.maxTravel
                if bounds.width > 0, playingConfig.maxTravel > 0.5 {
                    needsInitialPortraitStandardAspectCollapse = false
                }
            } else if let previousPausedHeight, previousPausedHeight > 0, bounds.width > 0 {
                targetPlayingOuterOffset = min(max(expanded - previousPausedHeight, 0), playingConfig.maxTravel)
            } else {
                targetPlayingOuterOffset = 0
            }
        } else {
            targetPlayingOuterOffset = 0
        }
        if isCompact,
            contentState.sheetDriver.enqueuePostAnimationConfiguration(
                playingConfig, targetOuterOffset: targetPlayingOuterOffset)
        {
        } else {
            contentState.sheetDriver.cancelActiveAnimation()
            if previousCoverOffset > 0.5, isCompact {
                contentState.sheetDriver.animate(
                    to: 0, nextConfiguration: playingConfig, nextConfigurationOffset: targetPlayingOuterOffset)
            } else {
                contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: targetPlayingOuterOffset)
            }
        }
        let visibleTopY = isCompact ? playingConfig.sheetTopY(forOuterOffset: targetPlayingOuterOffset) : 0
        #if DEBUG
            publishContentCoverUpdate(contentFrame: contentFrame, coverOffset: 0, visibleTopY: visibleTopY)
        #endif
        if isInteractiveScrollCollapseActive {
            setInteractiveScrollOffset(targetPlayingOuterOffset, for: activeContentTab, updatesLayout: true)
        } else {
            lastScrollOffset = activeOffset
        }
    }
}

/// Keep recovery reachable before a surface exists and while the last video's surface is retained.
@MainActor private struct PortraitFeedRecoveryOverlay: View {
    @ObservedObject var store: VideoDetailPlayerPlaceholderRenderStore
    @ObservedObject var session: PortraitFeedSession
    let viewModel: VideoDetailViewModel
    let collapse: () -> Void
    @State private var retrying = false

    private var failure: String? {
        if let message = store.failedMessage { return message }
        guard store.selectedPlayVariant == nil else { return nil }
        if case .failed(let message) = store.playURLState { return message }
        return nil
    }

    var body: some View {
        if let failure, session.isPresentationActive {
            VStack(spacing: 16) {
                Label("视频加载失败", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(failure).font(.footnote).lineLimit(4).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    Button(retrying ? "重试中…" : "重试") {
                        guard !retrying else { return }
                        retrying = true
                        let bvid = viewModel.detail.bvid
                        Task { @MainActor in
                            defer { retrying = false }
                            guard session.isPresentationActive, viewModel.detail.bvid == bvid else { return }
                            await viewModel.retryPortraitFeedPlayback()
                        }
                    }.disabled(retrying).accessibilityIdentifier("video.portrait.retry")
                    if session.neighbor(.next) != nil {
                        Button("下一条") { session.pageWithoutPlayer(.next) }
                            .accessibilityIdentifier("video.portrait.skip")
                    }
                }.buttonStyle(.bordered)
                Button("收起到视频详情", action: collapse)
                    .accessibilityIdentifier("video.portrait.collapseAfterFailure")
            }
            .foregroundStyle(.white).tint(.white).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        }
    }
}

@MainActor private struct VideoDetailInteractivePlayerLayer: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    let viewModel: VideoDetailViewModel
    let size: CGSize
    let safeAreaTop, safeAreaBottom, safeAreaLeading, safeAreaTrailing: CGFloat
    let dependencies: AppDependencies
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    var body: some View {
        let layout = model.layout(
            in: size, safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom, safeAreaLeading: safeAreaLeading,
            safeAreaTrailing: safeAreaTrailing, horizontalSizeClass: horizontalSizeClass,
            rotationCoordinator: rotationCoordinator)
        let suppressesRotationAnimation = rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
        let isMiniPlayerTransferred = model.isTransferredToSystemMiniPlayer || viewModel.didTransferToSystemMiniPlayer
        let isCompactInlineSurface =
            layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            && model.surfacePlayerViewModel != nil && !isMiniPlayerTransferred
        ZStack(alignment: .topLeading) {
            if !isCompactInlineSurface {
                Color.black.frame(width: layout.playerStageFrame.width, height: layout.playerStageFrame.height)
                    .position(x: layout.playerStageFrame.midX, y: layout.playerStageFrame.midY).allowsHitTesting(false)
                    .disablingRotationTransaction(suppressesRotationAnimation).zIndex(1)
            }
            if let playerViewModel = model.surfacePlayerViewModel, !isMiniPlayerTransferred {
                let pageColorScheme = appContentColorScheme ?? inheritedColorScheme
                VideoDetailShellSurfaceRepresentable(
                    playerViewModel: playerViewModel, detailViewModel: viewModel, dependencies: dependencies,
                    runtimeSettings: runtimeSettings, rotationCoordinator: rotationCoordinator,
                    videoAspectRatio: model.videoAspectRatio,
                    danmakuCanvasSize: (layout.usesFullscreenLayout || model.isFullscreenStageActive
                        || rotationCoordinator.isInPlaceFullscreen) ? nil : layout.danmakuCanvasSize,
                    isBareSurfaceTransitionActive: model.isBareSurfaceTransitionActive,
                    retainsChromeDuringBareSurfaceTransition: model.retainsChromeDuringBareSurfaceTransition,
                    isCollapsedChromeActive: false, pageColorScheme: pageColorScheme,
                    sheetDriver: layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
                        ? model.contentState.sheetDriver : nil,
                    onSurfaceHostChanged: { host in
                        model.activeSurfaceHost = host
                        host?.onSurfaceHostDismantled = { [weak model] in
                            if let host {
                                model?.onActiveSurfaceHostDismantled?(host)
                            }
                            if model?.activeSurfaceHost === host {
                                model?.activeSurfaceHost = nil
                            }
                        }
                    },
                    onShowMoreControls: onShowMoreControls,
                    onDismissMoreControls: onDismissMoreControls, onRequestFullscreen: onRequestFullscreen,
                    onExitFullscreen: onExitFullscreen, onToggleDanmaku: onToggleDanmaku,
                    onShowDanmakuSettings: onShowDanmakuSettings, onOpenDanmakuComposer: onOpenDanmakuComposer
                ).environment(\.colorScheme, .dark).frame(
                    width: layout.playerFrame.width, height: layout.playerFrame.height
                ).position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).disablingRotationTransaction(
                    suppressesRotationAnimation
                ).zIndex(2)
            } else if isMiniPlayerTransferred {
                ZStack {
                    Color.black
                    if let snapshot = viewModel.playbackTransitionSnapshot {
                        Image(uiImage: snapshot.image).resizable().aspectRatio(contentMode: .fit)
                    }
                }.clipped().frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).allowsHitTesting(false).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            } else {
                Group {
                    if let episodeID = viewModel.detail.pgcEpisodeID {
                        VideoDetailPgcResolutionPlaceholder(
                            store: viewModel.playbackRenderStore.placeholderStore, episodeID: episodeID,
                            retry: { await viewModel.load() })
                    } else {
                        PlayerLoadingPlaceholder(
                            progress: 0.08, message: "加载视频信息", isFinishing: false, showsProgress: false
                        ).allowsHitTesting(false)
                    }
                }.frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            }
            if let session = viewModel.portraitFeed, viewModel.isPortraitFeedPresentationActive,
                !isMiniPlayerTransferred, !rotationCoordinator.layoutLandscape
            {
                PortraitFeedRecoveryOverlay(
                    store: viewModel.playbackRenderStore.placeholderStore, session: session,
                    viewModel: viewModel, collapse: onExitFullscreen
                ).frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                    .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).zIndex(3)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).onChange(of: layout, initial: true) {
            _, newLayout in
            guard newLayout.contentFrame.height > 0 || newLayout.playerFrame.height > 0 else { return }
            let expectedFullscreen = newLayout.usesFullscreenLayout || model.isFullscreenStageActive
            let expectedPortraitFeedSheet =
                viewModel.isPortraitFeedPresentationActive && !model.isFullscreenStageActive && size.height > size.width
            guard
                newLayout.playerFrame != model.playerFrame || newLayout.contentTopInset != model.contentState.topInset
                    || newLayout.contentFrame != model.splitContentFrame
                    || (newLayout.adaptiveMode == .twoColumnSplit) != model.isTwoColumnSplitActive
                    || model.videoSheetContext.usesFullscreenLayout != expectedFullscreen
                    || model.videoSheetContext.isPortraitFeedPresentationActive != expectedPortraitFeedSheet
                    || model.videoSheetContext.playerBottomY <= 0
            else { return }
            model.scheduleLayoutSynchronization(newLayout)
        }.onChange(of: model.isFullscreenStageActive) { _, _ in
            guard layout.contentFrame.height > 0 || layout.playerFrame.height > 0 else { return }
            model.scheduleLayoutSynchronization(layout)
        }
    }
}

@MainActor struct VideoDetailSwiftUIContainer: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let viewModel: VideoDetailViewModel
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let dependencies: AppDependencies
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    let onNavigateBack: () -> Void
    var body: some View {
        let effectivePageColorScheme = model.pageColorScheme ?? appContentColorScheme ?? inheritedColorScheme
        GeometryReader { proxy in
            let layout = model.layout(
                in: proxy.size, safeAreaTop: model.rootSafeAreaInsets.top,
                safeAreaBottom: model.rootSafeAreaInsets.bottom, safeAreaLeading: model.rootSafeAreaInsets.left,
                safeAreaTrailing: model.rootSafeAreaInsets.right, horizontalSizeClass: horizontalSizeClass,
                rotationCoordinator: rotationCoordinator)
            let isCompactStacked = layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            let isTwoColumnSplit = layout.adaptiveMode == .twoColumnSplit && !layout.usesFullscreenLayout
            let contentHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.contentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.contentFrame.height, adaptiveEnabled: true)
            let commentsTrailingInset = AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, baseInset: contentHorizontalInset,
                containerSize: proxy.size, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                adaptiveMode: layout.adaptiveMode, barAxis: runtimeSettings.duoBarAxis)
            let detailHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.detailContentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.detailContentFrame.height, adaptiveEnabled: true)
            let stageBounds = CGSize(width: layout.contentFrame.width, height: proxy.size.height)
            let compactTopExtension = isCompactStacked ? max(model.rootSafeAreaInsets.top, 0) : 0
            let contentHostHeight = layout.contentFrame.height + compactTopExtension
            let contentHostMidY = (layout.contentFrame.minY - compactTopExtension) + contentHostHeight / 2
            let _ = model.usesVerticalRailInTwoColumnSplit
            let usesVerticalRailInSplit = AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, containerSize: proxy.size,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                barAxis: dependencies.libraryStore.duoBarAxis)
            let splitBottomSafeArea: CGFloat = {
                if !usesVerticalRailInSplit,
                    let windowBottom = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.bottom
                {
                    return max(windowBottom, 0)
                }
                return max(model.rootSafeAreaInsets.bottom, 0)
            }()
            let skipsHiddenDetailChrome =
                viewModel.isPortraitFeedPresentationActive
                && viewModel.portraitFeed?.allowsVerticalPaging == true
                && layout.usesFullscreenLayout
            ZStack(alignment: .topLeading) {
                if isTwoColumnSplit {
                    VideoDetailSplitDetailPane(
                        dependencies: dependencies, viewModel: viewModel, updateGate: model.contentUpdateGate,
                        runtimeSettings: runtimeSettings, state: model.contentState,
                        layoutWidth: layout.detailContentFrame.width, standardHorizontalInset: detailHorizontalInset,
                        bottomInset: max(model.rootSafeAreaInsets.bottom, 16),
                        onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        openVideoOwnerRoute: openVideoOwnerRoute,
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitDetailActionStrip(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.detailContentFrame.width, height: layout.detailContentFrame.height)
                        .position(x: layout.detailContentFrame.midX, y: layout.detailContentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    VideoDetailSplitCommentsPane(
                        viewModel: viewModel, state: model.contentState,
                        standardHorizontalInset: contentHorizontalInset,
                        topSafeArea: max(model.rootSafeAreaInsets.top, 0),
                        bottomInset: VideoDetailSplitCommentsChromePolicy.commentsBottomInset(
                            bottomSafeArea: splitBottomSafeArea,
                            usesVerticalRail: usesVerticalRailInSplit),
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute
                    ).frame(width: layout.contentFrame.width, height: layout.contentFrame.height)
                        .position(x: layout.contentFrame.midX, y: layout.contentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    let hairlineWidth = 1 / max(displayScale, 1)
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: hairlineWidth, height: proxy.size.height)
                        .position(x: layout.contentFrame.minX, y: proxy.size.height / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .zIndex(3)
                    let splitTopSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    if splitTopSafeArea > 0.5 {
                        Color.black
                            .frame(width: proxy.size.width, height: splitTopSafeArea)
                            .position(x: proxy.size.width / 2, y: splitTopSafeArea / 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .zIndex(3.1)
                    }
                } else if !skipsHiddenDetailChrome {
                    VideoDetailShellContentView(
                        viewModel: viewModel, updateGate: model.contentUpdateGate, runtimeSettings: runtimeSettings,
                        state: model.contentState, layoutWidth: layout.contentFrame.width,
                        placesTopInsetInScrollContent: true, standardHorizontalInset: contentHorizontalInset,
                        commentsTrailingInset: commentsTrailingInset,
                        interactiveMinimumPlayerHeight: model.interactiveScrollContentMinimumPlayerHeight(
                            forWidth: layout.contentFrame.width),
                        selectedContentTab: $selectedContentTab, onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute,
                        onSelectedTabChange: { tab in
                            if layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            {
                                model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                            }
                            DispatchQueue.main.async {
                                model.handleSelectedTabChange(
                                    tab, bounds: stageBounds, rotationCoordinator: rotationCoordinator)
                            }
                        },
                        onSelectionWillChange: { tab in
                            guard layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            else { return }
                            model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                        },
                        onScrollOffsetChange: { tab, offset in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.recordContentScrollOffset(
                                tab: tab, offset: offset, selectedTab: selectedContentTab, bounds: stageBounds)
                        },
                        onScrollPhaseChange: { tab, phase in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.handleInteractiveScrollPhase(tab: tab, phase: phase, selectedTab: selectedContentTab)
                        }
                    ).frame(width: layout.contentFrame.width, height: contentHostHeight).position(
                        x: layout.contentFrame.midX, y: contentHostMidY
                    ).opacity(layout.usesFullscreenLayout ? 0 : 1).allowsHitTesting(
                        !layout.usesFullscreenLayout && !model.contentState.suppressesInteractiveContentActions
                    ).disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                }
                VideoDetailInteractivePlayerLayer(
                    model: model, rotationCoordinator: rotationCoordinator, viewModel: viewModel, size: proxy.size,
                    safeAreaTop: model.rootSafeAreaInsets.top, safeAreaBottom: model.rootSafeAreaInsets.bottom,
                    safeAreaLeading: model.rootSafeAreaInsets.left, safeAreaTrailing: model.rootSafeAreaInsets.right,
                    dependencies: dependencies, runtimeSettings: runtimeSettings,
                    onShowMoreControls: onShowMoreControls, onDismissMoreControls: onDismissMoreControls,
                    onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen,
                    onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
                    onOpenDanmakuComposer: onOpenDanmakuComposer
                ).zIndex(2)
                if isCompactStacked, !skipsHiddenDetailChrome {
                    let topSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    let pageScheme = effectivePageColorScheme
                    if topSafeArea > 0.5 {
                        VideoDetailPausedStatusBarScrimRepresentable(
                            sheetDriver: model.contentState.sheetDriver,
                            pageColorScheme: pageScheme
                        ).frame(width: layout.contentFrame.width, height: topSafeArea).position(
                            x: layout.contentFrame.midX, y: topSafeArea / 2
                        ).allowsHitTesting(false).disablingRotationTransaction(
                            rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                        ).zIndex(3)
                    }
                    let collapsedBarHeight = topSafeArea + VideoDetailShellLayout.pausedCollapsedBarHeight
                    VideoDetailPausedCollapsedBarRepresentable(
                        sheetDriver: model.contentState.sheetDriver,
                        pageColorScheme: pageScheme,
                        topSafeArea: topSafeArea,
                        titleStore: viewModel.descriptionRenderStore,
                        fallbackTitle: viewModel.detail.title,
                        playbackClock: model.activePlayerViewModel?.playbackClock ?? model.surfacePlayerViewModel?.playbackClock,
                        onResumePlayback: { model.resumePlaybackFromCollapsedHeader() },
                        onExpandPausedPlayer: { model.expandPausedPlayerFromCollapsedHeader() }
                    ).frame(width: layout.contentFrame.width, height: collapsedBarHeight).position(
                        x: layout.contentFrame.midX, y: collapsedBarHeight / 2
                    ).disablingRotationTransaction(
                        rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                    ).zIndex(3.1)
                }
                if isTwoColumnSplit, !usesVerticalRailInSplit, !model.contentState.hidesBottomToolbar {
                    VideoDetailSplitColumnBottomToolbar(
                        commentsStore: viewModel.commentsRenderStore,
                        navigationHistory: model.navigationHistory,
                        horizontalPadding: contentHorizontalInset,
                        bottomSafeArea: splitBottomSafeArea,
                        columnWidth: layout.contentFrame.width,
                        onNavigateBack: nil,
                        onOpenCommentComposer: { onOpenCommentComposer(nil) },
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.contentFrame.width).frame(
                        width: layout.contentFrame.width, height: layout.contentFrame.height, alignment: .bottom
                    ).position(x: layout.contentFrame.midX, y: layout.contentFrame.midY).zIndex(4)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading).onAppear {
                if layout.contentFrame.height > 0 || layout.playerFrame.height > 0 {
                    model.scheduleLayoutSynchronization(layout)
                }
                DispatchQueue.main.async {
                    model.updateCollapsedChrome(bounds: stageBounds)
                }
            }
        }.environment(
            \.appContentColorScheme,
            viewModel.isPortraitFeedPresentationActive ? .dark : effectivePageColorScheme
        )
            .environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay).environment(
            \.appVideoSheetContext, splitColumnOverlay.videoSheetContext
        ).environment(
            \.navigationHistoryContext, model.navigationHistory
        ).environment(\.navigationHistoryBackAction, model.navigationHistory != nil ? onNavigateBack : nil).environment(
            \.videoDetailActionButtonStyle, dependencies.libraryStore.videoDetailActionButtonStyle
        ).environment(
            \.showsVideoDetailActionCounts,
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: runtimeSettings.showsActionCounts,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        ).environment(
            \.commentBodyCollapseLineLimit, runtimeSettings.commentBodyCollapseLineLimit
        ).environment(\.commentInlineReplyExpandThreshold, runtimeSettings.commentInlineReplyExpandThreshold)
            .environment(\.bottomScrollEdgeBlurEnabled, runtimeSettings.bottomScrollEdgeBlurEnabled)
    }
}

@MainActor extension View {
    fileprivate func disablingRotationTransaction(_ isDisabled: Bool) -> some View {
        transaction { transaction in if isDisabled { transaction.animation = nil } }
    }
}

@MainActor protocol VideoDetailRotationBridgeDelegate: AnyObject {
    func requestVideoDetailFullscreen()
    func requestVideoDetailExitFullscreen()
    func navigateBackFromVideoDetail()
}

@MainActor final class VideoDetailSwiftUIContainerViewController: UIViewController {
    let viewModel: VideoDetailViewModel
    let contentModel: VideoDetailSwiftUIContainerModel
    let rotationCoordinator: PlaybackRotationCoordinator
    weak var rotationDelegate: (any VideoDetailRotationBridgeDelegate)?
    private let runtimeSettings: VideoDetailRuntimeSettingsStore
    private let dependencies: AppDependencies
    private var selectedContentTab: Binding<VideoDetailContentTab>
    private var lastSelectedContentTab: VideoDetailContentTab
    private var pendingSwipeCommittedTab: VideoDetailContentTab?
    private var sheetRoute: Binding<VideoDetailSheetRoute?>
    private var lastSheetRouteID: UUID?
    private let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    private let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    private let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    private let onShowNetworkDiagnostics: () -> Void
    private let onShowFavoriteFolders: () -> Void
    private let onShowCoinPicker: () -> Void
    private let onOpenCommentComposer: (Comment?) -> Void
    private let onOpenDanmakuComposer: () -> Void
    private let onShowDanmakuSettings: () -> Void
    private let onReply: (Comment) -> Void
    private let onReplyInThread: ((Comment, Comment) -> Void)?
    private let onPresentPlayerMoreControls: (PlayerStateViewModel, @escaping () -> Void) -> Void
    private let onDismissPlayerMoreControls: () -> Void
    private let onToggleDanmaku: () -> Void
    private var onNavigateBack: () -> Void
    private let usesTransparentNavigationBar: Bool
    private let playbackDiagnostics = VideoDetailPlaybackDiagnostics()
    private var cancellables = Set<AnyCancellable>()
    #if DEBUG
        private let rotationDiagnosticsAccessibilityView = UILabel()
        private let playerFrameDiagnosticsAccessibilityView = UIView()
        private let contentCoverDiagnosticsAccessibilityView = UIView()
    #endif
    private lazy var hostingController: UIHostingController<VideoDetailSwiftUIContainer> = {
        UIHostingController(rootView: makeRootView())
    }()
    private lazy var horizontalTabSwipeController: VideoDetailHorizontalTabSwipeController = {
        VideoDetailHorizontalTabSwipeController(
            driver: contentModel.contentState.tabSwipeDriver,
            isEnabled: { [weak self] in
                guard let self else { return false }
                return self.runtimeSettings.swipeTabSwitchEnabled && !self.rotationCoordinator.isAnyFullscreen
                    && !self.contentModel.isTwoColumnSplitActive
                    && !self.hasActiveSplitColumnOverlay
                    && !self.contentModel.contentState.suppressesInteractiveContentActions
                    && !self.contentModel.contentState.contentTapGuard.isSystemBackGestureActive
            }, currentTab: { [weak self] in self?.currentSelectedContentTab ?? .detail },
            defaultContentTab: { [weak self] in self?.runtimeSettings.defaultContentTab ?? .detail },
            playerFrame: { [weak self] in self?.contentModel.visiblePlayerFrame ?? .zero },
            contentFrame: { [weak self] in self?.contentModel.contentFrame ?? .zero },
            onPrepareTargetScrollOffset: { [weak self] targetTab in
                self?.contentModel.prepareInteractiveSwipeTargetOffset(to: targetTab)
            }, onCommitTab: { [weak self] targetTab in self?.commitHorizontalTabSwipe(to: targetTab) })
    }()
    private lazy var splitSheetContainer: VideoDetailSplitColumnSheetContainerController = {
        VideoDetailSplitColumnSheetContainerController(
            overlay: splitColumnOverlay, viewModel: viewModel, dependencies: dependencies, submitReply: submitReply,
            onDismissCommentThreadRoute: { [weak self] in
                guard let self else { return }
                if case .commentThread = self.sheetRoute.wrappedValue { self.sheetRoute.wrappedValue = nil }
            })
    }()
    init(
        initialVideo: VideoItem, viewModel: VideoDetailViewModel, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, rotationCoordinator: PlaybackRotationCoordinator,
        openVideoOwnerRoute: ((VideoOwner) -> Void)?, selectedContentTab: Binding<VideoDetailContentTab>,
        sheetRoute: Binding<VideoDetailSheetRoute?> = .constant(nil),
        splitColumnOverlay: VideoDetailSplitColumnOverlayController = VideoDetailSplitColumnOverlayController(),
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void = {
            _, _, _ in
        }, onShowNetworkDiagnostics: @escaping () -> Void, onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void, onOpenCommentComposer: @escaping (Comment?) -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}, onShowDanmakuSettings: @escaping () -> Void,
        onPresentPlayerMoreControls: @escaping (PlayerStateViewModel, @escaping () -> Void) -> Void,
        onDismissPlayerMoreControls: @escaping () -> Void, onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil, onToggleDanmaku: @escaping () -> Void,
        onInlineOverlayBottomToolbarHiddenChange: @escaping (Bool) -> Void = { _ in },
        onStatusBarCoveredBySheetChange: @escaping (Bool) -> Void = { _ in },
        onPausedCollapsedToolbarVisibilityChange: @escaping (Bool) -> Void = { _ in },
        usesTransparentNavigationBar: Bool, onNavigateBack: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.runtimeSettings = runtimeSettings
        self.dependencies = dependencies
        self.selectedContentTab = selectedContentTab
        self.lastSelectedContentTab = selectedContentTab.wrappedValue
        self.sheetRoute = sheetRoute
        self.lastSheetRouteID = sheetRoute.wrappedValue?.id
        self.splitColumnOverlay = splitColumnOverlay
        self.submitReply = submitReply
        self.openVideoOwnerRoute = openVideoOwnerRoute
        self.onShowNetworkDiagnostics = onShowNetworkDiagnostics
        self.onShowFavoriteFolders = onShowFavoriteFolders
        self.onShowCoinPicker = onShowCoinPicker
        self.onOpenCommentComposer = onOpenCommentComposer
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onPresentPlayerMoreControls = onPresentPlayerMoreControls
        self.onDismissPlayerMoreControls = onDismissPlayerMoreControls
        self.onReply = onReply
        self.onReplyInThread = onReplyInThread
        self.onToggleDanmaku = onToggleDanmaku
        self.onNavigateBack = onNavigateBack
        self.usesTransparentNavigationBar = usesTransparentNavigationBar
        self.rotationCoordinator = rotationCoordinator
        contentModel = VideoDetailSwiftUIContainerModel(
            viewModel: viewModel, initialVideo: initialVideo, runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator, initialContentTab: selectedContentTab.wrappedValue)
        contentModel.onInlineOverlayBottomToolbarHiddenChange = onInlineOverlayBottomToolbarHiddenChange
        contentModel.onStatusBarCoveredBySheetChange = onStatusBarCoveredBySheetChange
        contentModel.onPausedCollapsedToolbarVisibilityChange = onPausedCollapsedToolbarVisibilityChange
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(hostingController)
        if let pageScheme = contentModel.pageColorScheme {
            hostingController.overrideUserInterfaceStyle = pageScheme == .dark ? .dark : .light
        }
        hostingController.safeAreaRegions = []
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hostingController.didMove(toParent: self)
        addChild(splitSheetContainer)
        splitSheetContainer.view.frame = contentModel.splitContentFrame
        splitSheetContainer.view.isHidden = !contentModel.isTwoColumnSplitActive
        splitSheetContainer.onOverlayVisibilityChange = { [weak self] isVisible in
            self?.contentModel.setHasActiveInlineOverlay(isVisible)
        }
        view.addSubview(splitSheetContainer.view)
        splitSheetContainer.didMove(toParent: self)
        splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(contentModel.stackedBelowPlayerSheetMaxHeight)
        if contentModel.videoSheetContext.playerBottomY > 0 {
            splitColumnOverlay.updateVideoSheetContext(contentModel.videoSheetContext)
        }
        contentModel.onSplitContentGeometryChange = {
            [weak self] frame, isSplitActive, heightFraction, stackedMaxHeight, sheetContext in
            guard let self else { return }
            self.splitColumnOverlay.updateStackedBelowPlayerSheetMaxHeight(stackedMaxHeight)
            self.splitColumnOverlay.updateVideoSheetContext(sheetContext)
            self.splitSheetContainer.updateGeometry(
                frame: frame, isSplitActive: isSplitActive, sheetHeightFraction: heightFraction)
        }
        syncSplitSheetCommentThread()
        horizontalTabSwipeController.attach(to: view)
        runtimeSettings.$snapshot.map(\.swipeTabSwitchEnabled).removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] isEnabled in
            guard !isEnabled else { return }
            self?.horizontalTabSwipeController.cancelActiveTransition()
        }.store(in: &cancellables)
        runtimeSettings.$snapshot.map(\.defaultContentTab).removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.horizontalTabSwipeController.cancelActiveTransition()
            }.store(in: &cancellables)
        #if DEBUG
            func installDiagView(_ target: UIView, id: String, atBack: Bool) {
                target.isAccessibilityElement = true
                target.accessibilityIdentifier = id
                target.alpha = 0.01
                if atBack {
                    target.isUserInteractionEnabled = false
                    view.insertSubview(target, at: 0)
                } else {
                    target.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
                    view.addSubview(target)
                }
            }
            installDiagView(
                rotationDiagnosticsAccessibilityView, id: "ui.videoDetail.rotationDiagnostics", atBack: false)
            installDiagView(playerFrameDiagnosticsAccessibilityView, id: "ui.videoDetail.playerFrame", atBack: true)
            installDiagView(
                contentCoverDiagnosticsAccessibilityView, id: "ui.videoDetail.contentCoverFrame", atBack: true)
            contentModel.playerFrameUpdates.receive(on: RunLoop.main).sink { [weak self] frame in
                guard let self else { return }
                self.playerFrameDiagnosticsAccessibilityView.frame = frame
                self.playerFrameDiagnosticsAccessibilityView.accessibilityValue = "height=\(frame.height)"
            }.store(in: &cancellables)
            contentModel.contentCoverUpdates.receive(on: RunLoop.main).sink { [weak self] update in
                guard let self else { return }
                self.contentCoverDiagnosticsAccessibilityView.frame = update.frame
                self.contentCoverDiagnosticsAccessibilityView.accessibilityValue =
                    "coverOffset=\(Int(update.coverOffset.rounded())) visibleTopY=\(Int(update.visibleTopY.rounded()))"
            }.store(in: &cancellables)
        #endif
        contentModel.$activePlayerViewModel.receive(on: RunLoop.main).sink { [weak self] player in
            self?.playbackDiagnostics.observe(player: player)
        }.store(in: &cancellables)
        playbackDiagnostics.begin(metricsID: viewModel.detail.bvid, title: viewModel.detail.title)
        Task { await viewModel.load() }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scheduleRootSafeAreaInsetsSyncIfNeeded()
        seedInitialVideoSheetContextIfNeeded()
    }
    private func seedInitialVideoSheetContextIfNeeded() {
        guard contentModel.videoSheetContext.playerBottomY <= 0,
            view.bounds.width > 0, view.bounds.height > 0,
            !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !contentModel.isFullscreenStageActive
        else { return }
        let insets = playerSafeAreaInsets
        let horizontalSizeClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .regular ? .regular : .compact
        let initialLayout = contentModel.layout(
            in: view.bounds.size, safeAreaTop: insets.top, safeAreaBottom: insets.bottom,
            safeAreaLeading: insets.left, safeAreaTrailing: insets.right,
            horizontalSizeClass: horizontalSizeClass, rotationCoordinator: rotationCoordinator)
        guard initialLayout.playerFrame.maxY > 0 else { return }
        contentModel.scheduleLayoutSynchronization(initialLayout)
    }
    private func scheduleRootSafeAreaInsetsSyncIfNeeded() {
        let insets = playerSafeAreaInsets
        let isPortraitContainer = isPortraitContainerBounds
        guard shouldConsiderSafeAreaInsetsUpdate(insets, isPortraitContainer: isPortraitContainer) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.playerSafeAreaInsets == insets else { return }
            self.contentModel.applySafeAreaInsetsIfAppropriate(
                insets, isPortraitContainer: self.isPortraitContainerBounds)
        }
    }
    private func syncRootSafeAreaInsetsImmediatelyIfNeeded() {
        guard view.window != nil, !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.isTransitioning, isPortraitContainerBounds
        else {
            view.setNeedsLayout()
            return
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        contentModel.applySafeAreaInsetsIfAppropriate(
            playerSafeAreaInsets, isPortraitContainer: isPortraitContainerBounds)
    }
    private var isPortraitContainerBounds: Bool {
        guard view.bounds.width > 0 else { return false }
        if view.bounds.height >= view.bounds.width { return true }
        return AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
    }
    private func shouldConsiderSafeAreaInsetsUpdate(_ insets: UIEdgeInsets, isPortraitContainer: Bool) -> Bool {
        guard contentModel.canApplySafeAreaInsets(insets, isPortraitContainer: isPortraitContainer) else {
            return false
        }
        return contentModel.rootSafeAreaInsets != insets || contentModel.contentState.bottomInset != insets.bottom
    }
    private var playerSafeAreaInsets: UIEdgeInsets {
        view.playbackSafeAreaInsets(
            underTransparentNavigationBar: usesTransparentNavigationBar || contentModel.isPausedCollapsedToolbarVisible
                || contentModel.contentState.sheetDriver.configuration.isPausedCoverMode
                || contentModel.contentState.sheetDriver.isActivelyTransitioning)
    }
    var activePlayerViewModel: PlayerStateViewModel? { contentModel.activePlayerViewModel }
    var playerFrame: CGRect { contentModel.playerFrame }
    var currentSelectedContentTab: VideoDetailContentTab {
        contentModel.contentState.tabSwipeDriver.effectiveSelectedTab(fallback: selectedContentTab.wrappedValue)
    }
    func finalizeActiveTabSwipeIfNeeded() {
        contentModel.contentState.tabSwipeDriver.finalizeActiveAnimatorImmediatelyIfNeeded()
    }
    var isSwipeTabSwitchEnabled: Bool { runtimeSettings.swipeTabSwitchEnabled }
    var defaultContentTab: VideoDetailContentTab { runtimeSettings.defaultContentTab }
    var isTwoColumnSplitActive: Bool { contentModel.isTwoColumnSplitActive }
    var isPortraitVideo: Bool { contentModel.videoAspectRatio < 0.9 }
    func setSecondaryContentMounted(_ mounted: Bool) { contentModel.setSecondaryContentMounted(mounted) }
    func setBackgroundRenderFreezeActive(_ active: Bool) { contentModel.setBackgroundRenderFreezeActive(active) }
    func beginSystemRotation(toLandscape: Bool) {
        horizontalTabSwipeController.cancelActiveTransition()
        contentModel.beginSystemRotation(toLandscape: toLandscape)
    }
    func finishSystemRotation() {
        contentModel.finishSystemRotation()
        syncRootSafeAreaInsetsImmediatelyIfNeeded()
    }
    func recoverStableLayout() {
        contentModel.recoverStableLayout()
        syncRootSafeAreaInsetsImmediatelyIfNeeded()
    }
    func prepareForInPlaceFullscreenPortraitExit() { contentModel.prepareForInPlaceFullscreenPortraitExit() }
    func dismissPlayerMoreControls() { onDismissPlayerMoreControls() }
    func presentPlayerMoreControls(onDismiss: @escaping () -> Void) {
        guard let player = activePlayerViewModel else {
            onDismiss()
            return
        }
        splitColumnOverlay.flushPendingVideoSheetContextIfNeeded()
        onPresentPlayerMoreControls(player, onDismiss)
    }
    func updateNavigateBackAction(_ action: @escaping () -> Void) { onNavigateBack = action }
    func updatePageColorScheme(_ colorScheme: ColorScheme) {
        let effectiveStyle: UIUserInterfaceStyle =
            viewModel.isPortraitFeedPresentationActive ? .dark : (colorScheme == .dark ? .dark : .light)
        if isViewLoaded, hostingController.overrideUserInterfaceStyle != effectiveStyle {
            hostingController.overrideUserInterfaceStyle = effectiveStyle
        }
        contentModel.contentState.sheetDriver.setPageColorScheme(colorScheme)
        guard contentModel.pageColorScheme != colorScheme else { return }
        if isViewLoaded {
            DispatchQueue.main.async { [weak self] in
                self?.contentModel.updatePageColorScheme(colorScheme)
            }
        } else {
            contentModel.updatePageColorScheme(colorScheme)
        }
    }
    var hasActiveSplitColumnOverlay: Bool {
        splitSheetContainer.hasVisibleOverlay || splitColumnOverlay.hasActiveOverlay
    }
    func navigateBack() { onNavigateBack() }
    func markSystemBackGestureShouldBegin() {
        contentModel.contentState.contentTapGuard.markSystemBackGestureShouldBegin()
    }
    func setSystemBackGestureActive(_ active: Bool) {
        contentModel.contentState.contentTapGuard.setSystemBackGestureActive(active)
    }
    func resetSystemBackGestureSuppression() { contentModel.contentState.contentTapGuard.reset() }
    func markRotationStarted(toLandscape: Bool) { playbackDiagnostics.markRotationStarted(toLandscape: toLandscape) }
    func markSystemTransitionEnded() { playbackDiagnostics.markSystemTransitionEnded() }
    func markRotationFinished(toLandscape: Bool, actualOrientation: String?) {
        playbackDiagnostics.markRotationFinished(toLandscape: toLandscape, actualOrientation: actualOrientation)
        publishLatestRotationDiagnostic()
    }
    func markRotationRecovered(reason: String) {
        playbackDiagnostics.markRotationRecovered(reason: reason)
        publishLatestRotationDiagnostic()
    }
    func markPageDisappeared() {
        playbackDiagnostics.markPageDisappeared()
        publishLatestRotationDiagnostic()
    }
    func prepareForDismantle() {
        horizontalTabSwipeController.cancelActiveTransition()
        onDismissPlayerMoreControls()
        contentModel.setBackgroundRenderFreezeActive(false)
        playbackDiagnostics.markPageDisappeared()
        publishLatestRotationDiagnostic()
    }
    private func commitHorizontalTabSwipe(to targetTab: VideoDetailContentTab) {
        guard selectedContentTab.wrappedValue != targetTab else { return }
        pendingSwipeCommittedTab = targetTab
        selectedContentTab.wrappedValue = targetTab
    }
    func updateSelectedContentTab(_ binding: Binding<VideoDetailContentTab>) {
        let selection = binding.wrappedValue
        selectedContentTab = binding
        guard selection != lastSelectedContentTab else { return }
        let isSwipeSync = pendingSwipeCommittedTab == selection
        pendingSwipeCommittedTab = nil
        lastSelectedContentTab = selection
        if !isSwipeSync, contentModel.contentState.tabSwipeDriver.isTransitionActive {
            horizontalTabSwipeController.cancelActiveTransition()
        }
        contentModel.contentState.tabSwipeDriver.syncSteadyStateVisibility(selectedTab: selection)
        hostingController.rootView = makeRootView()
    }
    func updateSheetRoute(_ binding: Binding<VideoDetailSheetRoute?>) {
        let nextID = binding.wrappedValue?.id
        sheetRoute = binding
        guard nextID != lastSheetRouteID else { return }
        lastSheetRouteID = nextID
        syncSplitSheetCommentThread()
    }
    private func syncSplitSheetCommentThread() {
        if case .commentThread(let presentation) = sheetRoute.wrappedValue {
            splitSheetContainer.updateCommentThreadPresentation(presentation)
        } else {
            splitSheetContainer.updateCommentThreadPresentation(nil)
        }
    }
    private func makeRootView() -> VideoDetailSwiftUIContainer {
        VideoDetailSwiftUIContainer(
            viewModel: viewModel, model: contentModel, runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator, selectedContentTab: selectedContentTab, sheetRoute: sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply, dependencies: dependencies,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker, onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
            onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute,
            onShowMoreControls: { [weak self] onDismiss in
                self?.presentPlayerMoreControls(onDismiss: onDismiss) ?? onDismiss()
            }, onDismissMoreControls: onDismissPlayerMoreControls,
            onRequestFullscreen: { [weak self] in self?.rotationDelegate?.requestVideoDetailFullscreen() },
            onExitFullscreen: { [weak self] in self?.rotationDelegate?.requestVideoDetailExitFullscreen() },
            onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onNavigateBack: { [weak self] in self?.rotationDelegate?.navigateBackFromVideoDetail() })
    }
    override var keyCommands: [UIKeyCommand]? {
        let specs: [(input: String, title: String, action: Selector)] = [
            (" ", "播放/暂停", #selector(handleKeyboardTogglePlayPause)),
            (UIKeyCommand.inputLeftArrow, "快退 5 秒", #selector(handleKeyboardSeekBackward)),
            (UIKeyCommand.inputRightArrow, "快进 5 秒", #selector(handleKeyboardSeekForward)),
            ("f", "切换全屏", #selector(handleKeyboardToggleFullscreen)),
            ("m", "静音/取消静音", #selector(handleKeyboardToggleMute)),
            ("d", "显示/隐藏弹幕", #selector(handleKeyboardToggleDanmaku)),
        ]
        return specs.map { spec in
            let command = UIKeyCommand(title: spec.title, action: spec.action, input: spec.input)
            command.wantsPriorityOverSystemBehavior = false
            return command
        }
    }
    private func canExecuteHardwareKeyboardShortcut() -> Bool {
        PlayerHardwareKeyboardPolicy.shouldHandleCommand(
            isTextInputActive: Self.isTextInputFirstResponder(in: view.window),
            hasBlockingModal: presentedViewController != nil || hasActiveSplitColumnOverlay)
    }
    private static func isTextInputFirstResponder(in view: UIView?) -> Bool {
        guard let view else { return false }
        if view.isFirstResponder {
            return view is UITextField || view is UITextView || view is UISearchBar || view is UITextInput
        }
        for subview in view.subviews where isTextInputFirstResponder(in: subview) { return true }
        return false
    }
    @objc private func handleKeyboardTogglePlayPause() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        if player.isPlaying { player.pause() } else { player.play() }
    }
    @objc private func handleKeyboardSeekBackward() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.seek(by: -PlayerHardwareKeyboardPolicy.defaultSeekStepSeconds)
    }
    @objc private func handleKeyboardSeekForward() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.seek(by: PlayerHardwareKeyboardPolicy.defaultSeekStepSeconds)
    }
    @objc private func handleKeyboardToggleFullscreen() {
        guard canExecuteHardwareKeyboardShortcut() else { return }
        if rotationCoordinator.isAnyFullscreen {
            rotationDelegate?.requestVideoDetailExitFullscreen()
        } else {
            rotationDelegate?.requestVideoDetailFullscreen()
        }
    }
    @objc private func handleKeyboardToggleMute() {
        guard canExecuteHardwareKeyboardShortcut(), let player = viewModel.stablePlayerViewModel else { return }
        player.setMuted(!player.isMuted)
    }
    @objc private func handleKeyboardToggleDanmaku() {
        guard canExecuteHardwareKeyboardShortcut() else { return }
        onToggleDanmaku()
    }
    private func publishLatestRotationDiagnostic() {
        #if DEBUG
            guard let record = playbackDiagnostics.completedRotationRecords.last,
                let data = try? JSONEncoder().encode(record), let value = String(data: data, encoding: .utf8)
            else { return }
            rotationDiagnosticsAccessibilityView.accessibilityValue = value
        #endif
    }
}

@MainActor final class VideoDetailCollapsedHeaderBridge {
    var onResumePlayback: (() -> Void)?
    var onExpandPausedPlayer: (() -> Void)?
}

@MainActor private final class VideoDetailCollapsedBarDragController: NSObject, UIGestureRecognizerDelegate {
    private weak var navigationBar: UINavigationBar?
    private weak var driver: VideoDetailContentSheetDriver?
    private var panGesture: UIPanGestureRecognizer?
    func attach(to navigationBar: UINavigationBar?, driver: VideoDetailContentSheetDriver) {
        self.driver = driver
        guard let navigationBar else {
            detach()
            return
        }
        if self.navigationBar === navigationBar, panGesture != nil {
            panGesture?.isEnabled = true
            return
        }
        detach()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        navigationBar.addGestureRecognizer(pan)
        self.navigationBar = navigationBar
        self.panGesture = pan
    }
    func detach() {
        if let panGesture { panGesture.view?.removeGestureRecognizer(panGesture) }
        panGesture = nil
        navigationBar = nil
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer,
            let bar = navigationBar
        else { return false }
        let velocity = pan.velocity(in: bar)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
    }
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let bar = navigationBar, let driver else { return }
        let translationY = gesture.translation(in: bar).y
        switch gesture.state {
        case .began:
            driver.beginHeaderDrag()
            driver.updateHeaderDrag(translationY: translationY)
        case .changed: driver.updateHeaderDrag(translationY: translationY)
        case .ended, .cancelled, .failed:
            let velocityY = gesture.velocity(in: bar).y
            driver.endHeaderDrag(translationY: translationY, velocityY: velocityY)
        default: break
        }
    }
}

@MainActor final class VideoDetailRotationBridgeViewController: UIViewController {
    private let rotationPolicy = VideoDetailRotationPolicy()
    private let rotationCoordinator: PlaybackRotationCoordinator
    private let contentController: VideoDetailSwiftUIContainerViewController
    private let systemBackGestureDelegateLease = SystemBackGestureDelegateLease()
    private var observedSystemBackGestures: [UIGestureRecognizer] = []
    private var awaitsSystemBackTransitionCompletion = false
    private let onSystemChromeVisibilityChange: (Bool) -> Void
    private let onStatusBarCoveredBySheetChange: (Bool) -> Void
    private let onPausedCollapsedToolbarVisibilityChange: (Bool) -> Void
    private let onPortraitFeedDarkChromeActiveChange: (Bool) -> Void
    private var lastReportedPortraitFeedDarkChromeActive: Bool?
    private let onSplitToolbarBackAllowedChange: (Bool) -> Void
    private var lastReportedSplitToolbarBackAllowed: Bool?
    private weak var collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge?
    private var cancellables = Set<AnyCancellable>()
    private var isViewActive = false
    private var rotationCompletionTask, rotationWatchdogTask: Task<Void, Never>?
    private var rotationGeneration = 0
    private var didPrepareForDismantle = false
    private var didRegisterNavigationStopCompletion = false
    private var isImmersivePlayback = false
    private let portraitFeedDarkBarsAppearanceHolder = NSObject()
    private weak var darkHeldNavigationBar: UINavigationBar?
    private weak var darkHeldToolbar: UIToolbar?
    private weak var darkHeldDestinationView: UIView?
    private var isInsideViewWillTransition = false
    private var lastObservedStatusBarHidden: Bool?
    private var isStatusBarCoveredBySheet = false
    private var isPausedCollapsedToolbarVisible = false
    private var didAdjustNavigationHostTopSafeArea = false
    private let usesTransparentNavigationBar: Bool
    private let libraryStore: LibraryStore
    private let navigationBarTouchPassthrough = PlaybackNavigationBarTouchPassthrough()
    private let collapsedBarDragController = VideoDetailCollapsedBarDragController()
    private lazy var fullscreenStage = VideoFullscreenStageController(
        bridgeController: self,
        rotationCoordinator: rotationCoordinator,
        libraryStore: libraryStore,
        onImmersiveChanged: { [weak self] active in
            guard let self else { return }
            if active {
                self.setImmersivePlayback(true)
            } else {
                self.setImmersivePlayback(
                    self.shouldUseImmersiveChrome(
                        for: self.view.bounds.size,
                        isLandscapeFullscreen: false,
                        ignoresTemporaryStageFullscreen: true))
            }
        },
        onStageActiveChanged: { [weak self] active in
            guard let self else { return }
            if !active { self.reassertPortraitFeedPresentationIfNeeded() }
            self.contentController.contentModel.setFullscreenStageActive(active)
            self.syncNavigationBarTouchPassthrough()
        },
        expectedPortraitInlineFrameProvider: { [weak self] portraitSize, hostView in
            self?.expectedPortraitInlinePlayerFrame(in: portraitSize, in: hostView) ?? .zero
        }
    )
    init(
        initialVideo: VideoItem, viewModel: VideoDetailViewModel, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, openVideoOwnerRoute: ((VideoOwner) -> Void)?,
        selectedContentTab: Binding<VideoDetailContentTab>,
        sheetRoute: Binding<VideoDetailSheetRoute?> = .constant(nil),
        splitColumnOverlay: VideoDetailSplitColumnOverlayController = VideoDetailSplitColumnOverlayController(),
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void = {
            _, _, _ in
        }, onShowNetworkDiagnostics: @escaping () -> Void, onShowFavoriteFolders: @escaping () -> Void,
        onShowCoinPicker: @escaping () -> Void, onOpenCommentComposer: @escaping (Comment?) -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}, onShowDanmakuSettings: @escaping () -> Void,
        onPresentPlayerMoreControls: @escaping (PlayerStateViewModel, @escaping () -> Void) -> Void,
        onDismissPlayerMoreControls: @escaping () -> Void, onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil, onSystemChromeVisibilityChange: @escaping (Bool) -> Void,
        onInlineOverlayBottomToolbarHiddenChange: @escaping (Bool) -> Void = { _ in },
        onStatusBarCoveredBySheetChange: @escaping (Bool) -> Void = { _ in },
        onPausedCollapsedToolbarVisibilityChange: @escaping (Bool) -> Void = { _ in },
        onPortraitFeedDarkChromeActiveChange: @escaping (Bool) -> Void = { _ in },
        onSplitToolbarBackAllowedChange: @escaping (Bool) -> Void = { _ in },
        collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge? = nil, usesTransparentNavigationBar: Bool = false,
        onNavigateBack: @escaping () -> Void
    ) {
        let rotationCoordinator = PlaybackRotationCoordinator()
        self.rotationCoordinator = rotationCoordinator
        self.onSystemChromeVisibilityChange = onSystemChromeVisibilityChange
        self.onStatusBarCoveredBySheetChange = onStatusBarCoveredBySheetChange
        self.onPausedCollapsedToolbarVisibilityChange = onPausedCollapsedToolbarVisibilityChange
        self.onPortraitFeedDarkChromeActiveChange = onPortraitFeedDarkChromeActiveChange
        self.onSplitToolbarBackAllowedChange = onSplitToolbarBackAllowedChange
        self.collapsedHeaderBridge = collapsedHeaderBridge
        self.usesTransparentNavigationBar = usesTransparentNavigationBar
        self.libraryStore = dependencies.libraryStore
        contentController = VideoDetailSwiftUIContainerViewController(
            initialVideo: initialVideo, viewModel: viewModel, runtimeSettings: runtimeSettings,
            dependencies: dependencies, rotationCoordinator: rotationCoordinator,
            openVideoOwnerRoute: openVideoOwnerRoute, selectedContentTab: selectedContentTab, sheetRoute: sheetRoute,
            splitColumnOverlay: splitColumnOverlay, submitReply: submitReply,
            onShowNetworkDiagnostics: onShowNetworkDiagnostics, onShowFavoriteFolders: onShowFavoriteFolders,
            onShowCoinPicker: onShowCoinPicker, onOpenCommentComposer: onOpenCommentComposer,
            onOpenDanmakuComposer: onOpenDanmakuComposer, onShowDanmakuSettings: onShowDanmakuSettings,
            onPresentPlayerMoreControls: onPresentPlayerMoreControls,
            onDismissPlayerMoreControls: onDismissPlayerMoreControls, onReply: onReply,
            onReplyInThread: onReplyInThread, onToggleDanmaku: viewModel.toggleDanmaku,
            onInlineOverlayBottomToolbarHiddenChange: onInlineOverlayBottomToolbarHiddenChange,
            usesTransparentNavigationBar: usesTransparentNavigationBar, onNavigateBack: onNavigateBack)
        super.init(nibName: nil, bundle: nil)
        contentController.rotationDelegate = self
        if viewModel.isPortraitFeedPresentationActive {
            // The portrait player starts fullscreen before the first layout, so the detail page never flashes.
            rotationCoordinator.setPortraitFullscreen(true)
        }
        viewModel.portraitFeedDetailActions = PortraitFeedDetailActions(
            showCoinPicker: onShowCoinPicker, showFavoriteFolders: onShowFavoriteFolders,
            openUploaderSpace: { owner in openVideoOwnerRoute?(owner) },
            enterPortraitFeed: { [weak self] in
                guard let self else { return }
                if self.contentController.viewModel.returnsToPortraitSwipeFeedOnPop {
                    self.contentController.navigateBack()
                } else {
                    self.enterPortraitFeedPresentationIfPossible()
                }
            },
            navigateBack: { [weak self] in self?.contentController.navigateBack() })
        // Pre-bind baseline portrait toolbar actions from Frame 0 so bottom-bar buttons work even while
        // the initial video playURL is still loading before `VideoDetailShellSurfaceHost` mounts.
        let toolbarModel = viewModel.portraitFeedTopToolbarModel
        toolbarModel.onPrepareOpenDetailRoute = { [weak viewModel] in
            guard let viewModel else { return (initialVideo, nil) }
            let currentVideo = viewModel.detail
            let resume = viewModel.currentPlaybackResumeTime()
            viewModel.markRelatedVideoNavigation()
            return (currentVideo, resume > 0.25 ? resume : nil)
        }
        toolbarModel.onPrepareExitToRootPage = { [weak viewModel] in
            viewModel?.markExitingVideoDetailRoute()
            viewModel?.stopPlaybackForNavigation()
        }
        toolbarModel.onPreparePushOverlayRoute = { [weak viewModel] in
            viewModel?.markRelatedVideoNavigation()
        }
        toolbarModel.onBack = { [weak self] in self?.contentController.navigateBack() }
        toolbarModel.onLike = { [weak viewModel] in viewModel?.togglePortraitFeedLike() }
        toolbarModel.onComment = { [weak viewModel] in viewModel?.showPortraitFeedComments() }
        toolbarModel.onCoin = onShowCoinPicker
        toolbarModel.onFavorite = onShowFavoriteFolders
        toolbarModel.onOpenDanmakuComposer = onOpenDanmakuComposer
        toolbarModel.onShowMoreControls = { [weak viewModel] in
            guard let player = viewModel?.stablePlayerViewModel else { return }
            onPresentPlayerMoreControls(player, {})
        }
        fullscreenStage.keepsPortraitFullscreenAfterExit = { [weak self] in
            self?.isPortraitFeedPresentationActive == true
        }
        contentController.contentModel.onActiveSurfaceHostDismantled = { [weak self] host in
            self?.fullscreenStage.handleSurfaceHostDismantled(host)
        }
        contentController.contentModel.onStatusBarCoveredBySheetChange = { [weak self] isCovered in
            self?.updateStatusBarCoveredBySheet(isCovered)
        }
        contentController.contentModel.onPausedCollapsedToolbarVisibilityChange = { [weak self] isVisible in
            self?.updatePausedCollapsedToolbarVisible(isVisible)
        }
        collapsedHeaderBridge?.onResumePlayback = { [weak self] in
            self?.contentController.contentModel.resumePlaybackFromCollapsedHeader()
        }
        collapsedHeaderBridge?.onExpandPausedPlayer = { [weak self] in
            self?.contentController.contentModel.expandPausedPlayerFromCollapsedHeader()
        }
        bindApplicationLifecycleForRotationRecovery()
        viewModel.portraitFeedTopToolbarModel.$isVisible.removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] _ in
            self?.syncNavigationBarTouchPassthrough()
            self?.syncPortraitFeedDarkBarAppearance()
            if #available(iOS 27.1, *) { self?.setNeedsUpdateOfVerticalBarConfiguration() }
        }.store(in: &cancellables)
        viewModel.portraitFeedTopToolbarModel.$isPortraitFeedActive.removeDuplicates().receive(on: RunLoop.main).sink {
            [weak self] isActive in
            guard let self else { return }
            self.reconcileTransparentNavigationBarSafeAreaIfNeeded()
            self.syncNavigationBarTouchPassthrough()
            self.syncPortraitFeedDarkBarAppearance()
            if #available(iOS 27.1, *) { self.setNeedsUpdateOfVerticalBarConfiguration() }
            if !isActive, self.isViewActive {
                self.contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: true)
            }
        }.store(in: &cancellables)
        rotationCoordinator.$phase
            .combineLatest(
                rotationCoordinator.$isInPlaceFullscreen,
                rotationCoordinator.$isPortraitFullscreen,
                rotationCoordinator.$isLandscape
            )
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.syncNavigationBarTouchPassthrough()
            }
            .store(in: &cancellables)
        libraryStore.$duoBarAxis.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
                self.usesDuoVerticalRailInTwoColumnSplit(for: self.view.bounds.size))
            if self.isViewActive, !self.rotationCoordinator.isTransitioning, !self.fullscreenStage.isActive {
                self.setImmersivePlayback(
                    self.shouldUseImmersiveChrome(
                        for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape))
            }
            self.setNeedsStatusBarAppearanceUpdate()
            if #available(iOS 27.1, *) { self.setNeedsUpdateOfVerticalBarConfiguration() }
        }.store(in: &cancellables)
        contentController.contentModel.$videoAspectRatio
            .map { $0 < 0.9 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOrientationLock()
            }
            .store(in: &cancellables)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func updateSelectedContentTab(_ binding: Binding<VideoDetailContentTab>) {
        contentController.updateSelectedContentTab(binding)
    }
    func updateSheetRoute(_ binding: Binding<VideoDetailSheetRoute?>) { contentController.updateSheetRoute(binding) }
    func updateNavigateBackAction(_ action: @escaping () -> Void) { contentController.updateNavigateBackAction(action) }
    func updatePageColorScheme(_ colorScheme: ColorScheme) { contentController.updatePageColorScheme(colorScheme) }
    func updateNavigationHistory(_ history: NavigationHistoryContext?) {
        contentController.contentModel.updateNavigationHistory(history)
    }
    func scheduleNavigationHistoryUpdate(_ history: NavigationHistoryContext?) {
        guard contentController.contentModel.navigationHistory?.controller !== history?.controller else { return }
        DispatchQueue.main.async { [weak self] in self?.updateNavigationHistory(history) }
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if VideoFullscreenOrientationLease.shared.isOrientationLocked,
           let lockedMask = VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(
               for: view.window?.windowScene)
        {
            return lockedMask
        }
        if contentController.isPortraitVideo, !AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: view.window) {
            return .portrait
        }
        return VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: view.window?.windowScene)
            ?? AppOrientationLock.supportedOrientations
    }
    private var isDuoFoldedCoverDisplay: Bool {
        AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
            containerSize: view.bounds.size,
            safeAreaInsets: EdgeInsets(
                top: view.safeAreaInsets.top, leading: view.safeAreaInsets.left, bottom: view.safeAreaInsets.bottom,
                trailing: view.safeAreaInsets.right))
            || AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(for: view.window)
    }
    override var prefersStatusBarHidden: Bool {
        isImmersivePlayback || isDuoFoldedCoverDisplay
            || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
    }
    override var preferredStatusBarStyle: UIStatusBarStyle {
        isStatusBarCoveredBySheet && !isImmersivePlayback ? .default : .lightContent
    }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    private func updateStatusBarCoveredBySheet(_ isCovered: Bool) {
        guard isStatusBarCoveredBySheet != isCovered else { return }
        isStatusBarCoveredBySheet = isCovered
        UIView.animate(withDuration: 0.20) { self.setNeedsStatusBarAppearanceUpdate() }
        onStatusBarCoveredBySheetChange(isCovered)
        syncNavigationBarTouchPassthrough()
    }
    private var needsInteractivePortraitFeedNavigationBar: Bool {
        contentController.viewModel.portraitFeedTopToolbarModel.isVisible
    }
    private var needsInteractiveSplitBackNavigationBar: Bool {
        guard !fullscreenStage.isActive,
            !rotationCoordinator.isInPlaceFullscreen,
            !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.layoutLandscape,
            !isPortraitFeedPresentationActive
        else { return false }
        let horizontalClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .regular
            ? .regular : (traitCollection.horizontalSizeClass == .compact ? .compact : nil)
        let isSplit = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: view.bounds.size,
            horizontalSizeClass: horizontalClass,
            isFullscreenActive: false,
            adaptiveEnabled: true) == .twoColumnSplit
        return isSplit && !usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size)
    }
    private func reportSplitToolbarBackAllowed(_ allowed: Bool) {
        guard lastReportedSplitToolbarBackAllowed != allowed else { return }
        lastReportedSplitToolbarBackAllowed = allowed
        onSplitToolbarBackAllowedChange(allowed)
    }
    private func syncNavigationBarTouchPassthrough() {
        guard isViewActive else { return }
        let allowsSplitBack = needsInteractiveSplitBackNavigationBar
        reportSplitToolbarBackAllowed(allowsSplitBack)
        if needsInteractivePortraitFeedNavigationBar {
            navigationBarTouchPassthrough.end()
        } else if usesTransparentNavigationBar, !isPausedCollapsedToolbarVisible {
            navigationBarTouchPassthrough.begin(in: navigationController)
        }
    }
    /// Forces dark Liquid Glass on both the shared `UINavigationBar` and `UIToolbar` while portrait playback is
    /// presented over black video, preventing Light Mode from turning the glass buttons milky white.
    private func syncPortraitFeedDarkBarAppearance() {
        let wantsDarkBars = isViewActive
            && (isPortraitFeedPresentationActive || contentController.viewModel.portraitFeedTopToolbarModel.isPortraitFeedActive)
        guard wantsDarkBars, let nav = navigationController else {
            releasePortraitFeedDarkBarAppearance()
            return
        }
        let navBar = nav.navigationBar
        if darkHeldNavigationBar !== navBar {
            if let old = darkHeldNavigationBar {
                VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: portraitFeedDarkBarsAppearanceHolder)
            }
            darkHeldNavigationBar = navBar
        }
        VideoDetailEdgeEffectContainerAppearance.shared.hold(
            navBar, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        if let toolbar = nav.toolbar {
            if darkHeldToolbar !== toolbar {
                if let old = darkHeldToolbar {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(old, for: portraitFeedDarkBarsAppearanceHolder)
                }
                darkHeldToolbar = toolbar
            }
            VideoDetailEdgeEffectContainerAppearance.shared.hold(
                toolbar, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        }
        if let destinationView = resolveDestinationHostingController(in: nav)?.view {
            if darkHeldDestinationView !== destinationView {
                if let old = darkHeldDestinationView {
                    VideoDetailEdgeEffectContainerAppearance.shared.release(
                        old, for: portraitFeedDarkBarsAppearanceHolder)
                }
                darkHeldDestinationView = destinationView
            }
            VideoDetailEdgeEffectContainerAppearance.shared.hold(
                destinationView, style: .dark, for: portraitFeedDarkBarsAppearanceHolder)
        }
        if let currentScheme = contentController.contentModel.pageColorScheme {
            contentController.updatePageColorScheme(currentScheme)
        }
        reportPortraitFeedDarkChromeActive(true)
    }
    private func releasePortraitFeedDarkBarAppearance() {
        if let navBar = darkHeldNavigationBar {
            VideoDetailEdgeEffectContainerAppearance.shared.release(navBar, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldNavigationBar = nil
        }
        if let toolbar = darkHeldToolbar {
            VideoDetailEdgeEffectContainerAppearance.shared.release(toolbar, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldToolbar = nil
        }
        if let destinationView = darkHeldDestinationView {
            VideoDetailEdgeEffectContainerAppearance.shared.release(
                destinationView, for: portraitFeedDarkBarsAppearanceHolder)
            darkHeldDestinationView = nil
        }
        if let currentScheme = contentController.contentModel.pageColorScheme {
            contentController.updatePageColorScheme(currentScheme)
        }
        reportPortraitFeedDarkChromeActive(false)
    }
    private func reportPortraitFeedDarkChromeActive(_ active: Bool) {
        guard lastReportedPortraitFeedDarkChromeActive != active else { return }
        lastReportedPortraitFeedDarkChromeActive = active
        onPortraitFeedDarkChromeActiveChange(active)
    }
    private func updatePausedCollapsedToolbarVisible(_ isVisible: Bool) {
        guard isPausedCollapsedToolbarVisible != isVisible else { return }
        isPausedCollapsedToolbarVisible = isVisible
        // Collapsed header chrome is rendered at 120Hz in pure UIKit (`VideoDetailPausedCollapsedBarView`),
        // so we intentionally avoid toggling UINavigationBar visibility or mutating additionalSafeAreaInsets.top here.
        onPausedCollapsedToolbarVisibilityChange(isVisible)
    }
    private func syncCollapsedNavigationBarMetricsIfNeeded() {
        guard let bar = navigationController?.navigationBar, !bar.isHidden, bar.bounds.height >= 40,
            bar.bounds.height <= 64
        else { return }
        let barBottomInView = isDuoFoldedCoverDisplay ? view.convert(bar.bounds, from: bar).maxY : bar.bounds.height
        let effectiveHeight = max(barBottomInView, bar.bounds.height, VideoDetailShellLayout.pausedCollapsedBarHeight)
        contentController.contentModel.updateCollapsedNavigationBarHeight(effectiveHeight)
    }
    override var prefersHomeIndicatorAutoHidden: Bool { isImmersivePlayback }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { isImmersivePlayback ? .bottom : [] }
    @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior {
        let allowsPortraitFeedVerticalBar = PortraitFeedChromePolicy.allowsDuoVerticalBar(
            isPortraitFeedPresentationActive: isPortraitFeedPresentationActive,
            isLayoutLandscape: rotationCoordinator.layoutLandscape,
            isFullscreenStageActive: fullscreenStage.isActive,
            isBottomBarVisible: contentController.viewModel.portraitFeedTopToolbarModel.isBottomBarVisible)
        if (isImmersivePlayback && !allowsPortraitFeedVerticalBar)
            || AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                for: view.window, containerSize: view.bounds.size,
                userInterfaceIdiom: traitCollection.userInterfaceIdiom, barAxis: libraryStore.duoBarAxis)
        {
            return .disabled
        }
        return .automatic
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        addChild(contentController)
        contentController.view.backgroundColor = .clear
        contentController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentController.view)
        NSLayoutConstraint.activate([
            contentController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentController.view.topAnchor.constraint(equalTo: view.topAnchor),
            contentController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        contentController.didMove(toParent: self)
        contentController.viewModel.isRouteRemovedFromNavigationStack = { [weak self] in
            guard let self else { return true }
            return self.isRemovedOrLeavingNavigationHierarchy
        }
        contentController.viewModel.playerWindowFrameProvider = { [weak self] in
            guard let self else { return (nil, nil) }
            let window = self.view.window
            return (self.convertedPlayerFrame(in: window), window)
        }
    }
    private func convertedPlayerFrame(in window: UIWindow?) -> CGRect? {
        contentController.playerFrame.width > 16
            ? contentController.view.convert(contentController.playerFrame, to: window) : nil
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isViewActive = true
        reassertPortraitFeedPresentationIfNeeded()
        updateOrientationLock()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        syncPortraitFeedDarkBarAppearance()
        contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
            usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
        if !fullscreenStage.isActive {
            setImmersivePlayback(
                shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: resolvedLandscapeForRecovery))
        }
        if #available(iOS 27.1, *), isPortraitFeedPresentationActive {
            setNeedsUpdateOfVerticalBarConfiguration()
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        syncCollapsedNavigationBarMetricsIfNeeded()
        if isViewActive {
            syncNavigationBarTouchPassthrough()
            if isPausedCollapsedToolbarVisible {
                contentController.contentModel.contentState.sheetDriver.refreshTopEdgeBindings(force: false)
            }
            if !isPortraitFeedPresentationActive {
                contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: false)
            }
            syncPortraitFeedDarkBarAppearance()
        }
        if isViewActive, !rotationCoordinator.isTransitioning, !fullscreenStage.isActive {
            contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
                usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
            setImmersivePlayback(
                shouldUseImmersiveChrome(
                    for: view.bounds.size, isLandscapeFullscreen: rotationCoordinator.layoutLandscape))
        }
        #if DEBUG
            print(
                "[VideoDetailGeometry] stage=rotationBridgeLayout window=\(view.window?.bounds as Any) root=\(view.bounds) safeArea=\(view.safeAreaInsets) playerFrame=\(contentController.playerFrame)"
            )
        #endif
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        guard !fullscreenStage.isTransitioning, !rotationCoordinator.isTransitioning else { return }
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewActive = true
        let currentHidden = prefersStatusBarHidden
        if lastObservedStatusBarHidden != currentHidden {
            lastObservedStatusBarHidden = currentHidden
            setNeedsStatusBarAppearanceUpdate()
        }
        didRegisterNavigationStopCompletion = false
        contentController.viewModel.clearExitingVideoDetailRoute()
        reassertPortraitFeedPresentationIfNeeded()
        rotationCoordinator.activate(
            isLandscape: resolvedLandscapeForRecovery, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        contentController.contentModel.updateUsesVerticalRailInTwoColumnSplit(
            usesDuoVerticalRailInTwoColumnSplit(for: view.bounds.size))
        if !fullscreenStage.isActive {
            setImmersivePlayback(
                shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: resolvedLandscapeForRecovery))
        }
        contentController.setSecondaryContentMounted(true)
        if rotationCoordinator.isTransitioning {
            recoverInterruptedRotationIfNeeded(reason: "viewDidAppear")
        } else {
            contentController.recoverStableLayout()
        }
        updateOrientationLock()
        reconcileTransparentNavigationBarSafeAreaIfNeeded()
        if #available(iOS 27.1, *), isPortraitFeedPresentationActive {
            setNeedsUpdateOfVerticalBarConfiguration()
        }
        awaitsSystemBackTransitionCompletion = false
        contentController.setSystemBackGestureActive(false)
        restoreSystemBackGestures()
        syncNavigationBarTouchPassthrough()
        if isPausedCollapsedToolbarVisible {
            contentController.contentModel.contentState.sheetDriver.refreshTopEdgeBindings(force: true)
        }
        if !isPortraitFeedPresentationActive {
            contentController.contentModel.contentState.sheetDriver.refreshBottomEdgeBindings(force: true)
        }
        syncPortraitFeedDarkBarAppearance()
        contentController.setBackgroundRenderFreezeActive(false)
    }
    private func reconcileTransparentNavigationBarSafeAreaIfNeeded() {
        guard !isCoveredByNativePlayerFullscreenPresentation, let navHost = parent,
            let navController = navHost.parent as? UINavigationController,
            navController.viewControllers.first !== navHost, let window = view.window
        else { return }
        if usesTransparentNavigationBar || contentController.viewModel.portraitFeedTopToolbarModel.isPortraitFeedActive {
            let baseTopInset = navHost.view.safeAreaInsets.top - navHost.additionalSafeAreaInsets.top
            let windowTopInset =
                AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(for: window) ? 0 : window.safeAreaInsets.top
            let desiredAdditionalTop = -max(0, baseTopInset - windowTopInset)
            if abs(navHost.additionalSafeAreaInsets.top - desiredAdditionalTop) > 0.5 {
                navHost.additionalSafeAreaInsets.top = desiredAdditionalTop
                didAdjustNavigationHostTopSafeArea = abs(desiredAdditionalTop) > 0.5
            }
        } else if didAdjustNavigationHostTopSafeArea {
            didAdjustNavigationHostTopSafeArea = false
            if abs(navHost.additionalSafeAreaInsets.top) > 0.5 { navHost.additionalSafeAreaInsets.top = 0 }
        }
    }
    private var isCoveredByNativePlayerFullscreenPresentation: Bool {
        if contentController.viewModel.stablePlayerViewModel?.isNativeFullScreenPresented == true { return true }
        var cursor: UIViewController? = self
        while let controller = cursor {
            if let presented = controller.presentedViewController {
                if presented is AVPlayerViewController { return true }
                if NSStringFromClass(type(of: presented)).contains("FullScreen") { return true }
            }
            cursor = controller.parent
        }
        return false
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        collapsedBarDragController.detach()
        navigationBarTouchPassthrough.end()
        releasePortraitFeedDarkBarAppearance()
        isViewActive = false
        let isLeavingHierarchy = isRemovedOrLeavingNavigationHierarchy
        if NativePlaybackControlsExperiment.stored(), !isLeavingHierarchy, isCoveredByNativePlayerFullscreenPresentation
        {
            return
        }
        if isLeavingHierarchy {
            NativeFullscreenOrientationLease.shared.cancel()
            contentController.viewModel.markExitingVideoDetailRoute()
        } else if NativePlaybackControlsExperiment.stored() {
            NativeFullscreenOrientationLease.shared.cancel()
            AppOrientationLock.update(to: .portrait, in: view.window?.windowScene)
        }
        let preferredWindow = view.window
        let playerFrameInWindow = convertedPlayerFrame(in: preferredWindow)
        finishPlaybackStopAfterNavigationTransition(
            isLeavingHierarchy: isLeavingHierarchy, preferredFrameInWindow: playerFrameInWindow,
            preferredWindow: preferredWindow)
        contentController.dismissPlayerMoreControls()
        fullscreenStage.forceAbortAndRestore()
        recoverInterruptedRotationIfNeeded(reason: "viewWillDisappear")
        cancelRotationTasks()
        rotationCoordinator.deactivate(in: view.window?.windowScene)
        contentController.setBackgroundRenderFreezeActive(!isLeavingHierarchy)
        releaseSystemBackGestureOwnership(
            preserveSuppressionDuringInteractiveTransition: transitionCoordinator?.isInteractive == true)
    }
    private func resolveDestinationHostingController(in navigationController: UINavigationController)
        -> UIViewController?
    {
        var cursor: UIViewController? = self
        while let controller = cursor {
            if controller.parent === navigationController { return controller }
            if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
            cursor = controller.parent
        }
        return nil
    }
    private var isRemovedOrLeavingNavigationHierarchy: Bool {
        if navigationController?.isBeingDismissed == true { return true }
        var cursor: UIViewController? = self
        while let controller = cursor {
            if controller.isMovingFromParent || controller.isBeingDismissed { return true }
            if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
            cursor = controller.parent
        }
        guard let navigationController else { return true }
        if let destinationVC = resolveDestinationHostingController(in: navigationController) {
            return !navigationController.viewControllers.contains(where: { $0 === destinationVC })
        }
        return false
    }
    private func finishPlaybackStopAfterNavigationTransition(
        isLeavingHierarchy: Bool, preferredFrameInWindow: CGRect?, preferredWindow: UIWindow?
    ) {
        guard !didRegisterNavigationStopCompletion else { return }
        didRegisterNavigationStopCompletion = true
        let attemptHandoff: () -> Bool = { [weak self] in
            guard let self else { return false }
            let viewModel = self.contentController.viewModel
            guard isLeavingHierarchy || self.isRemovedOrLeavingNavigationHierarchy else { return false }
            viewModel.markExitingVideoDetailRoute()
            let currentWindow = self.view.window ?? preferredWindow
            let liveFrameInWindow = self.convertedPlayerFrame(in: currentWindow) ?? preferredFrameInWindow
            return viewModel.handoffToSystemMiniPlayerIfEligible(
                preferredFrameInWindow: liveFrameInWindow, preferredWindow: currentWindow)
        }
        let finish = { [weak self] in
            guard let self else { return }
            if attemptHandoff() { return }
            let viewModel = self.contentController.viewModel
            _ = Task { @MainActor in
                await Task.yield()
                viewModel.finishPlaybackStopAfterNavigationTransition()
            }
        }
        guard let transitionCoordinator else {
            finish()
            return
        }
        if transitionCoordinator.isInteractive {
            transitionCoordinator.notifyWhenInteractionChanges { [weak self] context in
                guard !context.isCancelled else {
                    self?.contentController.viewModel.clearExitingVideoDetailRoute()
                    return
                }
                _ = attemptHandoff()
            }
        } else {
            _ = attemptHandoff()
        }
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard !context.isCancelled else {
                self?.contentController.viewModel.clearExitingVideoDetailRoute()
                return
            }
            finish()
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let isLeavingHierarchy = isRemovedOrLeavingNavigationHierarchy
        if NativePlaybackControlsExperiment.stored(), !isLeavingHierarchy, isCoveredByNativePlayerFullscreenPresentation
        {
            isViewActive = false
            releaseSystemBackGestureOwnership()
            return
        }
        contentController.markPageDisappeared()
        isViewActive = false
        setImmersivePlayback(false)
        cancelRotationTasks()
        NativeFullscreenOrientationLease.shared.cancel()
        rotationCoordinator.deactivate(in: view.window?.windowScene)
        rotationCoordinator.restorePortrait(in: view.window?.windowScene)
        releaseSystemBackGestureOwnership()
        if isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true {
            contentController.setBackgroundRenderFreezeActive(false)
        } else {
            contentController.setBackgroundRenderFreezeActive(true)
        }
    }
    func prepareForDismantle() {
        guard !didPrepareForDismantle else { return }
        didPrepareForDismantle = true
        NativeFullscreenOrientationLease.shared.cancel()
        let viewModel = contentController.viewModel
        viewModel.portraitFeedDetailActions = nil
        viewModel.portraitFeedTopToolbarModel.reset()
        viewModel.isRouteRemovedFromNavigationStack = nil
        viewModel.playerWindowFrameProvider = nil
        let shouldStopPlayback = !viewModel.isAwaitingRelatedVideoReturnPlayback
        let preferredWindow = view.window
        let preferredFrameInWindow = convertedPlayerFrame(in: preferredWindow)
        if shouldStopPlayback {
            viewModel.markExitingVideoDetailRoute()
        }
        collapsedBarDragController.detach()
        collapsedHeaderBridge?.onResumePlayback = nil
        collapsedHeaderBridge?.onExpandPausedPlayer = nil
        navigationBarTouchPassthrough.end()
        releasePortraitFeedDarkBarAppearance()
        cancelRotationTasks()
        releaseSystemBackGestureOwnership()
        let contentController = self.contentController
        let rotationCoordinator = self.rotationCoordinator
        let fullscreenStage = self.fullscreenStage
        let windowScene = preferredWindow?.windowScene
        // Defer @Published-mutating cleanup to the next main runloop tick so dismantling inside
        // SwiftUI's view-graph teardown never emits "Publishing changes from within view updates".
        DispatchQueue.main.async { [weak self] in
            if shouldStopPlayback {
                let handedOff = viewModel.handoffToSystemMiniPlayerIfEligible(
                    preferredFrameInWindow: preferredFrameInWindow, preferredWindow: preferredWindow)
                if !handedOff { viewModel.stopPlaybackForDeallocation() }
            }
            self?.setImmersivePlayback(false)
            fullscreenStage.forceAbortAndRestore()
            self?.recoverInterruptedRotationIfNeeded(reason: "dismantle")
            rotationCoordinator.deactivate(in: windowScene)
            contentController.prepareForDismantle()
        }
    }
    override func viewWillTransition(to size: CGSize, with transitionCoordinator: UIViewControllerTransitionCoordinator)
    {
        super.viewWillTransition(to: size, with: transitionCoordinator)
        if fullscreenStage.isActive {
            if size.width <= size.height,
               contentController.contentModel.activeSurfaceHost?.isScreenLocked != true
            {
                contentController.prepareForInPlaceFullscreenPortraitExit()
            }
            let wasHidden = prefersStatusBarHidden
            isInsideViewWillTransition = true
            fullscreenStage.handleViewWillTransition(to: size, with: transitionCoordinator)
            isInsideViewWillTransition = false
            let statusBarChanged = prefersStatusBarHidden != wasHidden
            lastObservedStatusBarHidden = prefersStatusBarHidden
            transitionCoordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            })
            return
        }
        let keepsPortraitFeedAcrossResize =
            isPortraitFeedPresentationActive
            && (traitCollection.userInterfaceIdiom == .pad
                || AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                    containerSize: size, userInterfaceIdiom: traitCollection.userInterfaceIdiom))
        let targetTreatsLandscapeAsSplitDetail =
            keepsPortraitFeedAcrossResize
            || AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
                containerSize: size, traitCollection: traitCollection, adaptiveEnabled: true)
        let toLandscape: Bool
        if targetTreatsLandscapeAsSplitDetail {
            toLandscape = rotationCoordinator.isLandscape
        } else if contentController.isPortraitVideo {
            toLandscape = false
        } else {
            toLandscape = size.width > size.height
        }
        if contentController.isPortraitVideo, !targetTreatsLandscapeAsSplitDetail, size.width > size.height {
            updateOrientationLock()
            return
        }
        if !libraryStore.usesSystemNativePlaybackControlsUI,
           toLandscape,
           !targetTreatsLandscapeAsSplitDetail,
           !contentController.isPortraitVideo,
           let surfaceHost = contentController.contentModel.activeSurfaceHost
        {
            contentController.dismissPlayerMoreControls()
            let wasHidden = prefersStatusBarHidden
            isInsideViewWillTransition = true
            fullscreenStage.handlePhysicalRotationToLandscape(
                surfaceHost: surfaceHost,
                to: size,
                with: transitionCoordinator
            )
            isInsideViewWillTransition = false
            let statusBarChanged = prefersStatusBarHidden != wasHidden
            lastObservedStatusBarHidden = prefersStatusBarHidden
            transitionCoordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self else { return }
                if statusBarChanged { self.setNeedsStatusBarAppearanceUpdate() }
                self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            })
            return
        }
        let splitRotationAction = AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
            from: view.bounds.size, to: size, isCurrentlyInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
            isCurrentlyPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            targetTreatsLandscapeAsSplitDetail: targetTreatsLandscapeAsSplitDetail,
            autoFullscreenEnabled: contentController.viewModel.libraryStore
                .videoDetailLandscapeRotationAutoFullscreenEnabled)
        if (size.width > size.height) != (view.bounds.width > view.bounds.height) || splitRotationAction != .keepCurrent {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        }
        switch splitRotationAction {
        case .enterInPlaceFullscreen: rotationCoordinator.setInPlaceFullscreen(true)
        case .exitInPlaceFullscreen:
            rotationCoordinator.setInPlaceFullscreen(false)
            contentController.prepareForInPlaceFullscreenPortraitExit()
        case .keepCurrent: break
        }
        rotationGeneration += 1
        let generation = rotationGeneration
        cancelRotationTasks()
        if toLandscape != rotationCoordinator.isLandscape {
            rotationCoordinator.beginSystemTransition(toLandscape: toLandscape)
        }
        let wasHidden = prefersStatusBarHidden
        isInsideViewWillTransition = true
        setImmersivePlayback(shouldUseImmersiveChrome(for: size, isLandscapeFullscreen: toLandscape))
        isInsideViewWillTransition = false
        let statusBarChanged = prefersStatusBarHidden != wasHidden
        lastObservedStatusBarHidden = prefersStatusBarHidden
        if toLandscape != rotationCoordinator.isLandscape || rotationCoordinator.isTransitioning {
            contentController.beginSystemRotation(toLandscape: toLandscape)
            contentController.markRotationStarted(toLandscape: toLandscape)
            scheduleRotationWatchdog(
                generation: generation, coordinatorDuration: transitionCoordinator.transitionDuration)
        }
        if toLandscape || rotationCoordinator.isInPlaceFullscreen { contentController.dismissPlayerMoreControls() }
        transitionCoordinator.animate(
            alongsideTransition: { [weak self] _ in
                if statusBarChanged { self?.setNeedsStatusBarAppearanceUpdate() }
                self?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                self?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                if #available(iOS 27.1, *), self?.isPortraitFeedPresentationActive == true {
                    self?.setNeedsUpdateOfVerticalBarConfiguration()
                }
                self?.contentController.view.layoutIfNeeded()
            },
            completion: { [weak self] _ in
                guard let self, self.rotationGeneration == generation else { return }
                if self.rotationCoordinator.isTransitioning {
                    self.contentController.markSystemTransitionEnded()
                    self.scheduleRotationCompletion(
                        generation: generation, toLandscape: toLandscape,
                        settleDelay: PlaybackDetailRotationTiming.recoverySettleDelay)
                } else {
                    self.contentController.recoverStableLayout()
                    self.setImmersivePlayback(
                        self.shouldUseImmersiveChrome(
                            for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape)
                    )
                    let currentHidden = self.prefersStatusBarHidden
                    if self.lastObservedStatusBarHidden != currentHidden {
                        self.lastObservedStatusBarHidden = currentHidden
                        self.setNeedsStatusBarAppearanceUpdate()
                    }
                    self.setNeedsUpdateOfHomeIndicatorAutoHidden()
                    self.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                    if #available(iOS 27.1, *), self.isPortraitFeedPresentationActive {
                        self.setNeedsUpdateOfVerticalBarConfiguration()
                    }
                }
            })
    }
    private func requestFullscreen() {
        if !libraryStore.usesSystemNativePlaybackControlsUI,
           let surfaceHost = contentController.contentModel.activeSurfaceHost
        {
            if contentController.isPortraitVideo {
                fullscreenStage.enterInPlaceZoomFullscreen(surfaceHost: surfaceHost, isPortraitVideo: true)
                return
            }
            if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
                containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
            {
                fullscreenStage.enterInPlaceZoomFullscreen(surfaceHost: surfaceHost, isPortraitVideo: false)
                return
            }
            let scene = view.window?.windowScene
            let targetMask = rotationPolicy.preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
                deviceOrientation: UIDevice.current.orientation)
            let targetOrientation: UIInterfaceOrientation = targetMask == .landscapeLeft ? .landscapeLeft : .landscapeRight
            fullscreenStage.enterLandscapeFullscreen(surfaceHost: surfaceHost, target: targetOrientation)
            return
        }
        if contentController.isPortraitVideo {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            setImmersivePlayback(true)
            rotationCoordinator.setPortraitFullscreen(true)
            updateOrientationLock()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
        {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            setImmersivePlayback(true)
            rotationCoordinator.setInPlaceFullscreen(true)
            contentController.recoverStableLayout()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        let scene = view.window?.windowScene
        if scene?.effectiveGeometry.interfaceOrientation.isLandscape == true {
            setImmersivePlayback(true)
            rotationCoordinator.reconcileStableState(isLandscape: true, isPortraitFullscreen: false)
            contentController.recoverStableLayout()
            return
        }
        rotationCoordinator.allowLandscape(in: scene)
        let target = rotationPolicy.preferredLandscapeInterfaceOrientation(
            currentInterfaceOrientation: scene?.effectiveGeometry.interfaceOrientation,
            deviceOrientation: UIDevice.current.orientation)
        rotationCoordinator.requestGeometryUpdate(to: target, in: scene) { [weak self] _ in
            self?.reconcileOrientationStateAfterRejectedRequest()
        }
    }
    private func requestExitFullscreen() {
        if fullscreenStage.isActive {
            fullscreenStage.exitFullscreen()
            return
        }
        if isPortraitFeedPresentationActive {
            // Collapsing the portrait player ends it for good; the page continues as a regular detail page
            // showing the video that was on screen, without interrupting playback.
            contentController.viewModel.endPortraitFeedPresentation()
            if !rotationCoordinator.isPortraitFullscreen { rotationCoordinator.setPortraitFullscreen(true) }
        }
        if rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen {
            contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
            if rotationCoordinator.isPortraitFullscreen {
                rotationCoordinator.setPortraitFullscreen(false)
            } else {
                rotationCoordinator.setInPlaceFullscreen(false)
            }
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: false))
            contentController.recoverStableLayout()
            updateOrientationLock()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            return
        }
        contentController.contentModel.activeSurfaceHost?.requestPlaybackControlsHideForRotation()
        let scene = view.window?.windowScene
        if scene?.effectiveGeometry.interfaceOrientation.isPortrait == true {
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: false))
            rotationCoordinator.reconcileStableState(isLandscape: false, isPortraitFullscreen: false)
            contentController.recoverStableLayout()
            return
        }
        rotationCoordinator.allowLandscape(in: scene)
        rotationCoordinator.requestGeometryUpdate(to: .portrait, in: scene) { [weak self] _ in
            self?.reconcileOrientationStateAfterRejectedRequest()
        }
    }
    private func reconcileOrientationStateAfterRejectedRequest() {
        guard isViewActive, !didPrepareForDismantle else { return }
        guard !rotationCoordinator.isSystemRotationTransitioning else { return }
        let landscape = resolvedLandscapeForRecovery
        rotationCoordinator.reconcileStableState(
            isLandscape: landscape, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: landscape))
        contentController.recoverStableLayout()
    }
    private func handleBackButton() {
        if rotationCoordinator.isAnyFullscreen {
            requestExitFullscreen()
        } else {
            contentController.recoverStableLayout()
            contentController.navigateBack()
        }
    }
    private func updateOrientationLock() {
        guard isViewActive else { return }
        if AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: view.window) {
            let mask: UIInterfaceOrientationMask =
                view.window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
            AppOrientationLock.update(to: mask, in: view.window?.windowScene)
            return
        }
        if contentController.isPortraitVideo {
            if contentController.viewModel.libraryStore.usesSystemNativePlaybackControlsUI,
               NativeFullscreenOrientationLease.shared.phase != nil
            {
                return
            }
            let sceneIsLandscape = view.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true
            if fullscreenStage.isActive, (rotationCoordinator.isLandscape || sceneIsLandscape),
               !rotationCoordinator.isPortraitFullscreen
            {
                fullscreenStage.forceAbortAndRestore()
            }
            rotationCoordinator.updateOrientationLock(
                isPortraitVideo: true,
                isCurrentlyLandscape: rotationCoordinator.isLandscape || sceneIsLandscape,
                in: view.window?.windowScene
            )
            return
        }
        if contentController.viewModel.libraryStore.usesSystemNativePlaybackControlsUI {
            guard NativeFullscreenOrientationLease.shared.phase == nil else { return }
            AppOrientationLock.update(to: .allButUpsideDown, in: view.window?.windowScene)
            return
        }
        rotationCoordinator.updateOrientationLock(
            isPortraitVideo: contentController.isPortraitVideo, isCurrentlyLandscape: rotationCoordinator.isLandscape,
            in: view.window?.windowScene)
    }
    private func usesDuoVerticalRailInTwoColumnSplit(for containerSize: CGSize) -> Bool {
        AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
            for: view.window, containerSize: containerSize, userInterfaceIdiom: traitCollection.userInterfaceIdiom,
            barAxis: libraryStore.duoBarAxis)
    }
    private func shouldUseImmersiveChrome(
        for containerSize: CGSize,
        isLandscapeFullscreen: Bool,
        ignoresTemporaryStageFullscreen: Bool = false
    ) -> Bool {
        let resolvedHorizontalSizeClass: UserInterfaceSizeClass? =
            traitCollection.horizontalSizeClass == .compact ? .compact : .regular
        let isTwoColumnSplit =
            AdaptiveLayoutPolicy.videoDetailMode(
                containerSize: containerSize, horizontalSizeClass: resolvedHorizontalSizeClass,
                isFullscreenActive: false, adaptiveEnabled: true) == .twoColumnSplit
        return VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
            isLandscapeFullscreen: isLandscapeFullscreen,
            isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            isInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
            isPortraitFeedPresentationActive: isPortraitFeedPresentationActive,
            ignoresTemporaryStageFullscreen: ignoresTemporaryStageFullscreen,
            isTwoColumnSplit: isTwoColumnSplit,
            usesDuoVerticalRailInTwoColumnSplit: usesDuoVerticalRailInTwoColumnSplit(for: containerSize))
    }
    private func setImmersivePlayback(_ active: Bool) {
        guard isImmersivePlayback != active else {
            syncNavigationBarTouchPassthrough()
            return
        }
        isImmersivePlayback = active
        lastObservedStatusBarHidden = prefersStatusBarHidden
        onSystemChromeVisibilityChange(active)
        syncNavigationBarTouchPassthrough()
        if !isInsideViewWillTransition {
            UIView.animate(
                withDuration: 0.20,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.setNeedsStatusBarAppearanceUpdate()
            }
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        if #available(iOS 27.1, *) { setNeedsUpdateOfVerticalBarConfiguration() }
    }
    private func bindApplicationLifecycleForRotationRecovery() {
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isViewActive else { return }
                self.recoverInterruptedRotationIfNeeded(reason: "applicationWillResignActive")
            }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isViewActive else { return }
                if !self.recoverInterruptedRotationIfNeeded(reason: "applicationDidBecomeActive"),
                   !self.fullscreenStage.isActive
                {
                    self.contentController.recoverStableLayout()
                    self.setImmersivePlayback(
                        self.shouldUseImmersiveChrome(
                            for: self.view.bounds.size, isLandscapeFullscreen: self.resolvedLandscapeForRecovery))
                }
                self.updateOrientationLock()
            }
        }.store(in: &cancellables)
    }
    private func scheduleRotationWatchdog(generation: Int, coordinatorDuration: TimeInterval) {
        rotationWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(
                for: .seconds(
                    VideoDetailRotationRecoveryPolicy().watchdogDelay(coordinatorDuration: coordinatorDuration)))
            guard let self, !Task.isCancelled, self.rotationGeneration == generation,
                self.rotationCoordinator.isTransitioning
            else { return }
            self.recoverInterruptedRotationIfNeeded(reason: "watchdogTimeout")
        }
    }
    private func scheduleRotationCompletion(generation: Int, toLandscape: Bool, settleDelay: TimeInterval) {
        rotationCompletionTask = Task { @MainActor [weak self] in
            if settleDelay > 0 { try? await Task.sleep(for: .seconds(settleDelay)) }
            try? await Task.sleep(for: .milliseconds(34))
            guard let self, !Task.isCancelled, self.rotationGeneration == generation else { return }
            let currentOrientation =
                self.view.window?.windowScene?.effectiveGeometry.interfaceOrientation
                ?? (toLandscape ? .landscapeRight : .portrait)
            if let pending = self.rotationCoordinator.finishSystemTransition(
                toLandscape: toLandscape, currentOrientation: currentOrientation)
            {
                self.rotationCoordinator.requestGeometryUpdate(to: pending, in: self.view.window?.windowScene)
            }
            self.contentController.finishSystemRotation()
            self.setImmersivePlayback(
                self.shouldUseImmersiveChrome(
                    for: self.view.bounds.size, isLandscapeFullscreen: self.rotationCoordinator.layoutLandscape))
            let actualOrientation: String?
            switch currentOrientation {
            case .portrait: actualOrientation = "portrait"
            case .landscapeLeft: actualOrientation = "landscapeLeft"
            case .landscapeRight: actualOrientation = "landscapeRight"
            default: actualOrientation = nil
            }
            self.contentController.markRotationFinished(toLandscape: toLandscape, actualOrientation: actualOrientation)
            self.rotationWatchdogTask?.cancel()
            self.rotationWatchdogTask = nil
            let currentHidden = self.prefersStatusBarHidden
            if self.lastObservedStatusBarHidden != currentHidden {
                self.lastObservedStatusBarHidden = currentHidden
                self.setNeedsStatusBarAppearanceUpdate()
            }
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }
    @discardableResult private func recoverInterruptedRotationIfNeeded(reason: String) -> Bool {
        if fullscreenStage.isTransitioning {
            fullscreenStage.forceAbortAndRestore()
        }
        guard rotationCoordinator.isTransitioning else { return false }
        rotationGeneration += 1
        cancelRotationTasks()
        let landscape = VideoDetailRotationRecoveryPolicy().resolvesLandscape(
            interfaceOrientation: view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
            fallbackBounds: view.bounds.size)
        rotationCoordinator.recover(
            isLandscape: landscape, isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen)
        if isViewActive, !didPrepareForDismantle {
            setImmersivePlayback(shouldUseImmersiveChrome(for: view.bounds.size, isLandscapeFullscreen: landscape))
        }
        contentController.recoverStableLayout()
        contentController.markRotationRecovered(reason: reason)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        return true
    }
    private var resolvedLandscapeForRecovery: Bool {
        if isPortraitFeedPresentationActive
            && AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: view.bounds.size, userInterfaceIdiom: traitCollection.userInterfaceIdiom)
        {
            return false
        }
        if AdaptiveLayoutPolicy.treatsLandscapeRotationAsSplitDetail(
            containerSize: view.bounds.size, traitCollection: traitCollection, adaptiveEnabled: true)
        {
            return rotationCoordinator.isLandscape
        }
        return VideoDetailRotationRecoveryPolicy().resolvesLandscape(
            interfaceOrientation: view.window?.windowScene?.effectiveGeometry.interfaceOrientation,
            fallbackBounds: view.bounds.size)
    }
    private func expectedPortraitInlinePlayerFrame(in portraitSize: CGSize, in hostView: UIView) -> CGRect {
        let model = contentController.contentModel
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(origin: .zero, size: portraitSize),
            safeAreaTop: model.rootSafeAreaInsets.top,
            safeAreaBottom: model.rootSafeAreaInsets.bottom,
            safeAreaLeading: 0,
            safeAreaTrailing: 0,
            videoAspectRatio: model.videoAspectRatio,
            currentPlayerHeight: nil,
            isPlaybackActive: true,
            isLandscape: false,
            isPortraitFullscreen: isPortraitFeedPresentationActive,
            fullscreenContentFrameSize: portraitSize,
            horizontalSizeClass: .compact
        )
        return view.convert(layout.playerFrame, to: hostView)
    }
    private func cancelRotationTasks() {
        rotationCompletionTask?.cancel()
        rotationCompletionTask = nil
        rotationWatchdogTask?.cancel()
        rotationWatchdogTask = nil
    }
    private func restoreSystemBackGestures() {
        guard let navigationController else { return }
        systemBackGestureDelegateLease.acquire(in: navigationController, owner: self)
        let gestures = [
            navigationController.interactivePopGestureRecognizer,
            navigationController.interactiveContentPopGestureRecognizer,
        ].compactMap { $0 }
        for gesture in gestures where !observedSystemBackGestures.contains(where: { $0 === gesture }) {
            gesture.addTarget(self, action: #selector(handleSystemBackGestureStateChanged(_:)))
            observedSystemBackGestures.append(gesture)
        }
    }
    private func releaseSystemBackGestureOwnership(preserveSuppressionDuringInteractiveTransition: Bool = false) {
        systemBackGestureDelegateLease.release()
        guard !preserveSuppressionDuringInteractiveTransition else { return }
        for gesture in observedSystemBackGestures {
            gesture.removeTarget(self, action: #selector(handleSystemBackGestureStateChanged(_:)))
        }
        observedSystemBackGestures.removeAll()
        awaitsSystemBackTransitionCompletion = false
        contentController.resetSystemBackGestureSuppression()
    }
    @objc private func handleSystemBackGestureStateChanged(_ gesture: UIGestureRecognizer) {
        switch gesture.state {
        case .began, .changed: contentController.setSystemBackGestureActive(true)
        case .ended, .cancelled, .failed:
            let hasOtherActiveBackGesture = observedSystemBackGestures.contains {
                $0 !== gesture && ($0.state == .began || $0.state == .changed)
            }
            guard !hasOtherActiveBackGesture else { return }
            if let coordinator = navigationController?.transitionCoordinator, !awaitsSystemBackTransitionCompletion {
                awaitsSystemBackTransitionCompletion = true
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    guard let self else { return }
                    self.awaitsSystemBackTransitionCompletion = false
                    self.contentController.setSystemBackGestureActive(false)
                }
            } else if !awaitsSystemBackTransitionCompletion {
                contentController.setSystemBackGestureActive(false)
            }
        default: break
        }
    }
    private func isSystemBackGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController else { return false }
        return gestureRecognizer === navigationController.interactivePopGestureRecognizer
            || gestureRecognizer === navigationController.interactiveContentPopGestureRecognizer
    }
}

// MARK: - Home portrait player (Issue #78)

extension VideoDetailRotationBridgeViewController {
    fileprivate var isPortraitFeedPresentationActive: Bool {
        contentController.viewModel.isPortraitFeedPresentationActive
    }
    /// Portrait fullscreen is the portrait player's resting state. Leaving it for landscape, or a cancelled pop
    /// gesture that deactivated the rotation state, brings it back.
    fileprivate func reassertPortraitFeedPresentationIfNeeded() {
        guard isPortraitFeedPresentationActive, !rotationCoordinator.isPortraitFullscreen else { return }
        rotationCoordinator.setPortraitFullscreen(true)
    }
    /// The detail player's 竖屏 button, phone upright: back to the portrait player this page came from, or a
    /// new one starting with this video.
    fileprivate func enterPortraitFeedPresentationIfPossible() {
        let viewModel = contentController.viewModel
        let isEligibleForPortraitEntry =
            (viewModel.portraitFeed?.allowsVerticalPaging == true || viewModel.returnsToPortraitSwipeFeedOnPop)
            ? HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(window: view.window)
            : HomePortraitPlaybackPolicy.isEligibleEnvironment(window: view.window)
        guard viewModel.canEnterPortraitFeedPresentation, !fullscreenStage.isActive,
            !rotationCoordinator.isAnyFullscreen, !rotationCoordinator.isTransitioning,
            isEligibleForPortraitEntry
        else { return }
        viewModel.enterPortraitFeedPresentation()
        guard isPortraitFeedPresentationActive else { return }
        let surfaceHost = contentController.contentModel.activeSurfaceHost
        surfaceHost?.attachPortraitFeedPagingIfNeeded()
        setImmersivePlayback(true)
        syncPortraitFeedDarkBarAppearance()
        rotationCoordinator.setPortraitFullscreen(true)
        contentController.recoverStableLayout()
        updateOrientationLock()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
    /// Only the left-edge pop returns to the home feed; the full-width content pop would fight with seeking.
    fileprivate func portraitFeedAllowsSystemBackGesture(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigationController, gestureRecognizer === navigationController.interactivePopGestureRecognizer,
            !fullscreenStage.isActive, !rotationCoordinator.isSystemRotationTransitioning,
            navigationController.viewControllers.count > 1, navigationController.transitionCoordinator == nil,
            contentController.contentModel.activeSurfaceHost?.isScreenLocked != true
        else { return false }
        return true
    }
}

extension VideoDetailRotationBridgeViewController: VideoDetailRotationBridgeDelegate {
    func requestVideoDetailFullscreen() { requestFullscreen() }
    func requestVideoDetailExitFullscreen() { requestExitFullscreen() }
    func navigateBackFromVideoDetail() { handleBackButton() }
}

extension VideoDetailRotationBridgeViewController: UIGestureRecognizerDelegate {
    private var effectiveSwipeTabSwitchEnabledForSystemBack: Bool {
        contentController.isSwipeTabSwitchEnabled && !contentController.isTwoColumnSplitActive
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard isSystemBackGesture(gestureRecognizer) else { return true }
        if isPortraitFeedPresentationActive {
            let allows = portraitFeedAllowsSystemBackGesture(gestureRecognizer)
            if allows { contentController.markSystemBackGestureShouldBegin() }
            return allows
        }
        guard !rotationCoordinator.isAnyFullscreen else { return false }
        guard !contentController.hasActiveSplitColumnOverlay else { return false }
        guard let navigationController, navigationController.viewControllers.count > 1,
            navigationController.transitionCoordinator == nil
        else { return false }
        let pan = gestureRecognizer as? UIPanGestureRecognizer
        let velocity = pan?.velocity(in: navigationController.view)
        let translation = pan?.translation(in: navigationController.view)
        let isEdgeBackGesture = gestureRecognizer === navigationController.interactivePopGestureRecognizer
        guard
            VideoDetailTabSwipeNavigationPolicy.shouldBeginSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab, velocity: velocity, translation: translation,
                isEdgeBackGesture: isEdgeBackGesture)
        else { return false }
        contentController.finalizeActiveTabSwipeIfNeeded()
        contentController.markSystemBackGestureShouldBegin()
        return true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isSystemBackGesture(gestureRecognizer) else { return true }
        if isPortraitFeedPresentationActive { return portraitFeedAllowsSystemBackGesture(gestureRecognizer) }
        guard !rotationCoordinator.isAnyFullscreen else { return false }
        guard !contentController.hasActiveSplitColumnOverlay else { return false }
        guard
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab)
        else { return false }
        return !contentController.playerFrame.contains(touch.location(in: view))
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let navigationController, gestureRecognizer === navigationController.interactivePopGestureRecognizer,
            !rotationCoordinator.isAnyFullscreen, !contentController.hasActiveSplitColumnOverlay,
            VideoDetailTabSwipeNavigationPolicy.allowsSystemBackGesture(
                swipeTabSwitchEnabled: effectiveSwipeTabSwitchEnabledForSystemBack,
                selectedTab: contentController.currentSelectedContentTab,
                defaultContentTab: contentController.defaultContentTab),
            let scrollView = otherGestureRecognizer.view as? UIScrollView,
            otherGestureRecognizer === scrollView.panGestureRecognizer, scrollView.isDescendant(of: view),
            !VideoDetailHorizontalTabSwipeController.isHorizontallyScrollable(scrollView)
        else { return false }
        return true
    }
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if isSystemBackGesture(gestureRecognizer) || isSystemBackGesture(otherGestureRecognizer) {
            return isSystemBackGesture(gestureRecognizer) && isSystemBackGesture(otherGestureRecognizer)
        }
        return false
    }
}
