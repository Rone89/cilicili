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

// MARK: - Full-Area Native AirPlay Trigger (Whole Card / Dock Button Tappable)

final class PlayerAirPlayFullAreaContainerView: UIView {
    let routePickerView = AVRoutePickerView(frame: .zero)
    private let fullAreaTapButton = UIButton(type: .custom)
    var onHighlightChange: ((Bool) -> Void)?
    var showsTrailingNativePicker: Bool = false {
        didSet {
            guard oldValue != showsTrailingNativePicker else { return }
            updatePickerAppearanceAndOrdering()
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "轻点选择或切换隔空播放设备"

        routePickerView.isAccessibilityElement = false
        routePickerView.accessibilityElementsHidden = true
        addSubview(routePickerView)

        fullAreaTapButton.backgroundColor = .clear
        fullAreaTapButton.isAccessibilityElement = false
        fullAreaTapButton.addTarget(self, action: #selector(handleTouchDown), for: [.touchDown, .touchDragEnter])
        fullAreaTapButton.addTarget(
            self,
            action: #selector(handleTouchReset),
            for: [.touchDragExit, .touchCancel, .touchUpOutside]
        )
        fullAreaTapButton.addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
        addSubview(fullAreaTapButton)

        updatePickerAppearanceAndOrdering()
    }

    required init?(coder: NSCoder) { nil }

    private func updatePickerAppearanceAndOrdering() {
        if showsTrailingNativePicker {
            routePickerView.alpha = 1.0
            routePickerView.tintColor = .label
            routePickerView.activeTintColor = .tintColor
            bringSubviewToFront(routePickerView)
        } else {
            routePickerView.alpha = 0.02
            routePickerView.tintColor = .clear
            routePickerView.activeTintColor = .clear
            bringSubviewToFront(fullAreaTapButton)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fullAreaTapButton.frame = bounds
        if showsTrailingNativePicker {
            let pickerSize: CGFloat = 34
            let trailingInset: CGFloat = 10
            routePickerView.frame = CGRect(
                x: max(bounds.width - trailingInset - pickerSize, 0),
                y: max((bounds.height - pickerSize) / 2, 0),
                width: pickerSize,
                height: pickerSize
            )
        } else {
            routePickerView.frame = bounds
        }
    }

    override func accessibilityActivate() -> Bool {
        Haptics.light()
        return triggerAirPlayRoutePicker()
    }

    @discardableResult
    func triggerAirPlayRoutePicker() -> Bool {
        guard let internalButton = Self.findRouteButton(in: routePickerView) else {
            return false
        }
        internalButton.sendActions(for: .touchUpInside)
        return true
    }

    static func findRouteButton(in root: UIView) -> UIButton? {
        if let button = root as? UIButton {
            return button
        }
        for subview in root.subviews {
            if let found = findRouteButton(in: subview) {
                return found
            }
        }
        return nil
    }

    @objc private func handleTouchDown() {
        onHighlightChange?(true)
    }

    @objc private func handleTouchReset() {
        onHighlightChange?(false)
    }

    @objc private func handleTouchUpInside() {
        onHighlightChange?(false)
        Haptics.light()
        _ = triggerAirPlayRoutePicker()
    }
}

struct PlayerAirPlayFullAreaTriggerView: UIViewRepresentable {
    var prioritizesVideoDevices = true
    var showsTrailingNativePicker = false
    var accessibilityLabelText: String = "隔空播放"
    var accessibilityValueText: String? = nil
    var onHighlightChange: ((Bool) -> Void)? = nil
    var onWillBeginPresentingRoutes: (() -> Void)? = nil
    var onDidEndPresentingRoutes: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onWillBeginPresentingRoutes: onWillBeginPresentingRoutes,
            onDidEndPresentingRoutes: onDidEndPresentingRoutes
        )
    }

    func makeUIView(context: Context) -> PlayerAirPlayFullAreaContainerView {
        let container = PlayerAirPlayFullAreaContainerView()
        container.routePickerView.prioritizesVideoDevices = prioritizesVideoDevices
        container.routePickerView.delegate = context.coordinator
        container.showsTrailingNativePicker = showsTrailingNativePicker
        container.onHighlightChange = onHighlightChange
        container.accessibilityLabel = accessibilityLabelText
        container.accessibilityValue = accessibilityValueText
        container.accessibilityTraits = .button
        return container
    }

    func updateUIView(_ uiView: PlayerAirPlayFullAreaContainerView, context: Context) {
        context.coordinator.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
        context.coordinator.onDidEndPresentingRoutes = onDidEndPresentingRoutes
        uiView.routePickerView.prioritizesVideoDevices = prioritizesVideoDevices
        uiView.routePickerView.delegate = context.coordinator
        uiView.showsTrailingNativePicker = showsTrailingNativePicker
        uiView.onHighlightChange = onHighlightChange
        uiView.accessibilityLabel = accessibilityLabelText
        uiView.accessibilityValue = accessibilityValueText
    }

    @MainActor final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onWillBeginPresentingRoutes: (() -> Void)?
        var onDidEndPresentingRoutes: (() -> Void)?

        init(
            onWillBeginPresentingRoutes: (() -> Void)?,
            onDidEndPresentingRoutes: (() -> Void)?
        ) {
            self.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
            self.onDidEndPresentingRoutes = onDidEndPresentingRoutes
        }

        func routePickerViewWillBeginPresentingRoutes(_: AVRoutePickerView) {
            onWillBeginPresentingRoutes?()
        }

        func routePickerViewDidEndPresentingRoutes(_: AVRoutePickerView) {
            onDidEndPresentingRoutes?()
        }
    }
}

// MARK: - Hidden System Volume Host (Syncs Sleek Hairline Bar with Hardware/AirPlay Volume)

private struct PlayerCastAirPlayVolumeRow: View {
    @StateObject private var systemControls = PlayerSystemControlsController()
    @State private var isDragging = false
    @State private var draggingVolume: Double = 0.5
    @State private var showsHardwareVolumeHint = false

    var body: some View {
        let displayedVolume = isDragging ? draggingVolume : Double(systemControls.outputVolume)
        let percentage = Int((displayedVolume * 100).rounded())

        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Image(systemName: "speaker.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                PlayerCastElasticSlider(
                    value: Binding(
                        get: { displayedVolume },
                        set: { newValue in
                            let clamped = min(max(newValue, 0), 1)
                            draggingVolume = clamped
                            let applied = systemControls.setOutputVolume(Float(clamped))
                            if applied {
                                if showsHardwareVolumeHint { showsHardwareVolumeHint = false }
                            } else if !showsHardwareVolumeHint {
                                showsHardwareVolumeHint = true
                            }
                        }
                    ),
                    range: 0...1,
                    accessibilityLabelText: "隔空播放音量",
                    accessibilityValueText: "\(percentage)%",
                    accessibilityStep: 0.0625,
                    onEditingChanged: { editing in
                        isDragging = editing
                        if editing {
                            draggingVolume = Double(systemControls.outputVolume)
                        }
                    }
                )

                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            if showsHardwareVolumeHint {
                Text("当前系统环境请使用侧边音量键调节隔空播放音量")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .background {
            PlayerSystemControlsHost(controller: systemControls)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Apple Music Elastic Slider (VOD Scrub & Volume)

private struct PlayerCastElasticSlider: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Binding var value: Double
    let range: ClosedRange<Double>
    var isDisabled: Bool = false
    var accessibilityLabelText: String
    var accessibilityValueText: String
    var accessibilityStep: Double = 0.05
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var isDragging = false

    private var normalizedValue: Double {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    var body: some View {
        let highContrast = PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
        let trackHeight: CGFloat = isDragging ? 8 : 5
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let fillWidth = max(min(width * normalizedValue, width), 0)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(highContrast ? Color.primary.opacity(0.32) : Color(.systemFill))
                    .frame(height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(isDisabled ? 0.36 : (isDragging ? 1.0 : 0.88)))
                    .frame(width: fillWidth, height: trackHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard !isDisabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let fraction = min(max(gesture.location.x / width, 0), 1)
                        let span = range.upperBound - range.lowerBound
                        value = range.lowerBound + span * fraction
                    }
                    .onEnded { gesture in
                        guard !isDisabled else { return }
                        let fraction = min(max(gesture.location.x / width, 0), 1)
                        let span = range.upperBound - range.lowerBound
                        value = range.lowerBound + span * fraction
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.84), value: isDragging)
        }
        .frame(height: PlayerCastConsolePolicy.sliderTouchHeight)
        .opacity(isDisabled ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(accessibilityValueText)
        .accessibilityAdjustableAction { direction in
            guard !isDisabled else { return }
            let span = range.upperBound - range.lowerBound
            let delta = max(span * accessibilityStep, span > 1 ? 1 : 0.05)
            switch direction {
            case .increment:
                value = min(range.upperBound, value + delta)
            case .decrement:
                value = max(range.lowerBound, value - delta)
            @unknown default:
                return
            }
            onEditingChanged(false)
        }
    }
}

// MARK: - Standalone Player Cast Overlay Button

struct PlayerCastOverlayButton: View {
    @Environment(\.playerNativeControlMetrics) private var metrics
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject private var castManager = DLNACastSessionManager.shared
    var diameter: CGFloat? = nil
    var isDisabled = false
    let action: () -> Void

    private var resolvedDiameter: CGFloat {
        diameter ?? metrics.controlHeight
    }

    private var iconSize: CGFloat {
        min(max((resolvedDiameter * 0.40).rounded(.toNearestOrEven), 13), max(metrics.iconSize - 1, 13))
    }

    /// `tv.badge.wifi` carries a bottom-right badge; a subtle 0.25pt upward nudge keeps optical balance.
    private var opticalVerticalOffset: CGFloat {
        -0.25
    }

    var body: some View {
        let isActive = castManager.isAnyCastActive
        let hitInset = max((44 - resolvedDiameter) / 2, 0)
        Button {
            Haptics.light()
            action()
        } label: {
            ZStack {
                if isActive {
                    Circle()
                        .fill(appTintColor.opacity(0.36))
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8)
                        }
                }
                Image(systemName: "tv.badge.wifi")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .offset(y: opticalVerticalOffset)
            }
            .frame(width: resolvedDiameter, height: resolvedDiameter)
            .overlay(alignment: .topTrailing) {
                if isActive {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.black.opacity(0.55), lineWidth: 1)
                        }
                        .offset(x: -1.5, y: 1.5)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(width: resolvedDiameter, height: resolvedDiameter)
        .fixedSize()
        .buttonStyle(.plain)
        .contentShape(Circle())
        .biliPlayerClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: hitInset, vertical: hitInset)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityLabel(isActive ? "投屏中" : "投屏")
        .accessibilityHint("轻点打开投屏控台，支持隔空播放与局域网设备")
        .accessibilityValue(isActive ? "已连接" : "未连接")
        .accessibilityIdentifier("ui.player.cast.button")
    }
}

// MARK: - Cast Source Descriptor

struct PlayerCastMediaRequest {
    let mediaKey: String
    let title: String
    let authorName: String?
    let qualityTitle: String?
    let initialQuality: Int?
    let initialAvailableQualities: [CastQualityOption]
    let coverURL: URL?
    let coverFallbackURL: URL?
    let isLive: Bool
    let localPlayer: PlayerStateViewModel?
    let isLocalPlaying: () -> Bool
    let isExternalPlaybackActive: () -> Bool
    let currentPlaybackTime: () -> TimeInterval
    let resolveMedia: (_ preferredQuality: Int?) async throws -> BiliAPIClient.CastResolvedMedia
    let pauseLocalPlayback: () -> Void
    let resumeLocalPlayback: () -> Void
    let seekLocalPlayback: (TimeInterval) -> Void
    let exitAirPlayExternalPlayback: () -> Void
    let resumeAirPlayExternalPlaybackEligibility: () -> Void
    let ensureAirPlayDirectStream: ((_ preferredQuality: Int?) async -> String?)?
    let switchAirPlayQuality: ((_ preferredQuality: Int) async throws -> BiliAPIClient.CastResolvedMedia)?
    let onHostCastExitNotice: ((String) -> Void)?

