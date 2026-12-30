import AVFoundation
import Combine
import Foundation
import MediaPlayer
import OSLog
import UIKit

struct PlaybackTransitionSnapshot {
    let image: UIImage
    let isVideoFrame: Bool
    init(image: UIImage, isVideoFrame: Bool = true) {
        self.image = image
        self.isVideoFrame = isVideoFrame
    }
}

nonisolated struct SponsorBlockSkipNotice: Equatable, Sendable, Identifiable {
    let id: UUID
    let segmentID: String
    let categoryTitle: String
    let fromTime: TimeInterval
    let toTime: TimeInterval
    init(
        id: UUID = UUID(),
        segmentID: String,
        categoryTitle: String,
        fromTime: TimeInterval,
        toTime: TimeInterval
    ) {
        self.id = id
        self.segmentID = segmentID
        let trimmed = categoryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.categoryTitle = trimmed.isEmpty ? "空降片段" : trimmed
        self.fromTime = max(fromTime, 0)
        self.toTime = max(toTime, self.fromTime)
    }
    var skippedSeconds: Int { max(1, Int((toTime - fromTime).rounded())) }
    var displayText: String { "已跳过\(categoryTitle)（\(skippedSeconds)秒）" }
    var undoActionTitle: String { "撤回" }
    var accessibilityAnnouncement: String { "已跳过\(categoryTitle) \(skippedSeconds) 秒，可轻点撤回" }
}

nonisolated enum PlayerSponsorBlockSkipFeedbackPolicy {
    static let standardAutoDismissSeconds: TimeInterval = 5.0
    static let assistiveAutoDismissSeconds: TimeInterval = 8.0
    static func autoDismissDuration(isAssistiveTechnologyActive: Bool) -> TimeInterval {
        isAssistiveTechnologyActive ? assistiveAutoDismissSeconds : standardAutoDismissSeconds
    }
}

@MainActor enum PlayerStartupResumePolicy {
    case deferred
    case immediate
}

enum PlaybackRecoveryWatchdogReason: Sendable, Equatable {
    case firstFrame
    case stall
    func delay(for dynamicRange: BiliVideoDynamicRange, environment: PlaybackEnvironment = .current) -> UInt64 {
        let isConservative = environment.shouldPreferConservativePlayback
        switch self {
        case .firstFrame:
            if dynamicRange.isHDR { return isConservative ? 14_000_000_000 : 12_000_000_000 }
            return isConservative ? 5_000_000_000 : 3_500_000_000
        case .stall:
            if dynamicRange.isHDR { return isConservative ? 9_000_000_000 : 7_000_000_000 }
            return isConservative ? 6_000_000_000 : 4_500_000_000
        }
    }
    var logTitle: String {
        switch self {
        case .firstFrame: return "first-frame"
        case .stall: return "stall"
        }
    }
}

struct NavigationAudioSuspension {
    let volume: Float
    let isMuted: Bool
    let resumeTime: TimeInterval
    let shouldResumePlayback: Bool
}

private struct PlayerNowPlayingMetadataFingerprint: Equatable {
    let playerID: ObjectIdentifier
    let title, artist: String
    let artworkURL: URL?
    let durationSeconds: Int?
    let playbackRatePercent: Int
    let playbackState: MPNowPlayingPlaybackState
    let isLiveStream: Bool
    let playbackContentMode: PlayerPlaybackContentMode
    let isInBackgroundWithoutPiP: Bool
    let usesBackgroundAudioDirectHandoff: Bool
}

enum PlayerSystemMediaPresentationPolicy {
    static let publishesNowPlayingInfo = true
    static func continuesPlaybackInBackground(
        playbackContentMode: PlayerPlaybackContentMode, isLiveStream: Bool, backgroundPlaybackEnabled: Bool
    ) -> Bool { playbackContentMode == .audioOnly || backgroundPlaybackEnabled }
    static func mediaType(
        for contentMode: PlayerPlaybackContentMode, isInBackgroundWithoutPiP: Bool = false,
        usesBackgroundAudioDirectHandoff: Bool = false
    ) -> MPNowPlayingInfoMediaType {
        (contentMode == .audioOnly || isInBackgroundWithoutPiP || usesBackgroundAudioDirectHandoff) ? .audio : .video
    }
}

