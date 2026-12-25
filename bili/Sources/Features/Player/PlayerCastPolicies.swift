import AVKit
import Combine
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - Cast Console Presentation Policy (Pure & Unit-Testable)

nonisolated enum PlayerCastActiveRoute: Equatable, Sendable {
    case none
    case dlna(deviceName: String)
    case airPlay(routeName: String)

    var isActive: Bool {
        if case .none = self { return false }
        return true
    }

    var isDLNA: Bool {
        if case .dlna = self { return true }
        return false
    }

    var isAirPlay: Bool {
        if case .airPlay = self { return true }
        return false
    }

    var deviceName: String? {
        switch self {
        case .none: return nil
        case .dlna(let name): return name
        case .airPlay(let name): return name
        }
    }

    var protocolBadge: String? {
        switch self {
        case .none: return nil
        case .dlna: return "DLNA"
        case .airPlay: return "AirPlay"
        }
    }
}

nonisolated struct PlayerCastRouteHeaderPresentation: Equatable, Sendable {
    let iconSystemName: String
    let title: String
    let trailingBadge: String?
}

nonisolated struct PlayerCastQualityResolutionResult: Equatable, Sendable {
    let effectiveQuality: Int?
    let effectiveTitle: String?
    let wasDowngraded: Bool
    let feedbackMessage: String?
}

nonisolated enum PlayerCastQualityPolicy {
    static func evaluateSwitchResult(
        requestedQuality: Int?,
        actualQuality: Int?,
        actualTitle: String?,
        availableQualities: [CastQualityOption],
        isLive: Bool
    ) -> PlayerCastQualityResolutionResult {
        let resolvedQN = (actualQuality ?? 0) > 0 ? actualQuality : ((requestedQuality ?? 0) > 0 ? requestedQuality : nil)
        let matchedTitle = resolvedQN.flatMap { qn in
            availableQualities.first(where: { $0.qn == qn })?.title
        }
        let cleanedActual = actualTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle: String? = if let cleanedActual, !cleanedActual.isEmpty {
            cleanedActual
        } else if let matchedTitle, !matchedTitle.isEmpty {
            matchedTitle
        } else if let resolvedQN, resolvedQN > 0 {
            isLive ? LiveStreamQuality.defaultTitle(for: resolvedQN) : CastQualityOption.defaultVODTitle(for: resolvedQN)
        } else {
            nil
        }

        let wasDowngraded: Bool = if let requestedQuality, requestedQuality > 0,
                                     let actualQuality, actualQuality > 0
        {
            requestedQuality != actualQuality
        } else {
            false
        }

        let feedback: String? = if wasDowngraded, let effectiveTitle, !effectiveTitle.isEmpty {
            "当前片源/账号实际已切换为 \(effectiveTitle)"
        } else {
            nil
        }

        return PlayerCastQualityResolutionResult(
            effectiveQuality: resolvedQN,
            effectiveTitle: effectiveTitle,
            wasDowngraded: wasDowngraded,
            feedbackMessage: feedback
        )
    }

    static func mergedAvailableQualities(
        preferred: [CastQualityOption],
        fallback: [CastQualityOption],
        currentQuality: Int?,
        currentTitle: String?,
        isLive: Bool
    ) -> [CastQualityOption] {
        var base = preferred.isEmpty ? fallback : preferred
        if let qn = currentQuality, qn > 0, !base.contains(where: { $0.qn == qn }) {
            let cleaned = currentTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (cleaned?.isEmpty == false ? cleaned : nil)
                ?? (isLive ? LiveStreamQuality.defaultTitle(for: qn) : CastQualityOption.defaultVODTitle(for: qn))
            base.append(CastQualityOption(qn: qn, title: resolvedTitle))
        }
        return CastQualityOption.normalized(base)
    }
}