    var metadataSubtitle: String {
        PlayerCastConsolePolicy.formattedMetadataSubtitle(
            authorName: authorName,
            qualityTitle: qualityTitle,
            isLive: isLive
        )
    }

    var activeCastMetadata: DLNAActiveCastMedia {
        DLNAActiveCastMedia(
            mediaKey: mediaKey,
            title: title,
            authorName: authorName,
            qualityTitle: qualityTitle,
            actualQuality: initialQuality,
            availableQualities: initialAvailableQualities,
            coverURL: coverURL,
            coverFallbackURL: coverFallbackURL,
            isLive: isLive
        )
    }

    @MainActor
    static func videoDetail(
        detailViewModel: VideoDetailViewModel,
        viewModel: PlayerStateViewModel,
        onHostCastExitNotice: ((String) -> Void)? = nil
    ) -> PlayerCastMediaRequest {
        let rawPicture = detailViewModel.detail.pic?.normalizedBiliURL()
        let rawURL = rawPicture.flatMap { URL(string: $0) }
        let thumbURL: URL? = if let rawPicture, !rawPicture.isEmpty {
            URL(string: rawPicture.biliCoverThumbnailURL(width: 960, height: 540)) ?? rawURL
        } else {
            nil
        }
        let fallbackURL = rawURL != thumbURL ? rawURL : nil
        let resolvedCID = detailViewModel.selectedCID ?? detailViewModel.detail.cid ?? 0
        let mediaKey = "video:\(detailViewModel.detail.bvid):\(resolvedCID)"

        let initialQuality = viewModel.airPlayDirectStreamQuality
            ?? detailViewModel.selectedPlayVariant?.quality
            ?? detailViewModel.currentPlayURLData?.quality
        let initialQualityTitle = viewModel.airPlayDirectStreamQualityTitle
            ?? detailViewModel.selectedPlayVariant?.title
        let initialQualities: [CastQualityOption] = {
            if !viewModel.airPlayAvailableQualities.isEmpty {
                return viewModel.airPlayAvailableQualities
            }
            if let playURLData = detailViewModel.currentPlayURLData {
                let fromData = CastQualityOption.vodOptions(
                    from: playURLData,
                    fallbackQuality: initialQuality,
                    fallbackTitle: initialQualityTitle
                )
                if !fromData.isEmpty { return fromData }
            }
            return CastQualityOption.normalized(detailViewModel.playVariants.map {
                CastQualityOption(qn: $0.quality, title: $0.title, badge: $0.badge)
            })
        }()

        let resolveVOD: (_ preferredQuality: Int?) async throws -> BiliAPIClient.CastResolvedMedia = { preferredQuality in
            guard let cid = detailViewModel.selectedCID ?? detailViewModel.detail.cid, cid > 0 else {
                throw BiliAPIError.emptyPlayURL
            }
            return try await detailViewModel.api.fetchCastPlayURL(
                bvid: detailViewModel.detail.bvid,
                aid: detailViewModel.detail.aid,
                cid: cid,
                pgcEpisodeID: detailViewModel.detail.pgcEpisodeID,
                title: detailViewModel.detail.title,
                preferredQuality: preferredQuality ?? detailViewModel.selectedPlayVariant?.quality,
                cdnPreference: detailViewModel.libraryStore.effectivePlaybackCDNPreference
            )
        }

        return PlayerCastMediaRequest(
            mediaKey: mediaKey,
            title: detailViewModel.detail.title,
            authorName: detailViewModel.detail.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines),
            qualityTitle: initialQualityTitle,
            initialQuality: initialQuality,
            initialAvailableQualities: initialQualities,
            coverURL: thumbURL,
            coverFallbackURL: fallbackURL,
            isLive: false,
            localPlayer: viewModel,
            isLocalPlaying: { viewModel.isPlaying || viewModel.wantsAutoplay },
            isExternalPlaybackActive: { viewModel.isExternalPlaybackActive },
            currentPlaybackTime: { viewModel.playbackClock.currentTime },
            resolveMedia: resolveVOD,
            pauseLocalPlayback: { viewModel.pause() },
            resumeLocalPlayback: { viewModel.play() },
            seekLocalPlayback: { seconds in
                let duration = viewModel.playbackClock.duration ?? viewModel.displayDuration ?? 0
                if duration > 0, seconds > 1 {
                    let progress = min(max(seconds / duration, 0), 1)
                    viewModel.seek(to: progress)
                }
            },
            exitAirPlayExternalPlayback: { viewModel.exitAirPlayExternalPlaybackToLocal() },
            resumeAirPlayExternalPlaybackEligibility: { viewModel.resumeAirPlayExternalPlaybackEligibility() },
            ensureAirPlayDirectStream: { preferredQuality in
                await viewModel.ensureAirPlayDirectStreamIfNeeded(preferredQuality: preferredQuality)
            },
            switchAirPlayQuality: { preferredQuality in
                try await viewModel.switchAirPlayDirectStreamQuality(
                    preferredQuality: preferredQuality,
                    resolveMedia: { qn in try await resolveVOD(qn) }
                )
            },
            onHostCastExitNotice: onHostCastExitNotice ?? { message in
                detailViewModel.transientFeedbackToast = VideoDetailTransientToast(message: message)
            }
        )
    }

    @MainActor
    static func liveRoom(
        viewModel: LiveRoomViewModel,
        onHostCastExitNotice: ((String) -> Void)? = nil
    ) -> PlayerCastMediaRequest {
        let initialQuality = viewModel.playerViewModel?.airPlayDirectStreamQuality ?? viewModel.currentCastQualityQN
        let initialQualityTitle = viewModel.playerViewModel?.airPlayDirectStreamQualityTitle ?? viewModel.currentQualityTitle
        let resolveLive: (_ preferredQuality: Int?) async throws -> BiliAPIClient.CastResolvedMedia = { preferredQuality in
            if let preferredQuality, preferredQuality > 0, viewModel.currentCastQualityQN != preferredQuality {
                return try await viewModel.fetchCastLiveStream(quality: preferredQuality)
            }
            return try viewModel.makeCastResolvedMedia()
        }
        return PlayerCastMediaRequest(
            mediaKey: "live:\(viewModel.roomID)",
            title: viewModel.title.isEmpty ? "直播间 \(viewModel.roomID)" : viewModel.title,
            authorName: viewModel.anchorName,
            qualityTitle: initialQualityTitle,
            initialQuality: initialQuality,
            initialAvailableQualities: viewModel.castAvailableQualities,
            coverURL: viewModel.displayCoverImageURL,
            coverFallbackURL: nil,
            isLive: true,
            localPlayer: viewModel.playerViewModel,
            isLocalPlaying: {
                guard let player = viewModel.playerViewModel else { return false }
                return player.isPlaying || player.wantsAutoplay
            },
            isExternalPlaybackActive: { viewModel.playerViewModel?.isExternalPlaybackActive ?? false },
            currentPlaybackTime: { 0 },
            resolveMedia: resolveLive,
            pauseLocalPlayback: { viewModel.playerViewModel?.pause() },
            resumeLocalPlayback: { viewModel.playerViewModel?.play() },
            seekLocalPlayback: { _ in },
            exitAirPlayExternalPlayback: { viewModel.playerViewModel?.exitAirPlayExternalPlaybackToLocal() },
            resumeAirPlayExternalPlaybackEligibility: { viewModel.playerViewModel?.resumeAirPlayExternalPlaybackEligibility() },
            ensureAirPlayDirectStream: { preferredQuality in
                await viewModel.playerViewModel?.ensureAirPlayDirectStreamIfNeeded(preferredQuality: preferredQuality)
            },
            switchAirPlayQuality: { preferredQuality in
                guard let player = viewModel.playerViewModel else {
                    return try await viewModel.fetchCastLiveStream(quality: preferredQuality)
                }
                return try await player.switchAirPlayDirectStreamQuality(
                    preferredQuality: preferredQuality,
                    resolveMedia: { qn in try await viewModel.fetchCastLiveStream(quality: qn) }
                )
            },
            onHostCastExitNotice: onHostCastExitNotice
        )
    }
}

// MARK: - Independent Full-Screen Cast Page (`overFullScreen` + Native-Style Push & Left-Edge Swipe)

@MainActor
final class PlayerCastNavigationBridge: ObservableObject {
    var isShowingDeviceSwitcher = false
    var isRouteActive = false
    var isDLNAActive = false
    var isAirPlayVideoExternalActive = false
    var onRequestReturnToConsole: (() -> Void)?

    var canPopToConsole: Bool {
        PlayerCastConsolePolicy.backNavigationAction(
            isShowingDeviceSwitcher: isShowingDeviceSwitcher,
            isRouteActive: isRouteActive
        ) == .returnToConsole
    }

    var allowsLeftEdgeSwipe: Bool {
        PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(
            isShowingDeviceSwitcher: isShowingDeviceSwitcher,
            isDLNAActive: isDLNAActive,
            isAirPlayVideoExternalActive: isAirPlayVideoExternalActive
        )
    }
}