nonisolated enum PlayerAppIdentitySignaturePolicy: Sendable {
    static func parseProvisioningApplicationIdentifier(from data: Data) -> String? {
        guard let startRange = data.range(of: Data("<plist".utf8)),
            let endRange = data.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<data.endIndex)
        else {
            return nil
        }
        let plistData = Data(data[startRange.lowerBound..<endRange.upperBound])
        guard
            let plist = try? PropertyListSerialization.propertyList(
                from: plistData, options: [], format: nil
            ) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any],
            let appID = entitlements["application-identifier"] as? String
        else {
            return nil
        }
        let trimmed = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func isBundleIdentifierMatchingProvisioningAppIdentifier(
        bundleIdentifier: String?,
        provisioningApplicationIdentifier: String?
    ) -> Bool {
        let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let provisioningAppID = provisioningApplicationIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !bundleID.isEmpty, !provisioningAppID.isEmpty else { return true }
        guard let dotIndex = provisioningAppID.firstIndex(of: ".") else { return true }
        let profileAppID = String(provisioningAppID[provisioningAppID.index(after: dotIndex)...])
        guard !profileAppID.isEmpty else { return true }
        if profileAppID == "*" { return true }
        if profileAppID.hasSuffix(".*") {
            return bundleID.hasPrefix(String(profileAppID.dropLast(1)))
        }
        return bundleID == profileAppID
    }

    static let allowsForegroundNowPlayingPrepublication: Bool = {
        let bundleID = Bundle.main.bundleIdentifier
        let provisioningAppID: String? = {
            guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
                let data = try? Data(contentsOf: url)
            else {
                return nil
            }
            return parseProvisioningApplicationIdentifier(from: data)
        }()
        let matches = isBundleIdentifierMatchingProvisioningAppIdentifier(
            bundleIdentifier: bundleID,
            provisioningApplicationIdentifier: provisioningAppID
        )
        if !matches {
            PlayerMetricsLog.logger.info(
                "nowPlaying foreground prepublication disabled due to provisioning mismatch bundleID=\(bundleID ?? "nil", privacy: .public) provisioningAppID=\(provisioningAppID ?? "nil", privacy: .public)"
            )
        }
        return matches
    }()
}

enum PlayerNowPlayingPublicationPolicy {
    static func shouldPublish(
        isActive: Bool, wantsAutoplay: Bool, isPlaying: Bool, isTerminated: Bool, hasPlaybackFailure: Bool,
        playbackContentMode: PlayerPlaybackContentMode = .video, isLiveStream: Bool = false,
        backgroundPlaybackEnabled: Bool = false, isAppInBackground: Bool = false,
        retainsPausedSessionInBackground: Bool = false,
        allowsAutoInlinePictureInPicture: Bool = false,
        isPictureInPictureActive: Bool = false,
        allowsForegroundPrepublication: Bool = PlayerAppIdentitySignaturePolicy.allowsForegroundNowPlayingPrepublication
    ) -> Bool {
        guard PlayerSystemMediaPresentationPolicy.publishesNowPlayingInfo else { return false }
        guard PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
            playbackContentMode: playbackContentMode, isLiveStream: isLiveStream,
            backgroundPlaybackEnabled: backgroundPlaybackEnabled
        ) else {
            return false
        }
        guard !isTerminated && !hasPlaybackFailure && isActive else { return false }
        if isAppInBackground {
            return wantsAutoplay || isPlaying || retainsPausedSessionInBackground
        }
        guard allowsForegroundPrepublication && !allowsAutoInlinePictureInPicture && !isPictureInPictureActive else {
            return false
        }
        return wantsAutoplay || isPlaying
    }
}

