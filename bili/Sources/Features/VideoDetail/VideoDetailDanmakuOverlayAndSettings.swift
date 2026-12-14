import Combine
import Foundation
import SwiftUI
import UIKit

struct VideoDetailDanmakuSettingsRenderSnapshot: Equatable {
    var isDanmakuEnabled = true
    var danmakuSettings = DanmakuSettings.default
    init() {}
    init(viewModel: VideoDetailViewModel) {
        isDanmakuEnabled = viewModel.isDanmakuEnabled
        danmakuSettings = viewModel.danmakuSettings
    }
}

struct VideoDetailDanmakuRenderSnapshot: Equatable {
    var items: [DanmakuItem] = []
    var itemsRevision = 0
    var isDanmakuEnabled = true
    var effectiveSettings = DanmakuSettings.default
    var dmMaskInfo: VideoPlayerDanmakuMaskInfo?
    init() {}
    init(viewModel: VideoDetailViewModel) {
        items = viewModel.danmakuItems
        itemsRevision = viewModel.danmakuItemsRevision
        isDanmakuEnabled = viewModel.isDanmakuEnabled
        effectiveSettings = viewModel.effectiveDanmakuSettings
        dmMaskInfo = viewModel.danmakuMaskInfo
    }
    static func == (lhs: VideoDetailDanmakuRenderSnapshot, rhs: VideoDetailDanmakuRenderSnapshot) -> Bool {
        lhs.itemsRevision == rhs.itemsRevision && lhs.isDanmakuEnabled == rhs.isDanmakuEnabled
            && lhs.effectiveSettings == rhs.effectiveSettings && lhs.dmMaskInfo == rhs.dmMaskInfo
    }
}

@MainActor final class VideoDetailDanmakuSettingsRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailDanmakuSettingsRenderSnapshot()
    var isDanmakuEnabled: Bool { snapshot.isDanmakuEnabled }
    var danmakuSettings: DanmakuSettings { snapshot.danmakuSettings }
    func update(_ next: VideoDetailDanmakuSettingsRenderSnapshot) { if next != snapshot { snapshot = next } }
    func hidesInPortraitBinding(updateSettings: @escaping (DanmakuSettings) -> Void) -> Binding<Bool> {
        Binding(
            get: { self.danmakuSettings.hidesInPortrait },
            set: { newValue in
                var settings = self.danmakuSettings
                settings.hidesInPortrait = newValue
                updateSettings(settings)
            })
    }
}

@MainActor final class VideoDetailDanmakuRenderStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailDanmakuRenderSnapshot()
    var items: [DanmakuItem] { snapshot.items }
    var itemsRevision: Int { snapshot.itemsRevision }
    var isDanmakuEnabled: Bool { snapshot.isDanmakuEnabled }
    var effectiveSettings: DanmakuSettings { snapshot.effectiveSettings }
    func update(_ next: VideoDetailDanmakuRenderSnapshot) { if next != snapshot { snapshot = next } }
}

struct VideoDetailDanmakuOverlaySnapshot: Equatable {
    var items: [DanmakuItem] = []
    var itemsRevision = 0
    var isPlaying = false
    var playbackRate = 1.0
    var isEnabled = true
    var hasPresentedPlayback = false
    var isLoadShedding = false
    var isPictureInPictureActive = false
    var settings: DanmakuSettings = .default
    var danmakuMaskInfo: VideoPlayerDanmakuMaskInfo?
    static func == (lhs: VideoDetailDanmakuOverlaySnapshot, rhs: VideoDetailDanmakuOverlaySnapshot) -> Bool {
        lhs.itemsRevision == rhs.itemsRevision && lhs.isPlaying == rhs.isPlaying && lhs.playbackRate == rhs.playbackRate
            && lhs.isEnabled == rhs.isEnabled && lhs.hasPresentedPlayback == rhs.hasPresentedPlayback
            && lhs.isLoadShedding == rhs.isLoadShedding && lhs.isPictureInPictureActive == rhs.isPictureInPictureActive
            && lhs.settings == rhs.settings && lhs.danmakuMaskInfo == rhs.danmakuMaskInfo
    }
}

