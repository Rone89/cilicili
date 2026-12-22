import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

extension UIView {
    fileprivate func pinEdges(to parent: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            trailingAnchor.constraint(equalTo: parent.trailingAnchor), topAnchor.constraint(equalTo: parent.topAnchor),
            bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }
    fileprivate func removeLayerAnimationsRecursively() {
        layer.removeAllAnimations()
        subviews.forEach { $0.removeLayerAnimationsRecursively() }
    }
}

@MainActor final class DirectUIKitPlayerSurfaceHostView: UIView {
    private var viewModel: PlayerStateViewModel
    private var isPictureInPictureEnabled, allowsAutomaticPictureInPictureFromInline, prefersNativePlaybackSurface: Bool
    private var showsNativePlaybackControls, showsNativePlaybackSpeeds, enablesNativeSurfaceGestures: Bool
    private var nativeAllowsPictureInPicturePlayback: Bool?
    private let surfaceView = VideoSurfaceContainerView()
    private var isTornDown = false
    var nativePlayerViewController: NativeFullScreenPlayerViewController { surfaceView.nativePlayerViewController }
    init(
        viewModel: PlayerStateViewModel, isPictureInPictureEnabled: Bool,
        allowsAutomaticPictureInPictureFromInline: Bool = true,
        prefersNativePlaybackSurface: Bool = NativePlaybackControlsExperiment.stored(),
        showsNativePlaybackControls: Bool = NativePlaybackControlsExperiment.usesSystemPlaybackControlsUI(),
        showsNativePlaybackSpeeds: Bool = NativePlaybackControlsExperiment.storedSpeedsEnabled(),
        enablesNativeSurfaceGestures: Bool = NativePlaybackControlsExperiment.usesNativeSurfaceGestureController(),
        nativeAllowsPictureInPicturePlayback: Bool? = nil, bindsSurfaceImmediately: Bool = true
    ) {
        self.viewModel = viewModel
        self.isPictureInPictureEnabled = isPictureInPictureEnabled
        self.allowsAutomaticPictureInPictureFromInline = allowsAutomaticPictureInPictureFromInline
        self.prefersNativePlaybackSurface = prefersNativePlaybackSurface
        self.showsNativePlaybackControls = showsNativePlaybackControls
        self.showsNativePlaybackSpeeds = showsNativePlaybackSpeeds
        self.enablesNativeSurfaceGestures = enablesNativeSurfaceGestures
        self.nativeAllowsPictureInPicturePlayback = nativeAllowsPictureInPicturePlayback
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        backgroundColor = .black
        isUserInteractionEnabled = false
        surfaceView.overrideUserInterfaceStyle = .dark
        surfaceView.backgroundColor = .black
        surfaceView.disablesImplicitLayoutAnimations = true
        surfaceView.configureSurfaceHandoff(usesLiveSurfaceDuringLayoutTransition: true, isLayoutTransitioning: true)
        addSubview(surfaceView)
        surfaceView.pinEdges(to: self)
        if bindsSurfaceImmediately { bindSurface(to: viewModel, startsPlayback: false) }
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard !isTornDown, viewModel !== playerViewModel else { return }
        viewModel.detachSurface(surfaceView, preservesReadinessDuringSurfaceHandoff: viewModel.hasPresentedPlayback)
        viewModel = playerViewModel
        bindSurface(to: playerViewModel, startsPlayback: playerViewModel.wantsAutoplay)
    }
    func setPictureInPictureEnabled(_ isEnabled: Bool, allowsAutomaticInline: Bool? = nil) {
        guard !isTornDown else { return }
        isPictureInPictureEnabled = isEnabled
        if let allowsAutomaticInline {
            allowsAutomaticPictureInPictureFromInline = allowsAutomaticInline
            surfaceView.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticInline)
            viewModel.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticInline)
        }
        surfaceView.setPictureInPictureEnabled(isEnabled)
        viewModel.setPictureInPictureEnabled(isEnabled)
    }
    func setNativePlaybackControlsOptions(
        prefersNativePlaybackSurface: Bool = NativePlaybackControlsExperiment.stored(), showsPlaybackControls: Bool,
        showsPlaybackSpeeds: Bool, enablesNativeSurfaceGestures: Bool, allowsPictureInPicturePlayback: Bool?
    ) {
        guard !isTornDown else { return }
        let surfacePreferenceChanged =
            self.prefersNativePlaybackSurface != prefersNativePlaybackSurface
            || surfaceView.prefersNativePlaybackControls != prefersNativePlaybackSurface
        self.prefersNativePlaybackSurface = prefersNativePlaybackSurface
        showsNativePlaybackControls = showsPlaybackControls
        showsNativePlaybackSpeeds = showsPlaybackSpeeds
        self.enablesNativeSurfaceGestures = enablesNativeSurfaceGestures
        nativeAllowsPictureInPicturePlayback = allowsPictureInPicturePlayback
        applySurfaceControlFlags()
        if surfacePreferenceChanged {
            surfaceView.setPlayerViewModel(viewModel, prefersNativePlaybackControls: prefersNativePlaybackSurface)
            viewModel.attachSurface(
                surfaceView, prefersNativePlaybackControls: prefersNativePlaybackSurface,
                preservesReadinessDuringSurfaceHandoff: true)
            surfaceView.setNeedsLayout()
            surfaceView.invalidateVideoLayout()
        }
        viewModel.setPictureInPictureEnabled(isPictureInPictureEnabled)
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard !isTornDown else { return }
        viewModel.setVideoGravity(gravity)
    }
    func refreshLayoutImmediately() {
        guard !isTornDown else { return }
        UIView.performWithoutAnimation {
            setNeedsLayout()
            layoutIfNeeded()
            surfaceView.configureBoundsRefresh(for: viewModel, synchronously: true)
            surfaceView.invalidateVideoLayout()
            viewModel.refreshSurfaceLayout()
            #if DEBUG
                surfaceView.reportVideoDetailGeometryIfCorrect()
            #endif
        }
    }
    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        surfaceView.detachPlayerSurface()
        surfaceView.removeFromSuperview()
    }
    private func applySurfaceControlFlags() {
        let prefersNative = prefersNativePlaybackSurface
        surfaceView.setNativeAllowsPictureInPicturePlayback(prefersNative ? nativeAllowsPictureInPicturePlayback : nil)
        surfaceView.setEnablesNativeSurfaceGestures(prefersNative && enablesNativeSurfaceGestures)
        surfaceView.setShowsSystemPlaybackControls(prefersNative && showsNativePlaybackControls)
        surfaceView.setShowsSystemPlaybackSpeeds(
            prefersNative && showsNativePlaybackControls && showsNativePlaybackSpeeds)
    }
    private func bindSurface(to playerViewModel: PlayerStateViewModel, startsPlayback: Bool) {
        let prefersNativeControls = prefersNativePlaybackSurface
        surfaceView.configureBoundsRefresh(for: playerViewModel, synchronously: true)
        surfaceView.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticPictureInPictureFromInline)
        surfaceView.setPictureInPictureEnabled(isPictureInPictureEnabled)
        applySurfaceControlFlags()
        surfaceView.setPlayerViewModel(playerViewModel, prefersNativePlaybackControls: prefersNativeControls)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticPictureInPictureFromInline)
        playerViewModel.setPictureInPictureEnabled(isPictureInPictureEnabled)
        playerViewModel.attachSurface(
            surfaceView, prefersNativePlaybackControls: prefersNativeControls,
            preservesReadinessDuringSurfaceHandoff: surfaceView.isLiveSurfaceHandoffActive)
        playerViewModel.endSurfaceMigrationHold()
        surfaceView.setNeedsLayout()
        surfaceView.invalidateVideoLayout()
        if startsPlayback { playerViewModel.play() }
    }
}

@MainActor final class PlayerSurfaceController {
    typealias HostFactory = (PlayerStateViewModel) -> (any PlayerSurfaceHosting)?
    private weak var parentViewController: UIViewController?
    private weak var containerView: UIView?
    private let makeHost: HostFactory
    private var host: (any PlayerSurfaceHosting)?
    private var playbackSessionCancellable: AnyCancellable?
    private var playbackSessionID, activePlayerID: ObjectIdentifier?
    private var latestLayout, appliedLayout: PlayerSurfaceLayout?
    private var rotationChromePrewarmCancellable: AnyCancellable?
    private var rotationChromePrewarmedPlayerID: ObjectIdentifier?
    private var isLockedForMiniPlayerTransfer = false
    var onActivePlayerChange: ((PlayerStateViewModel?) -> Void)?
    var isRotationChromePrewarmed: Bool { host?.isRotationChromePrewarmed ?? false }
    init(
        parentViewController: UIViewController, containerView: UIView, makeHost: @escaping HostFactory,
        onActivePlayerChange: ((PlayerStateViewModel?) -> Void)? = nil
    ) {
        self.parentViewController = parentViewController
        self.containerView = containerView
        self.makeHost = makeHost
        self.onActivePlayerChange = onActivePlayerChange
    }
    func releaseHost() -> (any PlayerSurfaceHosting)? {
        cancelRotationChromePrewarm()
        rotationChromePrewarmedPlayerID = nil
        unbindPlaybackSession()
        activePlayerID = nil
        latestLayout = nil
        appliedLayout = nil
        defer { host = nil }
        return host
    }
    func tearDownAndReleaseHost(lockForTransfer: Bool = false) {
        if lockForTransfer { isLockedForMiniPlayerTransfer = true }
        guard let releasedHost = releaseHost() else { return }
        releasedHost.tearDown()
        releasedHost.surfaceView.removeFromSuperview()
    }
    func bind(_ playerViewModel: PlayerStateViewModel, layout: PlayerSurfaceLayout) {
        guard !isLockedForMiniPlayerTransfer else { return }
        unbindPlaybackSession()
        latestLayout = layout
        bindActivePlayer(playerViewModel, layout: layout)
    }
    func bind(to playbackSession: PlaybackSession, layout: PlayerSurfaceLayout) {
        guard !isLockedForMiniPlayerTransfer else { return }
        latestLayout = layout
        let nextSessionID = ObjectIdentifier(playbackSession)
        guard playbackSessionID != nextSessionID else {
            receiveActivePlayer(playbackSession.activePlayer, from: nextSessionID)
            updateLayout(layout)
            return
        }
        unbindPlaybackSession()
        playbackSessionID = nextSessionID
        playbackSessionCancellable = playbackSession.$activePlayer.receive(on: RunLoop.main).sink {
            [weak self] playerViewModel in self?.receiveActivePlayer(playerViewModel, from: nextSessionID)
        }
        receiveActivePlayer(playbackSession.activePlayer, from: nextSessionID)
    }
    func unbindPlaybackSession() {
        playbackSessionCancellable = nil
        playbackSessionID = nil
    }
    func updateLayout(_ layout: PlayerSurfaceLayout) {
        latestLayout = layout
        guard let host else { return }
        let previousLayout = appliedLayout
        if previousLayout == nil || previousLayout!.frame != layout.frame { host.surfaceView.frame = layout.frame }
        if previousLayout == nil || previousLayout!.videoAspectRatio != layout.videoAspectRatio {
            host.setVideoAspectRatio(layout.videoAspectRatio)
        }
        if previousLayout == nil || previousLayout!.videoGravity != layout.videoGravity {
            host.setVideoGravity(layout.videoGravity)
        }
        if !layout.isTransitioning,
            previousLayout == nil || previousLayout!.usesLandscapeChrome != layout.usesLandscapeChrome
                || previousLayout!.isTransitioning
        {
            host.setLandscape(layout.usesLandscapeChrome)
        }
        if !layout.isTransitioning,
            previousLayout == nil || previousLayout!.usesPortraitFullscreen != layout.usesPortraitFullscreen
                || previousLayout!.isTransitioning
        {
            host.setPortraitFullscreen(layout.usesPortraitFullscreen)
        }
        appliedLayout = layout
    }
    func setVideoAspectRatio(_ aspectRatio: CGFloat) {
        latestLayout?.videoAspectRatio = aspectRatio
        appliedLayout?.videoAspectRatio = aspectRatio
        host?.setVideoAspectRatio(aspectRatio)
    }
    func setLandscape(_ landscape: Bool) {
        latestLayout?.usesLandscapeChrome = landscape
        appliedLayout?.usesLandscapeChrome = landscape
        host?.setLandscape(landscape)
    }
    func setPortraitFullscreen(_ active: Bool) {
        latestLayout?.usesPortraitFullscreen = active
        appliedLayout?.usesPortraitFullscreen = active
        host?.setPortraitFullscreen(active)
    }
    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
        host?.setBareSurfaceTransitionActive(active, retainsChromeTree: retainsChromeTree)
    }
    func requestPlaybackControlsHideForRotation() {
        host?.requestPlaybackControlsHideForRotation()
    }
    func cancelRotationChromePrewarm() {
        rotationChromePrewarmCancellable = nil
        host?.cancelRotationChromePrewarm()
    }
    func refreshLayoutImmediately() { host?.refreshLayoutImmediately() }
    private func receiveActivePlayer(_ playerViewModel: PlayerStateViewModel?, from sessionID: ObjectIdentifier) {
        guard !isLockedForMiniPlayerTransfer, playbackSessionID == sessionID else { return }
        guard let playerViewModel else {
            updateActivePlayer(nil)
            return
        }
        guard let layout = latestLayout else { return }
        bindActivePlayer(playerViewModel, layout: layout)
    }
    private func bindActivePlayer(_ playerViewModel: PlayerStateViewModel, layout: PlayerSurfaceLayout) {
        guard !isLockedForMiniPlayerTransfer else { return }
        let isNewPlayer = updateActivePlayer(playerViewModel)
        if let host {
            host.setPlayerViewModel(playerViewModel)
            updateLayout(layout)
            scheduleRotationChromePrewarm(for: playerViewModel)
            return
        }
        guard let parentViewController, let containerView, let host = makeHost(playerViewModel) else { return }
        host.attach(to: parentViewController)
        host.surfaceView.frame = containerView.bounds
        containerView.insertSubview(host.surfaceView, at: 0)
        self.host = host
        appliedLayout = nil
        updateLayout(layout)
        scheduleRotationChromePrewarm(for: playerViewModel)
        if isNewPlayer, playerViewModel.wantsAutoplay { playerViewModel.play() }
    }
    @discardableResult private func updateActivePlayer(_ playerViewModel: PlayerStateViewModel?) -> Bool {
        let nextPlayerID = playerViewModel.map(ObjectIdentifier.init)
        guard activePlayerID != nextPlayerID else { return false }
        activePlayerID = nextPlayerID
        onActivePlayerChange?(playerViewModel)
        return true
    }
    private func scheduleRotationChromePrewarm(for playerViewModel: PlayerStateViewModel) {
        let playerID = ObjectIdentifier(playerViewModel)
        guard rotationChromePrewarmedPlayerID != playerID else { return }
        rotationChromePrewarmedPlayerID = playerID
        rotationChromePrewarmCancellable = playerViewModel.$hasPresentedPlayback.removeDuplicates().filter { $0 }
            .prefix(1).receive(on: RunLoop.main).sink { [weak self, weak playerViewModel] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    guard let self, let playerViewModel, self.activePlayerID == ObjectIdentifier(playerViewModel),
                        self.host?.isRotationChromePrewarmed != true
                    else {
                        return
                    }
                    self.host?.prewarmRotationChrome()
                }
            }
    }
}

@MainActor final class VideoDetailStatusBatteryMonitor: ObservableObject {
    @Published private(set) var batteryLevel: Double?
    @Published private(set) var isCharging = false
    private var observers: [NSObjectProtocol] = []
    private static var activeMonitorCount = 0
    private static var previousBatteryMonitoringEnabled = false
    init() {
        Self.acquireMonitoring()
        refresh()
        let center = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                })
        }
    }
    deinit {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
        Task { @MainActor in Self.releaseMonitoring() }
    }
    private static func acquireMonitoring() {
        if activeMonitorCount == 0 {
            previousBatteryMonitoringEnabled = UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled = true
        }
        activeMonitorCount += 1
    }
    private static func releaseMonitoring() {
        activeMonitorCount = max(0, activeMonitorCount - 1)
        if activeMonitorCount == 0 {
            UIDevice.current.isBatteryMonitoringEnabled = previousBatteryMonitoringEnabled
        }
    }
    private func refresh() {
        let level = UIDevice.current.batteryLevel
        batteryLevel = level >= 0 ? Double(level) : nil
        let state = UIDevice.current.batteryState
        isCharging = state == .charging || state == .full
    }
}

struct VideoDetailFullscreenClockStatus: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            let formattedTime = context.date.formatted(date: .omitted, time: .shortened)
            Text(formattedTime).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.98)).shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                .accessibilityLabel("时间，\(formattedTime)").accessibilityIdentifier("video.fullscreen.status.time")
        }
    }
}

struct VideoDetailFullscreenBatteryStatus: View {
    @StateObject private var battery = VideoDetailStatusBatteryMonitor()
    private var batteryTint: Color {
        if battery.isCharging { return Color(red: 0.45, green: 0.94, blue: 0.56) }
        if let level = battery.batteryLevel, level <= 0.2 { return Color(red: 1.0, green: 0.48, blue: 0.45) }
        return .white
    }
    private var batterySymbol: String {
        guard let level = battery.batteryLevel else { return "battery.0percent" }
        return switch level {
        case ...0.125: "battery.0percent"
        case ...0.375: "battery.25percent"
        case ...0.625: "battery.50percent"
        case ...0.875: "battery.75percent"
        default: "battery.100percent"
        }
    }
    private var percentageText: String { battery.batteryLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "--%" }
    private var accessibilitySummary: String {
        let levelText = battery.batteryLevel.map { "电量 \(Int(($0 * 100).rounded()))%" } ?? "电量未知"
        return battery.isCharging ? "\(levelText)，正在充电" : levelText
    }
    var body: some View {
        HStack(spacing: 5) {
            Text(percentageText).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(batteryTint.opacity(0.98))
            Image(systemName: batterySymbol).font(.system(size: 16, weight: .medium)).foregroundStyle(
                batteryTint.opacity(0.98)
            ).overlay(alignment: .bottomTrailing) {
                if battery.isCharging {
                    Image(systemName: "bolt.fill").font(.system(size: 7, weight: .bold)).foregroundStyle(batteryTint)
                        .offset(x: 3, y: 3)
                }
            }
        }.shadow(color: .black.opacity(0.45), radius: 2, y: 1).accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary).accessibilityIdentifier("video.fullscreen.status.battery")
    }
}

@MainActor struct VideoDetailShellSurfaceRepresentable: UIViewRepresentable {
    let playerViewModel: PlayerStateViewModel
    let detailViewModel: VideoDetailViewModel
    let dependencies: AppDependencies
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let rotationCoordinator: PlaybackRotationCoordinator
    let videoAspectRatio: CGFloat
    let danmakuCanvasSize: CGSize?
    let isBareSurfaceTransitionActive, retainsChromeDuringBareSurfaceTransition, isCollapsedChromeActive: Bool
    var pageColorScheme: ColorScheme = .dark
    var sheetDriver: VideoDetailContentSheetDriver? = nil
    var onSurfaceHostChanged: ((VideoDetailShellSurfaceHost?) -> Void)? = nil
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> VideoDetailShellSurfaceHost {
        let host = VideoDetailShellSurfaceHost(
            playerViewModel: playerViewModel, detailViewModel: detailViewModel, dependencies: dependencies,
            runtimeSettings: runtimeSettings, rotationCoordinator: rotationCoordinator,
            onShowMoreControls: onShowMoreControls, onDismissMoreControls: onDismissMoreControls,
            onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen,
            onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
            onOpenDanmakuComposer: onOpenDanmakuComposer)
        host.setPageColorScheme(pageColorScheme)
        guard !detailViewModel.didTransferToSystemMiniPlayer else { return host }
        host.attachSheetDriver(sheetDriver)
        host.setDanmakuCanvasSize(danmakuCanvasSize)
        context.coordinator.configure(host: host, playerViewModel: playerViewModel)
        context.coordinator.attachIfPossible(to: host)
        onSurfaceHostChanged?(host)
        return host
    }
    func updateUIView(_ uiView: VideoDetailShellSurfaceHost, context: Context) {
        uiView.setPageColorScheme(pageColorScheme)
        onSurfaceHostChanged?(uiView)
        guard !uiView.isTornDown, !detailViewModel.didTransferToSystemMiniPlayer else {
            uiView.attachSheetDriver(nil)
            context.coordinator.dismantle()
            return
        }
        uiView.attachSheetDriver(sheetDriver)
        let coordinator = context.coordinator
        coordinator.configure(host: uiView, playerViewModel: playerViewModel)
        coordinator.scheduleConfigurationIfNeeded(
            playerViewModel: playerViewModel, videoAspectRatio: videoAspectRatio, danmakuCanvasSize: danmakuCanvasSize,
            isCollapsedChromeActive: isCollapsedChromeActive,
            isBareSurfaceTransitionActive: isBareSurfaceTransitionActive,
            retainsChromeDuringBareSurfaceTransition: retainsChromeDuringBareSurfaceTransition)
        coordinator.attachIfPossible(to: uiView)
    }
    static func dismantleUIView(_ uiView: VideoDetailShellSurfaceHost, coordinator: Coordinator) {
        uiView.onSurfaceHostDismantled?()
        uiView.attachSheetDriver(nil)
        uiView.prepareForMiniPlayerExitIfDismantled()
        coordinator.dismantle()
        uiView.tearDown()
    }
    @MainActor final class Coordinator {
        private weak var host: VideoDetailShellSurfaceHost?
        private weak var observedPlayer: PlayerStateViewModel?
        private weak var configuredPlayer: PlayerStateViewModel?
        private var configuredAspectRatio: CGFloat?
        private var configuredDanmakuCanvasSize: CGSize?
        private var configuredCollapsedChrome, configuredBareSurface, configuredRetainsChrome: Bool?
        private var playerCancellable: AnyCancellable?
        private var attachmentRetry: Task<Void, Never>?
        private var prewarmWorkItem: DispatchWorkItem?
        private var prewarmGeneration = 0
        private var isAttached = false
        private var isPrewarmScheduled = false
        private var isConfigurationUpdateScheduled = false
        func configure(host: VideoDetailShellSurfaceHost, playerViewModel: PlayerStateViewModel) {
            guard !host.isTransferredToSystemMiniPlayer else {
                dismantle()
                return
            }
            let hostChanged = self.host !== host
            if hostChanged {
                isAttached = false
                cancelScheduledPrewarm()
                isPrewarmScheduled = false
            }
            self.host = host
            guard observedPlayer !== playerViewModel else {
                if hostChanged, playerViewModel.hasPresentedPlayback { schedulePrewarm(for: playerViewModel, on: host) }
                return
            }
            cancelScheduledPrewarm()
            playerCancellable = nil
            observedPlayer = playerViewModel
            isPrewarmScheduled = false
            playerCancellable = playerViewModel.$hasPresentedPlayback.removeDuplicates().filter { $0 }.prefix(1).sink {
                [weak self] _ in
                guard let self, let host = self.host else { return }
                self.schedulePrewarm(for: playerViewModel, on: host)
            }
        }
        func scheduleConfigurationIfNeeded(
            playerViewModel: PlayerStateViewModel, videoAspectRatio: CGFloat, danmakuCanvasSize: CGSize?,
            isCollapsedChromeActive: Bool, isBareSurfaceTransitionActive: Bool,
            retainsChromeDuringBareSurfaceTransition: Bool
        ) {
            if let host {
                if isBareSurfaceTransitionActive, isPrewarmScheduled, !host.isRotationChromePrewarmed {
                    cancelScheduledPrewarm()
                    isPrewarmScheduled = false
                } else if !isBareSurfaceTransitionActive, !isPrewarmScheduled, !host.isRotationChromePrewarmed,
                    playerViewModel.hasPresentedPlayback
                {
                    schedulePrewarm(for: playerViewModel, on: host)
                }
            }
            let changed =
                configuredPlayer !== playerViewModel || configuredAspectRatio != videoAspectRatio
                || configuredDanmakuCanvasSize != danmakuCanvasSize
                || configuredCollapsedChrome != isCollapsedChromeActive
                || configuredBareSurface != isBareSurfaceTransitionActive
                || configuredRetainsChrome != retainsChromeDuringBareSurfaceTransition
            guard changed else { return }
            configuredPlayer = playerViewModel
            configuredAspectRatio = videoAspectRatio
            configuredDanmakuCanvasSize = danmakuCanvasSize
            configuredCollapsedChrome = isCollapsedChromeActive
            configuredBareSurface = isBareSurfaceTransitionActive
            configuredRetainsChrome = retainsChromeDuringBareSurfaceTransition
            guard !isConfigurationUpdateScheduled else { return }
            isConfigurationUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self, let host = self.host, let playerViewModel = self.configuredPlayer, !host.isTornDown,
                    !host.isTransferredToSystemMiniPlayer
                else {
                    self?.isConfigurationUpdateScheduled = false
                    return
                }
                host.setPlayerViewModel(playerViewModel)
                host.setDanmakuCanvasSize(self.configuredDanmakuCanvasSize)
                if let videoAspectRatio = self.configuredAspectRatio { host.setVideoAspectRatio(videoAspectRatio) }
                if let isCollapsedChromeActive = self.configuredCollapsedChrome {
                    host.setCollapsedChromeActive(isCollapsedChromeActive)
                }
                if let isBareSurfaceTransitionActive = self.configuredBareSurface {
                    host.setBareSurfaceTransitionActive(
                        isBareSurfaceTransitionActive, retainsChromeTree: self.configuredRetainsChrome ?? false)
                    if isBareSurfaceTransitionActive { host.cancelRotationChromePrewarm() }
                }
                self.isConfigurationUpdateScheduled = false
            }
        }
        func attachIfPossible(to host: VideoDetailShellSurfaceHost) {
            guard !isAttached, !host.isTransferredToSystemMiniPlayer else { return }
            guard let parent = nearestViewController(from: host) else {
                scheduleAttachmentRetry(for: host)
                return
            }
            cancelAttachmentRetry()
            host.attach(to: parent)
            isAttached = true
        }
        func cancelAttachmentRetry() {
            attachmentRetry?.cancel()
            attachmentRetry = nil
        }
        func dismantle() {
            cancelAttachmentRetry()
            cancelScheduledPrewarm()
            playerCancellable = nil
            observedPlayer = nil
            configuredPlayer = nil
            configuredAspectRatio = nil
            configuredDanmakuCanvasSize = nil
            configuredCollapsedChrome = nil
            configuredBareSurface = nil
            configuredRetainsChrome = nil
            isConfigurationUpdateScheduled = false
            host = nil
            isAttached = false
        }
        private func schedulePrewarm(for playerViewModel: PlayerStateViewModel, on host: VideoDetailShellSurfaceHost) {
            guard !isPrewarmScheduled else { return }
            isPrewarmScheduled = true
            prewarmGeneration &+= 1
            let generation = prewarmGeneration
            let workItem = DispatchWorkItem { [weak self, weak host, weak playerViewModel] in
                guard let self, let host, let playerViewModel, !host.isTransferredToSystemMiniPlayer,
                    self.prewarmGeneration == generation, self.host === host, self.observedPlayer === playerViewModel
                else { return }
                self.prewarmWorkItem = nil
                host.prewarmRotationChrome()
            }
            prewarmWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: workItem)
        }
        private func cancelScheduledPrewarm() {
            prewarmGeneration &+= 1
            prewarmWorkItem?.cancel()
            prewarmWorkItem = nil
        }
        private func scheduleAttachmentRetry(for host: VideoDetailShellSurfaceHost) {
            guard attachmentRetry == nil else { return }
            attachmentRetry = Task { @MainActor [weak self, weak host] in
                for _ in 0..<8 {
                    guard !Task.isCancelled else { return }
                    try? await Task.sleep(for: .milliseconds(16))
                    guard let self, let host, !Task.isCancelled, !host.isTransferredToSystemMiniPlayer else { return }
                    if self.nearestViewController(from: host) != nil {
                        self.attachmentRetry = nil
                        self.attachIfPossible(to: host)
                        return
                    }
                }
                self?.attachmentRetry = nil
            }
        }
        private func nearestViewController(from view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let current = responder {
                if let viewController = current as? UIViewController { return viewController }
                responder = current.next
            }
            return nil
        }
    }
}