private final class PlayerCastPushTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
        super.init()
    }

    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        if UIAccessibility.isReduceMotionEnabled {
            return isPresenting ? 0.22 : 0.20
        }
        return isPresenting ? 0.34 : 0.30
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let containerView = transitionContext.containerView
        let duration = transitionDuration(using: transitionContext)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        if isPresenting {
            guard let toView = transitionContext.view(forKey: .to) else {
                transitionContext.completeTransition(false)
                return
            }
            let finalFrame = transitionContext.viewController(forKey: .to).map {
                transitionContext.finalFrame(for: $0)
            } ?? containerView.bounds
            let resolvedFrame = finalFrame.isEmpty ? containerView.bounds : finalFrame
            toView.frame = resolvedFrame

            if reduceMotion {
                toView.alpha = 0
                containerView.addSubview(toView)
                UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut]) {
                    toView.alpha = 1
                } completion: { _ in
                    transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
                }
            } else {
                let toContainer = transitionContext.viewController(forKey: .to) as? PlayerCastFullScreenContainerViewController
                let dimView = UIView(frame: containerView.bounds)
                dimView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
                dimView.alpha = 0
                dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                containerView.addSubview(dimView)

                toView.transform = CGAffineTransform(translationX: resolvedFrame.width, y: 0)
                containerView.addSubview(toView)
                toContainer?.setTransitionLeadingShadowVisible(true)

                UIView.animate(
                    withDuration: duration,
                    delay: 0,
                    usingSpringWithDamping: 0.96,
                    initialSpringVelocity: 0.2,
                    options: [.curveEaseOut, .allowUserInteraction]
                ) {
                    dimView.alpha = 1
                    toView.transform = .identity
                } completion: { _ in
                    dimView.removeFromSuperview()
                    toContainer?.setTransitionLeadingShadowVisible(false)
                    let completed = !transitionContext.transitionWasCancelled
                    if !completed {
                        toView.removeFromSuperview()
                    }
                    toView.transform = .identity
                    transitionContext.completeTransition(completed)
                }
            }
        } else {
            guard let fromView = transitionContext.view(forKey: .from) else {
                transitionContext.completeTransition(false)
                return
            }
            if reduceMotion {
                UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseIn]) {
                    fromView.alpha = 0
                } completion: { _ in
                    let completed = !transitionContext.transitionWasCancelled
                    if !completed {
                        fromView.alpha = 1
                    }
                    transitionContext.completeTransition(completed)
                }
            } else {
                let fromContainer = transitionContext.viewController(forKey: .from) as? PlayerCastFullScreenContainerViewController
                let dimView = UIView(frame: containerView.bounds)
                dimView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
                dimView.alpha = 1
                dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                containerView.insertSubview(dimView, belowSubview: fromView)
                fromContainer?.setTransitionLeadingShadowVisible(true)

                let width = max(containerView.bounds.width, fromView.bounds.width)
                let curveOptions: UIView.AnimationOptions = transitionContext.isInteractive
                    ? [.curveLinear, .allowUserInteraction]
                    : [.curveEaseInOut, .allowUserInteraction]

                UIView.animate(withDuration: duration, delay: 0, options: curveOptions) {
                    dimView.alpha = 0
                    fromView.transform = CGAffineTransform(translationX: width, y: 0)
                } completion: { _ in
                    dimView.removeFromSuperview()
                    fromContainer?.setTransitionLeadingShadowVisible(false)
                    let completed = !transitionContext.transitionWasCancelled
                    if !completed {
                        fromView.transform = .identity
                    }
                    transitionContext.completeTransition(completed)
                }
            }
        }
    }
}

private final class PlayerCastPushTransitionDelegate: NSObject, UIViewControllerTransitioningDelegate {
    var interactiveDismissController: UIPercentDrivenInteractiveTransition?

    func animationController(
        forPresented _: UIViewController,
        presenting _: UIViewController,
        source _: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        PlayerCastPushTransitionAnimator(isPresenting: true)
    }

    func animationController(forDismissed _: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PlayerCastPushTransitionAnimator(isPresenting: false)
    }

    func interactionControllerForDismissal(
        using _: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        interactiveDismissController
    }
}

final class PlayerCastFullScreenContainerViewController: UIViewController, UIGestureRecognizerDelegate {
    private let hostingController: UIHostingController<AnyView>
    private let transitionDelegate = PlayerCastPushTransitionDelegate()
    private let navigationBridge: PlayerCastNavigationBridge
    private let onDismissed: () -> Void
    private var edgePanGesture: UIScreenEdgePanGestureRecognizer?
    private var activeInteractiveTransition: UIPercentDrivenInteractiveTransition?
    private var isPoppingSwitcherByGesture = false
    private var didNotifyDismiss = false

    init(
        rootView: AnyView,
        navigationBridge: PlayerCastNavigationBridge,
        onDismissed: @escaping () -> Void
    ) {
        self.hostingController = UIHostingController(rootView: rootView)
        self.navigationBridge = navigationBridge
        self.onDismissed = onDismissed
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
        transitioningDelegate = transitionDelegate
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { nil }

    var contentHostingView: UIView { hostingController.view }

    override var preferredStatusBarStyle: UIStatusBarStyle { .default }
    override var prefersStatusBarHidden: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        // Outer container stays unclipped solely for the transient leading-edge shadow during slide transitions;
        // inner `hostingController.view` strictly clips all SwiftUI content to container bounds.
        view.clipsToBounds = false

        addChild(hostingController)
        hostingController.view.backgroundColor = .systemGroupedBackground
        hostingController.view.clipsToBounds = true
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)
        NSLayoutConstraint.activate([
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hostingController.didMove(toParent: self)

        let edgePan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleLeftEdgePan(_:)))
        edgePan.edges = .left
        edgePan.delegate = self
        view.addGestureRecognizer(edgePan)
        edgePanGesture = edgePan
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.layer.shadowOpacity > 0 {
            view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
        }
    }

    func setTransitionLeadingShadowVisible(_ isVisible: Bool) {
        if isVisible {
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.22
            view.layer.shadowRadius = 12
            view.layer.shadowOffset = CGSize(width: -4, height: 0)
            view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
        } else {
            view.layer.shadowOpacity = 0
            view.layer.shadowPath = nil
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            notifyDismissedIfNeeded()
        }
    }

    func updateRootView(_ rootView: AnyView) {
        hostingController.rootView = rootView
    }

    func dismissProgrammatically() {
        guard presentingViewController != nil, !isBeingDismissed else {
            notifyDismissedIfNeeded()
            return
        }
        dismiss(animated: true) { [weak self] in
            self?.notifyDismissedIfNeeded()
        }
    }

    private func notifyDismissedIfNeeded() {
        guard !didNotifyDismiss else { return }
        didNotifyDismiss = true
        onDismissed()
    }

    // Only recognize left-edge swipe when permitted by cast state and starting cleanly at screen edge.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edgePanGesture, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else {
            return true
        }
        guard navigationBridge.allowsLeftEdgeSwipe else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.x >= 0 && abs(velocity.x) >= abs(velocity.y)
    }

    @objc private func handleLeftEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        let width = max(view.bounds.width, 1)
        let translationX = max(gesture.translation(in: view).x, 0)
        let velocityX = gesture.velocity(in: view).x
        let progress = min(max(translationX / width, 0), 1)

        switch gesture.state {
        case .began:
            if navigationBridge.canPopToConsole {
                isPoppingSwitcherByGesture = true
            } else {
                isPoppingSwitcherByGesture = false
                let interactive = UIPercentDrivenInteractiveTransition()
                interactive.completionCurve = .easeOut
                activeInteractiveTransition = interactive
                transitionDelegate.interactiveDismissController = interactive
                dismiss(animated: true) { [weak self] in
                    guard let self else { return }
                    self.transitionDelegate.interactiveDismissController = nil
                    self.activeInteractiveTransition = nil
                    if self.presentingViewController == nil {
                        self.notifyDismissedIfNeeded()
                    }
                }
            }
        case .changed:
            if isPoppingSwitcherByGesture {
                let dampened = min(translationX * 0.25, 36)
                hostingController.view.transform = CGAffineTransform(translationX: dampened, y: 0)
            } else {
                activeInteractiveTransition?.update(progress)
            }
        case .ended, .cancelled, .failed:
            if isPoppingSwitcherByGesture {
                let shouldPop = gesture.state == .ended && (translationX > 60 || velocityX > 420)
                isPoppingSwitcherByGesture = false
                if UIAccessibility.isReduceMotionEnabled {
                    self.hostingController.view.transform = .identity
                } else {
                    UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseOut]) {
                        self.hostingController.view.transform = .identity
                    }
                }
                if shouldPop {
                    Haptics.light()
                    navigationBridge.onRequestReturnToConsole?()
                }
            } else {
                let shouldFinish = gesture.state == .ended && (progress > 0.30 || velocityX > 520)
                if shouldFinish {
                    activeInteractiveTransition?.finish()
                } else {
                    activeInteractiveTransition?.cancel()
                }
                transitionDelegate.interactiveDismissController = nil
                activeInteractiveTransition = nil
            }
        default:
            break
        }
    }
}

private struct PlayerCastFullScreenPresenter<PageContent: View>: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let navigationBridge: PlayerCastNavigationBridge
    let pageContent: () -> PageContent

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context _: Context) -> AnchorViewController {
        AnchorViewController()
    }

    func updateUIViewController(_ anchor: AnchorViewController, context: Context) {
        let coordinator = context.coordinator
        if isPresented {
            let content = AnyView(pageContent())
            if let presented = coordinator.presentedController {
                presented.updateRootView(content)
                return
            }
            guard !coordinator.isPresentationQueued else { return }
            coordinator.isPresentationQueued = true
            DispatchQueue.main.async {
                coordinator.isPresentationQueued = false
                guard isPresented, coordinator.presentedController == nil else { return }
                guard let host = Self.resolvePresentingController(from: anchor) else { return }
                let container = PlayerCastFullScreenContainerViewController(
                    rootView: AnyView(pageContent()),
                    navigationBridge: navigationBridge,
                    onDismissed: {
                        coordinator.presentedController = nil
                        if isPresented {
                            isPresented = false
                        }
                    }
                )
                coordinator.presentedController = container
                host.present(container, animated: true)
            }
        } else {
            coordinator.isPresentationQueued = false
            if let presented = coordinator.presentedController {
                coordinator.presentedController = nil
                presented.dismissProgrammatically()
            }
        }
    }

    static func dismantleUIViewController(_: AnchorViewController, coordinator: Coordinator) {
        coordinator.isPresentationQueued = false
        if let presented = coordinator.presentedController {
            coordinator.presentedController = nil
            presented.dismissProgrammatically()
        }
    }

    private static func resolvePresentingController(from anchor: UIViewController) -> UIViewController? {
        var candidate: UIViewController? = anchor.view.window?.rootViewController ?? anchor
        while let next = candidate?.presentedViewController, !next.isBeingDismissed {
            candidate = next
        }
        if candidate?.isBeingDismissed == true {
            return anchor.view.window?.rootViewController
        }
        return candidate
    }

    final class AnchorViewController: UIViewController {
        override func loadView() {
            let v = UIView(frame: .zero)
            v.backgroundColor = .clear
            v.isUserInteractionEnabled = false
            view = v
        }
    }

    @MainActor final class Coordinator {
        weak var presentedController: PlayerCastFullScreenContainerViewController?
        var isPresentationQueued = false
    }
}

extension View {
    func appPlayerCastFullScreenPage<PageContent: View>(
        isPresented: Binding<Bool>,
        navigationBridge: PlayerCastNavigationBridge,
        @ViewBuilder content: @escaping () -> PageContent
    ) -> some View {
        background {
            PlayerCastFullScreenPresenter(
                isPresented: isPresented,
                navigationBridge: navigationBridge,
                pageContent: content
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
    }

    func appPlayerCastVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context _: AppVideoSheetContext,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppPlayerCastVideoSheetModifier(
                isPresented: isPresented,
                sheetContent: content
            )
        )
    }
}

private struct PlayerCastNavigationBridgeKey: EnvironmentKey {
    static let defaultValue: PlayerCastNavigationBridge? = nil
}

extension EnvironmentValues {
    var playerCastNavigationBridge: PlayerCastNavigationBridge? {
        get { self[PlayerCastNavigationBridgeKey.self] }
        set { self[PlayerCastNavigationBridgeKey.self] = newValue }
    }
}

private struct AppPlayerCastVideoSheetModifier<SheetContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let sheetContent: () -> SheetContent
    @StateObject private var navigationBridge = PlayerCastNavigationBridge()

    func body(content: Content) -> some View {
        content
            .appPlayerCastFullScreenPage(
                isPresented: $isPresented,
                navigationBridge: navigationBridge
            ) {
                sheetContent()
                    .environment(\.playerCastNavigationBridge, navigationBridge)
            }
    }
}