@MainActor final class VideoDetailDanmakuOverlayState: ObservableObject {
    @Published private(set) var snapshot = VideoDetailDanmakuOverlaySnapshot()
    private weak var store: VideoDetailDanmakuRenderStore?
    private weak var playerViewModel: PlayerStateViewModel?
    var cancellables = Set<AnyCancellable>()
    var allItems: [DanmakuItem] = []
    var sourceItemsRevision = 0
    var publishedSourceItemsRevision = -1
    var publishedWindowRange: Range<Int> = 0..<0
    var lastWindowCenterBucket: Int?
    private(set) var usesLandscapePlaybackChrome = false
    let normalWindowLookBehind: TimeInterval = 12
    let normalWindowLookAhead: TimeInterval = 48
    let windowRecenterInterval: TimeInterval = 16
    var isEffectivelyVisible: Bool {
        snapshot.isEnabled && (usesLandscapePlaybackChrome || !snapshot.settings.hidesInPortrait)
            && !snapshot.isPictureInPictureActive
    }
    func setUsesLandscapePlaybackChrome(_ usesLandscape: Bool) {
        guard usesLandscapePlaybackChrome != usesLandscape else { return }
        let wasVisible = isEffectivelyVisible
        usesLandscapePlaybackChrome = usesLandscape
        if !wasVisible, isEffectivelyVisible, let playerViewModel {
            updateWindow(around: playerViewModel.playbackClock.currentTime, force: true)
        }
    }
    func bind(store: VideoDetailDanmakuRenderStore, playerViewModel: PlayerStateViewModel) {
        guard !playerViewModel.isTerminated else {
            unbind()
            return
        }
        guard self.store !== store || self.playerViewModel !== playerViewModel else { return }
        cancellables.removeAll()
        self.store = store
        self.playerViewModel = playerViewModel
        let renderSnapshot = store.snapshot
        allItems = renderSnapshot.items
        sourceItemsRevision = renderSnapshot.itemsRevision
        publishedSourceItemsRevision = -1
        publishedWindowRange = 0..<0
        lastWindowCenterBucket = nil
        updateWindow(around: playerViewModel.playbackClock.currentTime, force: true)
        updateSnapshot {
            $0.isEnabled = renderSnapshot.isDanmakuEnabled
            $0.settings = renderSnapshot.effectiveSettings
            $0.danmakuMaskInfo = renderSnapshot.dmMaskInfo
            $0.isPlaying = playerViewModel.isPlaying
            $0.playbackRate = playerViewModel.playbackRate.rawValue
            $0.hasPresentedPlayback = Self.canRenderDanmaku(for: playerViewModel)
            $0.isLoadShedding = Self.loadSheddingState(for: playerViewModel)
            $0.isPictureInPictureActive = playerViewModel.isPictureInPictureActive
        }
        bindRenderStoreUpdates(store: store, playerViewModel: playerViewModel)
        bindPlaybackClock(playerViewModel: playerViewModel)
        bindPlaybackFlags(playerViewModel: playerViewModel)
        bindLoadSheddingState(playerViewModel: playerViewModel)
    }
    func unbind() {
        cancellables.removeAll()
        store = nil
        playerViewModel = nil
        allItems = []
        sourceItemsRevision = 0
        publishedSourceItemsRevision = -1
        publishedWindowRange = 0..<0
        lastWindowCenterBucket = nil
        updateSnapshot {
            $0.items = []
            $0.itemsRevision &+= 1
            $0.isPlaying = false
            $0.hasPresentedPlayback = false
            $0.isLoadShedding = false
            $0.danmakuMaskInfo = nil
        }
    }
    func updateSnapshot(_ transform: (inout VideoDetailDanmakuOverlaySnapshot) -> Void) {
        var next = snapshot
        transform(&next)
        if next != snapshot { snapshot = next }
    }
    static func canRenderDanmaku(for playerViewModel: PlayerStateViewModel) -> Bool {
        playerViewModel.hasPresentedPlayback && playerViewModel.isCurrentPlaybackSurfaceReadyForDisplay
            && !playerViewModel.isPictureInPictureActive
    }
    static func loadSheddingState(for playerViewModel: PlayerStateViewModel) -> Bool {
        playerViewModel.isUserSeeking || playerViewModel.isBuffering
    }
    private func binarySearchIndex(strict: Bool, time: TimeInterval) -> Int {
        var lower = 0
        var upper = allItems.count
        while lower < upper {
            let mid = (lower + upper) / 2
            let before = strict ? (allItems[mid].time <= time) : (allItems[mid].time < time)
            if before { lower = mid + 1 } else { upper = mid }
        }
        return lower
    }
    func firstItemIndex(atOrAfter time: TimeInterval) -> Int { binarySearchIndex(strict: false, time: time) }
    func firstItemIndex(after time: TimeInterval) -> Int { binarySearchIndex(strict: true, time: time) }
    func updateWindow(around playbackTime: TimeInterval, force: Bool) {
        let sanitizedTime = max(0, playbackTime)
        let centerBucket = Int(sanitizedTime / max(windowRecenterInterval, 1))
        guard force || lastWindowCenterBucket != centerBucket else { return }
        lastWindowCenterBucket = centerBucket
        let lookBehind: TimeInterval = snapshot.isLoadShedding ? 6 : normalWindowLookBehind
        let lookAhead: TimeInterval = {
            if snapshot.isLoadShedding { return 24 }
            if snapshot.playbackRate > 1.15 || PlaybackEnvironment.current.isThermallyElevated { return 36 }
            return normalWindowLookAhead
        }()
        let nextRange =
            firstItemIndex(
                atOrAfter: max(0, sanitizedTime - lookBehind))..<firstItemIndex(after: sanitizedTime + lookAhead)
        let didChangeSource = publishedSourceItemsRevision != sourceItemsRevision
        guard force || didChangeSource || publishedWindowRange != nextRange else { return }
        publishedWindowRange = nextRange
        publishedSourceItemsRevision = sourceItemsRevision
        PlayerMetricsLog.signpostEvent(
            "VideoDetailDanmakuWindow",
            message: "count=\(nextRange.count) force=\(force) revision=\(sourceItemsRevision)")
        updateSnapshot {
            $0.items = nextRange.isEmpty ? [] : Array(allItems[nextRange])
            $0.itemsRevision &+= 1
        }
    }
    private func bindRenderStoreUpdates(store: VideoDetailDanmakuRenderStore, playerViewModel: PlayerStateViewModel) {
        store.$snapshot.dropFirst().sink { [weak self, weak playerViewModel] renderSnapshot in
            guard let self else { return }
            if playerViewModel?.isTerminated == true {
                self.unbind()
                return
            }
            let wasVisible = self.isEffectivelyVisible
            self.updateSnapshot {
                $0.isEnabled = renderSnapshot.isDanmakuEnabled
                $0.settings = renderSnapshot.effectiveSettings
                $0.danmakuMaskInfo = renderSnapshot.dmMaskInfo
            }
            let becameVisible = !wasVisible && self.isEffectivelyVisible
            let revisionChanged = self.sourceItemsRevision != renderSnapshot.itemsRevision
            guard revisionChanged || becameVisible else { return }
            if revisionChanged {
                self.allItems = renderSnapshot.items
                self.sourceItemsRevision = renderSnapshot.itemsRevision
                self.lastWindowCenterBucket = nil
            }
            if self.isEffectivelyVisible {
                self.updateWindow(around: playerViewModel?.playbackClock.currentTime ?? 0, force: true)
            }
        }.store(in: &cancellables)
    }
    private func bindPlaybackClock(playerViewModel: PlayerStateViewModel) {
        let interval = windowRecenterInterval
        playerViewModel.playbackClock.$currentTime
            .map { (bucket: Int(max(0, $0) / max(interval, 1)), time: $0) }
            .removeDuplicates { $0.bucket == $1.bucket }
            .sink { [weak self, weak playerViewModel] sample in
                guard let self, self.isEffectivelyVisible, let playerViewModel, !playerViewModel.isTerminated else {
                    return
                }
                self.updateWindow(around: sample.time, force: false)
            }.store(in: &cancellables)
    }
    private func bindPlaybackFlags(playerViewModel: PlayerStateViewModel) {
        playerViewModel.$isPlaying.removeDuplicates().sink { [weak self, weak playerViewModel] isPlaying in
            guard playerViewModel?.isTerminated != true else { return }
            self?.updateSnapshot { $0.isPlaying = isPlaying }
        }.store(in: &cancellables)
        playerViewModel.$isPictureInPictureActive.removeDuplicates().sink {
            [weak self, weak playerViewModel] isPiPActive in
            guard let self, let playerViewModel, !playerViewModel.isTerminated else { return }
            let wasVisible = self.isEffectivelyVisible
            self.updateSnapshot {
                $0.isPictureInPictureActive = isPiPActive
                $0.hasPresentedPlayback = playerViewModel.hasPresentedPlayback
                    && playerViewModel.isCurrentPlaybackSurfaceReadyForDisplay && !isPiPActive
            }
            if !wasVisible, self.isEffectivelyVisible {
                self.updateWindow(around: playerViewModel.playbackClock.currentTime, force: true)
            }
        }.store(in: &cancellables)
    }
    private func bindLoadSheddingState(playerViewModel: PlayerStateViewModel) {
        playerViewModel.$playbackRate.removeDuplicates().sink { [weak self, weak playerViewModel] rate in
            guard let self, playerViewModel?.isTerminated != true else { return }
            self.updateSnapshot { $0.playbackRate = rate.rawValue }
        }.store(in: &cancellables)
        Publishers.CombineLatest(
            playerViewModel.$hasPresentedPlayback, playerViewModel.$isCurrentPlaybackSurfaceReadyForDisplay
        ).removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }.sink {
            [weak self, weak playerViewModel] hasPresented, ready in
            guard let self else { return }
            if playerViewModel?.isTerminated == true {
                self.unbind()
                return
            }
            self.updateSnapshot {
                $0.hasPresentedPlayback = hasPresented && ready && !self.snapshot.isPictureInPictureActive
            }
        }.store(in: &cancellables)
        Publishers.CombineLatest(playerViewModel.$isBuffering, playerViewModel.$isUserSeeking).removeDuplicates {
            $0.0 == $1.0 && $0.1 == $1.1
        }.sink { [weak self, weak playerViewModel] isBuffering, isUserSeeking in
            guard let self, let playerViewModel, !playerViewModel.isTerminated else { return }
            let prev = self.snapshot.isLoadShedding
            let next = isBuffering || isUserSeeking
            self.updateSnapshot { $0.isLoadShedding = next }
            if prev != next {
                self.updateWindow(around: playerViewModel.playbackClock.currentTime, force: true)
            }
        }.store(in: &cancellables)
    }
}