@MainActor final class VideoDetailShellSurfaceHost: UIView, VideoDetailPausedHeaderSyncing {
    @MainActor final class State: ObservableObject {
        @Published var isBareSurfaceTransitionActive = false
        @Published var isFullscreenStageLoaned = false
        @Published var retainsChromeDuringBareSurfaceTransition = false
        @Published var isCollapsedChromeActive = false
        @Published var playbackControlsHideRequestGeneration = 0
        @Published var playbackControlsRevealRequestGeneration = 0
        @Published var playerViewModel: PlayerStateViewModel
        @Published var videoAspectRatio: CGFloat = 16.0 / 9.0
        @Published var danmakuCanvasSize: CGSize?
        @Published var pageColorScheme: ColorScheme?
        init(playerViewModel: PlayerStateViewModel) { self.playerViewModel = playerViewModel }
        func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool) {
            if active {
                retainsChromeDuringBareSurfaceTransition = retainsChromeTree
                isBareSurfaceTransitionActive = true
            } else {
                isBareSurfaceTransitionActive = false
                retainsChromeDuringBareSurfaceTransition = false
            }
        }
        func requestPlaybackControlsHideForRotation() { playbackControlsHideRequestGeneration &+= 1 }
        #if DEBUG
            func requestPlaybackControlsRevealForTesting() { playbackControlsRevealRequestGeneration &+= 1 }
        #endif
    }
    private let state: State
    private let playbackControlsVisibility = PlayerPlaybackControlsVisibilityModel()
    private weak var detailViewModel: VideoDetailViewModel?
    private let overlayState: VideoDetailShellOverlayState
    private let experimentState: VideoDetailPerformanceExperimentState
    private let libraryStore: LibraryStore
    private let rotationCoordinator: PlaybackRotationCoordinator
    private let onShowMoreControls: (@escaping () -> Void) -> Void
    private let onRequestFullscreen: () -> Void
    private let onExitFullscreen: () -> Void
    private let onToggleDanmaku: () -> Void
    private let onShowDanmakuSettings: () -> Void
    private let onOpenDanmakuComposer: () -> Void
    private let playerClipContainerView = UIView()
    private let playerContentContainerView = UIView()
    private let playerFadeCoverView = UIView()
    private var pageColorScheme: ColorScheme?
    private weak var sheetDriver: VideoDetailContentSheetDriver?
    private var pausedHeaderSlideOffset: CGFloat = 0
    private var pausedCollapsedHeaderRatio: CGFloat = 0
    var pausedHeaderClipContainerForTesting: UIView { playerClipContainerView }
    var pausedHeaderContentContainerForTesting: UIView { playerContentContainerView }
    var pausedHeaderFadeCoverForTesting: UIView { playerFadeCoverView }
    private let surfaceHostView: DirectUIKitPlayerSurfaceHostView
    private let playbackTransitionImageView = UIImageView()
    private var nativeOptionsButton, nativeSendDanmakuButton, nativeQualityButton: UIButton?
    private var nativeOptionsContainerView: UIView?
    private var nativeControlsGlassGroup: NativeControlsGlassGroup?
    private var nativeOptionsBottomConstraint, nativeOptionsTrailingConstraint: NSLayoutConstraint?
    private var nativeInlineExitFullscreenButton: UIButton?
    private var nativeInlineFullscreenButtonShowsExitIcon: Bool?
    private var nativeInlineExitCenterXConstraint, nativeInlineExitCenterYConstraint: NSLayoutConstraint?
    private weak var suppressedNativeFullscreenButton: UIView?
    private var lastSyncedNativeControlsAlpha: CGFloat = 0
    private var lastSyncedNativeControlsInteractive = false
    private var nativeControlsVisibilitySynchronizer: NativeControlsVisibilitySynchronizer?
    private var playbackTransitionIsVideoFrame = true
    private var videoGravity: AVLayerVideoGravity = .resizeAspect
    var currentVideoGravity: AVLayerVideoGravity { state.playerViewModel.videoAspectMode.videoGravity }
    var isScreenLocked: Bool { state.playerViewModel.isFullscreenScreenLocked }
    var currentVideoAspectRatio: CGFloat { state.videoAspectRatio }
    private(set) var isContentLoanedToFullscreenStage = false
    var onSurfaceHostDismantled: (() -> Void)?
    private let overlayHostingController: UIHostingController<AnyView>
    private let nativeDanmakuController = VideoDetailNativeDanmakuController()
    private var overlayOriginalParent: UIViewController?
    private var didInstallNativeSystemControlsAccessories = false
    private var nativeFullScreenPresentationCancellable: AnyCancellable?
    private var cancellables = Set<AnyCancellable>()
    private var rotationChromePrewarmGeneration = 0
    private var isRotationChromePrewarming = false
    private(set) var isRotationChromePrewarmed = false
    private(set) var isTornDown = false
    /// Portrait player paging (Issue #78); only installed on pages opened from the home portrait feed.
    private var portraitFeedPagingViews: PortraitFeedSurfacePagingViews?
    private var portraitFeedPagingOffset: CGFloat = 0
    private var isTransitionChromeHidden = false
    private var portraitFeedPagingOverlayAlpha: CGFloat = 1
    private var portraitFeedPagingInitialOverlayAlpha: CGFloat = 1
    private var portraitFeedPagingOverlayFadeGeneration: UInt64 = 0
    private var cachedNeighborLift: CGFloat = 0
    private var cachedNeighborBaseY: CGFloat = 0
    private var cachedNeighborDirection: PortraitFeedDirection?
    private weak var cachedNeighborImage: UIImage?
    private var isPortraitFeedPagingInteractive = false
    var isTransferredToSystemMiniPlayer: Bool { detailViewModel?.didTransferToSystemMiniPlayer == true }
    private var canMutateBoundPlayer: Bool { !isTornDown && !isTransferredToSystemMiniPlayer }
    #if DEBUG
        private var lastReportedDiagnosticOverlayBounds = CGRect.null
    #endif
    init(
        playerViewModel: PlayerStateViewModel, detailViewModel: VideoDetailViewModel, dependencies: AppDependencies,
        runtimeSettings: VideoDetailRuntimeSettingsStore, rotationCoordinator: PlaybackRotationCoordinator,
        onShowMoreControls: @escaping (@escaping () -> Void) -> Void, onDismissMoreControls: @escaping () -> Void,
        onRequestFullscreen: @escaping () -> Void, onExitFullscreen: @escaping () -> Void,
        onToggleDanmaku: @escaping () -> Void, onShowDanmakuSettings: @escaping () -> Void,
        onOpenDanmakuComposer: @escaping () -> Void = {}
    ) {
        #if DEBUG
            PlayerMetricsLog.signpostEvent("VideoDetailDirectSurfaceHost")
        #endif
        let state = State(playerViewModel: playerViewModel)
        let experimentState = VideoDetailPerformanceExperimentState(
            directUIKitSurfaceEnabled: true, narrowPlayerOverlayObservationEnabled: true)
        let overlayState = VideoDetailShellOverlayState(
            detailViewModel: detailViewModel, experimentState: experimentState)
        self.state = state
        self.detailViewModel = detailViewModel
        self.overlayState = overlayState
        self.experimentState = experimentState
        self.libraryStore = dependencies.libraryStore
        let bindsPlayerSurface = !detailViewModel.didTransferToSystemMiniPlayer
        if bindsPlayerSurface {
            playerViewModel.setBackgroundPlaybackEnabled(dependencies.libraryStore.backgroundPlaybackEnabled)
            playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(
                dependencies.libraryStore.pictureInPictureEnabled)
        }
        self.rotationCoordinator = rotationCoordinator
        self.onShowMoreControls = onShowMoreControls
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        self.onToggleDanmaku = onToggleDanmaku
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        let usesNativeSurface = dependencies.libraryStore.usesNativePlaybackSurface
        let usesSystemControlsUI = dependencies.libraryStore.usesSystemNativePlaybackControlsUI
        let usesCustomOverlay = dependencies.libraryStore.usesCustomPlaybackControlsOverlay
        self.surfaceHostView = DirectUIKitPlayerSurfaceHostView(
            viewModel: playerViewModel,
            isPictureInPictureEnabled: dependencies.libraryStore.allowsPictureInPictureController
                && !playerViewModel.isAudioOnlyPlayback,
            allowsAutomaticPictureInPictureFromInline: dependencies.libraryStore.pictureInPictureEnabled,
            prefersNativePlaybackSurface: usesNativeSurface, showsNativePlaybackControls: usesSystemControlsUI,
            showsNativePlaybackSpeeds: true, enablesNativeSurfaceGestures: usesNativeSurface && !usesCustomOverlay,
            nativeAllowsPictureInPicturePlayback: nil, bindsSurfaceImmediately: bindsPlayerSurface)
        let overlayRoot = SurfaceOnlyPlayerOverlayRoot(
            detailViewModel: detailViewModel, state: state, playbackControlsVisibility: playbackControlsVisibility,
            rotationCoordinator: rotationCoordinator,
            overlayState: overlayState, experimentState: experimentState, runtimeSettings: runtimeSettings,
            dependencies: dependencies, onShowMoreControls: onShowMoreControls,
            onDismissMoreControls: onDismissMoreControls, onToggleDanmaku: onToggleDanmaku,
            onShowDanmakuSettings: onShowDanmakuSettings, onOpenDanmakuComposer: onOpenDanmakuComposer,
            onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen
        ).ignoresSafeArea()
        self.overlayHostingController = UIHostingController(rootView: AnyView(overlayRoot))
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        playerClipContainerView.backgroundColor = .clear
        playerClipContainerView.isOpaque = false
        playerClipContainerView.clipsToBounds = true
        playerContentContainerView.backgroundColor = .black
        updatePlayerFadeCoverColor()
        playerFadeCoverView.isUserInteractionEnabled = false
        playerFadeCoverView.accessibilityElementsHidden = true
        playerFadeCoverView.alpha = 0
        playerFadeCoverView.isHidden = true
        addSubview(playerClipContainerView)
        playerClipContainerView.addSubview(playerContentContainerView)
        playerClipContainerView.addSubview(playerFadeCoverView)
        overlayHostingController.view.backgroundColor = .clear
        overlayHostingController.view.isOpaque = false
        overlayHostingController.view.isUserInteractionEnabled = usesCustomOverlay
        if #available(iOS 16.4, *) { overlayHostingController.safeAreaRegions = [] }
        surfaceHostView.isUserInteractionEnabled = !usesCustomOverlay
        playbackTransitionImageView.backgroundColor = .black
        playbackTransitionImageView.clipsToBounds = true
        playbackTransitionImageView.isUserInteractionEnabled = false
        playbackTransitionImageView.accessibilityElementsHidden = true
        playbackTransitionImageView.isHidden = true
        playerContentContainerView.addSubview(surfaceHostView)
        playerContentContainerView.addSubview(playbackTransitionImageView)
        playerContentContainerView.addSubview(nativeDanmakuController.containerView)
        playerContentContainerView.addSubview(overlayHostingController.view)
        surfaceHostView.pinEdges(to: playerContentContainerView)
        playbackTransitionImageView.pinEdges(to: playerContentContainerView)
        nativeDanmakuController.containerView.pinEdges(to: playerContentContainerView)
        overlayHostingController.view.pinEdges(to: playerContentContainerView)
        nativeDanmakuController.bind(store: detailViewModel.danmakuRenderStore, playerViewModel: playerViewModel) {
            [weak detailViewModel] playbackTime, underLoad in
            detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
        }
        bindNativeDanmakuLayoutContext(detailViewModel: detailViewModel)
        detailViewModel.playerIdentityRenderStore.snapshotPublisher.sink { [weak self] snapshot in
            self?.updatePlaybackTransition(
                snapshot: snapshot.transitionSnapshot, opacity: snapshot.transitionPlayerOpacity)
        }.store(in: &cancellables)
        Publishers.CombineLatest(
            dependencies.libraryStore.$pictureInPictureEnabled,
            dependencies.libraryStore.$autoPictureInPictureOnExitEnabled
        ).removeDuplicates { $0 == $1 }.sink { [weak self] isPictureInPictureEnabled, isAutoExitMiniPlayerEnabled in
            Task { @MainActor [weak self] in
                guard let self, self.canMutateBoundPlayer else { return }
                self.surfaceHostView.setPictureInPictureEnabled(
                    (isPictureInPictureEnabled || isAutoExitMiniPlayerEnabled)
                        && !self.state.playerViewModel.isAudioOnlyPlayback,
                    allowsAutomaticInline: isPictureInPictureEnabled)
                self.applyNativePlaybackControlsSettings()
            }
        }.store(in: &cancellables)
        rotationCoordinator.$isSystemRotationTransitioning.removeDuplicates().sink { [weak self] isTransitioning in
            if isTransitioning {
                Task { @MainActor [weak self] in self?.requestPlaybackControlsHideForRotation() }
            } else {
                Task { @MainActor [weak self] in
                    guard let self, !self.isTornDown else { return }
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                    await Task.yield()
                    guard !self.isTornDown, !self.rotationCoordinator.isTransitioning else { return }
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
        }.store(in: &cancellables)
        if bindsPlayerSurface {
            bindNativeFullScreenPresentation(for: state.playerViewModel)
            if usesSystemControlsUI { installNativeSystemControlsAccessoriesIfNeeded() }
        }
        if let portraitFeed = detailViewModel.portraitFeed { installPortraitFeedPaging(for: portraitFeed) }
    }
    private func bindNativeFullScreenPresentation(for playerViewModel: PlayerStateViewModel) {
        nativeFullScreenPresentationCancellable = playerViewModel.$isNativeFullScreenPresented.removeDuplicates()
            .receive(on: RunLoop.main).sink { [weak self] isFullScreen in
                guard let self, self.canMutateBoundPlayer else { return }
                self.syncNativeFullScreenOverlays(isFullScreen: isFullScreen)
            }
    }
    private func installNativeSystemControlsAccessoriesIfNeeded() {
        guard !didInstallNativeSystemControlsAccessories, !isTornDown else { return }
        didInstallNativeSystemControlsAccessories = true
        let group = Self.makeNativeControlsGlassGroup { [weak self] in self?.onOpenDanmakuComposer() }
        self.nativeControlsGlassGroup = group
        self.nativeOptionsContainerView = group.containerView
        self.nativeQualityButton = group.qualityButton
        self.nativeSendDanmakuButton = group.sendDanmakuButton
        self.nativeOptionsButton = group.optionsButton
        group.containerView.isHidden = !libraryStore.usesSystemNativePlaybackControlsUI
        attachNativeControlsContainer(group.containerView, to: playerContentContainerView)
        let refreshMenus: @MainActor () -> Void = { [weak self] in
            guard let self, !self.isTornDown, let optionsButton = self.nativeOptionsButton,
                let qualityButton = self.nativeQualityButton, let detailViewModel = self.detailViewModel
            else { return }
            let hidesSendDanmaku =
                detailViewModel.isVideoListenModeEnabled || self.state.playerViewModel.isAudioOnlyPlayback
            self.nativeControlsGlassGroup?.sendDanmakuGlassView.isHidden = hidesSendDanmaku
            Self.updateNativeQualityButton(
                qualityButton, qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                detailViewModel: detailViewModel, isFullScreen: self.nativeControlsGlassGroup?.isFullScreen ?? false)
            optionsButton.menu = Self.makeNativeOptionsMenu(
                detailViewModel: detailViewModel, onToggleDanmaku: self.onToggleDanmaku,
                onShowDanmakuSettings: self.onShowDanmakuSettings, onShowMoreControls: self.onShowMoreControls)
        }
        refreshMenus()
        if let detailViewModel {
            for publisher in [
                detailViewModel.playbackRenderStore.qualityControlStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.subtitleRenderStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.danmakuRenderStore.objectWillChange.eraseToAnyPublisher(),
                detailViewModel.playbackRenderStore.objectWillChange.eraseToAnyPublisher(),
            ] { publisher.receive(on: RunLoop.main).sink { _ in refreshMenus() }.store(in: &cancellables) }
        }
        let inlineExitButton = Self.makeNativeInlineExitFullscreenButton { [weak self] in
            self?.handleNativeInlineFullscreenButtonTap()
        }
        self.nativeInlineExitFullscreenButton = inlineExitButton
        attachNativeInlineExitFullscreenButton(inlineExitButton, to: playerContentContainerView)
        startNativeControlsVisibilitySync()
        Publishers.CombineLatest3(
            rotationCoordinator.$phase, rotationCoordinator.$isLandscape, rotationCoordinator.$isPortraitFullscreen
        ).receive(on: RunLoop.main).sink { [weak self] _, _, _ in
            guard let self, !self.isTornDown else { return }
            self.syncNativeInlineExitFullscreenButton(
                controlsAlpha: self.lastSyncedNativeControlsAlpha,
                isInteractive: self.lastSyncedNativeControlsInteractive)
            self.nativeControlsVisibilitySynchronizer?.rebind(force: false)
        }.store(in: &cancellables)
    }
    private func syncNativeFullScreenOverlays(isFullScreen: Bool) {
        guard !isTornDown else { return }
        print("[NativeFullscreen] syncOverlays isFullScreen=\(isFullScreen)")
        let playerVC = surfaceHostView.nativePlayerViewController
        let overlayView = overlayHostingController.view!
        let overlayParent: UIView =
            isFullScreen ? (playerVC.contentOverlayView ?? playerContentContainerView) : playerContentContainerView
        let isOverlayInsidePlayer = overlayParent === playerVC.contentOverlayView
        let danmakuView = nativeDanmakuController.containerView
        if danmakuView.superview !== overlayParent {
            danmakuView.removeFromSuperview()
            overlayParent.addSubview(danmakuView)
            danmakuView.pinEdges(to: overlayParent)
        }
        if isOverlayInsidePlayer, overlayHostingController.parent != nil {
            overlayHostingController.willMove(toParent: nil)
            overlayHostingController.removeFromParent()
        }
        if overlayView.superview !== overlayParent {
            overlayView.removeFromSuperview()
            overlayParent.addSubview(overlayView)
            overlayView.pinEdges(to: overlayParent)
        } else {
            overlayParent.bringSubviewToFront(overlayView)
        }
        syncNativeDanmakuLayoutContext()
        if !isOverlayInsidePlayer, overlayHostingController.parent !== overlayOriginalParent {
            if overlayHostingController.parent != nil {
                overlayHostingController.willMove(toParent: nil)
                overlayHostingController.removeFromParent()
            }
            if let overlayOriginalParent {
                overlayOriginalParent.addChild(overlayHostingController)
                overlayHostingController.didMove(toParent: overlayOriginalParent)
            }
        }
        if var group = nativeControlsGlassGroup {
            if group.isFullScreen != isFullScreen {
                group.applyMetrics(isFullScreen: isFullScreen)
                nativeControlsGlassGroup = group
                if let detailViewModel {
                    Self.updateNativeQualityButton(
                        group.qualityButton, qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                        detailViewModel: detailViewModel, isFullScreen: isFullScreen)
                }
            }
            let container = group.containerView
            if container.superview !== overlayParent {
                attachNativeControlsContainer(container, to: overlayParent)
            } else {
                overlayParent.bringSubviewToFront(container)
            }
        }
        updateNativeOptionsButtonPosition(for: playerVC)
        nativeControlsVisibilitySynchronizer?.rebind()
    }
    private func attachNativeControlsContainer(_ container: UIView, to parentView: UIView) {
        if container.superview !== parentView {
            container.removeFromSuperview()
            parentView.addSubview(container)
        }
        parentView.bringSubviewToFront(container)
        let trailingConstraint = container.trailingAnchor.constraint(equalTo: parentView.trailingAnchor, constant: -8)
        let bottomConstraint = container.bottomAnchor.constraint(equalTo: parentView.bottomAnchor, constant: -51)
        NSLayoutConstraint.activate([trailingConstraint, bottomConstraint])
        nativeOptionsTrailingConstraint = trailingConstraint
        nativeOptionsBottomConstraint = bottomConstraint
    }
    private func attachNativeInlineExitFullscreenButton(_ button: UIButton, to parentView: UIView) {
        if button.superview !== parentView {
            button.removeFromSuperview()
            parentView.addSubview(button)
        }
        parentView.bringSubviewToFront(button)
        let centerX = button.centerXAnchor.constraint(equalTo: parentView.leadingAnchor, constant: 28)
        let centerY = button.centerYAnchor.constraint(equalTo: parentView.topAnchor, constant: 27.5)
        NSLayoutConstraint.activate([
            centerX, centerY, button.widthAnchor.constraint(equalToConstant: 40),
            button.heightAnchor.constraint(equalToConstant: 38),
        ])
        nativeInlineExitCenterXConstraint = centerX
        nativeInlineExitCenterYConstraint = centerY
    }
    private var isInlineFullscreenActive: Bool {
        guard !state.playerViewModel.isNativeFullScreenPresented else { return false }
        return rotationCoordinator.layoutLandscape || rotationCoordinator.isLandscape
            || rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
    }
    private var shouldOverrideInlineFullscreenButton: Bool {
        libraryStore.usesSystemNativePlaybackControlsUI && !state.playerViewModel.isNativeFullScreenPresented
    }
    private func handleNativeInlineFullscreenButtonTap() {
        guard !isTornDown else { return }
        if isInlineFullscreenActive { onExitFullscreen() } else { onRequestFullscreen() }
    }
    private func updateNativeInlineFullscreenButtonAppearance(_ button: UIButton, showsExitIcon: Bool) {
        guard nativeInlineFullscreenButtonShowsExitIcon != showsExitIcon else { return }
        nativeInlineFullscreenButtonShowsExitIcon = showsExitIcon
        var config = button.configuration ?? UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(
            systemName: showsExitIcon ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        button.configuration = config
        button.accessibilityLabel = showsExitIcon ? "退出全屏" : "全屏"
    }
    private func restoreSuppressedNativeFullscreenButtonIfNeeded() {
        guard let button = suppressedNativeFullscreenButton else { return }
        if button.alpha == 0 { button.alpha = 1 }
        if !button.isUserInteractionEnabled { button.isUserInteractionEnabled = true }
        suppressedNativeFullscreenButton = nil
    }
    private func hideExitButton(_ exitButton: UIButton) {
        if !exitButton.isHidden { exitButton.isHidden = true }
        if exitButton.alpha != 0 { exitButton.alpha = 0 }
        if exitButton.isUserInteractionEnabled { exitButton.isUserInteractionEnabled = false }
    }
    private func syncNativeInlineExitFullscreenButton(controlsAlpha: CGFloat, isInteractive: Bool) {
        lastSyncedNativeControlsAlpha = controlsAlpha
        lastSyncedNativeControlsInteractive = isInteractive
        guard let exitButton = nativeInlineExitFullscreenButton else { return }
        guard shouldOverrideInlineFullscreenButton else {
            restoreSuppressedNativeFullscreenButtonIfNeeded()
            hideExitButton(exitButton)
            return
        }
        let playerVC = surfaceHostView.nativePlayerViewController
        let nativeFSButton = Self.findNativeFullscreenButton(in: playerVC)
        if suppressedNativeFullscreenButton !== nativeFSButton {
            restoreSuppressedNativeFullscreenButtonIfNeeded()
            suppressedNativeFullscreenButton = nativeFSButton
        }
        let nativeButtonVisibleInLayout: Bool
        if let nativeFSButton {
            let enclosingDisplayModeHidden = Self.isEnclosingDisplayModeHidden(
                for: nativeFSButton, stopAt: playerVC.viewIfLoaded)
            nativeButtonVisibleInLayout =
                !nativeFSButton.isHidden && !enclosingDisplayModeHidden && nativeFSButton.bounds.width >= 8
                && nativeFSButton.bounds.height >= 8
            if nativeFSButton.alpha != 0 { nativeFSButton.alpha = 0 }
            if nativeFSButton.isUserInteractionEnabled { nativeFSButton.isUserInteractionEnabled = false }
        } else {
            nativeButtonVisibleInLayout = false
        }
        let showsExitIcon = isInlineFullscreenActive
        updateNativeInlineFullscreenButtonAppearance(exitButton, showsExitIcon: showsExitIcon)
        guard nativeButtonVisibleInLayout || showsExitIcon else {
            hideExitButton(exitButton)
            return
        }
        let targetCenter: CGPoint
        if let nativeFSButton, nativeFSButton.window != nil, !nativeFSButton.bounds.isEmpty {
            targetCenter = nativeFSButton.convert(
                CGPoint(x: nativeFSButton.bounds.midX, y: nativeFSButton.bounds.midY), to: playerContentContainerView)
        } else {
            targetCenter = CGPoint(x: max(28, safeAreaInsets.left + 28), y: max(27.5, safeAreaInsets.top + 27.5))
        }
        if let cx = nativeInlineExitCenterXConstraint, abs(cx.constant - targetCenter.x) > 0.5 {
            cx.constant = targetCenter.x
        }
        if let cy = nativeInlineExitCenterYConstraint, abs(cy.constant - targetCenter.y) > 0.5 {
            cy.constant = targetCenter.y
        }
        if exitButton.isHidden { exitButton.isHidden = false }
        if exitButton.superview === playerContentContainerView {
            playerContentContainerView.bringSubviewToFront(exitButton)
        }
        if abs(exitButton.alpha - controlsAlpha) > 0.001 { exitButton.alpha = controlsAlpha }
        if exitButton.isUserInteractionEnabled != isInteractive { exitButton.isUserInteractionEnabled = isInteractive }
    }
    private static func isEnclosingDisplayModeHidden(for view: UIView, stopAt root: UIView?) -> Bool {
        var cursor: UIView? = view.superview
        while let current = cursor, current !== root {
            if current.isHidden || current.bounds.width < 8 || current.bounds.height < 8 { return true }
            cursor = current.superview
        }
        return false
    }
    private static func findNativeFullscreenButton(in playerViewController: AVPlayerViewController) -> UIView? {
        guard let rootView = playerViewController.viewIfLoaded else { return nil }
        let overlay = playerViewController.contentOverlayView
        var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if view === overlay { continue }
            if view.accessibilityIdentifier == "Fullscreen Button" { return view }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }
    private static func makeNativeInlineExitFullscreenButton(action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = UIImage(
            systemName: "arrow.down.right.and.arrow.up.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        button.configuration = config
        button.accessibilityLabel = "退出全屏"
        button.accessibilityIdentifier = "ui.player.nativeInlineExitFullscreenButton"
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.isHidden = true
        button.alpha = 0
        button.isUserInteractionEnabled = false
        return button
    }
    private func startNativeControlsVisibilitySync() {
        nativeControlsVisibilitySynchronizer?.invalidate()
        guard let container = nativeOptionsContainerView else { return }
        let synchronizer = NativeControlsVisibilitySynchronizer(
            playerViewController: surfaceHostView.nativePlayerViewController, targetContainer: container,
            onLayoutSyncNeeded: { [weak self] in
                guard let self, !self.isTornDown else { return }
                let vc = self.surfaceHostView.nativePlayerViewController
                self.updateNativeOptionsButtonPosition(for: vc)
                self.syncNativeInlineExitFullscreenButton(
                    controlsAlpha: self.lastSyncedNativeControlsAlpha,
                    isInteractive: self.lastSyncedNativeControlsInteractive)
            },
            onVisibilitySynced: { [weak self] alpha, isInteractive in
                guard let self, !self.isTornDown else { return }
                self.syncNativeInlineExitFullscreenButton(controlsAlpha: alpha, isInteractive: isInteractive)
            })
        nativeControlsVisibilitySynchronizer = synchronizer
        synchronizer.start()
    }
    private func updateNativeOptionsButtonPosition(for playerViewController: AVPlayerViewController) {
        guard let container = nativeOptionsContainerView, let referenceView = container.superview,
            let bottomConstraint = nativeOptionsBottomConstraint,
            let trailingConstraint = nativeOptionsTrailingConstraint
        else { return }
        guard referenceView.bounds.height > 80, referenceView.bounds.width > 120 else { return }
        let isFullScreenGroup = nativeControlsGlassGroup?.isFullScreen ?? false
        let platterHeight: CGFloat = isFullScreenGroup ? 44 : 38
        let progressVerticalGap: CGFloat = isFullScreenGroup ? 10 : (referenceView.bounds.height < 230 ? 6 : 8)
        let targetTrailing: CGFloat
        let targetBottom: CGFloat
        if let progressFrame = Self.nativeBottomProgressBarFrame(in: playerViewController, relativeTo: referenceView) {
            let rightInset = max(
                8, min(referenceView.bounds.width - 120, referenceView.bounds.width - progressFrame.maxX))
            let desiredBottomY = progressFrame.minY - progressVerticalGap
            let minBottomY = referenceView.safeAreaInsets.top + 54 + platterHeight
            let clampedBottomY = max(
                minBottomY, min(referenceView.bounds.height - referenceView.safeAreaInsets.bottom - 8, desiredBottomY))
            targetTrailing = -rightInset
            targetBottom = -(referenceView.bounds.height - clampedBottomY)
        } else {
            let rightInset = max(8, referenceView.safeAreaInsets.right + 8)
            let bottomInset = referenceView.safeAreaInsets.bottom + 43 + progressVerticalGap
            targetTrailing = -rightInset
            targetBottom = -bottomInset
        }
        if abs(bottomConstraint.constant - targetBottom) > 1 || abs(trailingConstraint.constant - targetTrailing) > 1 {
            bottomConstraint.constant = targetBottom
            trailingConstraint.constant = targetTrailing
            referenceView.layoutIfNeeded()
        }
    }
    private static func nativeBottomProgressBarFrame(
        in playerViewController: AVPlayerViewController, relativeTo targetView: UIView
    ) -> CGRect? {
        guard let rootView = playerViewController.viewIfLoaded, targetView.bounds.height > 80,
            targetView.bounds.width > 120
        else { return nil }
        let overlay = playerViewController.contentOverlayView
        var transportRoot: UIView?
        var transportFrame: CGRect?
        var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if view === overlay { continue }
            let className = NSStringFromClass(type(of: view))
            if className.contains("TransportControls"), !view.isHidden, view.window != nil, view.bounds.width > 80 {
                let frame = view.convert(view.bounds, to: targetView)
                if frame.maxY > targetView.bounds.height * 0.5, frame.width > 80 {
                    transportRoot = view
                    transportFrame = frame
                    break
                }
            }
            queue.append(contentsOf: view.subviews)
        }
        let searchRoot = transportRoot ?? rootView
        var bottomRowFrame: CGRect?
        var timelineFrame: CGRect?
        var auxiliaryFrame: CGRect?
        var sliderFrame: CGRect?
        var titlebarTopY: CGFloat?
        var transportQueue: [UIView] = [searchRoot]
        while !transportQueue.isEmpty {
            let view = transportQueue.removeFirst()
            if view === overlay { continue }
            let className = NSStringFromClass(type(of: view))
            if !view.isHidden, view.alpha > 0.01, view.window != nil, !view.bounds.isEmpty {
                let frame = view.convert(view.bounds, to: targetView)
                if frame.minY > targetView.bounds.height * 0.45 {
                    if className.contains("TimelineView"), frame.width > 60, frame.height >= 20 {
                        timelineFrame = timelineFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("AuxiliaryControlsView"), frame.width >= 20, frame.height >= 20 {
                        auxiliaryFrame = auxiliaryFrame.map { $0.union(frame) } ?? frame
                    } else if view.superview === transportRoot, className.contains("GlassBacked"), frame.width > 80,
                        frame.height >= 24, frame.height <= 64
                    {
                        bottomRowFrame = bottomRowFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("Slider"), frame.width > 60, frame.height >= 4 {
                        sliderFrame = sliderFrame.map { $0.union(frame) } ?? frame
                    } else if className.contains("TitlebarView"), frame.height >= 10 {
                        titlebarTopY = min(titlebarTopY ?? frame.minY, frame.minY)
                    }
                }
            }
            transportQueue.append(contentsOf: view.subviews)
        }
        var combinedFrame: CGRect?
        if let bottomRowFrame {
            combinedFrame = auxiliaryFrame.map { bottomRowFrame.union($0) } ?? bottomRowFrame
        } else if let timelineFrame {
            combinedFrame = auxiliaryFrame.map { timelineFrame.union($0) } ?? timelineFrame
        } else if let sliderFrame {
            combinedFrame = sliderFrame.insetBy(dx: -11, dy: -15)
        }
        guard var result = combinedFrame else { return nil }
        if let transportFrame {
            let clampedMinX = max(result.minX, transportFrame.minX)
            let clampedMaxX = min(result.maxX, transportFrame.maxX)
            if clampedMaxX > clampedMinX {
                result = CGRect(x: clampedMinX, y: result.minY, width: clampedMaxX - clampedMinX, height: result.height)
            }
        }
        if let titlebarTopY, titlebarTopY < result.minY {
            result = result.union(CGRect(x: result.minX, y: titlebarTopY, width: result.width, height: 1))
        }
        return result
    }
    private static func makeNativeControlsGlassGroup(onOpenDanmakuComposer: @escaping () -> Void)
        -> NativeControlsGlassGroup
    {
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 8
        let containerView = UIVisualEffectView(effect: containerEffect)
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.overrideUserInterfaceStyle = .dark
        containerView.accessibilityIdentifier = "ui.player.nativeControlsGroup"
        let qualityButton = makeNativeQualityButton()
        let qualityGlassView = wrapInNativeMediaGlass(qualityButton)
        let sendDanmakuButton = makeNativeGlassControl(
            image: UIImage(
                named: "DanmakuCompose", in: .main, with: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)),
            accessibilityLabel: "发弹幕", accessibilityIdentifier: "ui.player.nativeSendDanmakuButton")
        sendDanmakuButton.addAction(UIAction { _ in onOpenDanmakuComposer() }, for: .primaryActionTriggered)
        let sendDanmakuGlassView = wrapInNativeMediaGlass(sendDanmakuButton)
        let optionsButton = makeNativeGlassControl(
            systemImage: "gear", accessibilityLabel: "播放设置与清晰度",
            accessibilityIdentifier: "ui.player.nativeOptionsButton")
        optionsButton.showsMenuAsPrimaryAction = true
        let optionsGlassView = wrapInNativeMediaGlass(optionsButton)
        let stackView = UIStackView(arrangedSubviews: [qualityGlassView, sendDanmakuGlassView, optionsGlassView])
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8
        containerView.contentView.addSubview(stackView)
        stackView.pinEdges(to: containerView.contentView)
        let qualityHeightConstraint = qualityGlassView.heightAnchor.constraint(equalToConstant: 38)
        let sendDanmakuWidthConstraint = sendDanmakuGlassView.widthAnchor.constraint(equalToConstant: 38)
        let sendDanmakuHeightConstraint = sendDanmakuGlassView.heightAnchor.constraint(equalToConstant: 38)
        let optionsWidthConstraint = optionsGlassView.widthAnchor.constraint(equalToConstant: 38)
        let optionsHeightConstraint = optionsGlassView.heightAnchor.constraint(equalToConstant: 38)
        NSLayoutConstraint.activate([
            qualityHeightConstraint, qualityGlassView.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            qualityGlassView.widthAnchor.constraint(lessThanOrEqualToConstant: 108), sendDanmakuWidthConstraint,
            sendDanmakuHeightConstraint, optionsWidthConstraint, optionsHeightConstraint,
        ])
        return NativeControlsGlassGroup(
            containerView: containerView, containerEffect: containerEffect, stackView: stackView,
            qualityButton: qualityButton, sendDanmakuButton: sendDanmakuButton,
            sendDanmakuGlassView: sendDanmakuGlassView, optionsButton: optionsButton,
            qualityHeightConstraint: qualityHeightConstraint, sendDanmakuWidthConstraint: sendDanmakuWidthConstraint,
            sendDanmakuHeightConstraint: sendDanmakuHeightConstraint, optionsWidthConstraint: optionsWidthConstraint,
            optionsHeightConstraint: optionsHeightConstraint)
    }
    private final class AdaptiveNativeMediaGlassView: UIVisualEffectView {
        private var observers: [NSObjectProtocol] = []
        init() {
            super.init(effect: nil)
            translatesAutoresizingMaskIntoConstraints = false
            overrideUserInterfaceStyle = .dark
            cornerConfiguration = .capsule()
            clipsToBounds = true
            applyAdaptiveAppearance()
            let center = NotificationCenter.default
            for name in [
                UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
            ] {
                observers.append(
                    center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        Task { @MainActor in self?.applyAdaptiveAppearance() }
                    })
            }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        deinit {
            let center = NotificationCenter.default
            observers.forEach { center.removeObserver($0) }
        }
        private func applyAdaptiveAppearance() {
            if UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled {
                effect = nil
                backgroundColor = UIColor.black.withAlphaComponent(0.78)
                layer.borderWidth = 0.75
                layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
            } else {
                backgroundColor = .clear
                layer.borderWidth = 0
                layer.borderColor = nil
                let glassEffect = UIGlassEffect(style: .clear)
                glassEffect.isInteractive = true
                glassEffect.tintColor = UIColor.black.withAlphaComponent(0.20)
                effect = glassEffect
            }
        }
    }
    private static func wrapInNativeMediaGlass(_ child: UIView) -> UIVisualEffectView {
        let glassView = AdaptiveNativeMediaGlassView()
        glassView.contentView.addSubview(child)
        child.pinEdges(to: glassView.contentView)
        return glassView
    }
    private static func makeNativeQualityButton() -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        button.configuration = makeNativeQualityButtonConfiguration(
            title: "清晰度", foregroundColor: UIColor.white.withAlphaComponent(0.55), isFullScreen: false)
        button.showsMenuAsPrimaryAction = true
        button.isEnabled = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.accessibilityIdentifier = "ui.player.nativeQualityButton"
        button.accessibilityLabel = "清晰度"
        return button
    }
    private static func makeNativeQualityButtonConfiguration(
        title: String, foregroundColor: UIColor, isFullScreen: Bool
    ) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = foregroundColor
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: isFullScreen ? 14 : 12, bottom: 0, trailing: isFullScreen ? 14 : 12)
        config.titleLineBreakMode = .byTruncatingTail
        var titleAttributes = AttributeContainer()
        titleAttributes.font = UIFont.monospacedDigitSystemFont(ofSize: isFullScreen ? 14 : 13, weight: .semibold)
        config.attributedTitle = AttributedString(title, attributes: titleAttributes)
        return config
    }
    private static func makeNativeGlassControl(
        systemImage: String, accessibilityLabel: String, accessibilityIdentifier: String
    ) -> UIButton {
        makeNativeGlassControl(
            image: UIImage(
                systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)),
            accessibilityLabel: accessibilityLabel, accessibilityIdentifier: accessibilityIdentifier)
    }
    private static func makeNativeGlassControl(
        image: UIImage?, accessibilityLabel: String, accessibilityIdentifier: String
    ) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.overrideUserInterfaceStyle = .dark
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.image = image
        button.configuration = config
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = accessibilityIdentifier
        return button
    }
    private static func updateNativeQualityButton(
        _ button: UIButton, qualityStore: VideoDetailQualityControlRenderStore, detailViewModel: VideoDetailViewModel,
        isFullScreen: Bool
    ) {
        let rawTitle =
            qualityStore.isSwitchingPlayQuality
            ? qualityStore.qualityAccessoryButtonTitle : qualityStore.qualityInlineButtonTitle
        let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmedTitle.isEmpty ? "清晰度" : trimmedTitle
        let foregroundColor: UIColor =
            !qualityStore.hasQualityMenu
            ? UIColor.white.withAlphaComponent(0.55)
            : (qualityStore.isSwitchingPlayQuality ? UIColor.white.withAlphaComponent(0.82) : .white)
        button.configuration = makeNativeQualityButtonConfiguration(
            title: displayTitle, foregroundColor: foregroundColor, isFullScreen: isFullScreen)
        let actions = makeQualityMenuActions(
            qualityStore: qualityStore, detailViewModel: detailViewModel, identifierPrefix: "native.quality.button")
        button.menu = actions.isEmpty ? nil : UIMenu(title: "清晰度", children: actions)
        button.isEnabled = !actions.isEmpty
        button.accessibilityLabel = "清晰度，\(displayTitle)"
        button.accessibilityValue = qualityStore.qualityAccessoryButtonTitle
    }
    private struct NativeControlsGlassGroup {
        let containerView: UIVisualEffectView
        let containerEffect: UIGlassContainerEffect
        let stackView: UIStackView
        let qualityButton, sendDanmakuButton: UIButton
        let sendDanmakuGlassView: UIVisualEffectView
        let optionsButton: UIButton
        let qualityHeightConstraint, sendDanmakuWidthConstraint, sendDanmakuHeightConstraint: NSLayoutConstraint
        let optionsWidthConstraint, optionsHeightConstraint: NSLayoutConstraint
        var isFullScreen = false
        mutating func applyMetrics(isFullScreen: Bool) {
            self.isFullScreen = isFullScreen
            let platterHeight: CGFloat = isFullScreen ? 44 : 38
            let spacing: CGFloat = isFullScreen ? 10 : 8
            let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: isFullScreen ? 17 : 15, weight: .medium)
            containerEffect.spacing = spacing
            stackView.spacing = spacing
            qualityHeightConstraint.constant = platterHeight
            sendDanmakuWidthConstraint.constant = platterHeight
            sendDanmakuHeightConstraint.constant = platterHeight
            optionsWidthConstraint.constant = platterHeight
            optionsHeightConstraint.constant = platterHeight
            var dmConfig = sendDanmakuButton.configuration ?? UIButton.Configuration.plain()
            dmConfig.image = UIImage(named: "DanmakuCompose", in: .main, with: symbolConfiguration)
            sendDanmakuButton.configuration = dmConfig
            var optConfig = optionsButton.configuration ?? UIButton.Configuration.plain()
            optConfig.image = UIImage(systemName: "gear", withConfiguration: symbolConfiguration)
            optionsButton.configuration = optConfig
        }
    }
    enum PlayerControlsVisibilitySyncPolicy {
        static let displayLinkFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        static let unattachedControlsSettleFrames = 6
        nonisolated static func shouldKeepDisplayLinkRunning(
            hasControlsHierarchy: Bool, isAnimating: Bool, alphaDelta: CGFloat, settleFramesRemaining: Int
        ) -> Bool {
            if !hasControlsHierarchy { return settleFramesRemaining > 0 }
            return isAnimating || alphaDelta > 0.002 || settleFramesRemaining > 0
        }
    }
    @MainActor private final class NativeControlsVisibilitySynchronizer: NSObject {
        private final class DisplayLinkProxy: NSObject {
            private let onTick: () -> Void
            init(onTick: @escaping () -> Void) { self.onTick = onTick }
            @objc func handleDisplayLink() { MainActor.assumeIsolated { self.onTick() } }
        }
        private struct WeakView { weak var view: UIView? }
        private weak var playerViewController: AVPlayerViewController?
        private weak var targetContainer: UIView?
        private let onLayoutSyncNeeded: () -> Void
        private let onVisibilitySynced: ((CGFloat, Bool) -> Void)?
        private var controlsRoot: WeakView?
        private var animatedControls: [WeakView] = []
        private var observations: [NSKeyValueObservation] = []
        private var displayLink: CADisplayLink?
        private var isInvalidated = false
        private var settleFramesRemaining = 0
        init(
            playerViewController: AVPlayerViewController, targetContainer: UIView,
            onLayoutSyncNeeded: @escaping () -> Void, onVisibilitySynced: ((CGFloat, Bool) -> Void)? = nil
        ) {
            self.playerViewController = playerViewController
            self.targetContainer = targetContainer
            self.onLayoutSyncNeeded = onLayoutSyncNeeded
            self.onVisibilitySynced = onVisibilitySynced
            super.init()
        }
        func start() {
            guard !isInvalidated else { return }
            if let nativeVC = playerViewController as? NativeFullScreenPlayerViewController {
                nativeVC.onPlaybackControlsSuppressionChanged = { [weak self] isSuppressed in
                    guard let self, !self.isInvalidated else { return }
                    if isSuppressed { self.syncNow() } else { self.rebind(force: true) }
                }
            }
            ensureDisplayLink()
            rebind(force: true)
        }
        func rebind(force: Bool = true) {
            guard !isInvalidated else { return }
            let needsRebind =
                force || controlsRoot?.view?.superview == nil || animatedControls.isEmpty
                || animatedControls.contains(where: { $0.view?.superview == nil })
            if needsRebind { attachObservers() }
            let initialSettle = (controlsRoot?.view == nil && animatedControls.isEmpty)
                ? PlayerControlsVisibilitySyncPolicy.unattachedControlsSettleFrames : 3
            wakeDisplayLink(settleFrames: initialSettle)
            syncNow()
        }
        func invalidate() {
            guard !isInvalidated else { return }
            isInvalidated = true
            if let nativeVC = playerViewController as? NativeFullScreenPlayerViewController {
                nativeVC.onPlaybackControlsSuppressionChanged = nil
            }
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            controlsRoot = nil
            animatedControls.removeAll()
            displayLink?.invalidate()
            displayLink = nil
        }
        private func ensureDisplayLink() {
            guard displayLink == nil else { return }
            let proxy = DisplayLinkProxy { [weak self] in self?.handleDisplayLinkTick() }
            let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleDisplayLink))
            link.preferredFrameRateRange = PlayerControlsVisibilitySyncPolicy.displayLinkFrameRateRange
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        private func wakeDisplayLink(settleFrames: Int = 2) {
            guard !isInvalidated else { return }
            settleFramesRemaining = max(settleFramesRemaining, settleFrames)
            ensureDisplayLink()
            displayLink?.isPaused = false
        }
        private func attachObservers() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            controlsRoot = nil
            animatedControls.removeAll()
            guard let playerViewController, let rootView = playerViewController.viewIfLoaded else { return }
            let showsControlsObs = playerViewController.observe(\.showsPlaybackControls, options: [.new]) {
                [weak self] _, _ in Self.dispatchMainSync { self?.rebind(force: true) }
            }
            observations.append(showsControlsObs)
            let overlay = playerViewController.contentOverlayView
            var foundRoot: UIView?
            var foundAnimated: [UIView] = []
            var queue: [UIView] = rootView.subviews.filter { $0 !== overlay }
            while !queue.isEmpty {
                let view = queue.removeFirst()
                if view === overlay { continue }
                let className = NSStringFromClass(type(of: view))
                if foundRoot == nil,
                    className.contains("MobileGlassControls") || className.contains("ChromelessControls")
                {
                    foundRoot = view
                } else if className.contains("DisplayModeControls") || className.contains("TimelineView")
                    || className.contains("AuxiliaryControls") || className.contains("PlaybackControls")
                {
                    foundAnimated.append(view)
                }
                if view.accessibilityIdentifier == "Fullscreen Button" {
                    let fsAlphaObs = view.observe(\.alpha, options: [.new]) { [weak self] _, _ in
                        Self.dispatchMainSync { self?.onLayoutSyncNeeded() }
                    }
                    observations.append(fsAlphaObs)
                }
                queue.append(contentsOf: view.subviews)
            }
            if let foundRoot {
                controlsRoot = WeakView(view: foundRoot)
                let hiddenObs = foundRoot.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                observations.append(hiddenObs)
            }
            for control in foundAnimated {
                animatedControls.append(WeakView(view: control))
                let alphaObs = control.observe(\.alpha, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                let hiddenObs = control.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                    Self.dispatchMainSync { self?.handleVisibilityPropertyChanged() }
                }
                observations.append(alphaObs)
                observations.append(hiddenObs)
            }
        }
        private static func dispatchMainSync(_ work: @escaping @MainActor () -> Void) {
            if Thread.isMainThread { MainActor.assumeIsolated { work() } } else { DispatchQueue.main.async { work() } }
        }
        private func handleVisibilityPropertyChanged() {
            wakeDisplayLink(settleFrames: 3)
            syncNow()
        }
        private func handleDisplayLinkTick() {
            guard !isInvalidated else { return }
            let needsRebind =
                controlsRoot?.view?.superview == nil || animatedControls.isEmpty
                || animatedControls.contains(where: { $0.view?.superview == nil })
            if needsRebind { attachObservers() }
            syncNow()
        }
        func syncNow() {
            guard !isInvalidated, let container = targetContainer else { return }
            let isSuppressedByGesture =
                (playerViewController as? NativeFullScreenPlayerViewController)?
                .isPlaybackControlsSuppressedBySurfaceGesture == true
            if playerViewController?.showsPlaybackControls == false || isSuppressedByGesture {
                if container.alpha != 0 { container.alpha = 0 }
                if container.isUserInteractionEnabled { container.isUserInteractionEnabled = false }
                onVisibilitySynced?(0, false)
                displayLink?.isPaused = true
                return
            }
            let activeAnimated = animatedControls.compactMap(\.view)
            let rootView = controlsRoot?.view
            if rootView == nil && activeAnimated.isEmpty {
                if container.alpha != 1 { container.alpha = 1 }
                if !container.isUserInteractionEnabled { container.isUserInteractionEnabled = true }
                onVisibilitySynced?(1, true)
                if PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                    hasControlsHierarchy: false, isAnimating: false, alphaDelta: 0,
                    settleFramesRemaining: settleFramesRemaining)
                {
                    settleFramesRemaining -= 1
                    displayLink?.isPaused = false
                } else {
                    displayLink?.isPaused = true
                }
                return
            }
            let rootHidden = rootView?.isHidden ?? false
            let inWindowControls = activeAnimated.filter { !$0.isHidden && $0.window != nil }
            let targetVisible = !rootHidden && inWindowControls.contains { $0.alpha > 0.05 }
            let isAnimating = inWindowControls.contains { !($0.layer.animationKeys()?.isEmpty ?? true) }
            let liveAlpha: CGFloat
            if rootHidden {
                liveAlpha = 0
            } else if isAnimating {
                let presentationOpacities = inWindowControls.compactMap { control -> CGFloat? in
                    guard let pres = control.layer.presentation() else { return nil }
                    return CGFloat(pres.opacity)
                }
                liveAlpha = presentationOpacities.max() ?? container.alpha
            } else {
                liveAlpha = targetVisible ? 1 : 0
            }
            let clampedAlpha = max(0, min(1, liveAlpha))
            if abs(container.alpha - clampedAlpha) > 0.001 { container.alpha = clampedAlpha }
            let interactive = targetVisible && !rootHidden
            if container.isUserInteractionEnabled != interactive { container.isUserInteractionEnabled = interactive }
            onVisibilitySynced?(clampedAlpha, interactive)
            if interactive || isAnimating || clampedAlpha > 0.01 { onLayoutSyncNeeded() }
            let targetOpacity: CGFloat = targetVisible ? 1 : 0
            if PlayerControlsVisibilitySyncPolicy.shouldKeepDisplayLinkRunning(
                hasControlsHierarchy: true, isAnimating: isAnimating,
                alphaDelta: abs(clampedAlpha - targetOpacity), settleFramesRemaining: settleFramesRemaining)
            {
                if settleFramesRemaining > 0 { settleFramesRemaining -= 1 }
                displayLink?.isPaused = false
            } else {
                displayLink?.isPaused = true
            }
        }
    }
    private static func makeQualityMenuActions(
        qualityStore: VideoDetailQualityControlRenderStore, detailViewModel: VideoDetailViewModel,
        identifierPrefix: String
    ) -> [UIAction] {
        qualityStore.qualityMenuItems.map { item in
            UIAction(
                title: item.title, image: UIImage(systemName: item.systemImage),
                identifier: UIAction.Identifier("\(identifierPrefix).\(item.variant.quality)"),
                attributes: item.isDisabled ? [.disabled] : [], state: item.systemImage == "checkmark" ? .on : .off
            ) { [weak detailViewModel] _ in detailViewModel?.selectPlayVariant(item.variant) }
        }
    }
    private static func makeNativeOptionsMenu(
        detailViewModel: VideoDetailViewModel, onToggleDanmaku: @escaping () -> Void,
        onShowDanmakuSettings: @escaping () -> Void, onShowMoreControls: @escaping (@escaping () -> Void) -> Void
    ) -> UIMenu {
        var items: [UIMenuElement] = []
        let qualityStore = detailViewModel.playbackRenderStore.qualityControlStore
        let qualityActions = makeQualityMenuActions(
            qualityStore: qualityStore, detailViewModel: detailViewModel, identifierPrefix: "native.quality")
        if !qualityActions.isEmpty {
            items.append(UIMenu(title: "清晰度", image: UIImage(systemName: "sparkles.tv"), children: qualityActions))
        }
        let subtitleStore = detailViewModel.subtitleRenderStore
        if !subtitleStore.tracks.isEmpty {
            let subtitleActions = subtitleStore.makeSubtitleMenuActions { [weak detailViewModel] lan in
                Task { @MainActor in await detailViewModel?.selectSubtitleTrack(lan: lan) }
            }
            items.append(UIMenu(title: "字幕", image: UIImage(systemName: "captions.bubble"), children: subtitleActions))
        }
        let isDanmakuEnabled = detailViewModel.danmakuRenderStore.isDanmakuEnabled
        items.append(
            UIMenu(
                title: "弹幕", image: UIImage(systemName: isDanmakuEnabled ? "captions.bubble.fill" : "captions.bubble"),
                children: [
                    UIAction(
                        title: isDanmakuEnabled ? "关闭弹幕" : "开启弹幕",
                        image: UIImage(systemName: isDanmakuEnabled ? "eye.slash" : "eye")
                    ) { _ in onToggleDanmaku() },
                    UIAction(title: "弹幕设置", image: UIImage(systemName: "slider.horizontal.3")) { _ in
                        onShowDanmakuSettings()
                    },
                ]))
        items.append(UIAction(title: "更多播放设置", image: UIImage(systemName: "gear")) { _ in onShowMoreControls {} })
        return UIMenu(title: "", children: items)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        let didReconcileFullscreenFrame = reconcileFullscreenBoundsIfNeeded()
        updatePausedHeaderClipLayout()
        super.layoutSubviews()
        if didReconcileFullscreenFrame, canMutateBoundPlayer { surfaceHostView.refreshLayoutImmediately() }
        if nativeOptionsContainerView != nil {
            updateNativeOptionsButtonPosition(for: surfaceHostView.nativePlayerViewController)
            nativeControlsVisibilitySynchronizer?.rebind(force: false)
        }
        #if DEBUG
            guard bounds != lastReportedDiagnosticOverlayBounds else { return }
            guard overlayHostingController.view.bounds.size == bounds.size else { return }
            lastReportedDiagnosticOverlayBounds = bounds
            state.playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(.overlayGeometry)
        #endif
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !rotationCoordinator.layoutLandscape, !rotationCoordinator.isPortraitFullscreen,
            !rotationCoordinator.isInPlaceFullscreen
        {
            if pausedCollapsedHeaderRatio >= 0.82 { return nil }
            if pausedHeaderSlideOffset > 0.5 {
                let visibleHeight = max(bounds.height - pausedHeaderSlideOffset, 0)
                if point.y > visibleHeight { return nil }
            }
        }
        return super.hitTest(point, with: event)
    }
    func attachSheetDriver(_ driver: VideoDetailContentSheetDriver?) {
        guard sheetDriver !== driver else { return }
        sheetDriver?.unregisterHeaderObserver(self)
        sheetDriver = driver
        if let driver {
            driver.registerHeaderObserver(self)
        } else if pausedHeaderSlideOffset != 0 || pausedCollapsedHeaderRatio != 0 {
            pausedHeaderSlideOffset = 0
            pausedCollapsedHeaderRatio = 0
            updatePausedHeaderClipLayout()
        }
    }
    func setPageColorScheme(_ colorScheme: ColorScheme) {
        guard pageColorScheme != colorScheme else { return }
        pageColorScheme = colorScheme
        state.pageColorScheme = colorScheme
        updatePlayerFadeCoverColor()
    }
    private func updatePlayerFadeCoverColor() {
        let style: UIUserInterfaceStyle =
            pageColorScheme.map { $0 == .dark ? .dark : .light } ?? traitCollection.userInterfaceStyle
        playerFadeCoverView.backgroundColor = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: style))
    }
    private func resolvedPausedMetrics(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) -> (
        slide: CGFloat, ratio: CGFloat
    ) {
        guard configuration.isCompactStacked && configuration.isPausedCoverMode else { return (0, 0) }
        return (
            configuration.coverOffset(forOuterOffset: outerOffset),
            configuration.collapsedHeaderRatio(forOuterOffset: outerOffset)
        )
    }
    func applyPausedHeaderState(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        let (nextSlide, nextRatio) = resolvedPausedMetrics(outerOffset: outerOffset, configuration: configuration)
        let expectedHidden = nextRatio >= 0.98
        guard
            abs(pausedHeaderSlideOffset - nextSlide) > 0.01 || abs(pausedCollapsedHeaderRatio - nextRatio) > 0.002
                || (nextSlide == 0 && pausedHeaderSlideOffset != 0)
                || (nextRatio == 0 && pausedCollapsedHeaderRatio != 0)
                || (nextRatio >= 1 && pausedCollapsedHeaderRatio < 1)
                || playerClipContainerView.isHidden != expectedHidden
        else { return }
        pausedHeaderSlideOffset = nextSlide
        pausedCollapsedHeaderRatio = nextRatio
        updatePausedHeaderClipLayout(isAnimatedStep: false)
    }
    func animatePausedHeaderStep(outerOffset: CGFloat, configuration: VideoDetailContentSheetConfiguration) {
        let (nextSlide, nextRatio) = resolvedPausedMetrics(outerOffset: outerOffset, configuration: configuration)
        pausedHeaderSlideOffset = nextSlide
        pausedCollapsedHeaderRatio = nextRatio
        updatePausedHeaderClipLayout(isAnimatedStep: true)
    }
    private func updatePausedHeaderClipLayout(isAnimatedStep: Bool = false) {
        if isContentLoanedToFullscreenStage { return }
        let isFullscreenOrRotating =
            rotationCoordinator.isTransitioning || rotationCoordinator.layoutLandscape
            || rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
        let clampedSlide: CGFloat = isFullscreenOrRotating ? 0 : min(max(pausedHeaderSlideOffset, 0), bounds.height)
        let effectiveHeaderRatio: CGFloat = isFullscreenOrRotating ? 0 : pausedCollapsedHeaderRatio
        let isInteracting = isAnimatedStep || (sheetDriver?.isActivelyTransitioning == true)
        let suppressesCollapsedAccessibility = effectiveHeaderRatio >= 0.85
        if !isInteracting, accessibilityElementsHidden != suppressesCollapsedAccessibility {
            accessibilityElementsHidden = suppressesCollapsedAccessibility
        }
        if !isInteracting, playerClipContainerView.accessibilityElementsHidden != suppressesCollapsedAccessibility {
            playerClipContainerView.accessibilityElementsHidden = suppressesCollapsedAccessibility
        }
        let rawFade = min(max((effectiveHeaderRatio - 0.68) / 0.30, 0), 1)
        let fadeAlpha = rawFade * rawFade * (3 - 2 * rawFade)
        let hidesFullyObscuredPlayer = !isAnimatedStep && effectiveHeaderRatio >= 0.98
        if playerClipContainerView.isHidden != hidesFullyObscuredPlayer {
            playerClipContainerView.isHidden = hidesFullyObscuredPlayer
        }
        let shouldShowFadeCover = fadeAlpha > 0.002 || (isInteracting && !playerFadeCoverView.isHidden)
        if playerFadeCoverView.isHidden != !shouldShowFadeCover { playerFadeCoverView.isHidden = !shouldShowFadeCover }
        if abs(playerFadeCoverView.alpha - fadeAlpha) > 0.002 || (fadeAlpha == 0 && playerFadeCoverView.alpha != 0)
            || (fadeAlpha >= 1 && playerFadeCoverView.alpha != 1)
        {
            playerFadeCoverView.alpha = fadeAlpha
        }
        if playerClipContainerView.frame != bounds { playerClipContainerView.frame = bounds }
        if !isContentLoanedToFullscreenStage {
            if playerContentContainerView.bounds != bounds { playerContentContainerView.bounds = bounds }
            if playerFadeCoverView.bounds != bounds { playerFadeCoverView.bounds = bounds }
            let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
            if playerContentContainerView.center != targetCenter { playerContentContainerView.center = targetCenter }
            if playerFadeCoverView.center != targetCenter { playerFadeCoverView.center = targetCenter }
            let targetTy: CGFloat = (clampedSlide <= 0.5 ? 0 : -clampedSlide) + portraitFeedPagingOffset
            layoutPortraitFeedNeighbor()
            let targetTransform: CGAffineTransform =
                targetTy == 0 ? .identity : CGAffineTransform(translationX: 0, y: targetTy)
            if abs(playerContentContainerView.transform.ty - targetTy) > 0.01
                || playerContentContainerView.transform.a != 1 || playerContentContainerView.transform.d != 1
            {
                playerContentContainerView.transform = targetTransform
            }
            if abs(playerFadeCoverView.transform.ty - targetTy) > 0.01
                || playerFadeCoverView.transform.a != 1 || playerFadeCoverView.transform.d != 1
            {
                playerFadeCoverView.transform = targetTransform
            }
            applyPortraitFeedVideoLift()
        }
    }
    func loanContentContainerForFullscreenStage() -> UIView? {
        guard !isTornDown, !isTransferredToSystemMiniPlayer else { return nil }
        isContentLoanedToFullscreenStage = true
        if !state.isFullscreenStageLoaned { state.isFullscreenStageLoaned = true }
        portraitFeedPagingViews?.clearStandbyPreview()
        restoreNeighborToClipContainerIfNeeded()
        detailViewModel?.clearPortraitFeedStandby()
        resetPortraitFeedPagingOverlayAlpha(animated: false)
        detailViewModel?.portraitFeedTopToolbarModel.update(
            isPortraitFeedActive: false, isSwipeFeedMode: false, showsHomePageSwitcher: false, isVisible: false,
            interactionCounts: nil)
        playerContentContainerView.layer.removeAllAnimations()
        playerContentContainerView.transform = .identity
        resetPortraitFeedVideoLift()
        playerContentContainerView.isHidden = false
        playerContentContainerView.alpha = 1
        syncNativeDanmakuLayoutContext()
        return playerContentContainerView
    }
    func reclaimContentContainerFromFullscreenStage() {
        guard isContentLoanedToFullscreenStage else { return }
        isContentLoanedToFullscreenStage = false
        if state.isFullscreenStageLoaned { state.isFullscreenStageLoaned = false }
        UIView.performWithoutAnimation {
            playerContentContainerView.layer.removeAllAnimations()
            playerContentContainerView.transform = .identity
            playerContentContainerView.isHidden = false
            playerContentContainerView.alpha = 1
            playerClipContainerView.isHidden = false
            if playerContentContainerView.superview !== playerClipContainerView {
                playerClipContainerView.insertSubview(playerContentContainerView, belowSubview: playerFadeCoverView)
            }
            playerContentContainerView.bounds = bounds
            playerContentContainerView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            playerContentContainerView.setNeedsLayout()
            playerContentContainerView.layoutIfNeeded()
        }
        syncNativeDanmakuLayoutContext()
        setNeedsLayout()
        layoutIfNeeded()
    }
    private func applyEffectiveOverlayAlpha() {
        overlayHostingController.view.alpha = PortraitFeedPagingOverlayFadePolicy.effectiveOverlayAlpha(
            isTransitionChromeHidden: isTransitionChromeHidden,
            pagingOverlayAlpha: portraitFeedPagingOverlayAlpha)
    }
    private func resetPortraitFeedPagingOverlayAlpha(animated: Bool = false) {
        portraitFeedPagingOverlayFadeGeneration &+= 1
        portraitFeedPagingInitialOverlayAlpha = 1
        let updates = {
            self.portraitFeedPagingOverlayAlpha = 1
            self.applyEffectiveOverlayAlpha()
        }
        if animated {
            let reducesMotion = UIAccessibility.isReduceMotionEnabled
            UIView.animate(
                withDuration: PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: reducesMotion),
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
                animations: updates)
        } else {
            UIView.performWithoutAnimation {
                self.overlayHostingController.view.layer.removeAnimation(forKey: "opacity")
                updates()
            }
        }
    }
    private func schedulePortraitFeedPagingOverlayReveal() {
        portraitFeedPagingOverlayFadeGeneration &+= 1
        let generation = portraitFeedPagingOverlayFadeGeneration
        UIView.performWithoutAnimation {
            self.portraitFeedPagingOverlayAlpha = 0
            self.applyEffectiveOverlayAlpha()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isTornDown, !self.isPortraitFeedPagingInteractive,
                !self.isContentLoanedToFullscreenStage, self.portraitFeedPagingOverlayFadeGeneration == generation
            else { return }
            let reducesMotion = UIAccessibility.isReduceMotionEnabled
            UIView.animate(
                withDuration: PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: reducesMotion),
                delay: reducesMotion ? 0 : PortraitFeedPagingOverlayFadePolicy.commitFadeInDelay,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                self.portraitFeedPagingOverlayAlpha = 1
                self.applyEffectiveOverlayAlpha()
            }
        }
    }
    func setTransitionChromeHidden(_ hidden: Bool, animated: Bool, duration: TimeInterval = 0.14) {
        guard !isTornDown else { return }
        let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
        isTransitionChromeHidden = hidden
        overlayHostingController.view.isUserInteractionEnabled = !hidden && usesCustomOverlay
        surfaceHostView.isUserInteractionEnabled = !hidden && !usesCustomOverlay
        let updates = {
            self.applyEffectiveOverlayAlpha()
        }
        if animated && duration > 0 {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: updates
            )
        } else {
            UIView.performWithoutAnimation(updates)
        }
    }
    @discardableResult private func reconcileFullscreenBoundsIfNeeded() -> Bool {
        guard !isContentLoanedToFullscreenStage else { return false }
        guard !rotationCoordinator.isTransitioning else { return false }
        guard
            rotationCoordinator.isLandscape || rotationCoordinator.isPortraitFullscreen
                || rotationCoordinator.isInPlaceFullscreen
        else { return false }
        guard let window else { return false }
        let windowSize = window.bounds.size
        guard windowSize.width > 1, windowSize.height > 1 else { return false }
        let currentSize = bounds.size
        let isSwapped =
            abs(currentSize.width - windowSize.height) <= 1 && abs(currentSize.height - windowSize.width) <= 1
            && currentSize != windowSize
        let expectsFullWindow =
            rotationCoordinator.isPortraitFullscreen || rotationCoordinator.isInPlaceFullscreen
            || (rotationCoordinator.isLandscape && windowSize.width > windowSize.height)
        guard isSwapped || expectsFullWindow, let superview else { return false }
        let target = superview.convert(window.bounds, from: window)
        let hasFrameMismatch =
            abs(frame.minX - target.minX) > 0.5 || abs(frame.minY - target.minY) > 0.5
            || abs(frame.width - target.width) > 0.5 || abs(frame.height - target.height) > 0.5
        let hasPendingLayerAnimations = !(layer.animationKeys()?.isEmpty ?? true)
        guard hasFrameMismatch || hasPendingLayerAnimations else { return false }
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            removeLayerAnimationsRecursively()
            frame = target
            CATransaction.commit()
        }
        return true
    }
    func attach(to parent: UIViewController) {
        guard canMutateBoundPlayer, overlayHostingController.parent == nil else { return }
        overlayOriginalParent = parent
        parent.addChild(overlayHostingController)
        overlayHostingController.didMove(toParent: parent)
    }
    func prepareForMiniPlayerExitIfDismantled() {
        guard !isTornDown, let detailViewModel, !detailViewModel.isAwaitingRelatedVideoReturnPlayback else { return }
        let isRemovedFromStack = detailViewModel.isRouteRemovedFromNavigationStack?() ?? true
        guard isRemovedFromStack else { return }
        detailViewModel.markExitingVideoDetailRoute()
        let preferredWindow = window
        let frameInWindow = bounds.width > 16 ? convert(bounds, to: preferredWindow) : nil
        _ = detailViewModel.handoffToSystemMiniPlayerIfEligible(
            preferredFrameInWindow: frameInWindow, preferredWindow: preferredWindow)
    }
    func tearDown() {
        guard !isTornDown else { return }
        if isContentLoanedToFullscreenStage {
            reclaimContentContainerFromFullscreenStage()
        }
        isTornDown = true
        attachSheetDriver(nil)
        let playerVC = surfaceHostView.nativePlayerViewController
        if overlayHostingController.parent != nil {
            overlayHostingController.willMove(toParent: nil)
            overlayHostingController.removeFromParent()
        }
        if playerVC.presentingViewController != nil { playerVC.dismiss(animated: false) }
        restoreSuppressedNativeFullscreenButtonIfNeeded()
        nativeInlineExitFullscreenButton?.removeFromSuperview()
        nativeInlineExitFullscreenButton = nil
        nativeControlsVisibilitySynchronizer?.invalidate()
        nativeControlsVisibilitySynchronizer = nil
        nativeFullScreenPresentationCancellable = nil
        cancelRotationChromePrewarm()
        cancellables.removeAll()
        playbackTransitionImageView.image = nil
        playbackTransitionImageView.isHidden = true
        playbackTransitionImageView.removeFromSuperview()
        tearDownPortraitFeedPaging()
        surfaceHostView.tearDown()
        surfaceHostView.removeFromSuperview()
        nativeDanmakuController.stop()
        nativeDanmakuController.containerView.removeFromSuperview()
        overlayHostingController.rootView = AnyView(EmptyView())
        overlayHostingController.willMove(toParent: nil)
        overlayHostingController.view.removeFromSuperview()
        overlayHostingController.removeFromParent()
    }
    func requestPlaybackControlsHideForRotation() {
        playbackControlsVisibility.hideForRotation()
        state.requestPlaybackControlsHideForRotation()
    }
    #if DEBUG
        var playbackControlsVisibilityForTesting: PlayerPlaybackControlsVisibilityModel { playbackControlsVisibility }
        func revealPlaybackControlsForTesting() { state.requestPlaybackControlsRevealForTesting() }
    #endif
    func setBareSurfaceTransitionActive(_ active: Bool, retainsChromeTree: Bool = false) {
        guard
            state.isBareSurfaceTransitionActive != active
                || state.retainsChromeDuringBareSurfaceTransition != retainsChromeTree
        else { return }
        cancelRotationChromePrewarm()
        overlayState.setBareSurfaceTransitionActive(active)
        experimentState.setBareSurfaceTransitionActive(active)
        state.setBareSurfaceTransitionActive(active, retainsChromeTree: retainsChromeTree)
        UIView.performWithoutAnimation {
            overlayHostingController.view.isHidden = false
            let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
            overlayHostingController.view.isUserInteractionEnabled = !active && usesCustomOverlay
            surfaceHostView.isUserInteractionEnabled = !active && !usesCustomOverlay
        }
    }
    func refreshLayoutImmediately() {
        guard canMutateBoundPlayer else { return }
        UIView.performWithoutAnimation {
            setNeedsLayout()
            layoutIfNeeded()
            surfaceHostView.refreshLayoutImmediately()
            if !state.isBareSurfaceTransitionActive {
                overlayHostingController.view.setNeedsLayout()
                overlayHostingController.view.layoutIfNeeded()
            }
        }
    }
    func prewarmRotationChrome() {
        let isPortraitFeedActive = detailViewModel?.isPortraitFeedPresentationActive == true
        guard !isRotationChromePrewarming, !state.isBareSurfaceTransitionActive,
            PortraitFeedChromePolicy.shouldPrewarmRotationChrome(isPortraitFeedActive: isPortraitFeedActive)
        else { return }
        isRotationChromePrewarmed = false
        isRotationChromePrewarming = true
        rotationChromePrewarmGeneration &+= 1
        let generation = rotationChromePrewarmGeneration
        let prewarmLandscape = !rotationCoordinator.isLandscape
        UIView.performWithoutAnimation {
            state.setBareSurfaceTransitionActive(true, retainsChromeTree: true)
            rotationCoordinator.beginChromePrewarm(for: prewarmLandscape)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRotationChromePrewarming, self.rotationChromePrewarmGeneration == generation else {
                return
            }
            self.layoutRotationChromePrewarm()
            UIView.performWithoutAnimation { self.rotationCoordinator.endChromePrewarm() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRotationChromePrewarming, self.rotationChromePrewarmGeneration == generation
                else { return }
                self.layoutRotationChromePrewarm()
                UIView.performWithoutAnimation {
                    self.state.setBareSurfaceTransitionActive(false, retainsChromeTree: true)
                }
                self.isRotationChromePrewarming = false
                self.isRotationChromePrewarmed = true
            }
        }
    }
    func cancelRotationChromePrewarm() {
        guard isRotationChromePrewarming else { return }
        rotationChromePrewarmGeneration &+= 1
        isRotationChromePrewarming = false
        UIView.performWithoutAnimation {
            rotationCoordinator.endChromePrewarm()
            state.setBareSurfaceTransitionActive(false, retainsChromeTree: true)
        }
    }
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard canMutateBoundPlayer, state.playerViewModel !== playerViewModel else { return }
        state.playerViewModel = playerViewModel
        if let detailViewModel {
            nativeDanmakuController.bind(store: detailViewModel.danmakuRenderStore, playerViewModel: playerViewModel) {
                [weak detailViewModel] playbackTime, underLoad in
                detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
            }
        }
        syncNativeDanmakuLayoutContext()
        bindNativeFullScreenPresentation(for: playerViewModel)
        playerViewModel.setBackgroundPlaybackEnabled(libraryStore.backgroundPlaybackEnabled)
        surfaceHostView.setPlayerViewModel(playerViewModel)
        surfaceHostView.setPictureInPictureEnabled(
            libraryStore.allowsPictureInPictureController && !playerViewModel.isAudioOnlyPlayback,
            allowsAutomaticInline: libraryStore.pictureInPictureEnabled)
        applyNativePlaybackControlsSettings()
    }
    private func applyNativePlaybackControlsSettings() {
        guard canMutateBoundPlayer else { return }
        let usesNativeSurface = libraryStore.usesNativePlaybackSurface
        let usesSystemControlsUI = libraryStore.usesSystemNativePlaybackControlsUI
        let usesCustomOverlay = libraryStore.usesCustomPlaybackControlsOverlay
        surfaceHostView.setNativePlaybackControlsOptions(
            prefersNativePlaybackSurface: usesNativeSurface, showsPlaybackControls: usesSystemControlsUI,
            showsPlaybackSpeeds: true, enablesNativeSurfaceGestures: usesNativeSurface && !usesCustomOverlay,
            allowsPictureInPicturePlayback: nil)
        let bareTransitionActive = state.isBareSurfaceTransitionActive
        overlayHostingController.view.isUserInteractionEnabled = !bareTransitionActive && usesCustomOverlay
        surfaceHostView.isUserInteractionEnabled = !bareTransitionActive && !usesCustomOverlay
        if usesSystemControlsUI { installNativeSystemControlsAccessoriesIfNeeded() }
        if didInstallNativeSystemControlsAccessories {
            nativeOptionsContainerView?.isHidden = !usesSystemControlsUI
            if !usesSystemControlsUI {
                nativeOptionsContainerView?.isUserInteractionEnabled = false
                syncNativeInlineExitFullscreenButton(controlsAlpha: 0, isInteractive: false)
            }
            let playerVC = surfaceHostView.nativePlayerViewController
            playerVC.viewIfLoaded?.setNeedsLayout()
            playerVC.viewIfLoaded?.layoutIfNeeded()
            updateNativeOptionsButtonPosition(for: playerVC)
            nativeControlsVisibilitySynchronizer?.rebind()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown else { return }
                let vc = self.surfaceHostView.nativePlayerViewController
                vc.viewIfLoaded?.layoutIfNeeded()
                self.updateNativeOptionsButtonPosition(for: vc)
                self.nativeControlsVisibilitySynchronizer?.rebind()
            }
        }
    }
    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        guard canMutateBoundPlayer else { return }
        videoGravity = gravity
        updatePlaybackTransitionContentMode()
        surfaceHostView.setVideoGravity(gravity)
    }
    private func updatePlaybackTransition(snapshot: PlaybackTransitionSnapshot?, opacity: Double) {
        guard !isTornDown else { return }
        UIView.performWithoutAnimation {
            guard let snapshot, opacity > 0 else {
                playbackTransitionImageView.isHidden = true
                playbackTransitionImageView.image = nil
                return
            }
            playbackTransitionImageView.image = snapshot.image
            playbackTransitionIsVideoFrame = snapshot.isVideoFrame
            updatePlaybackTransitionContentMode()
            playbackTransitionImageView.alpha = CGFloat(min(opacity, 1))
            playbackTransitionImageView.isHidden = false
        }
    }
    private func updatePlaybackTransitionContentMode() {
        if !playbackTransitionIsVideoFrame || videoGravity == .resizeAspect {
            playbackTransitionImageView.contentMode = .scaleAspectFit
        } else if videoGravity == .resizeAspectFill {
            playbackTransitionImageView.contentMode = .scaleAspectFill
        } else {
            playbackTransitionImageView.contentMode = .scaleToFill
        }
    }
    func setDanmakuCanvasSize(_ size: CGSize?) {
        guard state.danmakuCanvasSize != size else { return }
        state.danmakuCanvasSize = size
        syncNativeDanmakuLayoutContext()
        #if DEBUG
            state.playerViewModel.onVideoDetailPlaybackDiagnosticLayoutEvent?(.danmakuCanvasConfigured)
        #endif
    }
    func setVideoAspectRatio(_ aspectRatio: CGFloat) {
        guard aspectRatio > 0.1, abs(state.videoAspectRatio - aspectRatio) > 0.001 else { return }
        state.videoAspectRatio = aspectRatio
        syncNativeDanmakuLayoutContext()
        if portraitFeedPagingViews != nil, !isContentLoanedToFullscreenStage {
            applyPortraitFeedVideoLift()
        }
    }
    private func bindNativeDanmakuLayoutContext(detailViewModel _: VideoDetailViewModel) {
        rotationCoordinator.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncNativeDanmakuLayoutContext()
            }
        }.store(in: &cancellables)
        state.$videoAspectRatio.removeDuplicates().sink { [weak self] aspectRatio in
            self?.syncNativeDanmakuLayoutContext(videoAspectRatioOverride: aspectRatio)
            if self?.portraitFeedPagingViews != nil { self?.setNeedsLayout() }
        }.store(in: &cancellables)
        state.$danmakuCanvasSize.removeDuplicates().sink { [weak self] canvasSize in
            self?.syncNativeDanmakuLayoutContext(danmakuCanvasSizeOverride: .some(canvasSize))
        }.store(in: &cancellables)
        state.$isFullscreenStageLoaned.removeDuplicates().sink { [weak self] _ in
            self?.syncNativeDanmakuLayoutContext()
        }.store(in: &cancellables)
        overlayState.$snapshot
            .map { $0.playbackContentMode == .audioOnly }
            .removeDuplicates()
            .sink { [weak self] isAudioOnly in
                self?.syncNativeDanmakuLayoutContext(isAudioOnlyOverride: isAudioOnly)
            }.store(in: &cancellables)
        syncNativeDanmakuLayoutContext()
    }
    private func syncNativeDanmakuLayoutContext(
        videoAspectRatioOverride: CGFloat? = nil,
        danmakuCanvasSizeOverride: CGSize?? = nil,
        isAudioOnlyOverride: Bool? = nil
    ) {
        let isAudioOnly = isAudioOnlyOverride ?? (overlayState.snapshot.playbackContentMode == .audioOnly)
        let resolved = VideoDetailNativeDanmakuLayoutPolicy.resolve(
            VideoDetailNativeDanmakuLayoutContextInput(
                prewarmLandscape: rotationCoordinator.prewarmLandscape,
                isLandscape: rotationCoordinator.isLandscape,
                layoutLandscape: rotationCoordinator.layoutLandscape,
                isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
                isInPlaceFullscreen: rotationCoordinator.isInPlaceFullscreen,
                isFullscreenStageLoaned: isContentLoanedToFullscreenStage || state.isFullscreenStageLoaned,
                isNativeFullScreenPresented: state.playerViewModel.isNativeFullScreenPresented,
                storedLogicalCanvasSize: danmakuCanvasSizeOverride ?? state.danmakuCanvasSize))
        nativeDanmakuController.updateLayoutContext(
            usesLandscapePlaybackChrome: resolved.usesLandscapePlaybackChrome,
            isPortraitFullscreen: rotationCoordinator.isPortraitFullscreen,
            isFullscreenActive: resolved.isFullscreenActive,
            logicalCanvasSize: resolved.logicalCanvasSize,
            videoAspectRatio: videoAspectRatioOverride ?? state.videoAspectRatio,
            isLayoutTransitioning: rotationCoordinator.isSystemRotationTransitioning,
            isAudioOnlyPlayback: isAudioOnly)
    }
    func setCollapsedChromeActive(_ active: Bool) {
        guard state.isCollapsedChromeActive != active else { return }
        state.isCollapsedChromeActive = active
    }
    private func layoutRotationChromePrewarm() {
        overlayHostingController.view.setNeedsLayout()
        overlayHostingController.view.layoutIfNeeded()
    }
}