@MainActor final class PlayerRemoteControlSession {
    static let shared = PlayerRemoteControlSession()
    private var currentPlayerID: ObjectIdentifier?
    private var remoteCommandRegistrations: [(command: MPRemoteCommand, target: Any)] = []
    private var currentArtworkURL: URL?
    private var currentArtwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var prewarmedArtworkURL: URL?
    private var prewarmedArtwork: MPMediaItemArtwork?
    private var prewarmArtworkTask: Task<Void, Never>?
    private var lastMetadataFingerprint: PlayerNowPlayingMetadataFingerprint?
    private var isReceivingRemoteControlEvents = false
    private var lastNextTrackEnabled, lastPreviousTrackEnabled: Bool?
    var hasActiveSession: Bool { currentPlayerID != nil }
    var hasRegisteredRemoteCommands: Bool { !remoteCommandRegistrations.isEmpty }
    private init() {}
    func activate(for player: PlayerStateViewModel, forceNowPlayingTimeUpdate: Bool = false) {
        guard ActivePlaybackCoordinator.shared.isActive(player) else { return }
        configureRemoteCommandsIfNeeded()
        if !isReceivingRemoteControlEvents {
            UIApplication.shared.beginReceivingRemoteControlEvents()
            isReceivingRemoteControlEvents = true
        }
        let playerID = ObjectIdentifier(player)
        if currentPlayerID != playerID {
            currentPlayerID = playerID
            resetDetailedMetadataCache()
        }
        publishNowPlayingMetadata(for: player, force: forceNowPlayingTimeUpdate)
    }
    func clearIfCurrent(_ player: PlayerStateViewModel) { clearIfCurrentPlayerID(ObjectIdentifier(player)) }
    func clearIfCurrentPlayerID(_ playerID: ObjectIdentifier) {
        guard currentPlayerID == playerID else { return }
        clear()
    }
    func clear() {
        currentPlayerID = nil
        resetDetailedMetadataCache()
        let center = MPRemoteCommandCenter.shared()
        for registration in remoteCommandRegistrations {
            registration.command.removeTarget(registration.target)
            registration.command.isEnabled = false
        }
        remoteCommandRegistrations.removeAll()
        center.playCommand.isEnabled = false
        center.pauseCommand.isEnabled = false
        center.togglePlayPauseCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
        lastNextTrackEnabled = nil
        lastPreviousTrackEnabled = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        if isReceivingRemoteControlEvents {
            UIApplication.shared.endReceivingRemoteControlEvents()
            isReceivingRemoteControlEvents = false
        }
    }
    func prewarmArtworkIfNeeded(for artworkURL: URL?) {
        guard let artworkURL else {
            prewarmArtworkTask?.cancel()
            prewarmArtworkTask = nil
            prewarmedArtworkURL = nil
            prewarmedArtwork = nil
            return
        }
        if prewarmedArtworkURL == artworkURL, prewarmedArtwork != nil || prewarmArtworkTask != nil { return }
        prewarmArtworkTask?.cancel()
        prewarmedArtworkURL = artworkURL
        prewarmedArtwork = nil
        prewarmArtworkTask = Task { @MainActor [weak self] in
            let image = await RemoteImageCache.shared.load(url: artworkURL, scale: 1, targetPixelSize: 720)
            guard let self, !Task.isCancelled, self.prewarmedArtworkURL == artworkURL else { return }
            self.prewarmArtworkTask = nil
            guard let image else { return }
            self.prewarmedArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
    }
    private func publishNowPlayingMetadata(for player: PlayerStateViewModel, force: Bool = false) {
        let playerID = ObjectIdentifier(player)
        guard currentPlayerID == playerID else { return }
        let duration = player.displayDuration.flatMap { $0 > 0 ? $0 : nil }
        let playbackState = player.nowPlayingPlaybackState
        let isInBackgroundWithoutPiP = player.isAppInBackgroundForNowPlaying && !player.isPictureInPictureActive
        let usesBackgroundAudioDirectHandoff = player.usesBackgroundAudioDirectHandoffForNowPlaying
        let fingerprint = PlayerNowPlayingMetadataFingerprint(
            playerID: playerID, title: player.title, artist: player.nowPlayingArtist, artworkURL: player.artworkURL,
            durationSeconds: duration.map { Int($0.rounded()) },
            playbackRatePercent: Int((player.playbackRate.rawValue * 100).rounded()), playbackState: playbackState,
            isLiveStream: player.isNowPlayingLiveStream, playbackContentMode: player.playbackContentMode,
            isInBackgroundWithoutPiP: isInBackgroundWithoutPiP,
            usesBackgroundAudioDirectHandoff: usesBackgroundAudioDirectHandoff)
        let commandCenter = MPRemoteCommandCenter.shared()
        let nextEnabled = player.canRequestNextTrack
        if lastNextTrackEnabled != nextEnabled {
            commandCenter.nextTrackCommand.isEnabled = nextEnabled
            lastNextTrackEnabled = nextEnabled
        }
        let previousEnabled = player.canRequestPreviousTrack
        if lastPreviousTrackEnabled != previousEnabled {
            commandCenter.previousTrackCommand.isEnabled = previousEnabled
            lastPreviousTrackEnabled = previousEnabled
        }
        updateArtworkIfNeeded(for: player)
        guard force || fingerprint != lastMetadataFingerprint else { return }
        lastMetadataFingerprint = fingerprint
        let effectiveRate = playbackState == .playing ? max(player.playbackRate.rawValue, 0) : 0
        var info: [String: Any] = [MPMediaItemPropertyTitle: player.title.isEmpty ? "CiliCili" : player.title,
            MPMediaItemPropertyArtist: player.nowPlayingArtist, MPNowPlayingInfoPropertyPlaybackRate: effectiveRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: max(player.playbackRate.rawValue, 0),
            MPNowPlayingInfoPropertyMediaType: PlayerSystemMediaPresentationPolicy.mediaType(
                for: player.playbackContentMode, isInBackgroundWithoutPiP: isInBackgroundWithoutPiP,
                usesBackgroundAudioDirectHandoff: usesBackgroundAudioDirectHandoff).rawValue, ]
        if player.isNowPlayingLiveStream {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        } else if let duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = min(max(player.currentTime, 0), duration)
        }
        if let currentArtwork { info[MPMediaItemPropertyArtwork] = currentArtwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playbackState
    }
    private func updateArtworkIfNeeded(for player: PlayerStateViewModel) {
        guard let artworkURL = player.artworkURL else {
            guard currentArtworkURL != nil || currentArtwork != nil else { return }
            currentArtworkURL = nil
            currentArtwork = nil
            artworkTask?.cancel()
            artworkTask = nil
            return }
        guard currentArtworkURL != artworkURL else { return }
        currentArtworkURL = artworkURL
        artworkTask?.cancel()
        if prewarmedArtworkURL == artworkURL, let prewarmedArtwork {
            currentArtwork = prewarmedArtwork
            artworkTask = nil
            return
        }
        currentArtwork = nil
        let playerID = ObjectIdentifier(player)
        artworkTask = Task { @MainActor [weak self, weak player] in
            let image = await RemoteImageCache.shared.load(url: artworkURL, scale: 1, targetPixelSize: 720)
            guard let self, !Task.isCancelled, let image else { return }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            if self.prewarmedArtworkURL == nil || self.prewarmedArtworkURL == artworkURL {
                self.prewarmedArtworkURL = artworkURL
                self.prewarmedArtwork = artwork
            }
            guard let player, self.currentPlayerID == playerID, self.currentArtworkURL == artworkURL else { return }
            self.currentArtwork = artwork
            self.publishNowPlayingMetadata(for: player, force: true)
        }
    }
    private func resetDetailedMetadataCache() {
        currentArtworkURL = nil
        currentArtwork = nil
        artworkTask?.cancel()
        artworkTask = nil
        lastMetadataFingerprint = nil
    }
    private func registerCommand(_ command: MPRemoteCommand, isEnabled: Bool = true,
        action: @escaping @MainActor (PlayerStateViewModel) -> Void) {
        command.isEnabled = isEnabled
        let target = command.addTarget { _ in
                Task { @MainActor in
                    if let player = ActivePlaybackCoordinator.shared.currentActivePlayer() { action(player) }
                }
                return .success
            }
        remoteCommandRegistrations.append((command: command, target: target))
    }
    private func configureRemoteCommandsIfNeeded() {
        guard remoteCommandRegistrations.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        registerCommand(center.playCommand) { $0.play() }
        registerCommand(center.pauseCommand) { $0.pause() }
        registerCommand(center.togglePlayPauseCommand) { $0.togglePlayback() }
        registerCommand(center.skipForwardCommand) { $0.seek(by: 15) }
        registerCommand(center.skipBackwardCommand) { $0.seek(by: -15) }
        registerCommand(center.nextTrackCommand, isEnabled: false) { $0.requestNextTrack() }
        registerCommand(center.previousTrackCommand, isEnabled: false) { $0.requestPreviousTrack() }
        center.changePlaybackPositionCommand.isEnabled = true
        let seekTarget = center.changePlaybackPositionCommand.addTarget { event in
                guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                Task { @MainActor in
                    guard let player = ActivePlaybackCoordinator.shared.currentActivePlayer(),
                        let duration = player.displayDuration, duration > 0 else { return }
                    player.seek(to: min(max(event.positionTime / duration, 0), 1))
                }
                return .success
            }
        remoteCommandRegistrations.append((command: center.changePlaybackPositionCommand, target: seekTarget))
    }
}

@MainActor enum PlayerSystemMediaControls {
    static func clear() { PlayerRemoteControlSession.shared.clear() }
    static var hasActiveNowPlayingSession: Bool { PlayerRemoteControlSession.shared.hasActiveSession }
    static var hasRegisteredRemoteCommands: Bool { PlayerRemoteControlSession.shared.hasRegisteredRemoteCommands }
}

enum PlayerScrubInteractionSource: String, Sendable {
    case nativeProgress = "native"
    case surfaceGesture = "surface"
    case pinnedProgress = "pinned"
}

@MainActor final class PlayerPlaybackClock: ObservableObject {
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval?
    @Published private(set) var seekPreviewProgress: Double?
    var progress: Double {
        guard let duration, duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }
    var displayProgress: Double { seekPreviewProgress ?? progress }
    var displayCurrentTime: TimeInterval {
        guard let seekPreviewProgress, let duration, duration > 0 else { return currentTime }
        return min(max(seekPreviewProgress, 0), 1) * duration
    }
    func update(time: TimeInterval? = nil, duration: TimeInterval? = nil, force: Bool = false) {
        let nextTime = max(time ?? currentTime, 0)
        let nextDuration = duration
        let durationChanged: Bool
        if let currentDuration = self.duration, let nextDuration {
            durationChanged = abs(currentDuration - nextDuration) >= 0.5
        } else { durationChanged = self.duration != nil || nextDuration != nil }
        if force || durationChanged { self.duration = nextDuration }
        if force || abs(currentTime - nextTime) >= 0.2 || (currentTime <= 0 && nextTime > 0) { currentTime = nextTime }
    }
    func reset() {
        currentTime = 0
        duration = nil
        seekPreviewProgress = nil
    }
    func updateSeekPreview(progress: Double, force: Bool = false) {
        let clamped = min(max(progress, 0), 1)
        guard force || seekPreviewProgress != clamped else { return }
        seekPreviewProgress = clamped
    }
    func clearSeekPreview() { seekPreviewProgress = nil }
}

@MainActor final class PlayerDiagnosticsStore: ObservableObject {
    @Published private(set) var engineDiagnostics: PlayerEngineDiagnostics = .empty
    @Published private(set) var prepareElapsedMilliseconds: Int?
    @Published private(set) var firstFrameElapsedMilliseconds: Int?
    @Published private(set) var bufferingCount = 0
    @Published private(set) var lastBufferingElapsedMilliseconds: Int?
    @Published private(set) var recoveryAttemptCount = 0
    @Published private(set) var lastFailureReason: HLSBridgeFailureReason?