struct VideoDetailPlayerSurfaceDanmakuLayer: View {
    let store: VideoDetailDanmakuRenderStore
    let playerViewModel: PlayerStateViewModel
    let usesLandscapePlaybackChrome: Bool
    let logicalCanvasSize: CGSize?
    let videoAspectRatio: CGFloat
    var additionalTopInset: CGFloat = 0
    var additionalBottomInset: CGFloat = 0
    let isLayoutTransitioning: Bool
    let onPlaybackTime: (TimeInterval, Bool) -> Void
    var body: some View {
        VideoDetailDanmakuOverlayBody(
            store: store, playerViewModel: playerViewModel, clock: playerViewModel.playbackClock,
            usesLandscapePlaybackChrome: usesLandscapePlaybackChrome, logicalCanvasSize: logicalCanvasSize,
            videoAspectRatio: videoAspectRatio, additionalTopInset: additionalTopInset,
            additionalBottomInset: additionalBottomInset, isLayoutTransitioning: isLayoutTransitioning,
            onPlaybackTime: onPlaybackTime)
    }
}

private struct VideoDetailDanmakuOverlayBody: View {
    let store: VideoDetailDanmakuRenderStore
    let playerViewModel: PlayerStateViewModel
    let clock: PlayerPlaybackClock
    let usesLandscapePlaybackChrome: Bool
    let logicalCanvasSize: CGSize?
    let videoAspectRatio: CGFloat?
    var additionalTopInset: CGFloat = 0
    var additionalBottomInset: CGFloat = 0
    let isLayoutTransitioning: Bool
    let onPlaybackTime: (TimeInterval, Bool) -> Void
    @StateObject private var state = VideoDetailDanmakuOverlayState()
    @ObservedObject private var stressStore = DanmakuStabilityStressStore.shared
    var body: some View {
        let snapshot = state.snapshot
        let stressOverlay = stressStore.activeOverlay
        let effectiveItems = stressOverlay?.items ?? snapshot.items
        let effectiveRevision = stressOverlay?.revision ?? snapshot.itemsRevision
        let effectiveSettings = stressOverlay?.settings ?? snapshot.settings
        let visible = stressOverlay != nil
            ? !snapshot.isPictureInPictureActive
            : (snapshot.isEnabled && (usesLandscapePlaybackChrome || !snapshot.settings.hidesInPortrait)
                && !snapshot.isPictureInPictureActive)
        DanmakuOverlayView(
            items: effectiveItems, itemsRevision: effectiveRevision, currentTime: clock.currentTime,
            isPlaying: snapshot.isPlaying, playbackRate: snapshot.playbackRate, isEnabled: visible,
            hasPresentedPlayback: snapshot.hasPresentedPlayback,
            isLoadShedding: snapshot.isLoadShedding || PlaybackDiagnosticsExperiment.forceDanmakuLoadShedding,
            settings: effectiveSettings, topInset: (usesLandscapePlaybackChrome ? 0 : 8) + max(0, additionalTopInset),
            bottomInset: (usesLandscapePlaybackChrome ? 84 : 54) + max(0, additionalBottomInset),
            isLayoutTransitioning: isLayoutTransitioning, playbackClock: clock, onPlaybackTime: onPlaybackTime,
            clockMode: .avPlayer, syncPlayer: playerViewModel.danmakuSyncPlayer, logicalCanvasSize: logicalCanvasSize,
            videoAspectRatio: videoAspectRatio, itemsAreSortedUnique: true,
            danmakuMaskInfo: stressOverlay == nil ? snapshot.danmakuMaskInfo : nil
        ).frame(maxWidth: .infinity, maxHeight: .infinity).clipped().onAppear {
            state.setUsesLandscapePlaybackChrome(usesLandscapePlaybackChrome)
            PlaybackHitchMonitor.shared.updateDanmakuContext(itemCount: snapshot.items.count, isEnabled: visible)
            bindAndReport()
        }.onChange(of: usesLandscapePlaybackChrome) { _, v in state.setUsesLandscapePlaybackChrome(v) }.onChange(
            of: snapshot.itemsRevision
        ) { _, _ in
            PlaybackHitchMonitor.shared.updateDanmakuContext(itemCount: snapshot.items.count, isEnabled: visible)
        }.onChange(of: visible) { _, enabled in
            PlaybackHitchMonitor.shared.updateDanmakuContext(itemCount: snapshot.items.count, isEnabled: enabled)
            if enabled, !playerViewModel.isTerminated { onPlaybackTime(clock.currentTime, false) }
        }.onChange(of: ObjectIdentifier(playerViewModel)) { _, _ in bindAndReport() }.onDisappear { state.unbind() }
    }
    private func bindAndReport() {
        guard !playerViewModel.isTerminated else {
            state.unbind()
            return
        }
        state.bind(store: store, playerViewModel: playerViewModel)
        onPlaybackTime(clock.currentTime, false)
    }
}