extension VideoDetailShellSurfaceHost: PlayerSurfaceHosting {
    var surfaceView: UIView { self }
    func setLandscape(_: Bool) {}
    func setPortraitFullscreen(_: Bool) {}
}

private struct VideoDetailShellOverlaySnapshot: Equatable {
    var historyVideo: VideoItem
    var recordsPlaybackHistory = true
    var historyCID: Int?
    var historyDuration: TimeInterval?
    var isDanmakuEnabled = true
    var isSwitchingPlayQuality = false
    var playbackContentMode: PlayerPlaybackContentMode = .video
    var isSwitchingVideoListenMode = false
    init(
        detail: VideoItem, recordsPlaybackHistory: Bool, selectedCID: Int?, isDanmakuEnabled: Bool,
        isSwitchingPlayQuality: Bool, playbackContentMode: PlayerPlaybackContentMode, isSwitchingVideoListenMode: Bool
    ) {
        self.historyVideo = detail
        self.recordsPlaybackHistory = recordsPlaybackHistory
        self.historyCID = recordsPlaybackHistory ? (selectedCID ?? detail.cid) : nil
        self.historyDuration = detail.duration.map(TimeInterval.init)
        self.isDanmakuEnabled = isDanmakuEnabled
        self.isSwitchingPlayQuality = isSwitchingPlayQuality
        self.playbackContentMode = playbackContentMode
        self.isSwitchingVideoListenMode = isSwitchingVideoListenMode
    }
}