    func setEngineDiagnostics(_ value: PlayerEngineDiagnostics) {
        guard engineDiagnostics != value else { return }
        engineDiagnostics = value
    }
    func setPrepareElapsedMilliseconds(_ value: Int?) {
        guard prepareElapsedMilliseconds != value else { return }
        prepareElapsedMilliseconds = value
    }
    func setFirstFrameElapsedMilliseconds(_ value: Int?) {
        guard firstFrameElapsedMilliseconds != value else { return }
        firstFrameElapsedMilliseconds = value
    }
    func setBufferingCount(_ value: Int) {
        guard bufferingCount != value else { return }
        bufferingCount = value
    }
    func incrementBufferingCount() {
        bufferingCount += 1
    }
    func setLastBufferingElapsedMilliseconds(_ value: Int?) {
        guard lastBufferingElapsedMilliseconds != value else { return }
        lastBufferingElapsedMilliseconds = value
    }
    func setRecoveryAttemptCount(_ value: Int) {
        guard recoveryAttemptCount != value else { return }
        recoveryAttemptCount = value
    }
    func incrementRecoveryAttemptCount() {
        recoveryAttemptCount += 1
    }
    func setLastFailureReason(_ value: HLSBridgeFailureReason?) {
        guard lastFailureReason != value else { return }
        lastFailureReason = value
    }
}

@MainActor final class PlayerLoadingProgressStore: ObservableObject {
    @Published private(set) var loadingProgress: Double = 0.08