nonisolated struct PlayerCastDisplayedMedia: Equatable, Sendable {
    let title: String
    let authorName: String?
    let qualityTitle: String?
    let actualQuality: Int?
    let availableQualities: [CastQualityOption]
    let coverURL: URL?
    let coverFallbackURL: URL?
    let isLive: Bool
    let isDifferentFromCurrentPage: Bool

    init(
        title: String,
        authorName: String?,
        qualityTitle: String?,
        actualQuality: Int? = nil,
        availableQualities: [CastQualityOption] = [],
        coverURL: URL?,
        coverFallbackURL: URL?,
        isLive: Bool,
        isDifferentFromCurrentPage: Bool
    ) {
        self.title = title
        self.authorName = authorName
        self.qualityTitle = qualityTitle
        self.actualQuality = actualQuality
        self.availableQualities = availableQualities
        self.coverURL = coverURL
        self.coverFallbackURL = coverFallbackURL
        self.isLive = isLive
        self.isDifferentFromCurrentPage = isDifferentFromCurrentPage
    }

    var metadataSubtitle: String {
        PlayerCastConsolePolicy.formattedMetadataSubtitle(
            authorName: authorName,
            qualityTitle: qualityTitle,
            isLive: isLive
        )
    }
}

nonisolated enum PlayerCastBackNavigationAction: Equatable, Sendable {
    case returnToConsole
    case dismissCastPage
}

nonisolated struct PlayerCastEntryPauseDecision: Equatable, Sendable {
    let shouldPauseLocalPlayer: Bool
    let pausedLocallyForCastEntry: Bool
}

nonisolated enum PlayerCastExitAction: Equatable, Sendable {
    case disconnectDLNAAndResumeLocal(resumeTime: TimeInterval?)
    case recallAirPlayToLocalPaused(showsResidualAudioNotice: Bool)
    case keepLocalState(shouldResumeLocalPlayer: Bool)
}

nonisolated enum PlayerCastLocalPlaybackSessionPolicy {
    static let airPlayResidualAudioRouteNotice = "已撤回画面到本机；如声音仍在电视，请在隔空播放或控制中心切回 iPhone"

    static func shouldPauseOnCastEntry(
        wasLocallyPlaying: Bool,
        isExternalPlaybackActive: Bool,
        isDLNAActive: Bool
    ) -> PlayerCastEntryPauseDecision {
        // Never pause AVPlayer when AirPlay external playback owns the screen.
        if isExternalPlaybackActive {
            return PlayerCastEntryPauseDecision(
                shouldPauseLocalPlayer: false,
                pausedLocallyForCastEntry: false
            )
        }
        if isDLNAActive {
            return PlayerCastEntryPauseDecision(
                shouldPauseLocalPlayer: wasLocallyPlaying,
                pausedLocallyForCastEntry: false
            )
        }
        if wasLocallyPlaying {
            return PlayerCastEntryPauseDecision(
                shouldPauseLocalPlayer: true,
                pausedLocallyForCastEntry: true
            )
        }
        return PlayerCastEntryPauseDecision(
            shouldPauseLocalPlayer: false,
            pausedLocallyForCastEntry: false
        )
    }

    static func shouldResumeLocalPlayerOnAirPlayTakeover(
        pausedLocallyForCastEntry: Bool,
        userManuallyPausedInCastPage: Bool,
        isAirPlayActive: Bool,
        isDLNAActive: Bool
    ) -> Bool {
        pausedLocallyForCastEntry && !userManuallyPausedInCastPage && isAirPlayActive && !isDLNAActive
    }

    static func shouldResumeLocalPlayerOnCastExit(
        pausedLocallyForCastEntry: Bool,
        userManuallyPausedInCastPage: Bool,
        isDLNAActive: Bool,
        isAirPlayActive: Bool
    ) -> Bool {
        pausedLocallyForCastEntry && !userManuallyPausedInCastPage && !isDLNAActive && !isAirPlayActive
    }

    static func resolveCastPageExitAction(
        isDLNAActive: Bool,
        isDLNALive: Bool,
        dlnaPositionSeconds: TimeInterval?,
        isAirPlayVideoExternalActive: Bool,
        isAirPlayRouteActive: Bool,
        pausedLocallyForCastEntry: Bool,
        userManuallyPausedInCastPage: Bool
    ) -> PlayerCastExitAction {
        if isDLNAActive {
            let resumeTime: TimeInterval? = if !isDLNALive, let seconds = dlnaPositionSeconds, seconds.isFinite, seconds > 0 {
                seconds
            } else {
                nil
            }
            return .disconnectDLNAAndResumeLocal(resumeTime: resumeTime)
        }
        if isAirPlayVideoExternalActive || isAirPlayRouteActive {
            return .recallAirPlayToLocalPaused(showsResidualAudioNotice: isAirPlayRouteActive)
        }
        let shouldResume = shouldResumeLocalPlayerOnCastExit(
            pausedLocallyForCastEntry: pausedLocallyForCastEntry,
            userManuallyPausedInCastPage: userManuallyPausedInCastPage,
            isDLNAActive: false,
            isAirPlayActive: false
        )
        return .keepLocalState(shouldResumeLocalPlayer: shouldResume)
    }

    static func shouldAllowAppBackgroundPause(isExternalPlaybackActive: Bool) -> Bool {
        !isExternalPlaybackActive
    }
}

