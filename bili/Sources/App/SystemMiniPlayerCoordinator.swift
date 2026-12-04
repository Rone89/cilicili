import AVKit
import Foundation
import UIKit

@MainActor final class PictureInPictureRestoreCoordinator {
    static let shared = PictureInPictureRestoreCoordinator()
    var restoreHandler: ((VideoItem) async -> Bool)?
    var restoreLiveRoomHandler: ((LiveRoom) async -> Bool)?
    private var pendingRestore: (videoID: String, token: UUID, task: Task<Bool, Never>)?
    private init() {}
    func restorePlaybackUI(for video: VideoItem) async -> Bool {
        if let pendingRestore, pendingRestore.videoID == video.id { return await pendingRestore.task.value }
        guard let restoreHandler else { return false }
        let token = UUID()
        let task = Task { @MainActor in await restoreHandler(video) }
        pendingRestore = (video.id, token, task)
        let didRestore = await task.value
        if pendingRestore?.token == token { pendingRestore = nil }
        return didRestore
    }
    func restoreLiveRoomUI(for room: LiveRoom) async -> Bool {
        guard let restoreLiveRoomHandler else { return false }
        return await restoreLiveRoomHandler(room)
    }
}

@MainActor final class SystemMiniPlayerCoordinator {
    static let shared = SystemMiniPlayerCoordinator()
    struct RetainedSession {
        let video: VideoItem
        let selectedCID: Int?
        let playVariants: [PlayVariant]
        let selectedPlayVariant: PlayVariant?
        let currentPlayURLData: PlayURLData?
        let isDanmakuEnabled, hasResolvedDetailMetadata: Bool
        let stablePlayerIdentity: String?
        let playerViewModel: PlayerStateViewModel
        let recordsPlaybackHistory: Bool
        let api: BiliAPIClient
        let libraryStore: LibraryStore
        var liveRoom: LiveRoom? = nil
        var isRestoringUserInterface = false
        var hasPictureInPictureStarted = false
    }
    private let stagingHostView = SystemMiniPlayerStagingView()
    private(set) var activeSession: RetainedSession?
    private var retiringSession: (playerViewModel: PlayerStateViewModel, fallbackTask: Task<Void, Never>)?
    var supportsPictureInPicture: () -> Bool = { AVPictureInPictureController.isPictureInPictureSupported() }
    var onStartPictureInPicture: ((PlayerStateViewModel, @escaping @MainActor () -> Void) -> Void)?
    var onAttachStagingSurface: ((SystemMiniPlayerStagingView, PlayerStateViewModel, CGRect?, Bool) -> Void)?
    var onDetachStagingSurface: ((SystemMiniPlayerStagingView, PlayerStateViewModel?) -> Void)?
    private init() {}
    func hasRetainedSession(for targetVideo: VideoItem) -> Bool {
        guard let session = activeSession, session.liveRoom == nil else { return false }
        return Self.matches(session: session, targetVideo: targetVideo)
    }
    func hasRetainedLiveSession(for roomID: Int) -> Bool { activeSession?.liveRoom?.roomID == roomID }
    func claimLiveSessionIfMatching(roomID: Int) -> RetainedSession? {
        claimMatchingSession { $0.liveRoom?.roomID == roomID }
    }
    func claimSessionIfMatching(for targetVideo: VideoItem) -> RetainedSession? {
        claimMatchingSession { Self.matches(session: $0, targetVideo: targetVideo) }
    }
    private func claimMatchingSession(_ predicate: (RetainedSession) -> Bool) -> RetainedSession? {
        guard let session = activeSession else { return nil }
        guard predicate(session) else {
            stopActiveMiniPlayer()
            return nil
        }
        activeSession = nil
        let player = session.playerViewModel
        player.onPictureInPictureDidStart = nil
        player.onPictureInPictureDidStop = nil
        player.onPictureInPictureFailedToStart = nil
        player.beginSurfaceMigrationHold()
        detachStagingContainer(for: player, waitsForAdoptedSurfaceAttachment: true)
        return session
    }
    func canStartMiniPlayer(for playerViewModel: PlayerStateViewModel?) -> Bool {
        guard let playerViewModel, supportsPictureInPicture() else { return false }
        return playerViewModel.isEligibleForExitPictureInPicture
    }
    @discardableResult func beginMiniPlayer(
        with session: RetainedSession, preferredFrameInWindow: CGRect? = nil, preferredWindow: UIWindow? = nil
    ) -> Bool {
        guard canStartMiniPlayer(for: session.playerViewModel) else { return false }
        stopActiveMiniPlayer()
        let player = session.playerViewModel
        activeSession = session
        let allowsAutoInline = session.libraryStore.pictureInPictureEnabled
        if let onAttachStagingSurface {
            onAttachStagingSurface(stagingHostView, player, preferredFrameInWindow, allowsAutoInline)
        } else {
            attachDefaultStagingSurface(
                for: player, preferredFrameInWindow: preferredFrameInWindow, preferredWindow: preferredWindow,
                allowsAutomaticInline: allowsAutoInline)
        }
        configureRetainedCallbacks(for: player)
        let onFailure: @MainActor () -> Void = { [weak self, weak player] in
            if let self, let player { self.stopMiniPlayer(ifCurrentPlayer: player) }
        }
        if let onStartPictureInPicture {
            onStartPictureInPicture(player, onFailure)
        } else {
            player.startPictureInPictureForMiniPlayer(onFailure: onFailure)
        }
        return true
    }
    func prepareForOpeningVideo(_ targetVideo: VideoItem) {
        if let session = activeSession, !Self.matches(session: session, targetVideo: targetVideo) {
            stopActiveMiniPlayer()
        }
    }
    func prepareForOpeningLiveRoom(_ targetRoom: LiveRoom) {
        if let session = activeSession, session.liveRoom?.roomID != targetRoom.roomID { stopActiveMiniPlayer() }
    }
    func stopActiveMiniPlayer() {
        finalizeRetiringSessionImmediately()
        guard let session = activeSession else {
            detachStagingContainer(for: nil)
            return
        }
        activeSession = nil
        let player = session.playerViewModel
        PlayerMetricsLog.diagnostic(
            "miniPlayer stop id=\(session.video.bvid) started=\(session.hasPictureInPictureStarted) pipActive=\(player.isPictureInPictureActive)"
        )
        player.onPictureInPictureDidStart = nil
        player.onPictureInPictureDidStop = nil
        player.onPictureInPictureFailedToStart = nil
        player.restoreUserInterfaceForPictureInPictureStop = nil
        if session.recordsPlaybackHistory {
            VideoDetailViewModel.flushPlaybackHistoryProgress(
                video: session.video, cid: session.selectedCID ?? session.video.cid, resumeTime: player.currentTime,
                libraryStore: session.libraryStore, api: session.api)
        }
        player.stopPictureInPictureIfNeeded()
        if player.isPictureInPictureActive {
            player.pauseForNavigation()
            ActivePlaybackCoordinator.shared.deactivate(player)
            stagingHostView.alpha = 0.001
            player.onPictureInPictureDidStop = { [weak self, weak player] in
                if let self, let player { self.finalizeRetiringSessionIfMatching(player) }
            }
            let fallbackTask = Task { @MainActor [weak self, weak player] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, let player, !Task.isCancelled else { return }
                self.finalizeRetiringSessionIfMatching(player)
            }
            retiringSession = (player, fallbackTask)
            return
        }
        player.stop(reason: .navigation)
        detachStagingContainer(for: player)
    }
    private func finalizeRetiringSessionIfMatching(_ player: PlayerStateViewModel) {
        if retiringSession?.playerViewModel === player { finalizeRetiringSessionImmediately() }
    }
    private func finalizeRetiringSessionImmediately() {
        guard let retiringSession else { return }
        self.retiringSession = nil
        retiringSession.fallbackTask.cancel()
        retiringSession.playerViewModel.onPictureInPictureDidStop = nil
        retiringSession.playerViewModel.stop(reason: .navigation)
        detachStagingContainer(for: retiringSession.playerViewModel)
    }
    private func stopMiniPlayer(ifCurrentPlayer player: PlayerStateViewModel) {
        if activeSession?.playerViewModel === player { stopActiveMiniPlayer() }
    }
    private func configureRetainedCallbacks(for player: PlayerStateViewModel) {
        player.onPictureInPictureDidStart = { [weak self, weak player] in
            guard let self, let player, var session = self.activeSession, session.playerViewModel === player else {
                return
            }
            session.hasPictureInPictureStarted = true
            self.activeSession = session
            PlayerMetricsLog.diagnostic("miniPlayer pipDidStart id=\(session.video.bvid)")
            UIView.performWithoutAnimation {
                self.stagingHostView.alpha = 0.015
                self.stagingHostView.superview?.sendSubviewToBack(self.stagingHostView)
            }
        }
        player.restoreUserInterfaceForPictureInPictureStop = { [weak self, weak player] in
            guard let self, let player, var session = self.activeSession, session.playerViewModel === player else {
                PlayerMetricsLog.diagnostic("miniPlayer restoreUIIgnoredNoMatchingSession")
                return false
            }
            PlayerMetricsLog.diagnostic(
                "miniPlayer restoreUIRequested id=\(session.video.bvid) started=\(session.hasPictureInPictureStarted) pipActive=\(player.isPictureInPictureActive)"
            )
            guard session.hasPictureInPictureStarted else {
                PlayerMetricsLog.diagnostic("miniPlayer restoreUISkippedBeforeStart id=\(session.video.bvid)")
                Task { @MainActor [weak self, weak player] in
                    await Task.yield()
                    guard let self, let player, let current = self.activeSession, current.playerViewModel === player,
                        !current.hasPictureInPictureStarted, !player.isPictureInPictureActive
                    else { return }
                    self.stopMiniPlayer(ifCurrentPlayer: player)
                }
                return false
            }
            session.isRestoringUserInterface = true
            self.activeSession = session
            let didRestore =
                if let liveRoom = session.liveRoom {
                    await PictureInPictureRestoreCoordinator.shared.restoreLiveRoomUI(for: liveRoom)
                } else { await PictureInPictureRestoreCoordinator.shared.restorePlaybackUI(for: session.video) }
            PlayerMetricsLog.diagnostic(
                "miniPlayer restoreUICompleted id=\(session.video.bvid) didRestore=\(didRestore)")
            if !didRestore {
                if var latest = self.activeSession, latest.playerViewModel === player {
                    latest.isRestoringUserInterface = false
                    self.activeSession = latest
                }
                self.stopMiniPlayer(ifCurrentPlayer: player)
            }
            return didRestore
        }
        player.onPictureInPictureDidStop = { [weak self, weak player] in
            guard let self, let player, let session = self.activeSession, session.playerViewModel === player,
                !session.isRestoringUserInterface
            else { return }
            self.stopMiniPlayer(ifCurrentPlayer: player)
        }
        player.onPictureInPictureFailedToStart = { [weak self, weak player] in
            if let self, let player { self.stopMiniPlayer(ifCurrentPlayer: player) }
        }
    }
    private func attachDefaultStagingSurface(
        for player: PlayerStateViewModel, preferredFrameInWindow: CGRect?, preferredWindow: UIWindow?,
        allowsAutomaticInline: Bool
    ) {
        if let targetWindow = preferredWindow ?? activeKeyWindow() {
            if stagingHostView.superview !== targetWindow {
                stagingHostView.removeFromSuperview()
                targetWindow.addSubview(stagingHostView)
            } else {
                targetWindow.bringSubviewToFront(stagingHostView)
            }
            let targetFrame: CGRect
            if let preferredFrameInWindow, preferredFrameInWindow.width > 16, preferredFrameInWindow.height > 16 {
                targetFrame = preferredFrameInWindow
            } else {
                let width = max(targetWindow.bounds.width, 320)
                targetFrame = CGRect(x: 0, y: targetWindow.safeAreaInsets.top, width: width, height: width * 9.0 / 16.0)
            }
            UIView.performWithoutAnimation {
                stagingHostView.frame = targetFrame
                stagingHostView.alpha = 1.0
                stagingHostView.isHidden = false
                stagingHostView.layoutIfNeeded()
            }
        }
        player.beginSurfaceMigrationHold()
        player.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticInline)
        player.setPictureInPictureEnabled(true)
        let surface = stagingHostView.surfaceView
        surface.configureBoundsRefresh(for: player, synchronously: true)
        surface.setAutomaticPictureInPictureFromInlineAllowed(allowsAutomaticInline)
        surface.setPictureInPictureEnabled(true)
        surface.setShowsSystemPlaybackControls(false)
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: false)
        player.attachSurface(
            surface, prefersNativePlaybackControls: false, preservesReadinessDuringSurfaceHandoff: true)
        player.endSurfaceMigrationHold()
        surface.setNeedsLayout()
        surface.invalidateVideoLayout()
        stagingHostView.layoutIfNeeded()
    }
    private func detachStagingContainer(
        for player: PlayerStateViewModel?, waitsForAdoptedSurfaceAttachment: Bool = false
    ) {
        if let onDetachStagingSurface {
            onDetachStagingSurface(stagingHostView, player)
            return
        }
        let staging = stagingHostView
        guard waitsForAdoptedSurfaceAttachment else {
            if let player, !player.isTerminated {
                player.detachSurface(staging.surfaceView, preservesReadinessDuringSurfaceHandoff: true)
            }
            staging.surfaceView.detachPlayerSurface(preservingReadinessDuringSurfaceHandoff: true)
            staging.alpha = 1.0
            staging.removeFromSuperview()
            return
        }
        Task { @MainActor in
            for _ in 0..<25 {
                await Task.yield()
                guard self.activeSession == nil else { return }
                let stillBound = player.map { staging.surfaceView.isBound(to: $0) } ?? false
                let hasPlayerLayer =
                    staging.surfaceView.drawableView.layer.sublayers?.contains { $0 is AVPlayerLayer } == true
                if !stillBound && !hasPlayerLayer { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            guard self.activeSession == nil else { return }
            if let player, !player.isTerminated, staging.surfaceView.isBound(to: player) {
                player.detachSurface(staging.surfaceView, preservesReadinessDuringSurfaceHandoff: true)
            }
            staging.alpha = 1.0
            staging.removeFromSuperview()
        }
    }
    private func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first
    }
    static func matches(session: RetainedSession, targetVideo: VideoItem) -> Bool {
        if !targetVideo.bvid.isEmpty || !session.video.bvid.isEmpty {
            guard targetVideo.bvid == session.video.bvid else { return false }
        } else if let targetAID = targetVideo.aid, let sessionAID = session.video.aid {
            guard targetAID == sessionAID else { return false }
        } else {
            return targetVideo.id == session.video.id
        }
        if let targetCID = targetVideo.cid, let sessionCID = session.selectedCID { return targetCID == sessionCID }
        return true
    }
    #if DEBUG
        func resetForTesting() {
            stopActiveMiniPlayer()
            supportsPictureInPicture = { AVPictureInPictureController.isPictureInPictureSupported() }
            onStartPictureInPicture = nil
            onAttachStagingSurface = nil
            onDetachStagingSurface = nil
        }
    #endif
}

@MainActor final class SystemMiniPlayerStagingView: UIView {
    let surfaceView = VideoSurfaceContainerView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        surfaceView.backgroundColor = .black
        surfaceView.disablesImplicitLayoutAnimations = true
        surfaceView.configureSurfaceHandoff(usesLiveSurfaceDuringLayoutTransition: true, isLayoutTransitioning: true)
        surfaceView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surfaceView)
        NSLayoutConstraint.activate([
            surfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            surfaceView.trailingAnchor.constraint(equalTo: trailingAnchor),
            surfaceView.topAnchor.constraint(equalTo: topAnchor),
            surfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
}