// MARK: - 16:9 In-Player Active Cast Placeholder Overlay (Video Detail & Live Room)

private struct PlayerCastExternalPlaybackStateBridge<Content: View>: View {
    @ObservedObject var player: PlayerStateViewModel
    let content: (Bool) -> Content

    var body: some View {
        let _ = player.isExternalPlaybackActivePublished
        content(player.isExternalPlaybackActive)
    }
}

struct PlayerActiveCastPlaceholderOverlay: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject private var castManager = DLNACastSessionManager.shared

    let isFullscreen: Bool
    let isAudioOnly: Bool
    let isCastPagePresented: Bool
    var localPlayer: PlayerStateViewModel? = nil
    let onReturnToCastPage: () -> Void
    let onExitCastToLocal: (_ resumeTime: TimeInterval?) -> Void

    @State private var isExitingDLNA = false
    @State private var isAirPlayExitPressed = false

    private var activeRoute: PlayerCastActiveRoute {
        PlayerCastConsolePolicy.activeRoute(
            dlnaDeviceName: castManager.activeDevice?.friendlyName,
            airPlayRouteName: castManager.airPlayRouteName
        )
    }

    private func resolvedPresentation(isExternalPlaybackActive: Bool) -> PlayerCastPlaceholderPresentation? {
        PlayerCastPlaceholderOverlayPolicy.resolve(
            activeRoute: activeRoute,
            dlnaTransportState: castManager.transportState,
            isExternalPlaybackActive: isExternalPlaybackActive,
            isFullscreen: isFullscreen,
            isAudioOnly: isAudioOnly,
            isCastPagePresented: isCastPagePresented
        )
    }

    private var usesOpaqueSurface: Bool {
        PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
    }

    var body: some View {
        if let localPlayer {
            PlayerCastExternalPlaybackStateBridge(player: localPlayer) { isExternalActive in
                placeholderContent(for: resolvedPresentation(isExternalPlaybackActive: isExternalActive))
            }
        } else {
            placeholderContent(for: resolvedPresentation(isExternalPlaybackActive: false))
        }
    }

    @ViewBuilder
    private func placeholderContent(for presentation: PlayerCastPlaceholderPresentation?) -> some View {
        if let presentation {
            ZStack {
                if usesOpaqueSurface {
                    Color(red: 0.075, green: 0.078, blue: 0.095)
                } else {
                    Color(red: 0.065, green: 0.070, blue: 0.088).opacity(0.92)
                }

                let innerContent = VStack(spacing: 10) {
                    Image(systemName: presentation.route.isAirPlay ? "airplayvideo" : "tv.badge.wifi")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .accessibilityHidden(true)

                    VStack(spacing: 3) {
                        Text(presentation.statusHeadline)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(presentation.statusSubtitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.80))
                            .multilineTextAlignment(.center)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)

                    actionButtonsRow(for: presentation)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: 420)

                if dynamicTypeSize.isAccessibilitySize {
                    ScrollView(showsIndicators: false) {
                        innerContent
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    innerContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .environment(\.colorScheme, .dark)
            .accessibilityIdentifier("ui.player.cast.activePlaceholder")
        }
    }

    @ViewBuilder
    private func actionButtonsRow(for presentation: PlayerCastPlaceholderPresentation) -> some View {
        let primaryButton = Button {
            Haptics.light()
            onReturnToCastPage()
        } label: {
            Text("回到投屏页")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(Capsule().fill(Color.white))
        }
        .buttonStyle(.plain)
        .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 5)
        .accessibilityLabel("回到投屏页")
        .accessibilityIdentifier("ui.player.cast.placeholderReturn")

        let secondaryButton: AnyView = if presentation.showsAirPlayRoutePickerForExit {
            AnyView(
                ZStack {
                    Text("结束投屏回本机")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(isAirPlayExitPressed ? 0.28 : 0.16))
                                .overlay {
                                    Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.75)
                                }
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    PlayerAirPlayFullAreaTriggerView(
                        prioritizesVideoDevices: true,
                        showsTrailingNativePicker: false,
                        accessibilityLabelText: "结束投屏回本机，打开隔空播放列表切回此设备",
                        accessibilityValueText: "已连接",
                        onHighlightChange: { pressed in
                            isAirPlayExitPressed = pressed
                        },
                        onDidEndPresentingRoutes: {
                            castManager.refreshAirPlayRouteStatus()
                        }
                    )
                }
                .fixedSize(horizontal: true, vertical: true)
                .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 5)
                .accessibilityIdentifier("ui.player.cast.placeholderExitAirPlay")
            )
        } else {
            AnyView(
                Button {
                    guard !isExitingDLNA else { return }
                    Haptics.light()
                    isExitingDLNA = true
                    let resumeTime = castManager.isCastLive ? nil : castManager.positionInfo?.relativeTime
                    Task { @MainActor in
                        defer { isExitingDLNA = false }
                        await castManager.disconnect(stopRemote: true)
                        onExitCastToLocal(resumeTime)
                    }
                } label: {
                    Group {
                        if isExitingDLNA {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Text("结束投屏回本机")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                            .overlay {
                                Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.75)
                            }
                    )
                }
                .buttonStyle(.plain)
                .disabled(isExitingDLNA)
                .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 5)
                .accessibilityLabel("结束投屏回本机")
                .accessibilityIdentifier("ui.player.cast.placeholderExitDLNA")
            )
        }

        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                primaryButton
                secondaryButton
            }
        } else {
            HStack(spacing: 10) {
                primaryButton
                secondaryButton
            }
        }
    }
}

// MARK: - Adaptive Surface Glass & Artwork Surfaces (Solid Light/Dark System Appearance)

private struct PlayerCastAdaptiveGlassModifier<GlassShape: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let interactive: Bool
    let shape: GlassShape

    @ViewBuilder func body(content: Content) -> some View {
        if PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        ) {
            content
                .background(Color(.secondarySystemGroupedBackground), in: shape)
                .overlay {
                    shape.strokeBorder(Color(.separator), lineWidth: 1.0)
                }
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content
                .background(Color(.secondarySystemGroupedBackground), in: shape)
                .overlay {
                    shape.strokeBorder(Color(.separator).opacity(0.45), lineWidth: 0.5)
                }
        }
    }
}

private extension View {
    func playerCastAdaptiveGlass<S: InsettableShape>(interactive: Bool, in shape: S) -> some View {
        modifier(PlayerCastAdaptiveGlassModifier(interactive: interactive, shape: shape))
    }
}

private struct PlayerCastCoverArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    let coverURL: URL?
    let fallbackURL: URL?
    let cornerRadius: CGFloat
    var placeholderIconSize: CGFloat = 26

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color(.tertiarySystemFill)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let coverURL {
                    CachedRemoteImage(
                        url: coverURL,
                        fallbackURL: fallbackURL,
                        targetPixelSize: 960,
                        animatesAppearance: true
                    ) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        BiliMediaPlaceholder(style: .video, iconSize: placeholderIconSize)
                    }
                } else {
                    BiliMediaPlaceholder(style: .video, iconSize: placeholderIconSize)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    Color(.separator).opacity(colorScheme == .dark ? 0.38 : 0.24),
                    lineWidth: 0.75
                )
            }
    }
}

// MARK: - Isolated Local Player Observers (Prevents 1Hz Full-Sheet Redraws)

private struct PlayerCastLocalTransportBridge<Content: View>: View {
    @ObservedObject var player: PlayerStateViewModel
    let content: (Bool) -> Content

    var body: some View {
        content(player.isPlaying || player.wantsAutoplay)
    }
}

private struct PlayerCastLocalScrubberRow: View {
    @ObservedObject var clock: PlayerPlaybackClock
    let fallbackDuration: TimeInterval?
    let onCommitProgress: (Double) -> Void

    @State private var isScrubbing = false
    @State private var scrubbingProgress: Double = 0

    private var effectiveDuration: TimeInterval {
        max(clock.duration ?? fallbackDuration ?? 0, 0)
    }

    var body: some View {
        let duration = effectiveDuration
        let displayedProgress = isScrubbing ? scrubbingProgress : clock.displayProgress
        let displayedTime = duration > 0 ? displayedProgress * duration : clock.displayCurrentTime
        let times = PlayerCastConsolePolicy.formattedElapsedAndRemaining(
            current: displayedTime,
            duration: duration
        )

        VStack(spacing: 0) {
            PlayerCastElasticSlider(
                value: Binding(
                    get: { displayedProgress },
                    set: { scrubbingProgress = min(max($0, 0), 1) }
                ),
                range: 0...1,
                isDisabled: duration <= 0,
                accessibilityLabelText: "播放进度",
                accessibilityValueText: duration > 0 ? "\(times.elapsed) / \(PlayerCastConsolePolicy.formattedTimestamp(duration))" : "加载中",
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if editing {
                        scrubbingProgress = clock.displayProgress
                    } else if duration > 0 {
                        onCommitProgress(scrubbingProgress)
                    }
                }
            )
            HStack {
                Text(duration > 0 ? times.elapsed : "--:--")
                Spacer()
                Text(duration > 0 ? times.remaining : "--:--")
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Unified Adaptive System-Surface Portrait Cast Page

struct PlayerCastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.playerCastNavigationBridge) private var navigationBridge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject private var castManager = DLNACastSessionManager.shared

    let request: PlayerCastMediaRequest
    var onClose: (() -> Void)? = nil

    @State private var isShowingDeviceSwitcher = false
    @State private var isResolvingStream = false
    @State private var isSwitchingQuality = false
    @State private var isPreparingAirPlayStream = false
    @State private var isAirPlayStoreSwitching = false
    @State private var showsSearchStatusBanner = false
    @State private var airPlayErrorMessage: String?
    @State private var qualityFeedbackMessage: String?
    @State private var localFeedbackMessage: String?
    @State private var isScrubbingDLNA = false
    @State private var scrubbingDLNASeconds: Double = 0
    @State private var dlnaVolumeValue: Double = 50
    @State private var isAirPlayCardPressed = false
    @State private var isAirPlayDockPressed = false
    @State private var didApplyEntryPause = false
    @State private var didPerformUnifiedCastExit = false
    @State private var pausedLocallyForCastEntry = false
    @State private var userManuallyPausedInCastPage = false
    @State private var preferredQualityQN: Int?
    @State private var selectedQualityTitleOverride: String?
    @State private var resolvedAvailableQualities: [CastQualityOption] = []
    @State private var qualityPrefetchTask: Task<Void, Never>?

    private var activeRoute: PlayerCastActiveRoute {
        PlayerCastConsolePolicy.activeRoute(
            dlnaDeviceName: castManager.activeDevice?.friendlyName,
            airPlayRouteName: castManager.airPlayRouteName
        )
    }

    private var displayedMedia: PlayerCastDisplayedMedia {
        PlayerCastConsolePolicy.resolvedConsoleMedia(
            activeRoute: activeRoute,
            activeCastMedia: castManager.activeCastMedia,
            currentMediaKey: request.mediaKey,
            currentTitle: request.title,
            currentAuthorName: request.authorName,
            currentQualityTitle: selectedQualityTitleOverride ?? request.qualityTitle,
            currentActualQuality: preferredQualityQN ?? request.initialQuality,
            currentAvailableQualities: resolvedAvailableQualities.isEmpty
                ? request.initialAvailableQualities
                : resolvedAvailableQualities,
            currentCoverURL: request.coverURL,
            currentCoverFallbackURL: request.coverFallbackURL,
            currentIsLive: request.isLive
        )
    }

    private var isEffectivelyLive: Bool {
        displayedMedia.isLive
    }

    private var effectiveQualityQN: Int? {
        if activeRoute.isDLNA, let activeQN = displayedMedia.actualQuality, activeQN > 0 {
            return activeQN
        }
        return preferredQualityQN ?? displayedMedia.actualQuality ?? request.initialQuality
    }

    private var effectiveQualityTitle: String? {
        if activeRoute.isDLNA, let activeTitle = displayedMedia.qualityTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !activeTitle.isEmpty {
            return activeTitle
        }
        if let override = selectedQualityTitleOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return override
        }
        if let mediaTitle = displayedMedia.qualityTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !mediaTitle.isEmpty {
            return mediaTitle
        }
        if let qn = effectiveQualityQN, qn > 0 {
            if let matched = effectiveAvailableQualities.first(where: { $0.qn == qn })?.title {
                return matched
            }
            return isEffectivelyLive
                ? LiveStreamQuality.defaultTitle(for: qn)
                : CastQualityOption.defaultVODTitle(for: qn)
        }
        return nil
    }