nonisolated struct PlayerCastPlaceholderPresentation: Equatable, Sendable {
    let route: PlayerCastActiveRoute
    let deviceName: String
    let statusHeadline: String
    let statusSubtitle: String
    let showsAirPlayRoutePickerForExit: Bool
}

nonisolated enum PlayerCastPlaceholderOverlayPolicy {
    static func resolve(
        activeRoute: PlayerCastActiveRoute,
        dlnaTransportState: DLNATransportState,
        isExternalPlaybackActive: Bool = true,
        isFullscreen: Bool,
        isAudioOnly: Bool,
        isCastPagePresented: Bool
    ) -> PlayerCastPlaceholderPresentation? {
        guard !isFullscreen, !isAudioOnly, !isCastPagePresented else { return nil }
        switch activeRoute {
        case .none:
            return nil
        case .dlna(let name):
            let stateText: String = switch dlnaTransportState {
            case .playing: "播放中"
            case .paused: "已暂停"
            case .transitioning: "设备缓冲中…"
            case .stopped: "已停止"
            case .noMedia: "等待播放"
            case .unknown: "已连接"
            }
            return PlayerCastPlaceholderPresentation(
                route: activeRoute,
                deviceName: name,
                statusHeadline: "正在 \(name) 投屏",
                statusSubtitle: stateText,
                showsAirPlayRoutePickerForExit: false
            )
        case .airPlay(let name):
            // Only show the 16:9 placeholder when external AirPlay video is genuinely active;
            // never obscure local playback due to a lingering audio-only AirPlay route.
            guard isExternalPlaybackActive else { return nil }
            let headline = name.localizedCaseInsensitiveContains("airplay")
                ? "正在通过隔空播放投屏"
                : "正在 \(name) 投屏"
            return PlayerCastPlaceholderPresentation(
                route: activeRoute,
                deviceName: name,
                statusHeadline: headline,
                statusSubtitle: "隔空播放进行中",
                showsAirPlayRoutePickerForExit: true
            )
        }
    }
}