@MainActor private final class VideoDetailShellOverlayState: ObservableObject {
    @Published private(set) var snapshot: VideoDetailShellOverlaySnapshot
    private var isBareSurfaceTransitionActive = false
    private var pendingSnapshot: VideoDetailShellOverlaySnapshot?
    private weak var experimentState: VideoDetailPerformanceExperimentState?
    private var cancellables = Set<AnyCancellable>()
    init(detailViewModel: VideoDetailViewModel, experimentState: VideoDetailPerformanceExperimentState) {
        self.experimentState = experimentState
        self.snapshot = VideoDetailShellOverlaySnapshot(
            detail: detailViewModel.detail,
            recordsPlaybackHistory: detailViewModel.playbackOptions.recordsPlaybackHistory,
            selectedCID: detailViewModel.selectedCID, isDanmakuEnabled: detailViewModel.isDanmakuEnabled,
            isSwitchingPlayQuality: detailViewModel.isSwitchingPlayQuality,
            playbackContentMode: detailViewModel.playbackContentMode,
            isSwitchingVideoListenMode: detailViewModel.isSwitchingVideoListenMode)
        let playbackSnapshotPublisher = Publishers.CombineLatest4(
            detailViewModel.$detail, detailViewModel.$selectedCID, detailViewModel.$isDanmakuEnabled,
            detailViewModel.$isSwitchingPlayQuality)
        let listenModePublisher = detailViewModel.$playbackContentMode.combineLatest(
            detailViewModel.$isSwitchingVideoListenMode)
        Publishers.CombineLatest(playbackSnapshotPublisher, listenModePublisher).map { playback, listenMode in
            let (detail, selectedCID, isDanmakuEnabled, isSwitchingPlayQuality) = playback
            let (playbackContentMode, isSwitchingVideoListenMode) = listenMode
            return VideoDetailShellOverlaySnapshot(
                detail: detail, recordsPlaybackHistory: detailViewModel.playbackOptions.recordsPlaybackHistory,
                selectedCID: selectedCID, isDanmakuEnabled: isDanmakuEnabled,
                isSwitchingPlayQuality: isSwitchingPlayQuality, playbackContentMode: playbackContentMode,
                isSwitchingVideoListenMode: isSwitchingVideoListenMode)
        }.removeDuplicates().sink { [weak self] snapshot in self?.receive(snapshot) }.store(in: &cancellables)
    }
    func setBareSurfaceTransitionActive(_ active: Bool) {
        guard isBareSurfaceTransitionActive != active else { return }
        isBareSurfaceTransitionActive = active
        if !active { flushPendingSnapshot() }
    }
    private func receive(_ nextSnapshot: VideoDetailShellOverlaySnapshot) {
        guard nextSnapshot != snapshot else { return }
        if isBareSurfaceTransitionActive {
            pendingSnapshot = nextSnapshot
            experimentState?.recordOverlayDeferred()
            return
        }
        snapshot = nextSnapshot
        experimentState?.recordOverlayPublish()
    }
    private func flushPendingSnapshot() {
        guard let pendingSnapshot else { return }
        self.pendingSnapshot = nil
        guard pendingSnapshot != snapshot else { return }
        snapshot = pendingSnapshot
        experimentState?.recordOverlayFlush()
    }
}