    private var effectiveAvailableQualities: [CastQualityOption] {
        let preferredList: [CastQualityOption] = if activeRoute.isDLNA && !displayedMedia.availableQualities.isEmpty {
            displayedMedia.availableQualities
        } else if !resolvedAvailableQualities.isEmpty {
            resolvedAvailableQualities
        } else {
            displayedMedia.availableQualities
        }
        return PlayerCastQualityPolicy.mergedAvailableQualities(
            preferred: preferredList,
            fallback: request.initialAvailableQualities,
            currentQuality: effectiveQualityQN,
            currentTitle: effectiveQualityTitle,
            isLive: isEffectivelyLive
        )
    }

    private var canSwitchQuality: Bool {
        !displayedMedia.isDifferentFromCurrentPage && !effectiveAvailableQualities.isEmpty
    }

    private var isDLNABuffering: Bool {
        PlayerCastConsolePolicy.dlnaShowsBufferingIndicator(
            activeRoute: activeRoute,
            transportState: castManager.transportState
        )
    }

    private var showsLocalProxyForegroundNotice: Bool {
        PlayerCastConsolePolicy.showsLocalProxyForegroundNotice(
            activeRoute: activeRoute,
            usesLocalProxy: castManager.usesLocalProxy
        )
    }

    private var usesOpaqueSurface: Bool {
        PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
    }

    private var currentBackAction: PlayerCastBackNavigationAction {
        PlayerCastConsolePolicy.backNavigationAction(
            isShowingDeviceSwitcher: isShowingDeviceSwitcher,
            isRouteActive: activeRoute.isActive
        )
    }

    private var isActivelyCastingOnPage: Bool {
        activeRoute.isDLNA || activeRoute.isAirPlay || request.isExternalPlaybackActive()
    }

    private func closeSheet() {
        if let onClose { onClose() } else { dismiss() }
    }

    /// Unified exit convergence: disconnects DLNA (snapshot position -> Stop -> seek & resume local),
    /// recalls AirPlay external video to local paused (suppresses auto-reconnect & emits residual audio notice if needed),
    /// or restores local playback when exiting without any active cast.
    private func executeUnifiedExitSideEffects() {
        guard !didPerformUnifiedCastExit else { return }
        didPerformUnifiedCastExit = true

        qualityPrefetchTask?.cancel()
        qualityPrefetchTask = nil
        showsSearchStatusBanner = false
        castManager.stopDiscovery()

        let exitAction = PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(
            isDLNAActive: castManager.activeDevice != nil,
            isDLNALive: castManager.isCastLive,
            dlnaPositionSeconds: castManager.positionInfo?.relativeTime,
            isAirPlayVideoExternalActive: request.isExternalPlaybackActive(),
            isAirPlayRouteActive: castManager.isAirPlayRouteActive,
            pausedLocallyForCastEntry: pausedLocallyForCastEntry,
            userManuallyPausedInCastPage: userManuallyPausedInCastPage
        )
        pausedLocallyForCastEntry = false
        didApplyEntryPause = false

        switch exitAction {
        case .disconnectDLNAAndResumeLocal(let resumeTime):
            let manager = castManager
            let seekLocal = request.seekLocalPlayback
            let resumeLocal = request.resumeLocalPlayback
            Task { @MainActor in
                await manager.disconnect(stopRemote: true)
                if let resumeTime, resumeTime > 1 {
                    seekLocal(resumeTime)
                }
                resumeLocal()
            }

        case .recallAirPlayToLocalPaused(let showsResidualAudioNotice):
            request.exitAirPlayExternalPlayback()
            if showsResidualAudioNotice {
                request.onHostCastExitNotice?(PlayerCastLocalPlaybackSessionPolicy.airPlayResidualAudioRouteNotice)
            }

        case .keepLocalState(let shouldResumeLocalPlayer):
            if shouldResumeLocalPlayer {
                request.resumeLocalPlayback()
            }
        }
    }

    private func exitCastAndClosePage() {
        localFeedbackMessage = nil
        qualityFeedbackMessage = nil
        executeUnifiedExitSideEffects()
        closeSheet()
    }