nonisolated enum PlayerCastConsolePolicy {
    static let pausedArtworkScale: CGFloat = 0.935
    static let maxConsoleContentWidth: CGFloat = 460
    static let artworkMaxHeightRatio: CGFloat = 0.34
    static let sliderTouchHeight: CGFloat = 40
    static let topBarTrailingSpacing: CGFloat = 16

    /// Portrait cast sheet uses a single full-height presentation covering the app below the status bar.
    static var portraitSheetDetents: Set<PresentationDetent> {
        [.large]
    }

    /// Single-detent non-resizable sheet hides the grabber per HIG (`sheets.md`).
    static var portraitDragIndicatorVisibility: Visibility {
        portraitSheetDetents.count > 1 ? .visible : .hidden
    }

    static func backNavigationAction(
        isShowingDeviceSwitcher: Bool,
        isRouteActive: Bool
    ) -> PlayerCastBackNavigationAction {
        (isShowingDeviceSwitcher && isRouteActive) ? .returnToConsole : .dismissCastPage
    }

    /// Blocks accidental left-edge swipe dismissal while actively casting on the main console,
    /// while still allowing left-edge swipe from the device switcher back to console and when disconnected.
    static func allowsLeftEdgeSwipeDismiss(
        isShowingDeviceSwitcher: Bool,
        isDLNAActive: Bool,
        isAirPlayVideoExternalActive: Bool
    ) -> Bool {
        if isShowingDeviceSwitcher {
            return true
        }
        return !isDLNAActive && !isAirPlayVideoExternalActive
    }

    static func showsLocalProxyForegroundNotice(
        activeRoute: PlayerCastActiveRoute,
        usesLocalProxy: Bool
    ) -> Bool {
        activeRoute.isDLNA && usesLocalProxy
    }

    static func isMismatchedDLNAMedia(
        activeRoute: PlayerCastActiveRoute,
        activeMediaKey: String?,
        currentRequestMediaKey: String
    ) -> Bool {
        guard activeRoute.isDLNA,
              let activeMediaKey = activeMediaKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !activeMediaKey.isEmpty
        else {
            return false
        }
        return activeMediaKey != currentRequestMediaKey
    }

    static func dlnaShowsBufferingIndicator(
        activeRoute: PlayerCastActiveRoute,
        transportState: DLNATransportState
    ) -> Bool {
        activeRoute.isDLNA && transportState == .transitioning
    }

    static func resolvedConsoleMedia(
        activeRoute: PlayerCastActiveRoute,
        activeCastMedia: DLNAActiveCastMedia?,
        currentMediaKey: String,
        currentTitle: String,
        currentAuthorName: String?,
        currentQualityTitle: String?,
        currentActualQuality: Int? = nil,
        currentAvailableQualities: [CastQualityOption] = [],
        currentCoverURL: URL?,
        currentCoverFallbackURL: URL?,
        currentIsLive: Bool
    ) -> PlayerCastDisplayedMedia {
        if activeRoute.isDLNA, let activeCastMedia {
            return PlayerCastDisplayedMedia(
                title: activeCastMedia.title,
                authorName: activeCastMedia.authorName,
                qualityTitle: activeCastMedia.qualityTitle,
                actualQuality: activeCastMedia.actualQuality,
                availableQualities: activeCastMedia.availableQualities,
                coverURL: activeCastMedia.coverURL ?? currentCoverURL,
                coverFallbackURL: activeCastMedia.coverFallbackURL,
                isLive: activeCastMedia.isLive,
                isDifferentFromCurrentPage: isMismatchedDLNAMedia(
                    activeRoute: activeRoute,
                    activeMediaKey: activeCastMedia.mediaKey,
                    currentRequestMediaKey: currentMediaKey
                )
            )
        }
        return PlayerCastDisplayedMedia(
            title: currentTitle,
            authorName: currentAuthorName,
            qualityTitle: currentQualityTitle,
            actualQuality: currentActualQuality,
            availableQualities: currentAvailableQualities,
            coverURL: currentCoverURL,
            coverFallbackURL: currentCoverFallbackURL,
            isLive: currentIsLive,
            isDifferentFromCurrentPage: false
        )
    }

    static func resolvedStatusBannerText(
        isResolvingStream: Bool,
        isSwitchingQuality: Bool = false,
        isPreparingAirPlayStream: Bool,
        airPlayErrorMessage: String?,
        isSearchingDLNA: Bool,
        showsSearchBanner: Bool,
        qualityFeedbackMessage: String? = nil,
        localFeedbackMessage: String?,
        managerStatusMessage: String?,
        transportState: DLNATransportState,
        activeRoute: PlayerCastActiveRoute
    ) -> String? {
        if isResolvingStream {
            return "正在准备投屏画面…"
        }
        if isSwitchingQuality {
            return "正在切换清晰度…"
        }
        if isPreparingAirPlayStream {
            return "正在准备隔空播放…"
        }
        if let airPlayErrorMessage, !airPlayErrorMessage.isEmpty {
            return "隔空播放准备失败：\(airPlayErrorMessage)"
        }
        if showsSearchBanner && isSearchingDLNA {
            return "正在搜索局域网投屏设备…"
        }
        if let localFeedbackMessage, !localFeedbackMessage.isEmpty {
            return localFeedbackMessage
        }
        if let qualityFeedbackMessage, !qualityFeedbackMessage.isEmpty {
            return qualityFeedbackMessage
        }
        if let managerStatusMessage, !managerStatusMessage.isEmpty {
            return managerStatusMessage
        }
        if dlnaShowsBufferingIndicator(activeRoute: activeRoute, transportState: transportState) {
            return "电视缓冲中…"
        }
        return nil
    }

    static func activeRoute(
        dlnaDeviceName: String?,
        airPlayRouteName: String?
    ) -> PlayerCastActiveRoute {
        if let dlna = dlnaDeviceName?.trimmingCharacters(in: .whitespacesAndNewlines), !dlna.isEmpty {
            return .dlna(deviceName: dlna)
        }
        if let airPlay = airPlayRouteName?.trimmingCharacters(in: .whitespacesAndNewlines), !airPlay.isEmpty {
            return .airPlay(routeName: airPlay)
        }
        return .none
    }

    /// Prevents redundant pills like "AirPlay AirPlay" when `AVAudioSession` reports portName == "AirPlay".
    static func routeHeaderPresentation(for route: PlayerCastActiveRoute) -> PlayerCastRouteHeaderPresentation? {
        switch route {
        case .none:
            return nil
        case .airPlay(let name):
            let badge = name.localizedCaseInsensitiveContains("airplay") ? nil : "AirPlay"
            return PlayerCastRouteHeaderPresentation(
                iconSystemName: "airplayvideo",
                title: name,
                trailingBadge: badge
            )
        case .dlna(let name):
            let badge = name.localizedCaseInsensitiveContains("dlna") ? nil : "DLNA"
            return PlayerCastRouteHeaderPresentation(
                iconSystemName: "tv",
                title: name,
                trailingBadge: badge
            )
        }
    }

    static func artworkScale(isPlaying: Bool, reduceMotion: Bool) -> CGFloat {
        (isPlaying || reduceMotion) ? 1.0 : pausedArtworkScale
    }

    static func formattedMetadataSubtitle(
        authorName: String?,
        qualityTitle: String?,
        isLive: Bool
    ) -> String {
        let cleanedAuthor = authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedQuality = qualityTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if let cleanedAuthor, !cleanedAuthor.isEmpty {
            parts.append(cleanedAuthor)
        }
        if let cleanedQuality, !cleanedQuality.isEmpty {
            parts.append(cleanedQuality)
        } else if isLive {
            parts.append("直播中")
        }
        if parts.isEmpty {
            return isLive ? "正在直播" : "哔哩哔哩视频"
        }
        return parts.joined(separator: " · ")
    }

    static func formattedTimestamp(_ seconds: TimeInterval) -> String {
        let safe = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        let hours = safe / 3600
        let minutes = (safe % 3600) / 60
        let secs = safe % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func formattedElapsedAndRemaining(
        current: TimeInterval,
        duration: TimeInterval
    ) -> (elapsed: String, remaining: String) {
        let safeDuration = max(duration.isFinite ? duration : 0, 0)
        let clampedCurrent = min(max(current.isFinite ? current : 0, 0), safeDuration)
        let remainingSeconds = max(safeDuration - clampedCurrent, 0)
        return (
            elapsed: formattedTimestamp(clampedCurrent),
            remaining: "-\(formattedTimestamp(remainingSeconds))"
        )
    }

    static func prefersOpaqueAccessibilitySurface(
        reduceTransparency: Bool,
        colorSchemeContrast: ColorSchemeContrast
    ) -> Bool {
        reduceTransparency || colorSchemeContrast == .increased
    }
}