private struct SurfaceOnlyPlayerOverlayRoot: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    let detailViewModel: VideoDetailViewModel
    @ObservedObject var state: VideoDetailShellSurfaceHost.State
    @ObservedObject var playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    @ObservedObject var overlayState: VideoDetailShellOverlayState
    let experimentState: VideoDetailPerformanceExperimentState
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    let onOpenDanmakuComposer: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    @StateObject private var surfaceState: PlayerSurfaceStateModel
    @StateObject private var rotationTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var seekTransitionSnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var appBackgroundRecoverySnapshotModel = PlayerRotationTransitionSnapshotModel()
    @StateObject private var speedBoostModel = PlayerSpeedBoostModel()
    @StateObject private var seekPreviewBox = PlayerSeekPreviewModelBox()
    @StateObject private var playbackProgressCoordinator = PlayerPlaybackProgressCoordinator()
    private var seekPreviewModel: PlayerSeekPreviewModel { seekPreviewBox.model }
    @StateObject private var progressReporter = PlayerPlaybackProgressReporter()
    @State private var lastPreparedScrubProgress = -1.0
    @State private var isMoreControlsPresented = false
    @State private var portraitMoreControlsRequestID: UUID?
    @State private var isMoreControlsButtonPressed = false
    @State private var isVideoListenQueuePresented = false
    @State private var isQualitySelectionPresented = false
    @State private var isPortraitCastPresented = false
    @State private var isPortraitCommentsPresented = false
    @State private var pendingPortraitCastAfterFullscreenExit = false
    @State private var pendingPortraitCastTask: Task<Void, Never>?
    @State private var hasSelectableSubtitleTracks = false
    @StateObject private var screenLockModel = PlayerFullscreenScreenLockModel()
    @State private var isScreenLocked = false
    @State private var isUserProgressScrubbing = false
    @State private var portraitFeedDuoBarAxis: DuoBarAxisPreference
    @State private var portraitFeedVerticalRailTrailingInset: CGFloat = 0
    private var viewModel: PlayerStateViewModel { state.playerViewModel }
    private var overlaySnapshot: VideoDetailShellOverlaySnapshot { overlayState.snapshot }
    private var isBareSurfaceTransitionActive: Bool { state.isBareSurfaceTransitionActive }
    private var retainsChromeDuringBareSurfaceTransition: Bool { state.retainsChromeDuringBareSurfaceTransition }
    private var isCollapsedChromeActive: Bool { state.isCollapsedChromeActive }
    private var videoAspectRatio: CGFloat { state.videoAspectRatio }
    private var danmakuCanvasSize: CGSize? { state.danmakuCanvasSize }
    private var isLandscape: Bool { rotationCoordinator.chromeLandscape }
    private var isPortraitFullscreen: Bool { rotationCoordinator.isPortraitFullscreen }
    /// The home portrait player (Issue #78): fullscreen while the phone is upright, with paging gestures.
    private var isPortraitFeedChromeActive: Bool {
        isPortraitFullscreen && !isLandscape && !isAudioOnlyPlayback && detailViewModel.isPortraitFeedPresentationActive
    }
    /// Unified minimal portrait layout (top `⌄`/`⚙️`, native `.bottomBar`, no inline playback button row, regular
    /// progress bar, and Option-A centered 「全屏观看」 pill for landscape sources). Applies to swipe-feed, home
    /// automatic portrait videos, home portrait mode, and detail portrait mode; vertical swiping stays gated by
    /// `allowsVerticalPaging`.
    private var isPortraitSwipeFeedActive: Bool {
        PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
            isPortraitFeedActive: isPortraitFeedChromeActive,
            allowsVerticalPaging: detailViewModel.portraitFeed?.allowsVerticalPaging == true)
    }
    private func isPortraitFeedVerticalRailActive(for containerSize: CGSize = .zero) -> Bool {
        guard isPortraitSwipeFeedActive,
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return false }
        let resolvedSize = (containerSize.width > 1 && containerSize.height > 1) ? containerSize : window.bounds.size
        let idiom = window.traitCollection.userInterfaceIdiom
        let disablesVertical = AdaptiveLayoutPolicy.disablesDuoVerticalBar(
            for: window, containerSize: resolvedSize,
            userInterfaceIdiom: idiom,
            barAxis: portraitFeedDuoBarAxis)
        guard !disablesVertical else { return false }
        if AdaptiveLayoutPolicy.isDuoDisplay(containerSize: resolvedSize, userInterfaceIdiom: idiom) {
            return AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: resolvedSize,
                userInterfaceIdiom: idiom)
        }
        return AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window)
    }
    private func portraitFeedControlsTrailingInset(for containerSize: CGSize = .zero) -> CGFloat {
        PortraitFeedChromePolicy.swipeFeedTrailingClearance(
            usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: containerSize),
            detectedTrailingSafeInset: portraitFeedVerticalRailTrailingInset)
    }
    private struct PortraitFeedTopToolbarSyncState: Equatable {
        let isActive: Bool
        let isSwipeFeedMode: Bool
        let showsHomePageSwitcher: Bool
        let isVisible: Bool
        let interactionCounts: PortraitFeedInteractionCounts?
    }
    private var portraitFeedTopToolbarSyncState: PortraitFeedTopToolbarSyncState {
        let isActive = isPortraitFeedChromeActive
            && !isBareSurfaceTransitionActive
            && !state.isFullscreenStageLoaned
            && !rotationCoordinator.isSystemRotationTransitioning
        let allowsVerticalPaging = detailViewModel.portraitFeed?.allowsVerticalPaging == true
        let isSwipeFeedMode = PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
            isPortraitFeedActive: isActive,
            allowsVerticalPaging: allowsVerticalPaging)
        let showsHomePageSwitcher = PortraitFeedChromePolicy.showsHomePageSwitcher(
            isPortraitFeedActive: isActive,
            allowsVerticalPaging: allowsVerticalPaging)
        let isVisible = isActive
            && !isScreenLocked
            && keepsChromeMounted
            && !isCollapsedChromeActive
            && playbackControlsVisibility.acceptsHitTesting
            && !isUserProgressScrubbing
        let showsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: runtimeSettings.isBound
                ? runtimeSettings.showsActionCounts : libraryStore.showsVideoDetailActionCounts,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        let counts = isSwipeFeedMode
            ? PortraitFeedInteractionCounts(enabled: showsCounts, stat: overlaySnapshot.historyVideo.stat) : nil
        return PortraitFeedTopToolbarSyncState(
            isActive: isActive, isSwipeFeedMode: isSwipeFeedMode, showsHomePageSwitcher: showsHomePageSwitcher,
            isVisible: isVisible, interactionCounts: counts)
    }
    private func bindPortraitFeedToolbarActions(to model: PortraitFeedTopToolbarModel) {
        let fallbackVideo = detailViewModel.detail
        model.onCollapse = onExitFullscreen
        model.onPrepareOpenDetailRoute = { [weak detailViewModel] in
            guard let detailViewModel else { return (fallbackVideo, nil) }
            let currentVideo = detailViewModel.detail
            let resume = detailViewModel.currentPlaybackResumeTime()
            detailViewModel.markRelatedVideoNavigation()
            return (currentVideo, resume > 0.25 ? resume : nil)
        }
        model.onPrepareExitToRootPage = { [weak detailViewModel] in
            detailViewModel?.markExitingVideoDetailRoute()
            detailViewModel?.stopPlaybackForNavigation()
        }
        model.onPreparePushOverlayRoute = { [weak detailViewModel] in
            detailViewModel?.markRelatedVideoNavigation()
        }
        model.onCast = presentCast
        model.onShowMoreControls = presentMoreControls
        model.onBack = { [weak detailViewModel] in
            if let navigateBack = detailViewModel?.portraitFeedDetailActions?.navigateBack {
                navigateBack()
            } else {
                onExitFullscreen()
            }
        }
        model.onLike = { [weak detailViewModel] in detailViewModel?.togglePortraitFeedLike() }
        model.onComment = { [weak detailViewModel] in detailViewModel?.showPortraitFeedComments() }
        model.onCoin = { [weak playbackControlsVisibility, weak detailViewModel] in
            playbackControlsVisibility?.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
            detailViewModel?.portraitFeedDetailActions?.showCoinPicker()
        }
        model.onFavorite = { [weak playbackControlsVisibility, weak detailViewModel] in
            playbackControlsVisibility?.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
            detailViewModel?.portraitFeedDetailActions?.showFavoriteFolders()
        }
        model.onOpenDanmakuComposer = onOpenDanmakuComposer
    }
    private func syncPortraitFeedTopToolbar(_ state: PortraitFeedTopToolbarSyncState) {
        let model = detailViewModel.portraitFeedTopToolbarModel
        bindPortraitFeedToolbarActions(to: model)
        model.update(
            isPortraitFeedActive: state.isActive, isSwipeFeedMode: state.isSwipeFeedMode,
            showsHomePageSwitcher: state.showsHomePageSwitcher, isVisible: state.isVisible,
            interactionCounts: state.interactionCounts)
    }
    private var controlsVisibilityMode: PlayerPlaybackControlsVisibilityModel.Mode {
        guard isPortraitFeedChromeActive, keepsChromeMounted, !isBareSurfaceTransitionActive,
            !state.isFullscreenStageLoaned, !rotationCoordinator.isSystemRotationTransitioning, !isCollapsedChromeActive
        else { return .automatic }
        // Portrait playback keeps controls visible by default and toggles show/hide on single tap.
        return .pinned
    }
    /// Landscape sources get a rotate button and a top-leading collapse chevron instead of the collapse button.
    private var portraitFeedShowsRotateControl: Bool {
        isPortraitFeedChromeActive && videoAspectRatio > PortraitFeedChromePolicy.landscapeAspectRatioThreshold
    }
    private var portraitFeedGestures: PlayerSurfacePortraitFeedGestures? {
        guard isPortraitFeedChromeActive, let session = detailViewModel.portraitFeed, session.allowsVerticalPaging
        else { return nil }
        return PlayerSurfacePortraitFeedGestures(
            onPagingBegan: { session.beginPagingGesture() },
            onPagingChanged: { session.updatePagingGesture(translationY: $0) },
            onPagingEnded: { session.endPagingGesture(translationY: $0, velocityY: $1, cancelled: $2) },
            onAccessibilityPage: { session.page($0) })
    }
    /// Bottom toolbar for the single-video portrait player: leading back button plus a shared glass capsule for like,
    /// comments, coin and favorite. Swipe-feed mode mounts these actions directly in iOS's native `.bottomBar`.
    private var portraitFeedBottomToolbarAccessory: AnyView? {
        guard isPortraitFeedChromeActive, !isPortraitSwipeFeedActive, !isScreenLocked else { return nil }
        let detailViewModel = detailViewModel
        let actions = detailViewModel.portraitFeedDetailActions
        let showsCounts = VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
            settingEnabled: runtimeSettings.isBound
                ? runtimeSettings.showsActionCounts : libraryStore.showsVideoDetailActionCounts,
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        return AnyView(
            PortraitFeedBottomToolbar(
                store: detailViewModel.interactionRenderStore,
                counts: PortraitFeedInteractionCounts(enabled: showsCounts, stat: overlaySnapshot.historyVideo.stat),
                onBack: {
                    if let navigateBack = actions?.navigateBack {
                        navigateBack()
                    } else {
                        onExitFullscreen()
                    }
                },
                onLike: { detailViewModel.togglePortraitFeedLike() },
                onComment: { detailViewModel.showPortraitFeedComments() },
                onCoin: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    actions?.showCoinPicker()
                },
                onFavorite: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    actions?.showFavoriteFolders()
                }))
    }
    /// The detail player's 竖屏 button, next to fullscreen: shown only when returning from portrait fullscreen
    /// (`detailViewModel.portraitFeed != nil`) or when Home mode is `.classic` on a portrait video.
    private var portraitFeedEntry: PlayerPortraitFeedEntry? {
        guard !isPortraitFullscreen, !isLandscape, !isAudioOnlyPlayback,
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: libraryStore.homeVideoPlaybackMode,
                hasExistingPortraitSession: detailViewModel.portraitFeed != nil
                    || detailViewModel.returnsToPortraitSwipeFeedOnPop,
                videoAspectRatio: videoAspectRatio),
            detailViewModel.canEnterPortraitFeedPresentation,
            let enter = detailViewModel.portraitFeedDetailActions?.enterPortraitFeed,
            (detailViewModel.portraitFeed?.allowsVerticalPaging == true
                || detailViewModel.returnsToPortraitSwipeFeedOnPop)
                ? HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow)
                : HomePortraitPlaybackPolicy.isEligibleEnvironment(
                    window: UIApplication.shared.playbackDetailForegroundKeyWindow)
        else { return nil }
        return PlayerPortraitFeedEntry(action: enter)
    }
    /// Upright fullscreen covers the status bar, so the speed and buffering indicators at the top move below the
    /// camera housing (Dynamic Island or notch) instead of sitting under it.
    private func surfaceOverlayChromeState(
        _ chromeState: BiliPlayerSurfaceChromeState, context: BiliPlayerViewRenderContext,
        renderState: BiliPlayerViewRenderState
    ) -> BiliPlayerSurfaceChromeState {
        guard isPortraitFullscreen, !isLandscape,
            let safeTop = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.top, safeTop > 0
        else { return chromeState }
        return surfaceChromeState(
            context: context, renderState: renderState,
            contentInsets: EdgeInsets(top: safeTop, leading: 0, bottom: 0, trailing: 0))
    }
    private var portraitFeedUploaderAccessory: AnyView? {
        guard isPortraitFeedChromeActive else { return nil }
        let detailViewModel = detailViewModel
        return AnyView(
            PortraitFeedUploaderRow(
                store: detailViewModel.descriptionRenderStore, interactionStore: detailViewModel.interactionRenderStore,
                onFollow: {
                    playbackControlsVisibility.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
                    detailViewModel.followFromPortraitFeed()
                },
                onOpenSpace: { owner in detailViewModel.portraitFeedDetailActions?.openUploaderSpace(owner) },
                pagingGestures: portraitFeedGestures,
                maximumExpandedTitleHeight: PortraitFeedTitleExpansion.maximumExpandedHeight(
                    containerHeight: UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.height ?? 0),
                onTitleExpansionChanged: { isExpanded in
                    playbackControlsVisibility.setReadingHold(isExpanded, showsPlaybackControls: true)
                }))
    }
    private var portraitFeedFullscreenToggleOverride: PlayerFullscreenToggleOverride? {
        guard portraitFeedShowsRotateControl else { return nil }
        let onRequestFullscreen = onRequestFullscreen
        return PlayerFullscreenToggleOverride(
            systemName: PortraitFeedChromePolicy.rotateSymbolName, accessibilityLabel: "横屏全屏播放",
            accessibilityIdentifier: "ui.player.portraitFeed.rotate", action: onRequestFullscreen)
    }
    init(
        detailViewModel: VideoDetailViewModel, state: VideoDetailShellSurfaceHost.State,
        playbackControlsVisibility: PlayerPlaybackControlsVisibilityModel,
        rotationCoordinator: PlaybackRotationCoordinator, overlayState: VideoDetailShellOverlayState,
        experimentState: VideoDetailPerformanceExperimentState, runtimeSettings: VideoDetailRuntimeSettingsStore,
        dependencies: AppDependencies, onShowMoreControls: @escaping (@escaping () -> Void) -> Void,
        onDismissMoreControls: @escaping () -> Void, onToggleDanmaku: @escaping () -> Void,
        onShowDanmakuSettings: @escaping () -> Void, onOpenDanmakuComposer: @escaping () -> Void = {},
        onRequestFullscreen: @escaping () -> Void, onExitFullscreen: @escaping () -> Void
    ) {
        self.detailViewModel = detailViewModel
        self.state = state
        self.playbackControlsVisibility = playbackControlsVisibility
        self.rotationCoordinator = rotationCoordinator
        self.overlayState = overlayState
        self.experimentState = experimentState
        self.runtimeSettings = runtimeSettings
        self.dependencies = dependencies
        self.libraryStore = dependencies.libraryStore
        self.onShowMoreControls = onShowMoreControls
        self.onDismissMoreControls = onDismissMoreControls
        self.onToggleDanmaku = onToggleDanmaku
        self.onShowDanmakuSettings = onShowDanmakuSettings
        self.onOpenDanmakuComposer = onOpenDanmakuComposer
        self.onRequestFullscreen = onRequestFullscreen
        self.onExitFullscreen = onExitFullscreen
        _surfaceState = StateObject(wrappedValue: PlayerSurfaceStateModel(viewModel: state.playerViewModel))
        _portraitFeedDuoBarAxis = State(initialValue: dependencies.libraryStore.duoBarAxis)
    }
    var body: some View {
        let context = runtimeContext
        let renderContext = context.renderContext
        let renderState = BiliPlayerViewRenderState(
            context: renderContext, verticalSizeClass: verticalSizeClass, horizontalSizeClass: horizontalSizeClass)
        let visibilityActions = renderState.visibilityActions
        let speedActions = renderState.speedBoostActions
        let nativeActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: viewModel, configuration: renderContext.configuration, visibilityActions: visibilityActions,
            seekPreviewModel: renderContext.seekPreviewModel, seekPreviewAPI: renderContext.seekPreviewAPI,
            seekPreviewContext: renderContext.seekPreviewContext, holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 },
            isFullscreenActiveOverride: isPortraitFullscreen ? true : nil
        ).actions
        let shouldKeepChromeMounted = keepsChromeMounted && !isCollapsedChromeActive
        GeometryReader { proxy in
            let videoInsets = visibleVideoInsets(in: proxy.size)
            let dynamicMetrics = isPortraitFeedChromeActive
                ? PlayerNativeControlMetrics.portrait
                : PlayerNativeControlMetrics.adaptive(
                    for: proxy.size, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
                    isFullscreen: fullscreenMode != nil || renderContext.configuration.isFullscreenActive,
                    isLandscapeFullscreen: fullscreenMode?.isLandscape == true, isLive: false)
            let chromeState = surfaceChromeState(
                context: renderContext, renderState: renderState,
                contentInsets: EdgeInsets(
                    top: 0, leading: 0, bottom: 0, trailing: portraitFeedControlsTrailingInset(for: proxy.size)),
                containerSize: proxy.size)
            ZStack {
                if isAudioOnlyPlayback {
                    VideoListenArtworkLayer(
                        video: overlaySnapshot.historyVideo,
                        isLandscape: isLandscape,
                        sleepTimerOption: detailViewModel.videoListenSleepTimerOption,
                        sleepTimerDeadline: detailViewModel.videoListenSleepTimerDeadline
                    )
                    .allowsHitTesting(false)
                    .zIndex(0.5)
                }
                if shouldKeepChromeMounted {
                    Group {
                        BiliPlayerSurfaceGestureLayerHost(
                            content: Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity),
                            visibilityActions: visibilityActions, speedBoostActions: speedActions, viewModel: viewModel,
                            allowsDoubleTapPlaybackToggle: true, seekPreviewModel: renderContext.seekPreviewModel,
                            seekPreviewAPI: renderContext.seekPreviewAPI,
                            seekPreviewContext: renderContext.seekPreviewContext,
                            holdCurrentFrameForSeek: holdCurrentFrameForSeek,
                            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
                            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 },
                            isFullscreenActive: isPortraitFullscreen
                                ? true : renderContext.configuration.isFullscreenActive,
                            isScreenLocked: isScreenLocked,
                            onLockedSingleTap: { screenLockModel.toggleUnlockButtonVisibility() },
                            onRequestFullscreen: renderContext.configuration.onRequestFullscreen,
                            onExitFullscreen: renderContext.configuration.onExitFullscreen,
                            portraitFeedGestures: portraitFeedGestures
                        ).zIndex(1)
                        BiliPlayerSurfaceOverlayLayer(
                            state: surfaceOverlayChromeState(
                                chromeState, context: renderContext, renderState: renderState),
                            speedBoostModel: renderContext.speedBoostModel,
                            seekPreviewModel: renderContext.seekPreviewModel, onUnlockSpeedBoost: speedActions.unlock
                        ).zIndex(2)
                        if isPortraitFeedChromeActive, !isScreenLocked {
                            let safeInsets = fullscreenSafeAreaInsets()
                            PortraitFeedLegibilityScrim(
                                topSafeInset: safeInsets.top, bottomSafeInset: safeInsets.bottom
                            )
                            .opacity(renderState.showsActivePlaybackControls ? playbackControlsVisibility.opacity : 0)
                            .zIndex(2.5)
                        }
                        BiliPlayerControlsOverlayLayer(
                            state: chromeState,
                            playbackControls: AnyView(
                                BiliPlayerNativeControlsHost(
                                    context: renderContext, renderState: renderState, actions: nativeActions,
                                    progressStyle: resolvedProgressStyle,
                                    isFullscreenActiveOverride: isPortraitFullscreen ? true : nil,
                                    usesEnvironmentControlMetrics: true)), usesFullscreenSafeArea: isPortraitFullscreen,
                            usesEdgeToEdgeBottomProgress: usesUnifiedBottomProgressBar,
                            scrubState: renderContext.seekPreviewModel.scrubState,
                            allowsProgressOnlyOverlay: renderContext.configuration.showsPlaybackControls
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics)
                            .environment(\.playerFullscreenToggleOverride, portraitFeedFullscreenToggleOverride)
                            .environment(\.playerPortraitFeedEntry, portraitFeedEntry)
                            .environment(\.playerControlsTopAccessory, portraitFeedUploaderAccessory)
                            .environment(\.playerControlsBottomAccessory, portraitFeedBottomToolbarAccessory)
                            .environment(
                                \.playerHidesFullscreenToggle,
                                isPortraitFeedChromeActive && !portraitFeedShowsRotateControl)
                            .environment(\.playerHidesControlButtonRow, isPortraitSwipeFeedActive)
                            .environment(
                                \.playerProgressCompactTrack,
                                isPortraitFeedChromeActive && !isPortraitSwipeFeedActive)
                            .zIndex(3)
                        if isPortraitSwipeFeedActive, portraitFeedShowsRotateControl, !isScreenLocked,
                            !isUserProgressScrubbing, renderState.showsActivePlaybackControls
                        {
                            let safeBottom = fullscreenSafeAreaInsets().bottom
                            let bottomBarReserve = PortraitFeedChromePolicy.swipeFeedBottomClearance(
                                usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: proxy.size))
                            let bottomReserve = safeBottom + bottomBarReserve + 150
                            if let buttonTop = PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                                containerSize: proxy.size, aspectRatio: videoAspectRatio,
                                bottomOverlayReserve: bottomReserve)
                            {
                                PortraitFeedLandscapeFullscreenButton(action: onRequestFullscreen)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    .padding(.top, max(0, buttonTop - 5))
                                    .opacity(playbackControlsVisibility.opacity)
                                    .allowsHitTesting(playbackControlsVisibility.acceptsHitTesting)
                                    .zIndex(3.5)
                            }
                        }
                        if isPortraitSwipeFeedActive, !isScreenLocked, !isCollapsedChromeActive,
                            !isBareSurfaceTransitionActive, !showsCenterPlaybackControl,
                            surfaceState.hasPresentedPlayback, !surfaceState.isPlaying, !surfaceState.isBuffering,
                            !surfaceState.isUserSeeking, surfaceState.errorMessage == nil
                        {
                            let lift = PortraitFeedChromePolicy.videoLift(
                                containerSize: proxy.size, aspectRatio: videoAspectRatio)
                            PortraitFeedPausedCenterPlayButton {
                                playbackControlsVisibility.markInteraction(
                                    keepsVisible: false, showsPlaybackControls: keepsChromeMounted,
                                    isLayoutTransitioning: isBareSurfaceTransitionActive)
                                viewModel.play()
                            }
                            .offset(y: -lift)
                            .zIndex(4)
                        }
                        // The portrait player has no screen lock (per review); landscape fullscreen keeps it.
                        PlayerFullscreenScreenLockOverlay(
                            isFullscreenActive: isFullscreenOverlayActive && !isAudioOnlyPlayback
                                && !isPortraitFeedChromeActive,
                            isLocked: isScreenLocked,
                            isUnlockButtonVisible: screenLockModel.isUnlockButtonVisible,
                            showsPlaybackControls: renderState.showsActivePlaybackControls,
                            playbackControlsOpacity: playbackControlsVisibility.opacity,
                            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
                            onToggleLock: toggleFullscreenScreenLock
                        ).environment(\.playerNativeControlMetrics, dynamicMetrics).zIndex(4.5)
                        if isAudioOnlyPlayback { persistentMoreControlsButton(contentInsets: videoInsets) }
                        if runtimeSettings.playerPerformanceOverlayEnabled {
                            performanceOverlay(contentInsets: videoInsets, in: proxy.size).zIndex(8)
                        }
                        let rotationReportMetricsID = overlaySnapshot.historyVideo.bvid
                        if runtimeSettings.videoRotationFrameReportOverlayEnabled, !rotationReportMetricsID.isEmpty {
                            VideoRotationFrameReportFloatingWindow(
                                metricsID: rotationReportMetricsID, contentInsets: videoInsets
                            ).zIndex(8.5)
                        }
                        DanmakuStabilityFloatingHUD(contentInsets: videoInsets, isLandscape: isLandscape).zIndex(8.6)
                        if isLandscape, isMoreControlsPresented {
                            SurfaceOnlyLandscapeMoreControlsOverlay(
                                detailViewModel: detailViewModel, viewModel: viewModel, libraryStore: libraryStore,
                                qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
                                selectPlayVariant: { detailViewModel.selectPlayVariant($0) },
                                onToggleDanmaku: onToggleDanmaku,
                                close: {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                                        isMoreControlsPresented = false
                                    }
                                }
                            ).zIndex(9)
                        }
                    }.opacity(isBareSurfaceTransitionActive ? 0 : 1).allowsHitTesting(!isBareSurfaceTransitionActive)
                }
                if showsCenterPlaybackControl { centerPlaybackControl.zIndex(5) }
                PlayerActiveCastPlaceholderOverlay(
                    isFullscreen: isFullscreenOverlayActive || isBareSurfaceTransitionActive,
                    isAudioOnly: isAudioOnlyPlayback,
                    isCastPagePresented: isPortraitCastPresented,
                    localPlayer: viewModel,
                    onReturnToCastPage: presentCast,
                    onExitCastToLocal: { resumeTime in
                        if let resumeTime, resumeTime > 1 {
                            let duration = viewModel.playbackClock.duration ?? viewModel.displayDuration ?? 0
                            if duration > 0 {
                                let progress = min(max(resumeTime / duration, 0), 1)
                                viewModel.seek(to: progress)
                            }
                        }
                        viewModel.play()
                    }
                ).zIndex(6.5)
                if !isAudioOnlyPlayback {
                    VideoDetailPlayerSurfaceSubtitleLayer(
                        store: detailViewModel.subtitleRenderStore, controlsVisibility: playbackControlsVisibility,
                        clock: viewModel.playbackClock, cid: detailViewModel.selectedCID,
                        isFullscreen: configuration.isFullscreenActive, contentInsets: videoInsets,
                        loadTracks: { await detailViewModel.loadSubtitleTracksForCurrentVideo() }
                    ).allowsHitTesting(false).zIndex(2.55)
                }
            }.playerOfflineNotice(
                isBuffering: chromeState.isBuffering,
                isPresented: shouldKeepChromeMounted && !isBareSurfaceTransitionActive,
                bottomInset: chromeState.contentInsets.bottom)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.clear).background {
            PlaybackDetailPlayerReadinessProbe(
                playerViewModel: viewModel, context: .video(overlaySnapshot.historyVideo))
        }.environmentObject(dependencies).environmentObject(libraryStore).environment(
            \.appThemeTintColor, runtimeSettings.appTintColor
        ).environment(\.commentBodyCollapseLineLimit, runtimeSettings.commentBodyCollapseLineLimit).environment(
            \.commentInlineReplyExpandThreshold, runtimeSettings.commentInlineReplyExpandThreshold
        ).biliPlayerLifecycle(
            isFullscreenActive: configuration.isFullscreenActive, presentation: configuration.presentation,
            isLayoutTransitioning: configuration.isLayoutTransitioning,
            isSecondaryControlsPresented: configuration.isSecondaryControlsPresented,
            isPictureInPictureEnabled: effectivePictureInPictureEnabled, actions: context.lifecycleActions
        ).onAppear {
            if !isAudioOnlyPlayback { detailViewModel.scheduleDanmakuLoadIfNeeded() }
            syncPortraitFeedTopToolbar(portraitFeedTopToolbarSyncState)
        }.onDisappear {
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            resetFullscreenScreenLockIfNeeded(force: true)
            detailViewModel.portraitFeedTopToolbarModel.update(
                isPortraitFeedActive: false, isSwipeFeedMode: false, showsHomePageSwitcher: false, isVisible: false,
                interactionCounts: nil)
        }.onChange(of: controlsVisibilityMode, initial: true) { _, mode in
            playbackControlsVisibility.setMode(mode)
        }.onChange(of: portraitFeedTopToolbarSyncState, initial: true) { _, nextState in
            syncPortraitFeedTopToolbar(nextState)
        }.onReceive(seekPreviewModel.scrubState.$activeSource.map { $0 != nil }.removeDuplicates()) { isScrubbing in
            if isUserProgressScrubbing != isScrubbing { isUserProgressScrubbing = isScrubbing }
        }.onChange(of: isPortraitFeedChromeActive) { _, isActive in
            // A lock set in landscape fullscreen must not carry into the portrait player, which has no unlock.
            if isActive { resetFullscreenScreenLockIfNeeded(force: true) }
        }.onReceive(viewModel.$isFullscreenScreenLocked.removeDuplicates()) { locked in
            if isScreenLocked != locked { isScreenLocked = locked }
            if !locked { screenLockModel.reset() }
        }.onReceive(detailViewModel.portraitComments.$subject.map { $0 != nil }.removeDuplicates()) { isShowing in
            if isPortraitCommentsPresented != isShowing { isPortraitCommentsPresented = isShowing }
        }.onReceive(detailViewModel.$isShowingQualitySelection.removeDuplicates()) { isShowing in
            guard isQualitySelectionPresented != isShowing else { return }
            isQualitySelectionPresented = isShowing
        }.onReceive(detailViewModel.$isShowingCastSelection.removeDuplicates()) { isShowing in
            guard isPortraitCastPresented != isShowing else { return }
            isPortraitCastPresented = isShowing
        }.onReceive(libraryStore.$duoBarAxis.removeDuplicates()) { axis in
            if portraitFeedDuoBarAxis != axis { portraitFeedDuoBarAxis = axis }
        }.onReceive(detailViewModel.portraitFeedTopToolbarModel.$verticalRailTrailingInset.removeDuplicates()) { inset in
            if abs(portraitFeedVerticalRailTrailingInset - inset) > 0.5 {
                portraitFeedVerticalRailTrailingInset = inset
            }
        }.onChange(of: rotationCoordinator.isSystemRotationTransitioning) { _, isTransitioning in
            if isTransitioning {
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
            } else {
                presentPendingPortraitCastIfReady()
            }
        }.onChange(of: ObjectIdentifier(viewModel)) { _, _ in
            context.lifecycleActions.onPlayerChanged()
            experimentState.recordPlayerRebind()
        }.onChange(of: isLandscape) { _, isLandscape in
            guard !isBareSurfaceTransitionActive, rotationCoordinator.prewarmLandscape == nil else { return }
            setQualitySelectionPresented(false)
            playbackControlsVisibility.hideForRotation()
            if isLandscape {
                portraitMoreControlsRequestID = nil
                onDismissMoreControls()
                isVideoListenQueuePresented = false
                detailViewModel.isShowingSubtitleSelection = false
                setCastSelectionPresented(false)
            } else {
                isMoreControlsPresented = false
                resetFullscreenScreenLockIfNeeded()
                presentPendingPortraitCastIfReady()
            }
        }.onChange(of: isPortraitFullscreen) { _, isPortraitFS in
            guard !isBareSurfaceTransitionActive else { return }
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            if isPortraitFS, controlsVisibilityMode == .pinned {
                playbackControlsVisibility.setMode(.pinned)
            } else {
                playbackControlsVisibility.hideForRotation()
            }
            resetFullscreenScreenLockIfNeeded()
            presentPendingPortraitCastIfReady()
        }.onChange(of: overlaySnapshot.playbackContentMode) { _, mode in
            if mode != .audioOnly { isVideoListenQueuePresented = false }
            guard mode == .audioOnly else { return }
            resetFullscreenScreenLockIfNeeded(force: true)
            isMoreControlsPresented = false
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            portraitMoreControlsRequestID = nil
            onDismissMoreControls()
            if isLandscape { onExitFullscreen() }
        }.onChange(of: isBareSurfaceTransitionActive) { _, isActive in
            if !isActive {
                presentPendingPortraitCastIfReady()
                return
            }
            guard rotationCoordinator.prewarmLandscape == nil else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isMoreControlsPresented = false
                isVideoListenQueuePresented = false
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
                isMoreControlsButtonPressed = false
                portraitMoreControlsRequestID = nil
            }
            onDismissMoreControls()
            playbackControlsVisibility.cancelAutoHide()
        }.onChange(of: state.playbackControlsHideRequestGeneration) { _, _ in
            isMoreControlsPresented = false
            isVideoListenQueuePresented = false
            portraitMoreControlsRequestID = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            playbackControlsVisibility.hideForRotation()
        }.onChange(of: state.playbackControlsRevealRequestGeneration) { _, _ in
            playbackControlsVisibility.markInteraction(
                keepsVisible: true, showsPlaybackControls: keepsChromeMounted,
                isLayoutTransitioning: isBareSurfaceTransitionActive)
        }.onChange(of: usesCustomControlsOverlay) { _, usesCustom in
            if usesCustom {
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            } else {
                setQualitySelectionPresented(false)
                setCastSelectionPresented(false)
                playbackControlsVisibility.hide(animated: false)
            }
        }.onChange(of: surfaceState.isUserSeeking) { _, isUserSeeking in
            updateSeekTransitionSnapshot(isUserSeeking: isUserSeeking)
        }.onReceive(surfaceState.$snapshot.dropFirst()) { _ in experimentState.recordPlayerStatePublish() }.onReceive(
            runtimeSettings.$snapshot.dropFirst()
        ) { _ in experimentState.recordSettingsStatePublish() }.onReceive(subtitleControlAvailabilityPublisher) {
            hasTracks in hasSelectableSubtitleTracks = hasTracks
        }.sheet(isPresented: $isVideoListenQueuePresented) {
            let resolvedScheme = AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: libraryStore.appearanceMode,
                appContentColorScheme: state.pageColorScheme ?? appContentColorScheme,
                inheritedColorScheme: inheritedColorScheme
            )
            NavigationStack {
                SurfaceOnlyVideoListenQueuePage(
                    detailViewModel: detailViewModel, closeSheet: { isVideoListenQueuePresented = false }
                ).appNativeSheetRootChrome(title: "播放列表") {
                    isVideoListenQueuePresented = false
                }
            }.videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large]).presentationDragIndicator(.visible)
                .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
        }
    }
    private var fullscreenMode: PlayerFullscreenMode? {
        guard !isAudioOnlyPlayback else { return nil }
        if isLandscape { return .landscape(.landscapeRight) }
        return isPortraitFullscreen ? .portrait : nil
    }
    private var danmakuUsesLandscapePlaybackChrome: Bool {
        if rotationCoordinator.prewarmLandscape != nil {
            return rotationCoordinator.isLandscape || isPortraitFullscreen
        }
        return rotationCoordinator.layoutLandscape || isPortraitFullscreen
    }
    private var isAudioOnlyPlayback: Bool { overlaySnapshot.playbackContentMode == .audioOnly }
    private var usesUnifiedBottomProgressBar: Bool { !isAudioOnlyPlayback }
    private var resolvedProgressStyle: PlayerNativeProgressStyle {
        usesUnifiedBottomProgressBar ? .bottomEdgeHairline : .telegram
    }
    private var effectivePictureInPictureEnabled: Bool {
        runtimeSettings.allowsPictureInPictureController && !isAudioOnlyPlayback
    }
    private var usesCustomControlsOverlay: Bool { runtimeSettings.usesCustomPlaybackControlsOverlay }
    private var keepsChromeMounted: Bool {
        usesCustomControlsOverlay && (!isBareSurfaceTransitionActive || retainsChromeDuringBareSurfaceTransition)
    }
    private var showsCenterPlaybackControl: Bool {
        keepsChromeMounted && !isScreenLocked && !isCollapsedChromeActive && !isBareSurfaceTransitionActive
            && surfaceState.showsExplicitPlaybackStartControl && surfaceState.errorMessage == nil
    }
    private func toggleFullscreenScreenLock() {
        Haptics.light()
        if isScreenLocked {
            isScreenLocked = false
            viewModel.setFullscreenScreenLocked(false)
            screenLockModel.hideUnlockButton(animated: true)
            playbackControlsVisibility.showAndSchedule(
                showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            AccessibilityNotification.Announcement("已解除屏幕锁定").post()
        } else {
            isMoreControlsPresented = false
            pendingPortraitCastAfterFullscreenExit = false
            pendingPortraitCastTask?.cancel()
            pendingPortraitCastTask = nil
            setQualitySelectionPresented(false)
            setCastSelectionPresented(false)
            portraitMoreControlsRequestID = nil
            onDismissMoreControls()
            isScreenLocked = true
            viewModel.setFullscreenScreenLocked(true)
            playbackControlsVisibility.hide(animated: true)
            screenLockModel.showUnlockButtonAndScheduleAutoHide(animated: true)
            AccessibilityNotification.Announcement("已锁定屏幕").post()
        }
    }
    private func resetFullscreenScreenLockIfNeeded(force: Bool = false) {
        guard force || PlayerFullscreenScreenLockPolicy.shouldResetLock(
            isFullscreenActive: isFullscreenOverlayActive, isAudioOnlyPlayback: isAudioOnlyPlayback
        ) else { return }
        if isScreenLocked { isScreenLocked = false }
        if viewModel.isFullscreenScreenLocked { viewModel.setFullscreenScreenLocked(false) }
        screenLockModel.reset()
    }
    private var centerPlaybackControl: some View {
        PlayerNativeGlassIconButton(
            systemName: "play.fill", accessibilityLabel: "播放", accessibilityIdentifier: "ui.player.playback.start",
            metrics: controlMetrics.sized(controlHeight: 56, iconSize: 24)
        ) {
            viewModel.playFromUserInteraction()
            playbackControlsVisibility.showAndSchedule(
                showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
        }.biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
    private var configuration: BiliPlayerViewConfiguration {
        BiliPlayerViewOptions(
            presentation: isLandscape ? .fullScreen : .embedded, showsNavigationChrome: false,
            showsPlaybackControls: keepsChromeMounted && !isScreenLocked, showsStartupLoadingIndicator: false, pausesOnDisappear: false,
            controlsLeadingAccessory: isAudioOnlyPlayback ? nil : AnyView(leadingQualityAndSubtitleControlsAccessory),
            controlsAccessory: isAudioOnlyPlayback
                ? AnyView(videoListenQuickControls) : AnyView(trailingDanmakuAndMoreControlsAccessory),
            isDanmakuEnabled: keepsChromeMounted && overlaySnapshot.isDanmakuEnabled && !isAudioOnlyPlayback,
            onToggleDanmaku: isAudioOnlyPlayback ? nil : onToggleDanmaku,
            onShowDanmakuSettings: isAudioOnlyPlayback ? nil : onShowDanmakuSettings,
            isSecondaryControlsPresented: keepsChromeMounted
                && (isMoreControlsPresented || portraitMoreControlsRequestID != nil || isVideoListenQueuePresented
                    || isQualitySelectionPresented || isPortraitCastPresented || isPortraitCommentsPresented),
            ignoresContainerSafeArea: true, keepsPlayerSurfaceStable: true, fullscreenMode: fullscreenMode,
            isLayoutTransitioning: isBareSurfaceTransitionActive || rotationCoordinator.isSystemRotationTransitioning,
            usesLiveSurfaceDuringLayoutTransition: true,
            disablesSurfaceImplicitLayoutAnimations: true, showsRotationTransitionSnapshot: false,
            onRequestFullscreen: isAudioOnlyPlayback ? nil : onRequestFullscreen,
            onExitFullscreen: isAudioOnlyPlayback ? nil : onExitFullscreen
        ).configuration()
    }
    private var videoListenQuickControls: some View {
        let metrics = controlMetrics
        let isSwitchingToVideo = overlaySnapshot.isSwitchingVideoListenMode
        return HStack(spacing: metrics.controlSpacing) {
            Button {
                guard !isSwitchingToVideo else { return }
                Haptics.light()
                detailViewModel.setVideoListenModeEnabled(false)
            } label: {
                HStack(spacing: 5) {
                    if isSwitchingToVideo {
                        ProgressView().controlSize(.mini).tint(.white).accessibilityHidden(true)
                    } else {
                        Image(systemName: "video.fill")
                            .font(.system(size: max(metrics.iconSize - 1, 12), weight: .semibold))
                    }
                    Text("看画面")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .frame(height: metrics.controlHeight)
            }
            .disabled(isSwitchingToVideo)
            .biliPlayerCompactGlassCapsule(metrics: metrics)
            .accessibilityLabel("切回视频画面")
            .accessibilityIdentifier("ui.player.listen.returnToVideo")
            PlayerNativeGlassIconButton(
                systemName: "list.bullet", accessibilityLabel: "播放列表，\(detailViewModel.videoListenQueueAccessoryTitle)",
                metrics: metrics
            ) { isVideoListenQueuePresented = true }
            Menu {
                ForEach(VideoListenPlaybackOrder.allCases) { order in
                    Button(
                        order.title,
                        systemImage: libraryStore.videoListenPlaybackOrder == order ? "checkmark" : order.systemImage
                    ) { libraryStore.setVideoListenPlaybackOrder(order) }
                }
            } label: {
                Image(systemName: libraryStore.videoListenPlaybackOrder.systemImage).font(
                    .system(size: metrics.iconSize, weight: .semibold)
                ).frame(width: metrics.controlHeight, height: metrics.controlHeight)
            }.biliPlayerCompactGlassCircle(metrics: metrics).accessibilityLabel(
                "播放顺序，\(libraryStore.videoListenPlaybackOrder.title)")
            Menu {
                ForEach(VideoListenSleepTimerOption.allCases) { option in
                    Button(
                        option.title,
                        systemImage: detailViewModel.videoListenSleepTimerOption == option
                            ? "checkmark" : option.systemImage
                    ) { detailViewModel.setVideoListenSleepTimer(option) }
                }
            } label: {
                if let deadline = detailViewModel.videoListenSleepTimerDeadline {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: context.date)).font(
                            .caption2.monospacedDigit().weight(.semibold)
                        ).lineLimit(1).frame(width: max(48, metrics.controlHeight + 20), height: metrics.controlHeight)
                    }
                } else {
                    Image(systemName: detailViewModel.videoListenSleepTimerOption.systemImage).font(
                        .system(size: metrics.iconSize, weight: .semibold)
                    ).frame(width: metrics.controlHeight, height: metrics.controlHeight)
                }
            }.biliPlayerCompactGlassCapsule(metrics: metrics).accessibilityLabel(
                "定时关闭，\(detailViewModel.videoListenSleepTimerAccessoryTitle)")
        }
    }
    private var leadingQualityAndSubtitleControlsAccessory: some View {
        VideoDetailLeadingMediaControlsGroup(
            qualityStore: detailViewModel.playbackRenderStore.qualityControlStore,
            subtitleStore: detailViewModel.subtitleRenderStore,
            hasSelectableSubtitleTracks: hasSelectableSubtitleTracks, isLandscape: isLandscape,
            onQualityPress: {
                guard !isLandscape else { return }
                playbackControlsVisibility.cancelAutoHide()
                setQualitySelectionPresented(true)
            },
            onMenuWillOpen: {
                guard isLandscape else { return }
                playbackControlsVisibility.cancelAutoHide()
            },
            onMenuDidClose: {
                guard isLandscape else { return }
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            }, selectPlayVariant: { detailViewModel.selectPlayVariant($0) },
            onSelectSubtitleTrack: { lan in
                Task { await detailViewModel.selectSubtitleTrack(lan: lan) }
                playbackControlsVisibility.showAndSchedule(
                    showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
            },
            onShowPortraitSubtitleSheet: {
                playbackControlsVisibility.cancelAutoHide()
                detailViewModel.isShowingSubtitleSelection = true
            })
    }
    private func handleMorePressBegan() {
        isMoreControlsButtonPressed = true
        playbackControlsVisibility.cancelAutoHide()
    }
    private func handleMorePressEnded() {
        isMoreControlsButtonPressed = false
        guard portraitMoreControlsRequestID == nil, !isMoreControlsPresented else { return }
        playbackControlsVisibility.scheduleAutoHide(
            showsPlaybackControls: keepsChromeMounted, isLayoutTransitioning: isBareSurfaceTransitionActive)
    }
    private func presentMoreControls() {
        playbackControlsVisibility.cancelAutoHide()
        if isLandscape {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { isMoreControlsPresented = true }
        } else {
            let requestID = UUID()
            portraitMoreControlsRequestID = requestID
            onShowMoreControls {
                guard portraitMoreControlsRequestID == requestID else { return }
                portraitMoreControlsRequestID = nil
            }
        }
    }
    private var trailingDanmakuAndMoreControlsAccessory: some View {
        VideoDetailTrailingDanmakuAndMoreControlsGroup(
            usesFullscreenStatusChrome: usesFullscreenStatusChrome,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onMorePressBegan: handleMorePressBegan, onMorePressEnded: handleMorePressEnded,
            onMoreAction: presentMoreControls)
    }
    private var subtitleControlAvailabilityPublisher: AnyPublisher<Bool, Never> {
        let store = detailViewModel.subtitleRenderStore
        return Publishers.CombineLatest(store.$selectableTracksCID, detailViewModel.$selectedCID).map { values in
            values.0.map { $0 == values.1 } ?? false
        }.removeDuplicates().eraseToAnyPublisher()
    }
    private func setQualitySelectionPresented(_ isPresented: Bool) {
        if isQualitySelectionPresented != isPresented { isQualitySelectionPresented = isPresented }
        if detailViewModel.isShowingQualitySelection != isPresented {
            detailViewModel.isShowingQualitySelection = isPresented
        }
    }
    private func setCastSelectionPresented(_ isPresented: Bool) {
        if isPortraitCastPresented != isPresented { isPortraitCastPresented = isPresented }
        if detailViewModel.isShowingCastSelection != isPresented {
            detailViewModel.isShowingCastSelection = isPresented
        }
    }
    private func presentCast() {
        playbackControlsVisibility.cancelAutoHide()
        if isLandscape || isPortraitFullscreen {
            isMoreControlsPresented = false
            resetFullscreenScreenLockIfNeeded(force: true)
            pendingPortraitCastAfterFullscreenExit = true
            pendingPortraitCastTask?.cancel()
            onExitFullscreen()
            pendingPortraitCastTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                presentPendingPortraitCastIfReady()
            }
        } else {
            setCastSelectionPresented(true)
        }
    }
    private func presentPendingPortraitCastIfReady() {
        guard pendingPortraitCastAfterFullscreenExit,
              !isLandscape,
              !isPortraitFullscreen,
              !isBareSurfaceTransitionActive,
              !rotationCoordinator.isSystemRotationTransitioning
        else { return }
        pendingPortraitCastAfterFullscreenExit = false
        pendingPortraitCastTask?.cancel()
        pendingPortraitCastTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, !isLandscape, !isPortraitFullscreen else { return }
            setCastSelectionPresented(true)
        }
    }
    private var runtimeContext: BiliPlayerViewRuntimeContext {
        BiliPlayerViewRuntimeContextBuilder(
            dependencies: dependencies, libraryStore: libraryStore, viewModel: viewModel, surfaceState: surfaceState,
            playbackControlsVisibility: playbackControlsVisibility,
            rotationTransitionSnapshotModel: rotationTransitionSnapshotModel,
            seekTransitionSnapshotModel: seekTransitionSnapshotModel,
            appBackgroundRecoverySnapshotModel: appBackgroundRecoverySnapshotModel, speedBoostModel: speedBoostModel,
            seekPreviewModel: seekPreviewModel, playbackProgressCoordinator: playbackProgressCoordinator,
            progressReporter: progressReporter,
            historyVideo: overlaySnapshot.recordsPlaybackHistory ? overlaySnapshot.historyVideo : nil,
            historyCID: overlaySnapshot.historyCID, historyDuration: overlaySnapshot.historyDuration,
            configuration: configuration, isPictureInPictureEnabled: effectivePictureInPictureEnabled,
            videoGravity: viewModel.videoAspectMode.videoGravity, holdCurrentFrameForSeek: holdCurrentFrameForSeek,
            prepareUserSeekWarmup: prepareUserSeekWarmupIfNeeded,
            resetPreparedScrubProgress: { lastPreparedScrubProgress = -1 }
        ).context
    }
    private var moreControlsButton: some View {
        SurfaceOnlyUIKitMoreControlsButton(
            metrics: controlMetrics, systemImageName: "gear", onPressBegan: handleMorePressBegan,
            onPressEnded: handleMorePressEnded, action: presentMoreControls
        ).frame(width: controlMetrics.controlHeight, height: controlMetrics.controlHeight).accessibilityLabel("更多播放设置")
            .biliPlayerClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(metrics: controlMetrics)
    }
    private func persistentMoreControlsButton(contentInsets: EdgeInsets) -> some View {
        GeometryReader { _ in
            let safeAreaInsets = fullscreenSafeAreaInsets()
            let topInset = max(safeAreaInsets.top, contentInsets.top)
            let trailingInset = max(safeAreaInsets.right, contentInsets.trailing)
            VStack {
                HStack {
                    Spacer()
                    moreControlsButton.padding(.top, topControlsPadding + topInset).padding(
                        .trailing, horizontalControlsPadding + trailingInset)
                }
                Spacer()
            }
        }.opacity(isMoreControlsButtonPressed ? 1 : playbackControlsVisibility.opacity).allowsHitTesting(
            isMoreControlsButtonPressed || playbackControlsVisibility.acceptsHitTesting
        ).zIndex(4)
    }
    private func performanceOverlay(contentInsets: EdgeInsets, in size: CGSize) -> some View {
        let safeAreaInsets = fullscreenSafeAreaInsets()
        let statusRowClearance = showsFullscreenStatusControls ? controlMetrics.controlHeight + 8 : 0
        let topInset = max(safeAreaInsets.top + statusRowClearance, contentInsets.top)
        let leadingInset = max(safeAreaInsets.left, contentInsets.leading)
        let trailingInset = max(safeAreaInsets.right, contentInsets.trailing)
        let bottomInset = max(safeAreaInsets.bottom, contentInsets.bottom)
        let availableWidth = max(1, size.width - leadingInset - trailingInset - horizontalControlsPadding * 2)
        let availableHeight = max(1, size.height - topInset - bottomInset - topControlsPadding - 14)
        let panelWidth = min(isLandscape ? 340 : 320, max(260, availableWidth))
        let maximumHeight = min(isLandscape ? 420 : 360, max(180, availableHeight))
        return VStack {
            HStack {
                VideoDetailPerformanceOverlayContainer(
                    store: detailViewModel.networkDiagnosticsRenderStore, experimentState: experimentState,
                    panelWidth: panelWidth, maximumHeight: maximumHeight
                ).padding(.top, topControlsPadding + topInset).padding(
                    .leading, horizontalControlsPadding + leadingInset)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private func visibleVideoInsets(in size: CGSize) -> EdgeInsets {
        guard configuration.isFullscreenActive else { return EdgeInsets() }
        let insets = DanmakuVideoViewport.fullscreenContentInsets(
            in: size, videoAspectRatio: videoAspectRatio, isPortraitFullscreen: isPortraitFullscreen)
        let lift = isPortraitFeedChromeActive
            ? PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: videoAspectRatio) : 0
        return EdgeInsets(
            top: max(0, insets.top - lift), leading: insets.leading, bottom: insets.bottom + lift,
            trailing: insets.trailing)
    }
    private func danmakuExtraInsets(in size: CGSize, videoInsets: EdgeInsets) -> (top: CGFloat, bottom: CGFloat) {
        guard isPortraitFullscreen, size.width > 1, size.height > 1 else { return (0, 0) }
        let canvas = DanmakuVideoViewport.scrollingCanvas(
            in: CGRect(origin: .zero, size: size), aspectRatio: videoAspectRatio)
        let canvasBottomInset = max(0, size.height - canvas.maxY)
        return (top: max(0, videoInsets.top - canvas.minY), bottom: max(0, videoInsets.bottom - canvasBottomInset))
    }
    private var usesFullscreenChromeSpacing: Bool {
        configuration.presentation == .fullScreen || configuration.isFullscreenActive
    }
    private var topControlsPadding: CGFloat { usesFullscreenChromeSpacing ? 14 : 10 }
    private var horizontalControlsPadding: CGFloat { 20 }
    private func fullscreenSafeAreaInsets() -> UIEdgeInsets {
        guard configuration.isFullscreenActive, let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        else { return .zero }
        return window.safeAreaInsets
    }
    private var isFullscreenOverlayActive: Bool { fullscreenMode != nil || isLandscape || isPortraitFullscreen }
    private var controlMetrics: PlayerNativeControlMetrics {
        PlayerNativeControlMetrics.adaptive(
            for: .zero, horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass,
            isFullscreen: isFullscreenOverlayActive, isLandscapeFullscreen: fullscreenMode?.isLandscape == true,
            isLive: false)
    }
    private var usesFullscreenStatusChrome: Bool { !isAudioOnlyPlayback }
    private var showsFullscreenStatusControls: Bool {
        configuration.isFullscreenActive
            && VideoDetailSurfaceChromePolicy.showsFullscreenStatusControls(
                usesFullscreenChrome: usesFullscreenStatusChrome && fullscreenMode?.isLandscape == true,
                isPortraitFullscreen: isPortraitFullscreen)
    }
    private func surfaceChromeState(
        context: BiliPlayerViewRenderContext, renderState: BiliPlayerViewRenderState, contentInsets: EdgeInsets,
        containerSize: CGSize = .zero
    ) -> BiliPlayerSurfaceChromeState {
        BiliPlayerSurfaceChromeState(
            presentation: context.configuration.presentation, surfaceOverlay: context.configuration.surfaceOverlay,
            rotationSnapshot: nil, seekSnapshot: seekTransitionSnapshotModel.snapshot,
            appBackgroundRecoverySnapshot: appBackgroundRecoverySnapshotModel.snapshot, rotationFallbackCoverURL: nil,
            rotationSnapshotOpacity: 0, seekSnapshotOpacity: seekTransitionSnapshotModel.opacity,
            appBackgroundRecoverySnapshotOpacity: appBackgroundRecoverySnapshotModel.opacity,
            constrainsRotationSnapshotToVideoAspect: false,
            showsPlayerLoadingChrome: renderState.showsPlayerLoadingChrome && !overlaySnapshot.isSwitchingPlayQuality,
            isBuffering: context.surfaceState.isBuffering, isPlaying: context.surfaceState.isPlaying,
            hasPresentedPlayback: context.surfaceState.hasPresentedPlayback,
            showsInlineLoadingProgress: renderState.showsInlineLoadingProgress,
            isUserSeeking: context.surfaceState.isUserSeeking,
            showsActivePlaybackControls: renderState.showsActivePlaybackControls,
            playbackControlsOpacity: playbackControlsVisibility.opacity,
            playbackControlsAllowsHitTesting: playbackControlsVisibility.acceptsHitTesting,
            topLeadingControlsAccessory: isPortraitFeedChromeActive
                ? nil : context.configuration.topLeadingControlsAccessory,
            topCenterControlsAccessory: showsFullscreenStatusControls
                ? AnyView(
                    VideoDetailFullscreenStatusBarView(
                        title: overlaySnapshot.historyVideo.title,
                        onOpenCast: presentCast
                    ))
                : nil,
            topTrailingControlsAccessory: (!isPortraitFeedChromeActive && !showsFullscreenStatusControls
                && !isAudioOnlyPlayback)
                ? AnyView(PlayerCastOverlayButton(action: presentCast)) : nil,
            isFullscreenActive: context.configuration.isFullscreenActive,
            controlsBottomLift: isPortraitSwipeFeedActive
                ? PortraitFeedChromePolicy.swipeFeedBottomClearance(
                    usesVerticalRightRail: isPortraitFeedVerticalRailActive(for: containerSize))
                : context.configuration.controlsBottomLift,
            controlsHorizontalInset: context.configuration.controlsHorizontalInset, contentInsets: contentInsets,
            errorMessage: context.surfaceState.errorMessage,
            recentSponsorBlockSkipNotice: context.surfaceState.recentSponsorBlockSkipNotice,
            onUndoSponsorBlockSkip: { viewModel.undoRecentSponsorBlockSkip() },
            onRetryPlayback: {
                Haptics.light()
                if detailViewModel.selectedPlayVariant == nil {
                    Task { await detailViewModel.retryPlayURL() }
                } else {
                    viewModel.retryPlaybackFromError()
                }
            })
    }
    private func prepareUserSeekWarmupIfNeeded(_ progress: Double, force: Bool = false) {
        let clampedProgress = min(max(progress, 0), 1)
        guard force || abs(clampedProgress - lastPreparedScrubProgress) >= 0.008 else { return }
        lastPreparedScrubProgress = clampedProgress
        configuration.onPrepareForUserSeek?(clampedProgress)
    }
    private func holdCurrentFrameForSeek() {
        guard !viewModel.usesNativePlaybackSurfaceController else {
            seekTransitionSnapshotModel.release(immediate: true)
            return
        }
        seekTransitionSnapshotModel.hold(
            hasPresentedPlayback: surfaceState.hasPresentedPlayback,
            surfaceLayoutGeneration: viewModel.surfaceLayoutGeneration
        ) { viewModel.makePlaybackTransitionSnapshot() }
    }
    private func updateSeekTransitionSnapshot(isUserSeeking: Bool) {
        if isUserSeeking {
            guard viewModel.shouldHoldSeekSnapshotAtInteractionStart, !viewModel.usesNativePlaybackSurfaceController
            else { return }
            holdCurrentFrameForSeek()
        } else if viewModel.usesNativePlaybackSurfaceController {
            seekTransitionSnapshotModel.release(immediate: true) { viewModel.finishUserSeekVisualReveal() }
        } else {
            seekTransitionSnapshotModel.releaseForSeekTransition(
                isReadyForReveal: { viewModel.isSeekRecoverySnapshotReadyForReveal() },
                onReleased: { viewModel.finishUserSeekVisualReveal() })
        }
    }
}

private struct VideoListenArtworkLayer: View {
    let video: VideoItem
    let isLandscape: Bool
    var sleepTimerOption: VideoListenSleepTimerOption = .off
    var sleepTimerDeadline: Date? = nil
    private let artworkAspectRatio: CGFloat = 16.0 / 9.0
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                backgroundArtwork.frame(width: proxy.size.width, height: proxy.size.height).clipped()
                Color.black.opacity(0.66)
                if proxy.size.height < 280 { compactContent(in: proxy.size) } else { regularContent(in: proxy.size) }
            }
        }.clipped().accessibilityElement(children: .ignore).accessibilityLabel(accessibilitySummary)
    }
    private var accessibilitySummary: String {
        if sleepTimerOption == .endOfCurrent {
            return "听视频中，播完当前后暂停，\(video.title)，\(ownerName)"
        }
        if let deadline = sleepTimerDeadline {
            return "听视频中，定时关闭剩余 \(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline))，\(video.title)，\(ownerName)"
        }
        return "听视频中，\(video.title)，\(ownerName)"
    }
    private var backgroundArtwork: some View {
        CachedRemoteImage(
            url: artworkURL, fallbackURL: artworkFallbackURL, targetPixelSize: 240, animatesAppearance: false
        ) { image in
            image.resizable().scaledToFill().scaleEffect(1.12).blur(radius: 24)
        } placeholder: {
            Color.black
        }
    }
    private func compactContent(in size: CGSize) -> some View {
        let horizontalPadding = min(20.0, max(size.width * 0.05, 12.0))
        let spacing = min(14.0, max(size.width * 0.035, 10.0))
        let availableWidth = max(size.width - horizontalPadding * 2 - spacing, 0)
        let artworkSize = fittedArtworkSize(
            maximumWidth: min(148.0, availableWidth * 0.43), maximumHeight: max(size.height - 28, 0))
        return HStack(spacing: spacing) {
            foregroundArtwork.frame(width: artworkSize.width, height: artworkSize.height)
            metadata(alignment: .leading, textAlignment: .leading).frame(
                width: max(availableWidth - artworkSize.width, 0), alignment: .leading
            ).layoutPriority(1)
        }.padding(.horizontal, horizontalPadding).frame(width: size.width, height: size.height).clipped()
    }
    private func regularContent(in size: CGSize) -> some View {
        let artworkSize = fittedArtworkSize(
            maximumWidth: min(isLandscape ? 300 : 220, size.width * 0.52), maximumHeight: max(size.height * 0.55, 0))
        return VStack(spacing: isLandscape ? 14 : 12) {
            foregroundArtwork.frame(width: artworkSize.width, height: artworkSize.height)
            metadata(alignment: .center, textAlignment: .center).frame(maxWidth: min(460, size.width * 0.70))
        }.padding(.horizontal, 28).padding(.vertical, 22).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var foregroundArtwork: some View {
        CachedRemoteImage(
            url: artworkURL, fallbackURL: artworkFallbackURL, targetPixelSize: 960, animatesAppearance: true
        ) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            BiliMediaPlaceholder(style: .video, iconSize: 22)
        }.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.7)
        }.shadow(color: .black.opacity(0.34), radius: 12, x: 0, y: 7)
    }
    private func metadata(alignment: HorizontalAlignment, textAlignment: TextAlignment) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            HStack(spacing: 6) {
                Label("听视频中", systemImage: "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                sleepTimerPassiveBadge
            }
            Text(video.title).font(.headline).foregroundStyle(.white).multilineTextAlignment(textAlignment).lineLimit(2)
            Text(ownerName).font(.subheadline).foregroundStyle(.white.opacity(0.90)).lineLimit(1)
        }
    }
    @ViewBuilder private var sleepTimerPassiveBadge: some View {
        if let deadline = sleepTimerDeadline {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(
                    "\(VideoListenSleepTimerCountdownFormatter.text(deadline: deadline, now: context.date)) 后暂停",
                    systemImage: "moon.zzz.fill"
                )
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.black.opacity(0.36), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6) }
            }
        } else if sleepTimerOption == .endOfCurrent {
            Label("播完当前暂停", systemImage: "moon.zzz.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.96))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Color.black.opacity(0.36), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6) }
        }
    }
    private var ownerName: String {
        let name = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "未知 UP 主" : name
    }
    private var rawArtworkURL: URL? { video.pic.flatMap { URL(string: $0.normalizedBiliURL()) } }
    private var artworkURL: URL? {
        guard let picture = video.pic?.normalizedBiliURL(), !picture.isEmpty else { return nil }
        return URL(string: picture.biliCoverThumbnailURL(width: 960, height: 540)) ?? URL(string: picture)
    }
    private var artworkFallbackURL: URL? { rawArtworkURL != artworkURL ? rawArtworkURL : nil }
    private func fittedArtworkSize(maximumWidth: CGFloat, maximumHeight: CGFloat) -> CGSize {
        guard maximumWidth > 0, maximumHeight > 0 else { return .zero }
        let width = min(maximumWidth, maximumHeight * artworkAspectRatio)
        return CGSize(width: width, height: width / artworkAspectRatio)
    }
}