final class VideoDetailNativeDanmakuContainerView: UIView {
    let rendererHostView = DanmakuRendererHostView(frame: .zero)
    var onBoundsSizeChanged: (() -> Void)?
    private var lastReportedBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        addSubview(rendererHostView)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        if rendererHostView.frame != bounds {
            rendererHostView.frame = bounds
        }
        guard bounds.width > 0, bounds.height > 0,
            abs(lastReportedBoundsSize.width - bounds.width) > 0.5
                || abs(lastReportedBoundsSize.height - bounds.height) > 0.5
        else { return }
        lastReportedBoundsSize = bounds.size
        onBoundsSizeChanged?()
    }
}

nonisolated struct VideoDetailNativeDanmakuLayoutContextInput: Equatable, Sendable {
    let prewarmLandscape: Bool?
    let isLandscape: Bool
    let layoutLandscape: Bool
    let isPortraitFullscreen: Bool
    let isInPlaceFullscreen: Bool
    let isFullscreenStageLoaned: Bool
    let isNativeFullScreenPresented: Bool
    let storedLogicalCanvasSize: CGSize?
}

nonisolated struct VideoDetailNativeDanmakuLayoutResolution: Equatable, Sendable {
    let usesLandscapePlaybackChrome: Bool
    let isFullscreenActive: Bool
    let logicalCanvasSize: CGSize?
}

/// Resolves native danmaku fullscreen flags and logical canvas override so fullscreen-stage loans
/// (such as iPhone Duo / iPad in-place zoom fullscreen and landscape rotation fullscreen) never keep
/// the renderer pinned to the non-fullscreen inline player dimensions.
nonisolated enum VideoDetailNativeDanmakuLayoutPolicy {
    static func resolve(_ input: VideoDetailNativeDanmakuLayoutContextInput) -> VideoDetailNativeDanmakuLayoutResolution {
        let isFullscreenActive =
            input.isNativeFullScreenPresented
            || input.layoutLandscape
            || input.isLandscape
            || input.isPortraitFullscreen
            || input.isInPlaceFullscreen
            || input.isFullscreenStageLoaned
        let usesLandscapePlaybackChrome: Bool = {
            if input.isInPlaceFullscreen || input.isFullscreenStageLoaned {
                return true
            }
            if input.prewarmLandscape != nil {
                return input.isLandscape || input.isPortraitFullscreen
            }
            return input.layoutLandscape || input.isPortraitFullscreen
        }()
        let logicalCanvasSize: CGSize? = isFullscreenActive ? nil : input.storedLogicalCanvasSize
        return VideoDetailNativeDanmakuLayoutResolution(
            usesLandscapePlaybackChrome: usesLandscapePlaybackChrome,
            isFullscreenActive: isFullscreenActive,
            logicalCanvasSize: logicalCanvasSize)
    }
}

@MainActor final class VideoDetailNativeDanmakuController {
    private struct AppliedConfigurationSignature: Equatable {
        let itemsRevision: Int
        let videoAspectRatioMilli: Int?
        let isPlaying: Bool
        let playbackRateTenths: Int
        let isEnabled: Bool
        let hasPresentedPlayback: Bool
        let isLoadShedding: Bool
        let settings: DanmakuSettings
        let topInsetTenths: Int
        let bottomInsetTenths: Int
        let maskURLString: String?
        let contentFrameOverride: CGRect?
        let pictureFrameOverride: CGRect?

        init(itemsRevision: Int, videoAspectRatio: CGFloat?, isPlaying: Bool, playbackRate: Double,
            isEnabled: Bool, hasPresentedPlayback: Bool, isLoadShedding: Bool, settings: DanmakuSettings,
            topInset: CGFloat, bottomInset: CGFloat, maskURLString: String?,
            contentFrameOverride: CGRect? = nil, pictureFrameOverride: CGRect? = nil) {
            self.contentFrameOverride = contentFrameOverride
            self.pictureFrameOverride = pictureFrameOverride
            self.itemsRevision = itemsRevision
            self.videoAspectRatioMilli = videoAspectRatio.flatMap { $0.isFinite ? Int(($0 * 1_000).rounded()) : nil }
            self.isPlaying = isPlaying
            self.playbackRateTenths = Int((max(playbackRate, 0.1) * 10).rounded())
            self.isEnabled = isEnabled
            self.hasPresentedPlayback = hasPresentedPlayback
            self.isLoadShedding = isLoadShedding
            self.settings = settings.normalized
            self.topInsetTenths = Int((max(0, topInset) * 10).rounded())
            self.bottomInsetTenths = Int((max(0, bottomInset) * 10).rounded())
            self.maskURLString = maskURLString
        }
    }

    let containerView = VideoDetailNativeDanmakuContainerView(frame: .zero)
    private let overlayState = VideoDetailDanmakuOverlayState()
    private var cancellables = Set<AnyCancellable>()
    private var clockCancellable: AnyCancellable?
    private weak var boundStore: VideoDetailDanmakuRenderStore?
    private weak var boundPlayerViewModel: PlayerStateViewModel?
    private var onPlaybackTime: ((TimeInterval, Bool) -> Void)?
    private var lastReportedPlaybackSecond: Int?
    private var lastSyncedClockTime: TimeInterval?
    private var lastAppliedSignature: AppliedConfigurationSignature?
    private var lastReportedHitchContext: (count: Int, visible: Bool)?

    private var usesLandscapePlaybackChrome = false
    private var isPortraitFullscreen = false
    private var isFullscreenActive = false
    private var logicalCanvasSize: CGSize?
    private var videoAspectRatio: CGFloat = 16.0 / 9.0
    private var isLayoutTransitioning = false
    private(set) var isAudioOnlyPlayback = false
    /// Portrait player (Issue #78): danmaku runs in the band above a landscape picture instead of over it.
    private var portraitFeedBand: CGRect?
    private var portraitFeedPictureFrame: CGRect?
    var debugOverlaySnapshot: VideoDetailDanmakuOverlaySnapshot { overlayState.snapshot }
    var debugAppliedItemsRevision: Int? { lastAppliedSignature?.itemsRevision }
    var debugAppliedLoadShedding: Bool? { lastAppliedSignature?.isLoadShedding }

    init() {
        containerView.rendererHostView.setClockMode(.avPlayer)
        containerView.onBoundsSizeChanged = { [weak self] in
            self?.applyCurrentConfigurationIfNeeded()
        }
        overlayState.$snapshot.dropFirst().sink { [weak self] snapshot in
            self?.applyCurrentConfigurationIfNeeded(snapshotOverride: snapshot)
        }.store(in: &cancellables)
        DanmakuStabilityStressStore.shared.$activeOverlay.dropFirst().sink { [weak self] activeOverlay in
            self?.applyCurrentConfigurationIfNeeded(stressOverlayOverride: .some(activeOverlay))
        }.store(in: &cancellables)
    }