    func setLoadingProgress(_ value: Double) {
        guard loadingProgress != value else { return }
        loadingProgress = value
    }
}

@MainActor final class PlayerAirPlayStateStore: ObservableObject {
    @Published private(set) var isSwitchingAirPlayDirectStream = false
    @Published private(set) var isUsingAirPlayDirectStream = false
    @Published private(set) var airPlayDirectStreamErrorMessage: String?
    @Published private(set) var airPlayDirectStreamQuality: Int?
    @Published private(set) var airPlayDirectStreamQualityTitle: String?
    @Published private(set) var airPlayAvailableQualities: [CastQualityOption] = []
    @Published private(set) var suppressesAutomaticAirPlayExternalPlayback = false

    func setIsSwitchingAirPlayDirectStream(_ value: Bool) {
        guard isSwitchingAirPlayDirectStream != value else { return }
        isSwitchingAirPlayDirectStream = value
    }
    func setIsUsingAirPlayDirectStream(_ value: Bool) {
        guard isUsingAirPlayDirectStream != value else { return }
        isUsingAirPlayDirectStream = value
    }
    func setAirPlayDirectStreamErrorMessage(_ value: String?) {
        guard airPlayDirectStreamErrorMessage != value else { return }
        airPlayDirectStreamErrorMessage = value
    }
    func setAirPlayDirectStreamQuality(_ value: Int?) {
        guard airPlayDirectStreamQuality != value else { return }
        airPlayDirectStreamQuality = value
    }
    func setAirPlayDirectStreamQualityTitle(_ value: String?) {
        guard airPlayDirectStreamQualityTitle != value else { return }
        airPlayDirectStreamQualityTitle = value
    }
    func setAirPlayAvailableQualities(_ value: [CastQualityOption]) {
        guard airPlayAvailableQualities != value else { return }
        airPlayAvailableQualities = value
    }
    func setSuppressesAutomaticAirPlayExternalPlayback(_ value: Bool) {
        guard suppressesAutomaticAirPlayExternalPlayback != value else { return }
        suppressesAutomaticAirPlayExternalPlayback = value
    }
    func resetForStop() {
        setIsSwitchingAirPlayDirectStream(false)
        setIsUsingAirPlayDirectStream(false)
        setAirPlayDirectStreamErrorMessage(nil)
        setAirPlayDirectStreamQuality(nil)
        setAirPlayDirectStreamQualityTitle(nil)
        setAirPlayAvailableQualities([])
        setSuppressesAutomaticAirPlayExternalPlayback(false)
    }
}

nonisolated enum PlayerPlaybackPollingPolicy {
    static func refreshInterval(
        isUserSeeking: Bool, isTransitional: Bool, hasActiveSponsorBlock: Bool, isActivelyPlaying: Bool,
        playbackRate: Double, isPowerConstrained: Bool
    ) -> TimeInterval {
        if isUserSeeking { return 0.04 }
        if isTransitional { return 0.35 }
        if hasActiveSponsorBlock { return 0.5 }
        if isActivelyPlaying {
            if playbackRate > 1.15 { return 0.9 }
            return isPowerConstrained ? 1.5 : 1.2
        }
        return isPowerConstrained ? 8.0 : 5.0
    }
    static func timerTolerance(for interval: TimeInterval) -> TimeInterval {
        if interval <= 0.05 { return 0.01 }
        return min(0.8, max(0.05, interval * 0.25))
    }
}