private struct SurfaceOnlyUIKitSendDanmakuButton: UIViewRepresentable {
    let metrics: PlayerNativeControlMetrics
    let action: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(action: action) }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(primaryAction: context.coordinator.primaryAction)
        button.accessibilityLabel = "发弹幕"
        button.accessibilityIdentifier = "ui.player.danmaku.send"
        button.tintColor = .white
        button.imageView?.contentMode = .center
        button.configuration = Self.configuration(metrics: metrics)
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.action = action
        button.configuration = Self.configuration(metrics: metrics)
    }
    private static func configuration(metrics: PlayerNativeControlMetrics) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            pointSize: metrics.iconSize, weight: .semibold)
        configuration.image = UIImage(named: "DanmakuCompose")
        return configuration
    }
    @MainActor final class Coordinator {
        var action: () -> Void
        lazy var primaryAction = UIAction { [weak self] _ in self?.action() }
        init(action: @escaping () -> Void) { self.action = action }
    }
}

private struct SurfaceOnlyUIKitMoreControlsButton: UIViewRepresentable {
    let metrics: PlayerNativeControlMetrics
    let systemImageName: String
    let onPressBegan: () -> Void
    let onPressEnded: () -> Void
    let action: () -> Void
    func makeCoordinator() -> Coordinator {
        Coordinator(onPressBegan: onPressBegan, onPressEnded: onPressEnded, action: action)
    }
    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(configuration: configuration, primaryAction: context.coordinator.primaryAction)
        configure(button)
        button.addAction(context.coordinator.pressBeganAction, for: .touchDown)
        button.addAction(context.coordinator.pressEndedAction, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        button.accessibilityLabel = "更多播放设置"
        button.accessibilityIdentifier = "ui.player.more"
        return button
    }
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.onPressBegan = onPressBegan
        context.coordinator.onPressEnded = onPressEnded
        context.coordinator.action = action
        configure(button)
    }
    private var configuration: UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .white
        configuration.contentInsets = .zero
        return configuration
    }
    private func configure(_ button: UIButton) {
        button.configuration = configuration
        button.tintColor = .white
        let iconView: UIImageView
        if let existingIconView = button.viewWithTag(Self.iconViewTag) as? UIImageView {
            iconView = existingIconView
        } else {
            iconView = UIImageView()
            iconView.tag = Self.iconViewTag
            iconView.contentMode = .center
            iconView.tintColor = .white
            iconView.isUserInteractionEnabled = false
            iconView.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
        }
        iconView.image = UIImage(
            systemName: systemImageName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: metrics.iconSize, weight: .semibold))
    }
    private static let iconViewTag = 1_634_081
    final class Coordinator {
        var onPressBegan: () -> Void
        var onPressEnded: () -> Void
        var action: () -> Void
        init(onPressBegan: @escaping () -> Void, onPressEnded: @escaping () -> Void, action: @escaping () -> Void) {
            self.onPressBegan = onPressBegan
            self.onPressEnded = onPressEnded
            self.action = action
        }
        lazy var pressBeganAction = UIAction { [weak self] _ in self?.onPressBegan() }
        lazy var pressEndedAction = UIAction { [weak self] _ in self?.onPressEnded() }
        lazy var primaryAction = UIAction { [weak self] _ in self?.action() }
    }
}

private struct VideoDetailLeadingMediaControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @ObservedObject var qualityStore: VideoDetailQualityControlRenderStore
    @ObservedObject var subtitleStore: VideoDetailSubtitleStore
    let hasSelectableSubtitleTracks: Bool
    let isLandscape: Bool
    let onQualityPress: () -> Void
    let onMenuWillOpen: () -> Void
    let onMenuDidClose: () -> Void
    let selectPlayVariant: (PlayVariant) -> Void
    let onSelectSubtitleTrack: (String?) -> Void
    let onShowPortraitSubtitleSheet: () -> Void
    var body: some View {
        let showsQuality = qualityStore.hasQualityMenu
        let showsSubtitle = hasSelectableSubtitleTracks
        if showsQuality && showsSubtitle {
            HStack(spacing: 4) {
                VideoDetailInlineQualityMenuControl(
                    store: qualityStore, metrics: metrics, isLandscape: isLandscape, usesStandaloneGlass: false,
                    onPress: onQualityPress, onMenuWillOpen: onMenuWillOpen, onMenuDidClose: onMenuDidClose,
                    selectPlayVariant: selectPlayVariant)
                Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
                subtitleButton.frame(width: metrics.controlHeight, height: metrics.controlHeight)
            }.padding(.horizontal, 4).biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else {
            HStack(spacing: metrics.controlSpacing) {
                if showsQuality {
                    VideoDetailInlineQualityMenuControl(
                        store: qualityStore, metrics: metrics, isLandscape: isLandscape, usesStandaloneGlass: true,
                        onPress: onQualityPress, onMenuWillOpen: onMenuWillOpen, onMenuDidClose: onMenuDidClose,
                        selectPlayVariant: selectPlayVariant)
                }
                if showsSubtitle {
                    subtitleButton.frame(width: metrics.controlHeight, height: metrics.controlHeight)
                        .biliPlayerLegibleClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(
                            metrics: metrics)
                }
            }
        }
    }
    @ViewBuilder private var subtitleButton: some View {
        if isLandscape {
            VideoDetailSubtitleMenuButton(
                store: subtitleStore, metrics: metrics, onMenuWillOpen: onMenuWillOpen, onSelect: onSelectSubtitleTrack)
        } else {
            VideoDetailSubtitleControlButton(
                store: subtitleStore, metrics: metrics, onSelect: onShowPortraitSubtitleSheet)
        }
    }
}