    private func syncNavigationBridge() {
        navigationBridge?.isShowingDeviceSwitcher = isShowingDeviceSwitcher
        navigationBridge?.isRouteActive = activeRoute.isActive
        navigationBridge?.isDLNAActive = activeRoute.isDLNA
        navigationBridge?.isAirPlayVideoExternalActive = request.isExternalPlaybackActive()
        navigationBridge?.onRequestReturnToConsole = {
            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                isShowingDeviceSwitcher = false
            }
        }
    }

    private func resumeLocalPlayerIfAirPlayTookOver() {
        let isAirPlayActive = castManager.isAirPlayRouteActive || request.isExternalPlaybackActive()
        guard PlayerCastLocalPlaybackSessionPolicy.shouldResumeLocalPlayerOnAirPlayTakeover(
            pausedLocallyForCastEntry: pausedLocallyForCastEntry,
            userManuallyPausedInCastPage: userManuallyPausedInCastPage,
            isAirPlayActive: isAirPlayActive,
            isDLNAActive: castManager.activeDevice != nil
        ) else {
            return
        }
        pausedLocallyForCastEntry = false
        request.resumeLocalPlayback()
    }

    private func prefetchCastQualitiesIfNeeded() {
        guard !request.isLive, resolvedAvailableQualities.isEmpty else { return }
        qualityPrefetchTask?.cancel()
        let targetQuality = preferredQualityQN ?? request.initialQuality
        qualityPrefetchTask = Task { @MainActor in
            guard let media = try? await request.resolveMedia(targetQuality), !Task.isCancelled else { return }
            if !media.availableQualities.isEmpty {
                resolvedAvailableQualities = media.availableQualities
            }
            if !activeRoute.isDLNA, preferredQualityQN == nil {
                preferredQualityQN = media.actualQuality ?? targetQuality
                if selectedQualityTitleOverride == nil {
                    selectedQualityTitleOverride = media.qualityTitle
                }
            }
        }
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            portraitRoot
        }
        .onAppear {
            didPerformUnifiedCastExit = false
            dlnaVolumeValue = Double(castManager.volume)
            if preferredQualityQN == nil {
                preferredQualityQN = request.initialQuality
            }
            if selectedQualityTitleOverride == nil {
                selectedQualityTitleOverride = request.qualityTitle
            }
            request.resumeAirPlayExternalPlaybackEligibility()
            castManager.refreshAirPlayRouteStatus()
            castManager.startDiscovery()
            if !didApplyEntryPause {
                didApplyEntryPause = true
                let entryDecision = PlayerCastLocalPlaybackSessionPolicy.shouldPauseOnCastEntry(
                    wasLocallyPlaying: request.isLocalPlaying(),
                    isExternalPlaybackActive: request.isExternalPlaybackActive() || castManager.isAirPlayRouteActive,
                    isDLNAActive: castManager.activeDevice != nil
                )
                pausedLocallyForCastEntry = entryDecision.pausedLocallyForCastEntry
                if entryDecision.shouldPauseLocalPlayer {
                    request.pauseLocalPlayback()
                }
            }
            if castManager.isAirPlayRouteActive {
                prepareAirPlayDirectStreamIfNeeded()
            } else {
                prefetchCastQualitiesIfNeeded()
            }
            if !activeRoute.isActive {
                isShowingDeviceSwitcher = false
            }
            syncNavigationBridge()
        }
        .onDisappear {
            executeUnifiedExitSideEffects()
        }
        .onReceive(
            (request.localPlayer?.$isExternalPlaybackActivePublished.eraseToAnyPublisher())
                ?? Empty<Bool, Never>().eraseToAnyPublisher()
        ) { _ in
            syncNavigationBridge()
        }
        .onReceive(
            (request.localPlayer?.airPlayStore.$airPlayAvailableQualities.eraseToAnyPublisher())
                ?? Empty<[CastQualityOption], Never>().eraseToAnyPublisher()
        ) { qualities in
            if !qualities.isEmpty, resolvedAvailableQualities != qualities {
                resolvedAvailableQualities = qualities
            }
        }
        .onReceive(
            (request.localPlayer?.airPlayStore.$airPlayDirectStreamErrorMessage.eraseToAnyPublisher())
                ?? Empty<String?, Never>().eraseToAnyPublisher()
        ) { message in
            if castManager.isAirPlayRouteActive, airPlayErrorMessage != message {
                airPlayErrorMessage = message
            }
        }
        .onReceive(
            (request.localPlayer?.airPlayStore.$airPlayDirectStreamQuality.eraseToAnyPublisher())
                ?? Empty<Int?, Never>().eraseToAnyPublisher()
        ) { quality in
            guard castManager.isAirPlayRouteActive, !isSwitchingQuality, !isPreparingAirPlayStream,
                  let quality else { return }
            preferredQualityQN = quality
            if let title = request.localPlayer?.airPlayStore.airPlayDirectStreamQualityTitle {
                selectedQualityTitleOverride = title
            }
        }
        .onReceive(
            (request.localPlayer?.airPlayStore.$airPlayDirectStreamQualityTitle.eraseToAnyPublisher())
                ?? Empty<String?, Never>().eraseToAnyPublisher()
        ) { title in
            guard castManager.isAirPlayRouteActive, !isSwitchingQuality, !isPreparingAirPlayStream,
                  let title else { return }
            selectedQualityTitleOverride = title
        }
        .onReceive(
            (request.localPlayer?.airPlayStore.$isSwitchingAirPlayDirectStream.eraseToAnyPublisher())
                ?? Empty<Bool, Never>().eraseToAnyPublisher()
        ) { isSwitching in
            if isAirPlayStoreSwitching != isSwitching {
                isAirPlayStoreSwitching = isSwitching
            }
        }
        .onChange(of: isShowingDeviceSwitcher) { _, _ in
            syncNavigationBridge()
        }
        .onChange(of: castManager.isSearching) { _, isSearching in
            if !isSearching {
                showsSearchStatusBanner = false
            }
        }
        .onChange(of: castManager.isAirPlayRouteActive) { _, isActive in
            if isActive {
                prepareAirPlayDirectStreamIfNeeded()
                resumeLocalPlayerIfAirPlayTookOver()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    isShowingDeviceSwitcher = false
                }
            } else {
                airPlayErrorMessage = nil
                if !activeRoute.isActive {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                        isShowingDeviceSwitcher = false
                    }
                }
            }
            syncNavigationBridge()
        }
        .onChange(of: castManager.activeDevice?.id) { _, newID in
            if newID != nil {
                pausedLocallyForCastEntry = false
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    isShowingDeviceSwitcher = false
                }
            } else if !activeRoute.isActive {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher = false
                }
            }
            syncNavigationBridge()
        }
        .onChange(of: castManager.volume) { _, newValue in
            dlnaVolumeValue = Double(newValue)
        }
    }

    // MARK: - Portrait Root (Independent Full-Screen Cast Page: Picker / Console / Switcher)

    private var portraitRoot: some View {
        VStack(spacing: 0) {
            portraitTopBar
                .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
                .padding(.top, 12)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)

            if !activeRoute.isActive {
                portraitDisconnectedPickerBody
            } else if isShowingDeviceSwitcher {
                portraitInPlaceDeviceSwitcherBody
            } else {
                portraitNowCastingConsoleBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var portraitTopBar: some View {
        HStack(spacing: 10) {
            backIconButton

            if activeRoute.isActive && isShowingDeviceSwitcher {
                Text("切换投屏设备")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            } else if activeRoute.isActive,
                      let header = PlayerCastConsolePolicy.routeHeaderPresentation(for: activeRoute)
            {
                activeRoutePill(header)
            } else {
                Text("投屏到设备")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: PlayerCastConsolePolicy.topBarTrailingSpacing) {
                if !activeRoute.isActive || isShowingDeviceSwitcher {
                    refreshIconButton
                }

                closeIconButton(
                    action: closeSheet,
                    label: isActivelyCastingOnPage ? "收起投屏页面（保持投屏）" : "关闭投屏页面"
                )
            }
        }
    }

    private var backIconButton: some View {
        let returnsToConsole = currentBackAction == .returnToConsole
        let accessibilityLabelText: String = if returnsToConsole {
            "返回遥控台"
        } else if isActivelyCastingOnPage {
            "收起投屏页面并返回播放器"
        } else {
            "返回播放器"
        }
        return Button {
            Haptics.light()
            if returnsToConsole {
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher = false
                }
            } else {
                closeSheet()
            }
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .playerCastAdaptiveGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityIdentifier("ui.player.cast.back")
    }

    private func activeRoutePill(_ header: PlayerCastRouteHeaderPresentation) -> some View {
        Button {
            Haptics.light()
            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                isShowingDeviceSwitcher = true
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: header.iconSystemName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                Text(header.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let badge = header.trailingBadge {
                    Text("·")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .playerCastAdaptiveGlass(interactive: true, in: Capsule())
        .biliPlayerExpandedHitTarget(horizontal: 2, vertical: 5)
        .accessibilityLabel("当前投屏设备 \(header.title)")
        .accessibilityHint("轻点切换投屏设备")
        .accessibilityIdentifier("ui.player.cast.activeRoutePill")
    }

    private var refreshIconButton: some View {
        Button {
            Haptics.light()
            castManager.startDiscovery()
        } label: {
            Group {
                if castManager.isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .playerCastAdaptiveGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .disabled(castManager.isSearching)
        .accessibilityLabel("重新搜索设备")
        .accessibilityIdentifier("ui.player.cast.refresh")
    }

    private func closeIconButton(action: @escaping () -> Void, label: String) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .playerCastAdaptiveGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel(label)
        .accessibilityIdentifier("ui.player.cast.close")
    }

    // MARK: - Quality Selection Menu Capsule

    @ViewBuilder
    private var castQualityMenuCapsule: some View {
        let displayTitle = effectiveQualityTitle ?? (isEffectivelyLive ? "实时流" : "清晰度")
        if canSwitchQuality {
            Menu {
                ForEach(effectiveAvailableQualities) { option in
                    Button {
                        Haptics.light()
                        selectCastQuality(option)
                    } label: {
                        HStack {
                            Text(option.badge.map { "\(option.title) · \($0)" } ?? option.title)
                            if option.qn == effectiveQualityQN {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if isSwitchingQuality {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(displayTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !isSwitchingQuality {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    Capsule()
                        .fill(Color(.tertiarySystemFill))
                        .overlay {
                            Capsule().strokeBorder(
                                Color(.separator).opacity(usesOpaqueSurface ? 0.85 : 0.42),
                                lineWidth: usesOpaqueSurface ? 0.9 : 0.5
                            )
                        }
                )
                .contentShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)
            .biliPlayerExpandedHitTarget(horizontal: 6, vertical: 8)
            .disabled(isSwitchingQuality || isResolvingStream || castManager.isConnecting)
            .accessibilityLabel("投屏清晰度")
            .accessibilityValue(isSwitchingQuality ? "正在切换" : displayTitle)
            .accessibilityHint("轻点选择投屏分辨率")
            .accessibilityIdentifier("ui.player.cast.qualityMenu")
        } else if let readonlyTitle = effectiveQualityTitle, !readonlyTitle.isEmpty {
            Text(readonlyTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(.tertiarySystemFill)))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    // MARK: - State 1: Disconnected Device Picker

    private var portraitDisconnectedPickerBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                compactMediaHeaderRow(showsPlayToggle: false)
                statusNoticeBanner
                airPlayDeviceGroup
                dlnaDeviceGroup
            }
            .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
    }

    // MARK: - State 2: Now Casting Console (Adaptive Solid Light/Dark Apple HIG Layout)

    private var portraitNowCastingConsoleBody: some View {
        withCurrentPlayingState { isPlaying in
            GeometryReader { proxy in
                let isTightHeight = proxy.size.height < 560
                let shouldScroll = isTightHeight || dynamicTypeSize.isAccessibilitySize
                let topBreathing = min(max(proxy.size.height * 0.04, 8), 32)
                let artworkMaxHeight = max(min(proxy.size.height * PlayerCastConsolePolicy.artworkMaxHeightRatio, 240), 140)
                let artworkShadowOpacity: Double = colorScheme == .dark
                    ? (isPlaying ? 0.46 : 0.26)
                    : (isPlaying ? 0.18 : 0.09)
                let content = VStack(spacing: 0) {
                    if displayedMedia.isDifferentFromCurrentPage, let device = castManager.activeDevice {
                        mismatchedMediaNoticeBanner(targetDevice: device)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                    }

                    statusNoticeBanner
                        .padding(.horizontal, 20)
                        .padding(.bottom, activeStatusBannerText == nil ? 0 : 8)

                    if showsLocalProxyForegroundNotice {
                        localProxyForegroundNoticeBanner
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                    }

                    Spacer(minLength: topBreathing)
                        .frame(maxHeight: shouldScroll ? 16 : 40)

                    // Hero 16:9 Artwork with Apple Music breathing scale
                    PlayerCastCoverArtwork(
                        coverURL: displayedMedia.coverURL,
                        fallbackURL: displayedMedia.coverFallbackURL,
                        cornerRadius: 18,
                        placeholderIconSize: 30
                    )
                    .frame(maxHeight: artworkMaxHeight)
                    .padding(.horizontal, 20)
                    .scaleEffect(
                        PlayerCastConsolePolicy.artworkScale(
                            isPlaying: isPlaying,
                            reduceMotion: reduceMotion
                        )
                    )
                    .shadow(
                        color: Color.black.opacity(artworkShadowOpacity),
                        radius: isPlaying ? 24 : 10,
                        x: 0,
                        y: isPlaying ? 12 : 5
                    )
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.80),
                        value: isPlaying
                    )

                    Spacer(minLength: shouldScroll ? 18 : 26)

                    // Lower Control Cluster (24pt horizontal inset)
                    VStack(spacing: 0) {
                        // Title + UP主/Quality Menu Capsule + `···` Overflow Menu
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(displayedMedia.title)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                    .multilineTextAlignment(.leading)

                                consoleSubtitleRow
                            }
                            Spacer(minLength: 4)
                            consoleOverflowMenuButton
                        }

                        // Progress Scrubber (VOD) or Live Status Pill
                        scrubberSection
                            .padding(.top, shouldScroll ? 12 : 18)

                        // Thumb-Zone Transport Controls
                        transportControlsRow(isPlaying: isPlaying)
                            .padding(.top, shouldScroll ? 14 : 20)

                        // Unified Sleek Hairline Volume Bar (100% Symmetric AirPlay & DLNA)
                        volumeSection
                            .padding(.top, shouldScroll ? 12 : 20)
                    }
                    .padding(.horizontal, 24)

                    Spacer(minLength: shouldScroll ? 14 : 22)

                    // Clean Symmetric Adaptive Bottom Dock
                    portraitBottomDock
                        .padding(.horizontal, 24)
                        .padding(.bottom, 16)
                }
                .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)

                if shouldScroll {
                    ScrollView(showsIndicators: false) { content }
                } else {
                    content
                }
            }
        }
    }

    @ViewBuilder
    private var consoleSubtitleRow: some View {
        let authorText = displayedMedia.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let primarySubtitle = (authorText?.isEmpty == false ? authorText : nil)
            ?? (isEffectivelyLive ? "正在直播" : "哔哩哔哩视频")

        if isEffectivelyLive {
            Text(primarySubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        } else if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                Text(primarySubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                castQualityMenuCapsule
            }
        } else {
            HStack(spacing: 8) {
                Text(primarySubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(0)

                castQualityMenuCapsule
                    .layoutPriority(1)
            }
        }
    }

    private var localProxyForegroundNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "sun.max.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("已开启本机中转播放，请保持应用前台亮屏以免中断")
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(contentCardBackground(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ui.player.cast.localProxyForegroundNotice")
    }

    private func mismatchedMediaNoticeBanner(targetDevice: DLNADevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "tv")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityHidden(true)

            Text("电视正在播放其他内容")
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                Haptics.light()
                castToDLNADevice(targetDevice)
            } label: {
                Text(request.isLive ? "改投当前直播" : "改投当前视频")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.primary))
            }
            .buttonStyle(.plain)
            .disabled(isResolvingStream || isSwitchingQuality || castManager.isConnecting)
            .accessibilityIdentifier("ui.player.cast.recastCurrent")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(contentCardBackground(cornerRadius: 12))
    }

    // MARK: - State 3: In-Place Device Switcher (Collapsed Hero + No Duplicate Bottom Dock)

    private var portraitInPlaceDeviceSwitcherBody: some View {
        VStack(spacing: 0) {
            compactMediaHeaderRow(showsPlayToggle: true)
                .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    statusNoticeBanner
                    airPlayDeviceGroup
                    dlnaDeviceGroup
                }
                .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 28)
            }
        }
    }

    // MARK: - Clean Symmetric Adaptive Bottom Dock

    private var portraitBottomDock: some View {
        HStack(spacing: 12) {
            // Slot 1: Full-area Native AirPlay Picker
            ZStack {
                VStack(spacing: 5) {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.primary)
                        .offset(y: 0.8)
                        .frame(width: 44, height: 26)
                    Text("隔空播放")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    if isAirPlayDockPressed {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                PlayerAirPlayFullAreaTriggerView(
                    prioritizesVideoDevices: true,
                    showsTrailingNativePicker: false,
                    accessibilityLabelText: "隔空播放",
                    accessibilityValueText: activeRoute.isAirPlay ? "已连接" : "未连接",
                    onHighlightChange: { pressed in
                        isAirPlayDockPressed = pressed
                    },
                    onWillBeginPresentingRoutes: {
                        prepareAirPlayDirectStreamIfNeeded()
                    },
                    onDidEndPresentingRoutes: {
                        castManager.refreshAirPlayRouteStatus()
                        if castManager.isAirPlayRouteActive || request.isExternalPlaybackActive() {
                            prepareAirPlayDirectStreamIfNeeded()
                            resumeLocalPlayerIfAirPlayTookOver()
                        }
                    }
                )
                .accessibilityIdentifier("ui.player.cast.airPlayPicker")
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 58)

            // Slot 2: In-Place Device Switcher
            Button {
                Haptics.light()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher.toggle()
                }
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "tv")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 26)
                    Text("切换设备")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .frame(minHeight: 58)
            .accessibilityLabel("切换投屏设备")
            .accessibilityIdentifier("ui.player.cast.switchDevice")

            // Slot 3: Unified Exit Casting (covers both DLNA & AirPlay and closes cast page)
            if activeRoute.isActive {
                Button {
                    Haptics.light()
                    exitCastAndClosePage()
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "tv.slash")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 26)
                        Text("结束投屏")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(minHeight: 58)
                .accessibilityLabel("结束投屏")
                .accessibilityIdentifier("ui.player.cast.disconnect")
            }
        }
    }

    // MARK: - Shared Console Subcomponents

    private func withCurrentPlayingState<Content: View>(
        @ViewBuilder content: @escaping (Bool) -> Content
    ) -> some View {
        Group {
            if activeRoute.isDLNA {
                content(castManager.transportState == .playing)
            } else if let localPlayer = request.localPlayer {
                PlayerCastLocalTransportBridge(player: localPlayer, content: content)
            } else {
                content(true)
            }
        }
    }

    private var consoleOverflowMenuButton: some View {
        Menu {
            if activeRoute.isDLNA {
                Button {
                    Haptics.light()
                    Task { await castManager.toggleLocalProxyAndRecast() }
                } label: {
                    Label(
                        castManager.usesLocalProxy ? "关闭本机中转播放" : "本机中转播放（电视无法加载时开启）",
                        systemImage: castManager.usesLocalProxy ? "checkmark.circle.fill" : "network.badge.shield.half.filled"
                    )
                }
            } else if airPlayErrorMessage != nil {
                Button {
                    Haptics.light()
                    prepareAirPlayDirectStreamIfNeeded()
                } label: {
                    Label("重试隔空播放", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            Button {
                Haptics.light()
                showsSearchStatusBanner = true
                castManager.startDiscovery()
            } label: {
                Label("重新搜索局域网设备", systemImage: "arrow.clockwise")
            }

            if activeRoute.isActive {
                Divider()
                Button(role: .destructive) {
                    Haptics.light()
                    exitCastAndClosePage()
                } label: {
                    Label("结束投屏", systemImage: "tv.slash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
        }
        .playerCastAdaptiveGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel("更多投屏选项")
        .accessibilityIdentifier("ui.player.cast.moreMenu")
    }

    @ViewBuilder
    private var scrubberSection: some View {
        if isEffectivelyLive {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text("LIVE · 直播中")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 8)

                castQualityMenuCapsule
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(contentCardBackground(cornerRadius: 14))
        } else if activeRoute.isDLNA {
            dlnaScrubberRow
        } else if let localPlayer = request.localPlayer {
            PlayerCastLocalScrubberRow(
                clock: localPlayer.playbackClock,
                fallbackDuration: localPlayer.displayDuration,
                onCommitProgress: { progress in
                    localPlayer.seek(to: progress)
                }
            )
        }
    }

    private var dlnaScrubberRow: some View {
        let duration = max(castManager.positionInfo?.duration ?? 0, 0)
        let current = isScrubbingDLNA ? scrubbingDLNASeconds : (castManager.positionInfo?.relativeTime ?? 0)
        let times = PlayerCastConsolePolicy.formattedElapsedAndRemaining(
            current: current,
            duration: duration
        )

        return VStack(spacing: 0) {
            PlayerCastElasticSlider(
                value: Binding(
                    get: { duration > 0 ? min(max(current, 0), duration) : 0 },
                    set: { scrubbingDLNASeconds = $0 }
                ),
                range: 0...max(duration, 1),
                isDisabled: duration <= 0,
                accessibilityLabelText: "投屏进度",
                accessibilityValueText: duration > 0 ? "\(times.elapsed) / \(PlayerCastConsolePolicy.formattedTimestamp(duration))" : "同步中",
                onEditingChanged: { editing in
                    isScrubbingDLNA = editing
                    if editing {
                        scrubbingDLNASeconds = castManager.positionInfo?.relativeTime ?? 0
                    } else if duration > 0 {
                        Task { await castManager.seek(to: scrubbingDLNASeconds) }
                    }
                }
            )
            HStack {
                Text(duration > 0 ? times.elapsed : "--:--")
                Spacer()
                Text(duration > 0 ? times.remaining : "--:--")
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func transportControlsRow(isPlaying: Bool) -> some View {
        HStack(spacing: 38) {
            Button {
                Haptics.light()
                seekCurrentCast(by: -15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isEffectivelyLive)
            .opacity(isEffectivelyLive ? 0.28 : 1)
            .accessibilityLabel("快退 15 秒")

            Button {
                Haptics.light()
                toggleCurrentCastPlayback()
            } label: {
                Group {
                    if isDLNABuffering {
                        ProgressView()
                            .controlSize(.regular)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.primary)
                            .offset(x: isPlaying ? 0 : 1.5)
                    }
                }
                .frame(width: 68, height: 68)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .playerCastAdaptiveGlass(interactive: true, in: Circle())
            .accessibilityLabel(isDLNABuffering ? "设备缓冲中" : (isPlaying ? "暂停投屏" : "继续播放"))
            .accessibilityIdentifier("ui.player.cast.playPause")

            Button {
                Haptics.light()
                seekCurrentCast(by: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(isEffectivelyLive)
            .opacity(isEffectivelyLive ? 0.28 : 1)
            .accessibilityLabel("快进 15 秒")
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var volumeSection: some View {
        if activeRoute.isDLNA {
            if castManager.activeDevice?.renderingControlURL != nil {
                HStack(spacing: 12) {
                    Image(systemName: "speaker.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    PlayerCastElasticSlider(
                        value: $dlnaVolumeValue,
                        range: 0...100,
                        accessibilityLabelText: "电视音量",
                        accessibilityValueText: "\(Int(dlnaVolumeValue.rounded()))%",
                        accessibilityStep: 0.05,
                        onEditingChanged: { editing in
                            if !editing {
                                let target = Int(dlnaVolumeValue.rounded())
                                Task {
                                    let succeeded = await castManager.setVolume(target)
                                    if !succeeded {
                                        dlnaVolumeValue = Double(castManager.volume)
                                    }
                                }
                            }
                        }
                    )

                    Image(systemName: "speaker.wave.3.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        } else if activeRoute.isAirPlay {
            PlayerCastAirPlayVolumeRow()
        }
    }

    private func compactMediaHeaderRow(showsPlayToggle: Bool) -> some View {
        let headerLineLimit = dynamicTypeSize.isAccessibilitySize ? 2 : 1
        return withCurrentPlayingState { isPlaying in
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    let mediaInfoContent = HStack(spacing: 12) {
                        PlayerCastCoverArtwork(
                            coverURL: displayedMedia.coverURL,
                            fallbackURL: displayedMedia.coverFallbackURL,
                            cornerRadius: 10,
                            placeholderIconSize: 16
                        )
                        .frame(width: 72)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(displayedMedia.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(headerLineLimit)
                                .multilineTextAlignment(.leading)
                            if let deviceName = activeRoute.deviceName {
                                Text("正在投屏 · \(deviceName)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(headerLineLimit)
                                    .multilineTextAlignment(.leading)
                            } else {
                                let authorText = displayedMedia.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)
                                Text(
                                    (authorText?.isEmpty == false ? authorText : nil)
                                        ?? (isEffectivelyLive ? "正在直播" : "哔哩哔哩视频")
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(headerLineLimit)
                                .multilineTextAlignment(.leading)
                            }
                        }

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())

                    if activeRoute.isActive && isShowingDeviceSwitcher {
                        Button {
                            Haptics.light()
                            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                                isShowingDeviceSwitcher = false
                            }
                        } label: {
                            mediaInfoContent
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("返回遥控台，\(displayedMedia.title)")
                        .accessibilityHint("轻点返回投屏遥控台")
                        .accessibilityIdentifier("ui.player.cast.compactHeaderReturn")
                    } else {
                        mediaInfoContent
                    }

                    if showsPlayToggle && activeRoute.isActive {
                        Button {
                            Haptics.light()
                            toggleCurrentCastPlayback()
                        } label: {
                            Group {
                                if isDLNABuffering {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .offset(x: isPlaying ? 0 : 1)
                                }
                            }
                            .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .playerCastAdaptiveGlass(interactive: true, in: Circle())
                        .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 4)
                        .accessibilityLabel(isDLNABuffering ? "设备缓冲中" : (isPlaying ? "暂停投屏" : "继续播放"))
                    }
                }
                .padding(10)

                if canSwitchQuality {
                    Rectangle()
                        .fill(Color(.separator).opacity(0.45))
                        .frame(height: 0.5)
                        .padding(.horizontal, 12)

                    HStack(spacing: 8) {
                        Text("投屏清晰度")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        castQualityMenuCapsule
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    // MARK: - Device Groups (Adaptive High-Readability Cards, Whole AirPlay Card Tappable)

    private var airPlayDeviceGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("隔空播放")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            ZStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(activeRoute.isAirPlay ? Color.primary : Color(.tertiarySystemFill))
                            .frame(width: 36, height: 36)
                        if isPreparingAirPlayStream {
                            ProgressView()
                                .controlSize(.small)
                                .tint(activeRoute.isAirPlay ? Color(.systemBackground) : .primary)
                        } else {
                            Image(systemName: "airplayvideo")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(activeRoute.isAirPlay ? Color(.systemBackground) : .primary)
                                .offset(y: 1.0)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("隔空播放")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        Text(airPlayStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(airPlayErrorMessage != nil ? Color.primary : Color.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)

                    if activeRoute.isAirPlay {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.primary)
                    }

                    // Reserve trailing space for the visible native AVRoutePickerView fallback.
                    Color.clear
                        .frame(width: 34, height: 34)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(contentCardBackground(cornerRadius: 16, isPressed: isAirPlayCardPressed))
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                PlayerAirPlayFullAreaTriggerView(
                    prioritizesVideoDevices: true,
                    showsTrailingNativePicker: true,
                    accessibilityLabelText: "隔空播放，\(airPlayStatusSubtitle)",
                    accessibilityValueText: activeRoute.isAirPlay ? "已连接" : "未连接",
                    onHighlightChange: { pressed in
                        isAirPlayCardPressed = pressed
                    },
                    onWillBeginPresentingRoutes: {
                        prepareAirPlayDirectStreamIfNeeded()
                    },
                    onDidEndPresentingRoutes: {
                        castManager.refreshAirPlayRouteStatus()
                        if castManager.isAirPlayRouteActive || request.isExternalPlaybackActive() {
                            prepareAirPlayDirectStreamIfNeeded()
                            resumeLocalPlayerIfAirPlayTookOver()
                        }
                    }
                )
                .accessibilityIdentifier("ui.player.cast.airPlayCard")
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var dlnaDeviceGroup: some View {
        let rowLineLimit = dynamicTypeSize.isAccessibilitySize ? 2 : 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("局域网投屏设备")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if castManager.isSearching && !castManager.devices.isEmpty {
                    ProgressView()
                        .controlSize(.mini)
                } else if !castManager.devices.isEmpty {
                    Text("已发现 \(castManager.devices.count) 台")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if castManager.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if castManager.isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在搜索同一 Wi-Fi 下的投屏设备…")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                            }
                        } else {
                            Text(castManager.searchErrorMessage ?? "未发现可用的局域网投屏设备")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("请确保手机与电视或投影仪连接同一 Wi-Fi，并开启电视端的投屏服务。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 10) {
                                Button {
                                    Haptics.light()
                                    castManager.startDiscovery()
                                } label: {
                                    Label("重新搜索", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule()
                                                .fill(Color(.tertiarySystemFill))
                                                .overlay {
                                                    Capsule().strokeBorder(Color(.separator).opacity(0.45), lineWidth: 0.7)
                                                }
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("ui.player.cast.emptyRetry")

                                if castManager.searchError == .localNetworkRestricted,
                                   let settingsURL = URL(string: UIApplication.openSettingsURLString)
                                {
                                    Button {
                                        Haptics.light()
                                        openURL(settingsURL)
                                    } label: {
                                        Label("打开系统设置", systemImage: "gear")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color(.systemBackground))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(Capsule().fill(Color.primary))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("ui.player.cast.openSettings")
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                } else {
                    ForEach(Array(castManager.devices.enumerated()), id: \.element.id) { index, device in
                        let isSelected = castManager.activeDevice?.id == device.id
                        Button {
                            Haptics.light()
                            castToDLNADevice(device)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(isSelected ? Color.primary : Color(.tertiarySystemFill))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: isSelected ? "tv.fill" : "tv")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(isSelected ? Color(.systemBackground) : .primary)
                                }
                                .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.friendlyName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(rowLineLimit)
                                    Text(device.subtitleText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(rowLineLimit)
                                }

                                Spacer(minLength: 8)

                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isResolvingStream || isSwitchingQuality || castManager.isConnecting)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityValue(isSelected ? "已连接" : "未连接")

                        if index < castManager.devices.count - 1 {
                            Rectangle()
                                .fill(Color(.separator).opacity(0.45))
                                .frame(height: 0.5)
                                .padding(.leading, 62)
                        }
                    }
                }
            }
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    private var activeStatusBannerText: String? {
        PlayerCastConsolePolicy.resolvedStatusBannerText(
            isResolvingStream: isResolvingStream,
            isSwitchingQuality: isSwitchingQuality,
            isPreparingAirPlayStream: isPreparingAirPlayStream || (activeRoute.isAirPlay && isAirPlayStoreSwitching),
            airPlayErrorMessage: airPlayErrorMessage,
            isSearchingDLNA: castManager.isSearching,
            showsSearchBanner: showsSearchStatusBanner,
            qualityFeedbackMessage: qualityFeedbackMessage,
            localFeedbackMessage: localFeedbackMessage,
            managerStatusMessage: castManager.statusMessage,
            transportState: castManager.transportState,
            activeRoute: activeRoute
        )
    }

    @ViewBuilder
    private var statusNoticeBanner: some View {
        if let message = activeStatusBannerText, !message.isEmpty {
            HStack(spacing: 8) {
                if isResolvingStream
                    || isSwitchingQuality
                    || isPreparingAirPlayStream
                    || (activeRoute.isAirPlay && isAirPlayStoreSwitching)
                    || castManager.isConnecting
                    || (showsSearchStatusBanner && castManager.isSearching)
                    || isDLNABuffering
                {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(contentCardBackground(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }

    private func contentCardBackground(cornerRadius: CGFloat, isPressed: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return shape
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay {
                if isPressed {
                    shape.fill(Color(.quaternarySystemFill))
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color(.separator).opacity(usesOpaqueSurface ? 0.85 : (colorScheme == .dark ? 0.36 : 0.26)),
                    lineWidth: usesOpaqueSurface ? 1.0 : 0.5
                )
            }
    }

    // MARK: - Helpers & Actions

    private var airPlayStatusSubtitle: String {
        if isPreparingAirPlayStream {
            return "正在准备隔空播放…"
        }
        if let airPlayErrorMessage, !airPlayErrorMessage.isEmpty {
            return "隔空播放准备失败：\(airPlayErrorMessage)"
        }
        if let route = castManager.airPlayRouteName {
            return "已连接：\(route) · 轻点切换或断开"
        }
        return "轻点选择 Apple TV 或支持隔空播放的电视"
    }

    private func toggleCurrentCastPlayback() {
        if activeRoute.isDLNA {
            Task { await castManager.togglePlayPause() }
        } else {
            let wasPlaying = request.isLocalPlaying()
            _ = request.localPlayer?.togglePlayback()
            userManuallyPausedInCastPage = wasPlaying
            if !wasPlaying {
                pausedLocallyForCastEntry = false
            }
        }
    }

    private func seekCurrentCast(by delta: TimeInterval) {
        guard !isEffectivelyLive else { return }
        if activeRoute.isDLNA {
            Task { await castManager.seek(by: delta) }
        } else {
            request.localPlayer?.seek(by: delta)
        }
    }

    private func applyResolvedQualityMetadata(
        from media: BiliAPIClient.CastResolvedMedia,
        requestedQuality: Int?
    ) {
        if !media.availableQualities.isEmpty {
            resolvedAvailableQualities = media.availableQualities
        }
        let evaluation = PlayerCastQualityPolicy.evaluateSwitchResult(
            requestedQuality: requestedQuality,
            actualQuality: media.actualQuality,
            actualTitle: media.qualityTitle,
            availableQualities: effectiveAvailableQualities,
            isLive: media.isLive
        )
        preferredQualityQN = evaluation.effectiveQuality
        selectedQualityTitleOverride = evaluation.effectiveTitle
        qualityFeedbackMessage = evaluation.feedbackMessage
    }

    private func selectCastQuality(_ option: CastQualityOption) {
        guard !isSwitchingQuality, !isResolvingStream, !castManager.isConnecting else { return }
        guard option.qn != effectiveQualityQN else { return }

        qualityPrefetchTask?.cancel()
        qualityPrefetchTask = nil
        localFeedbackMessage = nil
        qualityFeedbackMessage = nil

        let previousQN = preferredQualityQN
        let previousTitle = selectedQualityTitleOverride

        preferredQualityQN = option.qn
        selectedQualityTitleOverride = option.title

        switch activeRoute {
        case .none:
            // Disconnected pre-selection: will be applied when user picks a DLNA or AirPlay device.
            break

        case .dlna:
            guard !displayedMedia.isDifferentFromCurrentPage else {
                preferredQualityQN = previousQN
                selectedQualityTitleOverride = previousTitle
                return
            }
            isSwitchingQuality = true
            Task { @MainActor in
                defer { isSwitchingQuality = false }
                do {
                    let media = try await castManager.switchQuality(to: option.qn) { qn in
                        try await request.resolveMedia(qn)
                    }
                    applyResolvedQualityMetadata(from: media, requestedQuality: option.qn)
                    Haptics.success()
                } catch {
                    preferredQualityQN = previousQN
                    selectedQualityTitleOverride = previousTitle
                    localFeedbackMessage = "切换清晰度失败：\(error.localizedDescription)"
                }
            }

        case .airPlay:
            guard let switchAirPlay = request.switchAirPlayQuality else {
                preferredQualityQN = previousQN
                selectedQualityTitleOverride = previousTitle
                return
            }
            isSwitchingQuality = true
            airPlayErrorMessage = nil
            Task { @MainActor in
                defer { isSwitchingQuality = false }
                do {
                    let media = try await switchAirPlay(option.qn)
                    applyResolvedQualityMetadata(from: media, requestedQuality: option.qn)
                    Haptics.success()
                } catch {
                    preferredQualityQN = previousQN
                    selectedQualityTitleOverride = previousTitle
                    localFeedbackMessage = "切换清晰度失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func prepareAirPlayDirectStreamIfNeeded() {
        guard !isPreparingAirPlayStream, let ensureDirect = request.ensureAirPlayDirectStream else { return }
        qualityPrefetchTask?.cancel()
        qualityPrefetchTask = nil
        isPreparingAirPlayStream = true
        airPlayErrorMessage = nil
        let targetQuality = preferredQualityQN
        Task { @MainActor in
            defer { isPreparingAirPlayStream = false }
            airPlayErrorMessage = await ensureDirect(targetQuality)
            if let player = request.localPlayer {
                if !player.airPlayAvailableQualities.isEmpty {
                    resolvedAvailableQualities = player.airPlayAvailableQualities
                }
                if let actualQN = player.airPlayDirectStreamQuality {
                    let evaluation = PlayerCastQualityPolicy.evaluateSwitchResult(
                        requestedQuality: targetQuality,
                        actualQuality: actualQN,
                        actualTitle: player.airPlayDirectStreamQualityTitle,
                        availableQualities: effectiveAvailableQualities,
                        isLive: request.isLive
                    )
                    preferredQualityQN = evaluation.effectiveQuality
                    selectedQualityTitleOverride = evaluation.effectiveTitle
                    if let feedback = evaluation.feedbackMessage {
                        qualityFeedbackMessage = feedback
                    }
                }
            }
            resumeLocalPlayerIfAirPlayTookOver()
        }
    }

    private func castToDLNADevice(_ device: DLNADevice) {
        guard !isResolvingStream, !isSwitchingQuality, !castManager.isConnecting else { return }
        qualityPrefetchTask?.cancel()
        qualityPrefetchTask = nil
        isResolvingStream = true
        localFeedbackMessage = "正在准备投屏画面…"
        qualityFeedbackMessage = nil
        let targetQuality = preferredQualityQN
        Task { @MainActor in
            defer { isResolvingStream = false }
            do {
                let media = try await request.resolveMedia(targetQuality)
                let currentTime = request.currentPlaybackTime()
                try await castManager.cast(
                    media: media,
                    startTime: currentTime,
                    to: device,
                    metadata: request.activeCastMetadata
                )
                applyResolvedQualityMetadata(from: media, requestedQuality: targetQuality)
                pausedLocallyForCastEntry = false
                request.pauseLocalPlayback()
                Haptics.success()
                localFeedbackMessage = nil
            } catch {
                localFeedbackMessage = error.localizedDescription
            }
        }
    }
}