    func bind(
        store: VideoDetailDanmakuRenderStore,
        playerViewModel: PlayerStateViewModel,
        onPlaybackTime: @escaping (TimeInterval, Bool) -> Void
    ) {
        self.onPlaybackTime = onPlaybackTime
        guard !playerViewModel.isTerminated else {
            unbindPlayerClock()
            overlayState.unbind()
            return
        }
        let needsRebind = boundStore !== store || boundPlayerViewModel !== playerViewModel || clockCancellable == nil
        boundStore = store
        boundPlayerViewModel = playerViewModel
        containerView.rendererHostView.setClockMode(.avPlayer)
        containerView.rendererHostView.setPlaybackPlayer(playerViewModel.danmakuSyncPlayer)
        if needsRebind {
            overlayState.bind(store: store, playerViewModel: playerViewModel)
            bindPlaybackClock(playerViewModel: playerViewModel)
        }
        applyCurrentConfigurationIfNeeded()
        reportPlaybackTime(playerViewModel.playbackClock.currentTime, force: true)
    }

    func updateLayoutContext(
        usesLandscapePlaybackChrome: Bool,
        isPortraitFullscreen: Bool,
        isFullscreenActive: Bool,
        logicalCanvasSize: CGSize?,
        videoAspectRatio: CGFloat,
        isLayoutTransitioning: Bool,
        isAudioOnlyPlayback: Bool
    ) {
        self.usesLandscapePlaybackChrome = usesLandscapePlaybackChrome
        self.isPortraitFullscreen = isPortraitFullscreen
        self.isFullscreenActive = isFullscreenActive
        self.logicalCanvasSize = logicalCanvasSize
        if videoAspectRatio.isFinite, videoAspectRatio > 0.1 {
            self.videoAspectRatio = videoAspectRatio
        }
        self.isLayoutTransitioning = isLayoutTransitioning
        self.isAudioOnlyPlayback = isAudioOnlyPlayback
        containerView.isHidden = isAudioOnlyPlayback
        overlayState.setUsesLandscapePlaybackChrome(usesLandscapePlaybackChrome)
        if isLayoutTransitioning { containerView.rendererHostView.setLayoutTransitioning(true) }
        containerView.rendererHostView.setLogicalCanvasSize(logicalCanvasSize)
        applyCurrentConfigurationIfNeeded()
        if !isLayoutTransitioning { containerView.rendererHostView.setLayoutTransitioning(false) }
    }

    func setPortraitFeedBand(_ band: CGRect?, pictureFrame: CGRect? = nil) {
        guard portraitFeedBand != band || portraitFeedPictureFrame != pictureFrame else { return }
        portraitFeedBand = band
        portraitFeedPictureFrame = pictureFrame
        applyCurrentConfigurationIfNeeded()
    }

    func stop() {
        cancellables.removeAll()
        unbindPlayerClock()
        overlayState.unbind()
        boundStore = nil
        onPlaybackTime = nil
        lastAppliedSignature = nil
        lastReportedHitchContext = nil
        containerView.rendererHostView.stop()
    }

    /// Synchronously clears active danmaku layers and detaches the outgoing player clock before switching
    /// videos in place (e.g. PortraitFeed paging commit), while keeping controller subscriptions intact.
    func resetForContentSwitch() {
        unbindPlayerClock()
        overlayState.unbind()
        lastAppliedSignature = nil
        lastReportedHitchContext = nil
        containerView.rendererHostView.resetForContentSwitch()
    }

    private func bindPlaybackClock(playerViewModel: PlayerStateViewModel) {
        clockCancellable?.cancel()
        lastSyncedClockTime = playerViewModel.playbackClock.currentTime
        containerView.rendererHostView.synchronizePlaybackTime(playerViewModel.playbackClock.currentTime, force: true)
        clockCancellable = playerViewModel.playbackClock.$currentTime.removeDuplicates { abs($0 - $1) < 0.05 }.sink {
            [weak self] time in
            guard let self else { return }
            let shouldCheckDiscontinuity: Bool
            if let previous = self.lastSyncedClockTime {
                shouldCheckDiscontinuity =
                    (time + 0.35 < previous) || (time - previous > 1.25) || (previous > 0 && time == 0)
            } else {
                shouldCheckDiscontinuity = true
            }
            self.lastSyncedClockTime = time
            if shouldCheckDiscontinuity {
                self.containerView.rendererHostView.synchronizePlaybackTime(time)
            }
            self.reportPlaybackTime(time)
        }
    }

    private func unbindPlayerClock() {
        clockCancellable?.cancel()
        clockCancellable = nil
        boundPlayerViewModel = nil
        lastSyncedClockTime = nil
        lastReportedPlaybackSecond = nil
    }