private struct VideoDetailTrailingDanmakuAndMoreControlsGroup: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    let usesFullscreenStatusChrome: Bool
    let onOpenDanmakuComposer: () -> Void
    let onMorePressBegan: () -> Void
    let onMorePressEnded: () -> Void
    let onMoreAction: () -> Void
    var body: some View {
        if usesFullscreenStatusChrome {
            HStack(spacing: 4) {
                SurfaceOnlyUIKitSendDanmakuButton(metrics: metrics, action: onOpenDanmakuComposer).frame(
                    width: metrics.controlHeight, height: metrics.controlHeight)
                Color.white.opacity(0.28).frame(width: 0.5, height: metrics.controlHeight * 0.44)
                SurfaceOnlyUIKitMoreControlsButton(
                    metrics: metrics, systemImageName: "gearshape", onPressBegan: onMorePressBegan,
                    onPressEnded: onMorePressEnded, action: onMoreAction
                ).frame(width: metrics.controlHeight, height: metrics.controlHeight).accessibilityLabel("更多播放设置")
            }.padding(.horizontal, 4).biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
                .biliPlayerExpandedHitTarget(metrics: metrics)
        } else {
            SurfaceOnlyUIKitSendDanmakuButton(metrics: metrics, action: onOpenDanmakuComposer).frame(
                width: metrics.controlHeight, height: metrics.controlHeight
            ).biliPlayerLegibleClearGlass(interactive: true, in: Circle()).biliPlayerExpandedHitTarget(metrics: metrics)
        }
    }
}

private struct VideoDetailFullscreenStatusBarView: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    let title: String
    let onOpenCast: () -> Void
    var body: some View {
        let capsuleHeight = max(metrics.controlHeight - 6, 30)
        HStack(spacing: 12) {
            if !title.isEmpty {
                Text(title).font(.system(size: metrics.controlHeight >= 40 ? 14 : 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.98)).lineLimit(1).truncationMode(.tail).shadow(
                        color: .black.opacity(0.45), radius: 2, y: 1
                    ).padding(.horizontal, 12).frame(height: capsuleHeight).biliPlayerLegibleClearGlass(
                        interactive: false, in: Capsule()
                    ).allowsHitTesting(false)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                PlayerCastOverlayButton(diameter: capsuleHeight, action: onOpenCast)
                HStack(spacing: 6) {
                    VideoDetailFullscreenClockStatus()
                    Text("·").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.65))
                        .accessibilityHidden(true)
                    VideoDetailFullscreenBatteryStatus()
                }.padding(.horizontal, 4).frame(height: capsuleHeight)
                    .allowsHitTesting(false)
            }
        }.frame(maxWidth: metrics.maxChromeWidth ?? .infinity).frame(maxWidth: .infinity, alignment: .center)
            .biliLiquidGlassForeground(shadowOpacity: 0.20)
    }
}

// MARK: - Portrait player paging (Issue #78)

extension VideoDetailShellSurfaceHost: PortraitFeedPagingPresenting {
    fileprivate func installPortraitFeedPaging(for session: PortraitFeedSession) {
        guard portraitFeedPagingViews == nil else { return }
        let views = PortraitFeedSurfacePagingViews()
        portraitFeedPagingViews = views
        playerClipContainerView.insertSubview(views.neighborImageView, belowSubview: playerContentContainerView)
        playerContentContainerView.insertSubview(views.placeholderImageView, aboveSubview: playbackTransitionImageView)
        views.placeholderImageView.pinEdges(to: playerContentContainerView)
        views.onRestoreNeighborContainer = { [weak self] in
            self?.restoreNeighborToClipContainerIfNeeded()
        }
        session.pagingPresenter = self
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                self?.portraitFeedPagingViews?.clearStandbyPreview()
                self?.detailViewModel?.clearPortraitFeedStandby()
            }
            .store(in: &cancellables)
        center.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                self?.portraitFeedPagingViews?.clearStandbyPreview()
                self?.detailViewModel?.clearPortraitFeedStandby()
            }
            .store(in: &cancellables)
    }
    /// A detail page that enters the portrait player from its 竖屏 button gets the paging views then.
    func attachPortraitFeedPagingIfNeeded() {
        guard !isTornDown, portraitFeedPagingViews == nil, let session = detailViewModel?.portraitFeed else { return }
        installPortraitFeedPaging(for: session)
        setNeedsLayout()
    }
    /// Landscape pictures sit above the middle in the portrait player, as in the official client. Only the
    /// picture layers move (video, transition frame, danmaku, incoming cover); the controls stay in place.
    fileprivate func applyPortraitFeedVideoLift() {
        // Pages that never showed the portrait player keep their layers untouched.
        guard portraitFeedPagingViews != nil else { return }
        let isActive = detailViewModel?.isPortraitFeedPresentationActive == true
            && rotationCoordinator.isPortraitFullscreen && !rotationCoordinator.layoutLandscape
        func translation(forAspectRatio aspectRatio: CGFloat) -> CGAffineTransform {
            guard isActive else { return .identity }
            let lift = PortraitFeedChromePolicy.videoLift(containerSize: bounds.size, aspectRatio: aspectRatio)
            return lift == 0 ? .identity : CGAffineTransform(translationX: 0, y: -lift)
        }
        let pictureTransform = translation(forAspectRatio: state.videoAspectRatio)
        // Danmaku uses the full visible portrait-feed canvas for lifted landscape pictures so `displayArea`
        // (`1/4` / `半屏` / `3/4` / `全屏`) scales naturally without covering top/bottom controls.
        let topSafeInset = window.map { max(0, $0.safeAreaInsets.top - convert(CGPoint.zero, to: $0).y) } ?? 0
        let bottomSafeInset =
            window.map {
                max(0, $0.safeAreaInsets.bottom - max(0, $0.bounds.height - convert(CGPoint(x: 0, y: bounds.height), to: $0).y))
            } ?? safeAreaInsets.bottom
        let usesVerticalRightRail =
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window)
            && !(detailViewModel?.libraryStore.duoBarAxis.disablesVerticalBar ?? false)
        let bottomBarClearance = PortraitFeedChromePolicy.swipeFeedBottomClearance(
            usesVerticalRightRail: usesVerticalRightRail)
        let danmakuBand =
            isActive
            ? PortraitFeedChromePolicy.danmakuBand(
                containerSize: bounds.size, aspectRatio: state.videoAspectRatio,
                topSafeInset: topSafeInset, bottomSafeInset: bottomSafeInset,
                bottomBarClearance: bottomBarClearance)
            : nil
        let liftedPictureFrame =
            danmakuBand == nil
            ? nil
            : PortraitFeedChromePolicy.coverFrame(in: bounds.size, aspectRatio: state.videoAspectRatio)
        nativeDanmakuController.setPortraitFeedBand(danmakuBand, pictureFrame: liftedPictureFrame)
        let danmakuTransform = danmakuBand == nil ? pictureTransform : .identity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            for view: UIView in [surfaceHostView, playbackTransitionImageView] where view.transform != pictureTransform {
                view.transform = pictureTransform
            }
            if nativeDanmakuController.containerView.transform != danmakuTransform {
                nativeDanmakuController.containerView.transform = danmakuTransform
            }
            if let placeholder = portraitFeedPagingViews?.placeholderImageView {
                if placeholder.transform != .identity { placeholder.transform = .identity }
                placeholder.setNeedsLayout()
            }
        }
        CATransaction.commit()
    }
    private func syncPortraitFeedVideoGeometryBeforeReveal(video: VideoItem?, player: PlayerStateViewModel?) {
        guard !isTornDown, !isContentLoanedToFullscreenStage else { return }
        if let ratio = player?.videoAspectRatio ?? video.flatMap(VideoDetailInitialVideoGeometry.metadataAspectRatio(for:)),
            ratio.isFinite, ratio > 0.1
        {
            setVideoAspectRatio(ratio)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            applyPortraitFeedVideoLift()
        }
        CATransaction.commit()
    }
    /// Landscape fullscreen borrows the picture layers, which must not carry the portrait player's lift.
    fileprivate func resetPortraitFeedVideoLift() {
        nativeDanmakuController.setPortraitFeedBand(nil, pictureFrame: nil)
        for view: UIView in [surfaceHostView, playbackTransitionImageView, nativeDanmakuController.containerView]
        where view.transform != .identity {
            view.transform = .identity
        }
    }
    fileprivate func tearDownPortraitFeedPaging() {
        resetPortraitFeedPagingOverlayAlpha(animated: false)
        guard let views = portraitFeedPagingViews else { return }
        views.tearDown()
        views.neighborImageView.removeFromSuperview()
        views.placeholderImageView.removeFromSuperview()
        portraitFeedPagingViews = nil
        portraitFeedPagingOffset = 0
        cachedNeighborLift = 0
        cachedNeighborBaseY = 0
        cachedNeighborDirection = nil
        cachedNeighborImage = nil
        isPortraitFeedPagingInteractive = false
    }
    private func restoreNeighborToClipContainerIfNeeded() {
        guard let views = portraitFeedPagingViews else { return }
        if views.neighborImageView.superview !== playerClipContainerView {
            playerClipContainerView.insertSubview(views.neighborImageView, belowSubview: playerContentContainerView)
        }
        views.neighborImageView.transform = .identity
        layoutPortraitFeedNeighbor()
    }
    /// Keeps the incoming cover or parked standby preview layer positioned cleanly for drag or live handoff.
    fileprivate func layoutPortraitFeedNeighbor() {
        guard !isPortraitFeedPagingInteractive, let views = portraitFeedPagingViews, !views.neighborImageView.isHidden
        else { return }
        if views.isLiveStandbyHandoffActive {
            views.neighborImageView.transform = .identity
            views.neighborImageView.frame = playerContentContainerView.bounds
            return
        }
        let baseOffset: CGFloat
        if let direction = views.direction {
            baseOffset = direction == .next ? bounds.height : -bounds.height
        } else if views.hasStandbyPreview {
            // Park inside the visible viewport underneath opaque `playerContentContainerView` so CoreAnimation
            // never culls `AVPlayerLayer` Frame-0 rendering before the swipe gesture begins.
            views.neighborImageView.transform = .identity
            views.neighborImageView.frame = bounds
            return
        } else {
            return
        }
        views.neighborImageView.transform = .identity
        views.neighborImageView.frame = bounds.offsetBy(dx: 0, dy: baseOffset + portraitFeedPagingOffset)
    }
    func portraitFeedUpdateStandbyPreview(for video: VideoItem?, player: AVPlayer?) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else { return }
        views.bindStandbyPreview(for: video, player: player)
        if player != nil, !isPortraitFeedPagingInteractive, !views.isLiveStandbyHandoffActive {
            layoutPortraitFeedNeighbor()
        }
    }
    private func updateCachedNeighborGeometryIfNeeded(
        direction: PortraitFeedDirection?, neighborImageView: PortraitFeedAlignedCoverView
    ) {
        let currentImage = neighborImageView.image
        guard cachedNeighborDirection != direction || cachedNeighborImage !== currentImage else { return }
        cachedNeighborDirection = direction
        cachedNeighborImage = currentImage
        if let direction {
            cachedNeighborBaseY = direction == .next ? bounds.height : -bounds.height
            cachedNeighborLift = 0
        } else {
            cachedNeighborBaseY = 0
            cachedNeighborLift = 0
        }
    }
    private func applyPortraitFeedPagingTransformsFastPath() {
        let targetTy = portraitFeedPagingOffset
        let contentTransform: CGAffineTransform =
            targetTy == 0 ? .identity : CGAffineTransform(translationX: 0, y: targetTy)
        playerContentContainerView.transform = contentTransform
        if !playerFadeCoverView.isHidden {
            playerFadeCoverView.transform = contentTransform
        }
        guard let views = portraitFeedPagingViews, !views.neighborImageView.isHidden else { return }
        let neighborView = views.neighborImageView
        let targetCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        if neighborView.bounds != bounds { neighborView.bounds = bounds }
        if neighborView.center != targetCenter { neighborView.center = targetCenter }
        neighborView.transform = CGAffineTransform(
            translationX: 0, y: cachedNeighborBaseY + targetTy - cachedNeighborLift)
    }
    var portraitFeedPagingContainerHeight: CGFloat { bounds.height }
    func portraitFeedPagingDidBegin(previous: VideoItem?, next: VideoItem?) {
        guard let views = portraitFeedPagingViews, !isTornDown else { return }
        if views.isLiveStandbyHandoffActive {
            views.hidePlaceholder(animated: false)
        }
        isPortraitFeedPagingInteractive = true
        portraitFeedPagingOverlayFadeGeneration &+= 1
        let currentAlpha = CGFloat(
            overlayHostingController.view.layer.presentation()?.opacity ?? Float(portraitFeedPagingOverlayAlpha))
        overlayHostingController.view.layer.removeAnimation(forKey: "opacity")
        portraitFeedPagingInitialOverlayAlpha = isTransitionChromeHidden ? 1 : max(0, min(1, currentAlpha))
        portraitFeedPagingOverlayAlpha = portraitFeedPagingInitialOverlayAlpha
        applyEffectiveOverlayAlpha()
        cachedNeighborDirection = nil
        cachedNeighborImage = nil
        views.prepareImages(for: [next, previous].compactMap { $0 })
    }
    func portraitFeedPagingUpdate(offset: CGFloat, direction: PortraitFeedDirection?, neighbor: VideoItem?) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else { return }
        views.showNeighbor(neighbor, direction: direction)
        updateCachedNeighborGeometryIfNeeded(direction: direction, neighborImageView: views.neighborImageView)
        portraitFeedPagingOffset = offset
        portraitFeedPagingOverlayAlpha = PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
            forOffset: offset, initialAlpha: portraitFeedPagingInitialOverlayAlpha)
        applyEffectiveOverlayAlpha()
        applyPortraitFeedPagingTransformsFastPath()
    }
    func portraitFeedPagingFinish(
        direction: PortraitFeedDirection?, neighbor: VideoItem?, velocity: CGFloat,
        completion: @escaping @MainActor () -> Void
    ) {
        guard let views = portraitFeedPagingViews, !isTornDown, !isContentLoanedToFullscreenStage else {
            isPortraitFeedPagingInteractive = false
            portraitFeedPagingOffset = 0
            resetPortraitFeedPagingOverlayAlpha(animated: false)
            completion()
            return
        }
        let committedNeighbor: VideoItem? = direction == nil ? nil : neighbor
        if let direction, let committedNeighbor {
            views.showNeighbor(committedNeighbor, direction: direction)
            updateCachedNeighborGeometryIfNeeded(direction: direction, neighborImageView: views.neighborImageView)
            if portraitFeedPagingOffset == 0 {
                UIView.performWithoutAnimation {
                    self.applyPortraitFeedPagingTransformsFastPath()
                }
            }
        }
        let height = max(bounds.height, 1)
        let targetOffset: CGFloat = committedNeighbor == nil ? 0 : (direction == .next ? -height : height)
        let distance = abs(targetOffset - portraitFeedPagingOffset)
        let reducesMotion = UIAccessibility.isReduceMotionEnabled
        let springVelocity: CGFloat = reducesMotion || distance < 1 ? 0 : min(abs(velocity) / distance, 6)
        portraitFeedPagingOverlayFadeGeneration &+= 1
        UIView.animate(
            withDuration: reducesMotion ? 0.18 : 0.32, delay: 0, usingSpringWithDamping: reducesMotion ? 1 : 0.9,
            initialSpringVelocity: springVelocity, options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.portraitFeedPagingOffset = targetOffset
            self.portraitFeedPagingOverlayAlpha = committedNeighbor == nil ? 1 : 0
            self.applyEffectiveOverlayAlpha()
            self.applyPortraitFeedPagingTransformsFastPath()
        } completion: { _ in
            self.isPortraitFeedPagingInteractive = false
            self.cachedNeighborDirection = nil
            self.cachedNeighborImage = nil
            if let committedNeighbor {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                UIView.performWithoutAnimation {
                    self.nativeDanmakuController.resetForContentSwitch()
                    if let ratio = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: committedNeighbor),
                        ratio.isFinite, ratio > 0.1
                    {
                        self.setVideoAspectRatio(ratio)
                    }
                    if let views = self.portraitFeedPagingViews,
                        views.canBeginLiveStandbyHandoff(for: committedNeighbor)
                    {
                        views.beginLiveStandbyHandoff(for: committedNeighbor)
                        if self.nativeDanmakuController.containerView.superview === self.playerContentContainerView {
                            self.playerContentContainerView.insertSubview(
                                views.neighborImageView, belowSubview: self.nativeDanmakuController.containerView)
                        } else {
                            self.playerContentContainerView.insertSubview(
                                views.neighborImageView, aboveSubview: views.placeholderImageView)
                        }
                        views.neighborImageView.transform = .identity
                        views.neighborImageView.frame = self.playerContentContainerView.bounds
                        self.portraitFeedPagingOffset = 0
                        self.updatePausedHeaderClipLayout()
                        views.neighborImageView.setNeedsLayout()
                        views.neighborImageView.layoutIfNeeded()
                    } else {
                        self.portraitFeedPagingViews?.showPlaceholder(for: committedNeighbor)
                        self.portraitFeedPagingOffset = 0
                        self.updatePausedHeaderClipLayout()
                        self.portraitFeedPagingViews?.hideNeighbor(keepsStandbyPreview: false)
                        self.portraitFeedPagingViews?.neighborImageView.transform = .identity
                        self.layoutPortraitFeedNeighbor()
                    }
                }
                CATransaction.commit()
                completion()
                self.schedulePortraitFeedPagingOverlayReveal()
            } else {
                self.portraitFeedPagingViews?.hideNeighbor(keepsStandbyPreview: true)
                self.portraitFeedPagingViews?.neighborImageView.transform = .identity
                completion()
                UIView.performWithoutAnimation {
                    self.portraitFeedPagingOffset = 0
                    self.layoutPortraitFeedNeighbor()
                    self.updatePausedHeaderClipLayout()
                }
                self.portraitFeedPagingOverlayAlpha = 1
                self.applyEffectiveOverlayAlpha()
            }
        }
    }
    func portraitFeedPagingDidSettle(switchedTo video: VideoItem?) {
        guard let views = portraitFeedPagingViews else { return }
        guard let video, let detailViewModel else {
            if let detailViewModel, !state.playerViewModel.isTerminated {
                nativeDanmakuController.bind(
                    store: detailViewModel.danmakuRenderStore, playerViewModel: state.playerViewModel
                ) { [weak detailViewModel] playbackTime, underLoad in
                    detailViewModel?.updateDanmakuPlaybackTime(playbackTime, underLoad: underLoad)
                }
            }
            if !isPortraitFeedPagingInteractive { schedulePortraitFeedPagingOverlayReveal() }
            views.hidePlaceholder(animated: true)
            return
        }
        if let ratio = VideoDetailInitialVideoGeometry.metadataAspectRatio(for: video),
            ratio.isFinite, ratio > 0.1
        {
            setVideoAspectRatio(ratio)
        }
        views.hidePlaceholderOnFirstFrame(
            of: detailViewModel.$stablePlayerViewModel.eraseToAnyPublisher(),
            expectedBVID: video.bvid,
            onBeforeReveal: { [weak self, weak detailViewModel] player in
                self?.syncPortraitFeedVideoGeometryBeforeReveal(video: detailViewModel?.detail, player: player)
            })
    }
}
