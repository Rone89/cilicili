import AVFoundation
import AVKit
import Combine
import SwiftUI
import UIKit

extension UIView {
    func pinEdges(to parent: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            trailingAnchor.constraint(equalTo: parent.trailingAnchor), topAnchor.constraint(equalTo: parent.topAnchor),
            bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }
    func removeLayerAnimationsRecursively() {
        layer.removeAllAnimations()
        subviews.forEach { $0.removeLayerAnimationsRecursively() }
    }
}

@MainActor final class DirectUIKitPlayerSurfaceHostView: UIView {
    private var viewModel: PlayerStateViewModel
    private var isPictureInPictureEnabled, allowsAutomaticPictureInPictureFromInline, prefersNativePlaybackSurface: Bool
    private var showsNativePlaybackControls, showsNativePlaybackSpeeds, enablesNativeSurfaceGestures: Bool
    private var nativeAllowsPictureInPicturePlayback: Bool?
    private let defersPublishedStateUpdates: Bool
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
        nativeAllowsPictureInPicturePlayback: Bool? = nil, bindsSurfaceImmediately: Bool = true,
        defersPublishedStateUpdates: Bool = false
    ) {
        self.viewModel = viewModel
        self.isPictureInPictureEnabled = isPictureInPictureEnabled
        self.allowsAutomaticPictureInPictureFromInline = allowsAutomaticPictureInPictureFromInline
        self.prefersNativePlaybackSurface = prefersNativePlaybackSurface
        self.showsNativePlaybackControls = showsNativePlaybackControls
        self.showsNativePlaybackSpeeds = showsNativePlaybackSpeeds
        self.enablesNativeSurfaceGestures = enablesNativeSurfaceGestures
        self.nativeAllowsPictureInPicturePlayback = nativeAllowsPictureInPicturePlayback
        self.defersPublishedStateUpdates = defersPublishedStateUpdates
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
    private func syncPictureInPictureEnabledOnViewModel(_ targetViewModel: PlayerStateViewModel, isEnabled: Bool) {
        let effective = isEnabled && targetViewModel.playbackContentMode == .video
        guard targetViewModel.isPictureInPictureEnabled != effective else { return }
        if defersPublishedStateUpdates {
            DispatchQueue.main.async { [weak targetViewModel] in
                guard let targetViewModel, !targetViewModel.isTerminated else { return }
                targetViewModel.setPictureInPictureEnabled(isEnabled)
            }
        } else {
            targetViewModel.setPictureInPictureEnabled(isEnabled)
        }
    }
    func setPlayerViewModel(_ playerViewModel: PlayerStateViewModel) {
        guard !isTornDown, viewModel !== playerViewModel else { return }
        viewModel.detachSurface(
            surfaceView, preservesReadinessDuringSurfaceHandoff: viewModel.hasPresentedPlayback,
            defersPublishedStateUpdates: defersPublishedStateUpdates)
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
        surfaceView.setPictureInPictureEnabled(isEnabled && viewModel.playbackContentMode == .video)
        syncPictureInPictureEnabledOnViewModel(viewModel, isEnabled: isEnabled)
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
                preservesReadinessDuringSurfaceHandoff: true,
                defersPublishedStateUpdates: defersPublishedStateUpdates)
            surfaceView.setNeedsLayout()
            surfaceView.invalidateVideoLayout()
        }
        syncPictureInPictureEnabledOnViewModel(viewModel, isEnabled: isPictureInPictureEnabled)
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
        surfaceView.detachPlayerSurface(defersPublishedStateUpdates: defersPublishedStateUpdates)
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
        surfaceView.setPictureInPictureEnabled(isPictureInPictureEnabled && playerViewModel.playbackContentMode == .video)
        applySurfaceControlFlags()
        surfaceView.setPlayerViewModel(playerViewModel, prefersNativePlaybackControls: prefersNativeControls)
        playerViewModel.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticPictureInPictureFromInline)
        syncPictureInPictureEnabledOnViewModel(playerViewModel, isEnabled: isPictureInPictureEnabled)
        playerViewModel.attachSurface(
            surfaceView, prefersNativePlaybackControls: prefersNativeControls,
            preservesReadinessDuringSurfaceHandoff: surfaceView.isLiveSurfaceHandoffActive,
            defersPublishedStateUpdates: defersPublishedStateUpdates)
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
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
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