    private func applyCurrentConfigurationIfNeeded(
        snapshotOverride: VideoDetailDanmakuOverlaySnapshot? = nil,
        stressOverlayOverride: DanmakuStabilityStressStore.OverlayPayload?? = nil
    ) {
        let snapshot = snapshotOverride ?? overlayState.snapshot
        let stressOverlay = stressOverlayOverride ?? DanmakuStabilityStressStore.shared.activeOverlay
        let effectiveItems = stressOverlay?.items ?? snapshot.items
        let effectiveRevision = stressOverlay?.revision ?? snapshot.itemsRevision
        let effectiveSettings = stressOverlay?.settings ?? snapshot.settings
        let visible = !isAudioOnlyPlayback && (stressOverlay != nil
            ? !snapshot.isPictureInPictureActive
            : (snapshot.isEnabled && (usesLandscapePlaybackChrome || !snapshot.settings.hidesInPortrait)
                && !snapshot.isPictureInPictureActive))

        if lastReportedHitchContext?.count != snapshot.items.count || lastReportedHitchContext?.visible != visible {
            lastReportedHitchContext = (snapshot.items.count, visible)
            PlaybackHitchMonitor.shared.updateDanmakuContext(itemCount: snapshot.items.count, isEnabled: visible)
        }

        let effectiveSize = logicalCanvasSize ?? containerView.bounds.size
        let extraInsets: (top: CGFloat, bottom: CGFloat) = {
            guard isFullscreenActive, isPortraitFullscreen, effectiveSize.width > 1, effectiveSize.height > 1 else {
                return (0, 0)
            }
            let videoInsets = DanmakuVideoViewport.fullscreenContentInsets(
                in: effectiveSize, videoAspectRatio: videoAspectRatio, isPortraitFullscreen: true)
            let canvas = DanmakuVideoViewport.scrollingCanvas(
                in: CGRect(origin: .zero, size: effectiveSize), aspectRatio: videoAspectRatio)
            let canvasBottomInset = max(0, effectiveSize.height - canvas.maxY)
            return (
                top: max(0, videoInsets.top - canvas.minY) + 8,
                bottom: max(0, videoInsets.bottom - canvasBottomInset)
            )
        }()
        let topInset = (usesLandscapePlaybackChrome ? 0 : 8) + extraInsets.top
        let bottomInset = (usesLandscapePlaybackChrome ? 84 : 54) + extraInsets.bottom
        let isLoadShedding = snapshot.isLoadShedding || PlaybackDiagnosticsExperiment.forceDanmakuLoadShedding
        let effectiveMaskInfo = stressOverlay == nil ? snapshot.danmakuMaskInfo : nil

        let signature = AppliedConfigurationSignature(
            itemsRevision: effectiveRevision, videoAspectRatio: videoAspectRatio, isPlaying: snapshot.isPlaying,
            playbackRate: snapshot.playbackRate, isEnabled: visible, hasPresentedPlayback: snapshot.hasPresentedPlayback,
            isLoadShedding: isLoadShedding, settings: effectiveSettings, topInset: topInset, bottomInset: bottomInset,
            maskURLString: effectiveMaskInfo?.maskURL, contentFrameOverride: portraitFeedBand,
            pictureFrameOverride: portraitFeedPictureFrame)
        guard lastAppliedSignature != signature else { return }
        lastAppliedSignature = signature

        let currentTime = boundPlayerViewModel?.playbackClock.currentTime ?? 0
        if let player = boundPlayerViewModel?.danmakuSyncPlayer {
            containerView.rendererHostView.setPlaybackPlayer(player)
        }
        containerView.rendererHostView.apply(configuration: DanmakuOverlayConfiguration(
            items: effectiveItems, itemsRevision: effectiveRevision, currentTime: currentTime,
            isPlaying: snapshot.isPlaying, playbackRate: snapshot.playbackRate, isEnabled: visible,
            hasPresentedPlayback: snapshot.hasPresentedPlayback, isLoadShedding: isLoadShedding,
            settings: effectiveSettings, topInset: topInset, bottomInset: bottomInset,
            videoAspectRatio: videoAspectRatio, itemsAreSortedUnique: true,
            danmakuMaskInfo: effectiveMaskInfo, contentFrameOverride: portraitFeedBand,
            pictureFrameOverride: portraitFeedPictureFrame))
    }

    private func reportPlaybackTime(_ playbackTime: TimeInterval, force: Bool = false) {
        guard let onPlaybackTime else { return }
        let sanitizedTime = max(0, playbackTime)
        let secondBucket = Int(sanitizedTime.rounded(.down))
        guard force || lastReportedPlaybackSecond != secondBucket else { return }
        lastReportedPlaybackSecond = secondBucket
        onPlaybackTime(sanitizedTime, containerView.rendererHostView.isLoadSheddingValue)
    }
}

struct DanmakuSettingsSheet: View {
    @ObservedObject var store: VideoDetailDanmakuSettingsRenderStore
    let toggleDanmaku: () -> Void
    let updateDanmakuSettings: (DanmakuSettings) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    var body: some View {
        NavigationStack {
            ScrollView {
                DanmakuSettingsUnifiedContent(
                    isDanmakuEnabled: store.isDanmakuEnabled, settings: store.danmakuSettings,
                    hidesDanmakuInPortrait: store.hidesInPortraitBinding(updateSettings: updateDanmakuSettings),
                    style: .sheet, toggleDanmaku: toggleDanmaku, updateSettings: updateDanmakuSettings
                ).padding(.horizontal, 16).padding(.vertical, 12)
            }.appNativeSheetRootChrome(
                title: "弹幕设置",
                closeAccessibilityIdentifier: "ui.videoDetail.sheet.danmakuSettings.done"
            ) {
                closeSheet()
            }
        }.accessibilityIdentifier("ui.videoDetail.sheet.danmakuSettings")
    }
}

private func danmakuCard<Content: View>(style: PlaybackSettingsSurfaceStyle, @ViewBuilder content: () -> Content)
    -> some View
{
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return content().background(style.cardBackground, in: shape).overlay {
        shape.strokeBorder(style.cardBorder, lineWidth: 0.6)
    }
}

private func danmakuDivider(style: PlaybackSettingsSurfaceStyle) -> some View {
    Rectangle().fill(style.dividerColor).frame(height: 0.5).padding(.leading, 14)
}

private struct DanmakuSettingsSlider: View {
    let title, systemImage: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label {
                    Text(title).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(.secondary)
                }
                Spacer()
                Text(valueText).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step).accessibilityLabel(title).accessibilityValue(valueText)
        }.padding(.vertical, 2)
    }
}

nonisolated enum DanmakuSettingsAccessibilityPolicy {
    static func previewSummary(
        isDanmakuEnabled: Bool, displayAreaTitle: String, fontScale: Double, opacity: Double
    ) -> String {
        guard isDanmakuEnabled else { return "弹幕实时预览：弹幕已关闭" }
        let scalePercent = Int((fontScale * 100).rounded())
        let opacityPercent = Int((opacity * 100).rounded())
        return "弹幕实时预览：已开启，\(displayAreaTitle)，字号 \(scalePercent)%，不透明度 \(opacityPercent)%"
    }
    static func previewFontSize(fontScale: Double, multiplier: Double = 1.0) -> CGFloat {
        max(11, min(20, 14 * fontScale * multiplier))
    }
    static func typeFilterColumnCount(isAccessibilitySize: Bool) -> Int { isAccessibilitySize ? 1 : 2 }
    static func presetPillColumnCount(optionCount: Int, isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? min(2, max(1, optionCount)) : max(1, optionCount)
    }
}

struct DanmakuSettingsUnifiedContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let isDanmakuEnabled: Bool
    let settings: DanmakuSettings
    @Binding var hidesDanmakuInPortrait: Bool
    let style: PlaybackSettingsSurfaceStyle
    let toggleDanmaku: () -> Void
    let updateSettings: (DanmakuSettings) -> Void
    @State private var showsAdvancedTrackLayout = false
    private var kit: DanmakuKitRenderSettings { settings.danmakuKit }
    private let areaPresets: [(title: String, area: DanmakuDisplayArea)] = [
        ("1/4 屏", .topQuarter), ("半屏", .topHalf), ("3/4 屏", .topThreeQuarters), ("全屏", .full),
    ]
    var body: some View {
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        let areaColumns = Array(
            repeating: GridItem(.flexible(), spacing: 6),
            count: DanmakuSettingsAccessibilityPolicy.presetPillColumnCount(
                optionCount: areaPresets.count, isAccessibilitySize: isAccessibilitySize))
        let frameRateColumns = Array(
            repeating: GridItem(.flexible(), spacing: 6),
            count: DanmakuSettingsAccessibilityPolicy.presetPillColumnCount(
                optionCount: DanmakuFrameRateOption.allCases.count, isAccessibilitySize: isAccessibilitySize))
        let typeFilterColumns = Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: DanmakuSettingsAccessibilityPolicy.typeFilterColumnCount(isAccessibilitySize: isAccessibilitySize))
        VStack(alignment: .leading, spacing: 12) {
            livePreviewCard
            danmakuCard(style: style) {
                VStack(spacing: 0) {
                    Toggle(
                        "弹幕总开关",
                        isOn: Binding(get: { isDanmakuEnabled }, set: { if isDanmakuEnabled != $0 { toggleDanmaku() } })
                    ).padding(.horizontal, 14).padding(.vertical, 11)
                    danmakuDivider(style: style)
                    Toggle("竖屏时隐藏弹幕", isOn: $hidesDanmakuInPortrait).accessibilityIdentifier(
                        "ui.videoDetail.sheet.danmakuSettings.hidesInPortrait"
                    ).padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            danmakuCard(style: style) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("显示区域").font(.subheadline)
                            Spacer()
                            Text(kit.displayArea.title).font(.caption.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                        }
                        LazyVGrid(columns: areaColumns, spacing: 6) {
                            ForEach(areaPresets, id: \.title) { preset in
                                let isSelected = abs(kit.displayArea.fraction - preset.area.fraction) < 0.06
                                Button {
                                    updateKitSettings { $0.displayArea = preset.area }
                                } label: {
                                    Text(preset.title).font(.caption.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                        .lineLimit(1).minimumScaleFactor(0.85)
                                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 38).background(
                                            isSelected ? style.activePillBackground : style.pillBackground,
                                            in: Capsule())
                                }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }.padding(14)
                    danmakuDivider(style: style)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("同屏上限").font(.subheadline)
                            Spacer()
                            Text(kit.maxVisibleCountTitle).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Button("重置") {
                                updateKitSettings {
                                    $0.maxVisibleCount = DanmakuKitRenderSettings.defaultMaxVisibleCount
                                }
                            }.font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 8)
                                .frame(minHeight: 36).contentShape(Rectangle()).buttonStyle(.plain).accessibilityLabel(
                                    "重置同屏弹幕上限为 \(DanmakuKitRenderSettings.defaultMaxVisibleCount) 条")
                        }
                        Slider(
                            value: Binding(
                                get: { Double(kit.normalizedMaxVisibleCount) },
                                set: { value in
                                    updateKitSettings {
                                        $0.maxVisibleCount = DanmakuKitRenderSettings.clampedMaxVisibleCount(
                                            Int(value.rounded()))
                                    }
                                }),
                            in: Double(
                                DanmakuKitRenderSettings.minimumVisibleCount)...Double(
                                    DanmakuKitRenderSettings.unlimitedVisibleCountValue), step: 10
                        ).accessibilityIdentifier("ui.danmakuKit.settings.maxVisibleCount").accessibilityLabel("同屏弹幕上限")
                            .accessibilityValue(kit.maxVisibleCountTitle)
                    }.padding(14)
                    danmakuDivider(style: style)
                    Toggle("海量弹幕（轨道满时仍显示）", isOn: kitBinding(\.allowsDanmakuOverlap)).padding(.horizontal, 14).padding(
                        .vertical, 11)
                    danmakuDivider(style: style)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("弹幕帧率").font(.subheadline)
                            Spacer()
                            Text(kit.preferredFrameRate.title).font(.caption).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: frameRateColumns, spacing: 6) {
                            ForEach(DanmakuFrameRateOption.allCases) { option in
                                let isSelected = kit.preferredFrameRate == option
                                Button {
                                    updateKitSettings { $0.preferredFrameRate = option }
                                } label: {
                                    Text(option.title).font(.caption.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                                        .lineLimit(1).minimumScaleFactor(0.85)
                                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 38).background(
                                            isSelected ? style.activePillBackground : style.pillBackground,
                                            in: Capsule())
                                }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }.accessibilityIdentifier("ui.danmakuKit.settings.frameRate")
                    }.padding(14)
                    danmakuDivider(style: style)
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("智能防挡人像", isOn: kitBinding(\.enablesSmartMask)).accessibilityIdentifier(
                            "ui.danmakuKit.settings.smartMask"
                        )
                        Text("使用 B 站云端防挡遮罩，保护人物主体不被弹幕遮挡").font(.caption2).foregroundStyle(.secondary)
                    }.padding(.horizontal, 14).padding(.vertical, 10)
                    danmakuDivider(style: style)
                    Toggle("合并重复弹幕", isOn: kitBinding(\.mergesDuplicateDanmaku)).accessibilityIdentifier(
                        "ui.danmakuKit.settings.mergeDuplicates"
                    ).padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            danmakuCard(style: style) {
                VStack(alignment: .leading, spacing: 0) {
                    DanmakuSettingsSlider(
                        title: "字体大小", systemImage: "textformat.size", value: kitBinding(\.fontScale),
                        range: 0.7...1.45, step: 0.05, valueText: "\(Int((kit.fontScale * 100).rounded()))%"
                    ).padding(14)
                    danmakuDivider(style: style)
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("字体粗细").foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "bold").foregroundStyle(.secondary)
                        }.font(.subheadline)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(DanmakuFontWeightOption.allCases) { weight in
                                    let isSelected = kit.fontWeight == weight
                                    Button {
                                        updateKitSettings { $0.fontWeight = weight }
                                    } label: {
                                        Text(weight.title).font(.caption.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary).padding(
                                                .horizontal, 14
                                            ).frame(minHeight: 38).background(
                                                isSelected ? style.activePillBackground : style.pillBackground,
                                                in: Capsule())
                                    }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                        }.accessibilityIdentifier("ui.danmakuKit.settings.fontWeight")
                    }.padding(14)
                    danmakuDivider(style: style)
                    DanmakuSettingsSlider(
                        title: "不透明度", systemImage: "circle.lefthalf.filled", value: kitBinding(\.opacity),
                        range: 0.25...1.0, step: 0.05, valueText: "\(Int((kit.opacity * 100).rounded()))%"
                    ).padding(14)
                }
            }
            danmakuCard(style: style) {
                LazyVGrid(columns: typeFilterColumns, spacing: 8) {
                    typeFilterChip("滚动弹幕", kitBinding(\.enablesFloating), "ui.danmakuKit.settings.floating")
                    typeFilterChip("顶部弹幕", kitBinding(\.enablesTop), "ui.danmakuKit.settings.top")
                    typeFilterChip("底部弹幕", kitBinding(\.enablesBottom), "ui.danmakuKit.settings.bottom")
                    typeFilterChip("屏蔽彩色", kitBinding(\.blocksColorful), "ui.danmakuKit.settings.blockColorful")
                }.padding(12)
            }
            danmakuCard(style: style) {
                VStack(spacing: 0) {
                    Button {
                        if reduceMotion {
                            showsAdvancedTrackLayout.toggle()
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) { showsAdvancedTrackLayout.toggle() }
                        }
                    } label: {
                        HStack {
                            Text("高级轨道布局").font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                                .secondary
                            ).rotationEffect(.degrees(showsAdvancedTrackLayout ? 90 : 0)).accessibilityHidden(true)
                        }.padding(14).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(showsAdvancedTrackLayout ? "已展开" : "已收起")
                    if showsAdvancedTrackLayout {
                        danmakuDivider(style: style)
                        DanmakuSettingsSlider(
                            title: "轨道高度", systemImage: "rectangle.stack", value: kitBinding(\.trackHeight),
                            range: 22...60, step: 2, valueText: "\(Int(kit.trackHeight.rounded())) pt"
                        ).accessibilityIdentifier("ui.danmakuKit.settings.trackHeight").padding(14)
                        danmakuDivider(style: style)
                        DanmakuSettingsSlider(
                            title: "顶部轨道留白", systemImage: "arrow.up.to.line", value: kitBinding(\.topPadding),
                            range: 0...100, step: 4, valueText: "\(Int(kit.topPadding.rounded())) pt"
                        ).accessibilityIdentifier("ui.danmakuKit.settings.topPadding").padding(14)
                        danmakuDivider(style: style)
                        DanmakuSettingsSlider(
                            title: "底部轨道留白", systemImage: "arrow.down.to.line", value: kitBinding(\.bottomPadding),
                            range: 0...100, step: 4, valueText: "\(Int(kit.bottomPadding.rounded())) pt"
                        ).accessibilityIdentifier("ui.danmakuKit.settings.bottomPadding").padding(14)
                    }
                }
            }
        }
    }
    private var livePreviewCard: some View {
        let weight: Font.Weight =
            switch kit.fontWeight {
            case .light: .light
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            case .black: .black
            }
        let fontSize = DanmakuSettingsAccessibilityPolicy.previewFontSize(fontScale: kit.fontScale)
        let secondaryFontSize = DanmakuSettingsAccessibilityPolicy.previewFontSize(
            fontScale: kit.fontScale, multiplier: 0.9)
        return ZStack(alignment: .bottomTrailing) {
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.16, blue: 0.24), Color(red: 0.06, green: 0.09, blue: 0.16)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if isDanmakuEnabled {
                VStack(alignment: .leading, spacing: 5) {
                    if kit.enablesTop {
                        Text("顶部固定弹幕 · 实时预览").font(.system(size: secondaryFontSize, weight: weight))
                            .foregroundStyle(.white.opacity(kit.opacity)).frame(maxWidth: .infinity, alignment: .center)
                    }
                    if kit.enablesFloating {
                        Text("前方高能！这段太帅了 🔥").font(.system(size: fontSize, weight: weight)).foregroundStyle(
                            .white.opacity(kit.opacity))
                        Text(kit.mergesDuplicateDanmaku ? "2333333 梦回开篇 ×6" : "2333333 梦回开篇").font(
                            .system(size: fontSize, weight: weight)
                        ).foregroundStyle(
                            (kit.blocksColorful ? Color.white : Color(red: 1.0, green: 0.84, blue: 0.04)).opacity(
                                kit.opacity)
                        ).padding(.leading, 44)
                    }
                    if !kit.enablesFloating && !kit.enablesTop && kit.enablesBottom {
                        Text("底部弹幕已开启").font(.system(size: secondaryFontSize, weight: weight)).foregroundStyle(
                            .white.opacity(kit.opacity)
                        ).frame(maxWidth: .infinity, alignment: .center)
                    }
                }.shadow(color: .black.opacity(0.85), radius: 1.5, y: 1).padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                Text("弹幕已关闭").font(.caption).foregroundStyle(.white.opacity(0.75)).frame(
                    maxWidth: .infinity, maxHeight: .infinity)
            }
            Text("实时预览 · \(kit.displayArea.title)").font(.caption2.weight(.medium)).foregroundStyle(
                .white.opacity(0.8)
            ).padding(.horizontal, 8).padding(.vertical, 4)
        }.frame(minHeight: 76).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .ignore).accessibilityLabel(
                DanmakuSettingsAccessibilityPolicy.previewSummary(
                    isDanmakuEnabled: isDanmakuEnabled, displayAreaTitle: kit.displayArea.title,
                    fontScale: kit.fontScale, opacity: kit.opacity))
    }
    private func typeFilterChip(_ title: String, _ isOn: Binding<Bool>, _ identifier: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let active = isOn.wrappedValue
        return Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack {
                Text(title).font(.footnote.weight(active ? .semibold : .regular)).foregroundStyle(
                    active ? Color.accentColor : Color.primary
                ).lineLimit(2)
                Spacer()
                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(
                    Color.accentColor
                ).opacity(active ? 1 : 0).accessibilityHidden(true)
            }.padding(.horizontal, 10).padding(.vertical, 9).frame(minHeight: 44).background(
                active ? style.activeTileBackground : style.pillBackground, in: shape
            ).overlay { shape.strokeBorder(active ? style.activeTileBorder : .clear, lineWidth: 0.7) }.contentShape(
                shape)
        }.buttonStyle(.plain).accessibilityValue(active ? "已开启" : "已关闭").accessibilityAddTraits(
            active ? .isSelected : []
        ).accessibilityIdentifier(identifier)
    }
    private func kitBinding<T>(_ keyPath: WritableKeyPath<DanmakuKitRenderSettings, T>) -> Binding<T> {
        Binding(
            get: { settings.danmakuKit[keyPath: keyPath] },
            set: { newValue in updateKitSettings { $0[keyPath: keyPath] = newValue } })
    }
    private func updateKitSettings(_ update: (inout DanmakuKitRenderSettings) -> Void) {
        var next = settings
        var kit = next.danmakuKit
        update(&kit)
        next.danmakuKit = kit
        updateSettings(next)
    }
}
