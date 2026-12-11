import AVKit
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

nonisolated struct PlayerCastDisplayedMedia: Equatable, Sendable {
    let title: String
    let authorName: String?
    let qualityTitle: String?
    let coverURL: URL?
    let coverFallbackURL: URL?
    let isLive: Bool
    let isDifferentFromCurrentPage: Bool

    var metadataSubtitle: String {
        PlayerCastConsolePolicy.formattedMetadataSubtitle(
            authorName: authorName,
            qualityTitle: qualityTitle,
            isLive: isLive
        )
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
        currentCoverURL: URL?,
        currentCoverFallbackURL: URL?,
        currentIsLive: Bool
    ) -> PlayerCastDisplayedMedia {
        if activeRoute.isDLNA, let activeCastMedia {
            return PlayerCastDisplayedMedia(
                title: activeCastMedia.title,
                authorName: activeCastMedia.authorName,
                qualityTitle: activeCastMedia.qualityTitle,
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
            coverURL: currentCoverURL,
            coverFallbackURL: currentCoverFallbackURL,
            isLive: currentIsLive,
            isDifferentFromCurrentPage: false
        )
    }

    static func resolvedStatusBannerText(
        isResolvingStream: Bool,
        isPreparingAirPlayStream: Bool,
        airPlayErrorMessage: String?,
        isSearchingDLNA: Bool,
        showsSearchBanner: Bool,
        localFeedbackMessage: String?,
        managerStatusMessage: String?,
        transportState: DLNATransportState,
        activeRoute: PlayerCastActiveRoute
    ) -> String? {
        if isResolvingStream {
            return "正在准备投屏画面…"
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
            routePickerView.tintColor = UIColor.white.withAlphaComponent(0.84)
            routePickerView.activeTintColor = .white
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

private struct PlayerCastHiddenVolumeBridge: UIViewRepresentable {
    let controller: PlayerSystemControlsController

    func makeUIView(context _: Context) -> PlayerSystemControlsHostView {
        let view = PlayerSystemControlsHostView()
        view.onScreenChange = { [weak controller] volumeView, screen in
            controller?.attach(volumeView: volumeView, screen: screen)
        }
        controller.attach(volumeView: view.volumeView, screen: view.window?.windowScene?.screen)
        return view
    }

    func updateUIView(_ uiView: PlayerSystemControlsHostView, context _: Context) {
        controller.attach(volumeView: uiView.volumeView, screen: uiView.window?.windowScene?.screen)
    }
}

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
                    .foregroundStyle(Color.white.opacity(0.78))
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
                    .foregroundStyle(Color.white.opacity(0.78))
                    .accessibilityHidden(true)
            }

            if showsHardwareVolumeHint {
                Text("当前系统环境请使用侧边音量键调节隔空播放音量")
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.76))
                    .multilineTextAlignment(.center)
            }
        }
        .background {
            PlayerCastHiddenVolumeBridge(controller: systemControls)
                .frame(width: 1, height: 1)
                .opacity(0.01)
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
                    .fill(Color.white.opacity(highContrast ? 0.34 : 0.22))
                    .frame(height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isDisabled ? 0.42 : (isDragging ? 1.0 : 0.92)))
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
    let coverURL: URL?
    let coverFallbackURL: URL?
    let isLive: Bool
    let localPlayer: PlayerStateViewModel?
    let currentPlaybackTime: () -> TimeInterval
    let resolveMedia: () async throws -> BiliAPIClient.CastResolvedMedia
    let pauseLocalPlayback: () -> Void
    let ensureAirPlayDirectStream: (() async -> String?)?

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
            coverURL: coverURL,
            coverFallbackURL: coverFallbackURL,
            isLive: isLive
        )
    }

    @MainActor
    static func videoDetail(
        detailViewModel: VideoDetailViewModel,
        viewModel: PlayerStateViewModel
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
        return PlayerCastMediaRequest(
            mediaKey: mediaKey,
            title: detailViewModel.detail.title,
            authorName: detailViewModel.detail.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines),
            qualityTitle: detailViewModel.selectedPlayVariant?.title,
            coverURL: thumbURL,
            coverFallbackURL: fallbackURL,
            isLive: false,
            localPlayer: viewModel,
            currentPlaybackTime: { viewModel.playbackClock.currentTime },
            resolveMedia: {
                guard let cid = detailViewModel.selectedCID ?? detailViewModel.detail.cid, cid > 0 else {
                    throw BiliAPIError.emptyPlayURL
                }
                return try await detailViewModel.api.fetchCastPlayURL(
                    bvid: detailViewModel.detail.bvid,
                    aid: detailViewModel.detail.aid,
                    cid: cid,
                    pgcEpisodeID: detailViewModel.detail.pgcEpisodeID,
                    title: detailViewModel.detail.title,
                    preferredQuality: detailViewModel.selectedPlayVariant?.quality,
                    cdnPreference: detailViewModel.libraryStore.effectivePlaybackCDNPreference
                )
            },
            pauseLocalPlayback: { viewModel.pause() },
            ensureAirPlayDirectStream: {
                await viewModel.ensureAirPlayDirectStreamIfNeeded()
            }
        )
    }

    @MainActor
    static func liveRoom(viewModel: LiveRoomViewModel) -> PlayerCastMediaRequest {
        PlayerCastMediaRequest(
            mediaKey: "live:\(viewModel.roomID)",
            title: viewModel.title.isEmpty ? "直播间 \(viewModel.roomID)" : viewModel.title,
            authorName: viewModel.anchorName,
            qualityTitle: viewModel.currentQualityTitle,
            coverURL: viewModel.displayCoverImageURL,
            coverFallbackURL: nil,
            isLive: true,
            localPlayer: viewModel.playerViewModel,
            currentPlaybackTime: { 0 },
            resolveMedia: { try viewModel.makeCastResolvedMedia() },
            pauseLocalPlayback: { viewModel.playerViewModel?.pause() },
            ensureAirPlayDirectStream: {
                await viewModel.playerViewModel?.ensureAirPlayDirectStreamIfNeeded()
            }
        )
    }
}

// MARK: - Single-Size Full-Height Portrait Sheet Presentation Helper

extension View {
    func appPlayerCastVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppPlayerCastVideoSheetModifier(
                isPresented: isPresented,
                context: context,
                sheetContent: content
            )
        )
    }
}

private struct AppPlayerCastVideoSheetModifier<SheetContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        content
            .appFullWidthVideoSheet(
                isPresented: $isPresented,
                context: context,
                kind: .mediumOrLarge,
                allowBackgroundInteraction: false,
                customDetents: PlayerCastConsolePolicy.portraitSheetDetents,
                overrideColorScheme: .dark,
                dragIndicatorVisibility: PlayerCastConsolePolicy.portraitDragIndicatorVisibility,
                prefersSystemPageSizingOnIPad: true,
                anchorsToSplitCommentsColumn: false,
                anchorsToSplitPlayerColumn: false
            ) {
                sheetContent()
            }
    }
}

// MARK: - Shared Ambient Backdrop & Artwork Surfaces (Content Layer)

private struct PlayerCastAmbientBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let coverURL: URL?
    let fallbackURL: URL?
    let isLive: Bool

    var body: some View {
        let usesOpaque = PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
        ZStack {
            Color(red: 0.075, green: 0.078, blue: 0.095)
            if !usesOpaque {
                ambientGradient
                if let coverURL {
                    GeometryReader { proxy in
                        CachedRemoteImage(
                            url: coverURL,
                            fallbackURL: fallbackURL,
                            targetPixelSize: 240,
                            animatesAppearance: false
                        ) { image in
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .scaleEffect(1.24)
                                .blur(radius: 46)
                                .saturation(1.32)
                        } placeholder: {
                            Color.clear
                        }
                    }
                    .opacity(0.72)
                }
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.54),
                        Color.black.opacity(0.72),
                        Color.black.opacity(0.88),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var ambientGradient: some View {
        LinearGradient(
            colors: isLive
                ? [Color(red: 0.20, green: 0.10, blue: 0.16), Color(red: 0.06, green: 0.06, blue: 0.08)]
                : [Color(red: 0.12, green: 0.13, blue: 0.20), Color(red: 0.05, green: 0.06, blue: 0.08)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

private struct PlayerCastCoverArtwork: View {
    let coverURL: URL?
    let fallbackURL: URL?
    let cornerRadius: CGFloat
    var placeholderIconSize: CGFloat = 26

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.black.opacity(0.28)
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
                shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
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
            .foregroundStyle(Color.white.opacity(0.78))
        }
    }
}

// MARK: - Unified Monochrome Apple Music-Style Portrait Cast Sheet

struct PlayerCastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject private var castManager = DLNACastSessionManager.shared

    let request: PlayerCastMediaRequest
    var onClose: (() -> Void)? = nil

    @State private var isShowingDeviceSwitcher = false
    @State private var isResolvingStream = false
    @State private var isPreparingAirPlayStream = false
    @State private var showsSearchStatusBanner = false
    @State private var airPlayErrorMessage: String?
    @State private var localFeedbackMessage: String?
    @State private var isScrubbingDLNA = false
    @State private var scrubbingDLNASeconds: Double = 0
    @State private var dlnaVolumeValue: Double = 50
    @State private var isAirPlayCardPressed = false
    @State private var isAirPlayDockPressed = false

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
            currentQualityTitle: request.qualityTitle,
            currentCoverURL: request.coverURL,
            currentCoverFallbackURL: request.coverFallbackURL,
            currentIsLive: request.isLive
        )
    }

    private var isEffectivelyLive: Bool {
        displayedMedia.isLive
    }

    private var isDLNABuffering: Bool {
        PlayerCastConsolePolicy.dlnaShowsBufferingIndicator(
            activeRoute: activeRoute,
            transportState: castManager.transportState
        )
    }

    private var usesOpaqueSurface: Bool {
        PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
    }

    private func closeSheet() {
        if let onClose { onClose() } else { dismiss() }
    }

    var body: some View {
        ZStack {
            PlayerCastAmbientBackdrop(
                coverURL: displayedMedia.coverURL,
                fallbackURL: displayedMedia.coverFallbackURL,
                isLive: isEffectivelyLive
            )

            portraitRoot
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            dlnaVolumeValue = Double(castManager.volume)
            castManager.refreshAirPlayRouteStatus()
            castManager.startDiscovery()
            if castManager.isAirPlayRouteActive {
                prepareAirPlayDirectStreamIfNeeded()
            }
            if !activeRoute.isActive {
                isShowingDeviceSwitcher = false
            }
        }
        .onDisappear {
            showsSearchStatusBanner = false
            castManager.stopDiscovery()
        }
        .onChange(of: castManager.isSearching) { _, isSearching in
            if !isSearching {
                showsSearchStatusBanner = false
            }
        }
        .onChange(of: castManager.isAirPlayRouteActive) { _, isActive in
            if isActive {
                prepareAirPlayDirectStreamIfNeeded()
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
        }
        .onChange(of: castManager.activeDevice?.id) { _, newID in
            if newID != nil {
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    isShowingDeviceSwitcher = false
                }
            } else if !activeRoute.isActive {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher = false
                }
            }
        }
        .onChange(of: castManager.volume) { _, newValue in
            dlnaVolumeValue = Double(newValue)
        }
    }

    // MARK: - Portrait Root (Single `.large` Full-Height Sheet: Picker / Console / Switcher)

    private var portraitRoot: some View {
        VStack(spacing: 0) {
            portraitTopBar
                .frame(maxWidth: PlayerCastConsolePolicy.maxConsoleContentWidth)
                .padding(.top, 18)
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
        HStack(spacing: 12) {
            if activeRoute.isActive && isShowingDeviceSwitcher {
                backToConsoleIconButton
                Text("切换投屏设备")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            } else if activeRoute.isActive,
                      let header = PlayerCastConsolePolicy.routeHeaderPresentation(for: activeRoute)
            {
                activeRoutePill(header)
            } else {
                Text("投屏到设备")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: PlayerCastConsolePolicy.topBarTrailingSpacing) {
                if !activeRoute.isActive || isShowingDeviceSwitcher {
                    refreshIconButton
                }

                closeIconButton(
                    action: closeSheet,
                    label: "关闭投屏面板"
                )
            }
        }
    }

    private var backToConsoleIconButton: some View {
        Button {
            Haptics.light()
            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                isShowingDeviceSwitcher = false
            }
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel("返回遥控台")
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
                    .foregroundStyle(.white)
                    .accessibilityHidden(true)
                Text(header.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let badge = header.trailingBadge {
                    Text("·")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .accessibilityHidden(true)
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .fixedSize()
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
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
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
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
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel(label)
        .accessibilityIdentifier("ui.player.cast.close")
    }

    // MARK: - State 1: Disconnected Device Picker (Full Height Below Status Bar)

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

    // MARK: - State 2: Now Casting Console (Monochrome Apple Music Layout)

    private var portraitNowCastingConsoleBody: some View {
        withCurrentPlayingState { isPlaying in
            GeometryReader { proxy in
                let isTightHeight = proxy.size.height < 560
                let shouldScroll = isTightHeight || dynamicTypeSize.isAccessibilitySize
                let topBreathing = min(max(proxy.size.height * 0.04, 8), 32)
                let artworkMaxHeight = max(min(proxy.size.height * PlayerCastConsolePolicy.artworkMaxHeightRatio, 240), 140)
                let content = VStack(spacing: 0) {
                    if displayedMedia.isDifferentFromCurrentPage, let device = castManager.activeDevice {
                        mismatchedMediaNoticeBanner(targetDevice: device)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                    }

                    statusNoticeBanner
                        .padding(.horizontal, 20)
                        .padding(.bottom, activeStatusBannerText == nil ? 0 : 8)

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
                        color: .black.opacity(isPlaying ? 0.56 : 0.34),
                        radius: isPlaying ? 28 : 12,
                        x: 0,
                        y: isPlaying ? 16 : 6
                    )
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.80),
                        value: isPlaying
                    )

                    Spacer(minLength: shouldScroll ? 18 : 26)

                    // Lower Control Cluster (24pt horizontal inset)
                    VStack(spacing: 0) {
                        // Title + UP主/Quality + `···` Overflow Menu
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(displayedMedia.title)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                    .multilineTextAlignment(.leading)
                                Text(displayedMedia.metadataSubtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.white.opacity(0.80))
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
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

                    // Clean Symmetric Monochrome Bottom Dock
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

    private func mismatchedMediaNoticeBanner(targetDevice: DLNADevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "tv")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .accessibilityHidden(true)

            Text("电视正在播放其他内容")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                Haptics.light()
                castToDLNADevice(targetDevice)
            } label: {
                Text(request.isLive ? "改投当前直播" : "改投当前视频")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.plain)
            .disabled(isResolvingStream || castManager.isConnecting)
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

    // MARK: - Clean Symmetric Monochrome Bottom Dock

    private var portraitBottomDock: some View {
        HStack(spacing: 12) {
            // Slot 1: Full-area Native AirPlay Picker (Pure White Monochrome)
            ZStack {
                VStack(spacing: 5) {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(y: 0.8)
                        .frame(width: 44, height: 26)
                    Text("隔空播放")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    if isAirPlayDockPressed {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(0.16))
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
                        if castManager.isAirPlayRouteActive {
                            prepareAirPlayDirectStreamIfNeeded()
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
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 26)
                    Text("切换设备")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.88))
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

            // Slot 3: Exit DLNA Casting (AirPlay exits directly via native AirPlay picker in Slot 1)
            if activeRoute.isDLNA {
                Button {
                    Haptics.light()
                    localFeedbackMessage = nil
                    Task {
                        await castManager.disconnect(stopRemote: true)
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "tv.slash")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .frame(width: 44, height: 26)
                        Text("退出投屏")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.88))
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
                .accessibilityLabel("退出投屏")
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

            if activeRoute.isDLNA {
                Divider()
                Button(role: .destructive) {
                    Haptics.light()
                    localFeedbackMessage = nil
                    Task {
                        await castManager.disconnect(stopRemote: true)
                    }
                } label: {
                    Label("退出投屏", systemImage: "tv.slash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
        }
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 5, vertical: 5)
        .accessibilityLabel("更多投屏选项")
        .accessibilityIdentifier("ui.player.cast.moreMenu")
    }

    @ViewBuilder
    private var scrubberSection: some View {
        if isEffectivelyLive {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("LIVE · 直播中")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(displayedMedia.qualityTitle ?? "实时流")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.80))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(contentCardBackground(cornerRadius: 14))
            .accessibilityElement(children: .combine)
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
            .foregroundStyle(Color.white.opacity(0.78))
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
                    .foregroundStyle(.white)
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
                            .tint(.white)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: isPlaying ? 0 : 1.5)
                    }
                }
                .frame(width: 68, height: 68)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
            .accessibilityLabel(isDLNABuffering ? "设备缓冲中" : (isPlaying ? "暂停投屏" : "继续播放"))
            .accessibilityIdentifier("ui.player.cast.playPause")

            Button {
                Haptics.light()
                seekCurrentCast(by: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(.white)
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
                        .foregroundStyle(Color.white.opacity(0.78))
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
                        .foregroundStyle(Color.white.opacity(0.78))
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
                            .foregroundStyle(.white)
                            .lineLimit(headerLineLimit)
                            .multilineTextAlignment(.leading)
                        if let deviceName = activeRoute.deviceName {
                            Text("正在投屏 · \(deviceName)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.82))
                                .lineLimit(headerLineLimit)
                                .multilineTextAlignment(.leading)
                        } else {
                            Text(displayedMedia.metadataSubtitle)
                                .font(.caption)
                                .foregroundStyle(Color.white.opacity(0.78))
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
                                    .tint(.white)
                            } else {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .offset(x: isPlaying ? 0 : 1)
                            }
                        }
                        .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
                    .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 4)
                    .accessibilityLabel(isDLNABuffering ? "设备缓冲中" : (isPlaying ? "暂停投屏" : "继续播放"))
                }
            }
            .padding(10)
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    // MARK: - Device Groups (Monochrome High-Readability Cards, Whole AirPlay Card Tappable)

    private var airPlayDeviceGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("隔空播放")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.78))
                .padding(.horizontal, 4)

            ZStack {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(activeRoute.isAirPlay ? 0.24 : 0.14))
                            .frame(width: 36, height: 36)
                        if isPreparingAirPlayStream {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "airplayvideo")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .offset(y: 1.0)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("隔空播放")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        Text(airPlayStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(airPlayErrorMessage != nil ? 0.94 : 0.78))
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)

                    if activeRoute.isAirPlay {
                        Image(systemName: "checkmark")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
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
                        if castManager.isAirPlayRouteActive {
                            prepareAirPlayDirectStreamIfNeeded()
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
                    .foregroundStyle(Color.white.opacity(0.78))
                Spacer()
                if castManager.isSearching && !castManager.devices.isEmpty {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else if !castManager.devices.isEmpty {
                    Text("已发现 \(castManager.devices.count) 台")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.76))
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
                                    .tint(.white)
                                Text("正在搜索同一 Wi-Fi 下的投屏设备…")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.white.opacity(0.90))
                            }
                        } else {
                            Text(castManager.searchErrorMessage ?? "未发现可用的局域网投屏设备")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.94))
                            Text("请确保手机与电视或投影仪连接同一 Wi-Fi，并开启电视端的投屏服务。")
                                .font(.caption)
                                .foregroundStyle(Color.white.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 10) {
                                Button {
                                    Haptics.light()
                                    castManager.startDiscovery()
                                } label: {
                                    Label("重新搜索", systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            Capsule()
                                                .fill(Color.white.opacity(0.16))
                                                .overlay {
                                                    Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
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
                                        Label("打开系统设置", systemImage: "gearshape")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(Capsule().fill(Color.white))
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
                                        .fill(Color.white.opacity(isSelected ? 0.24 : 0.14))
                                        .frame(width: 36, height: 36)
                                    Image(systemName: isSelected ? "tv.fill" : "tv")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.friendlyName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(rowLineLimit)
                                    Text(device.subtitleText)
                                        .font(.caption)
                                        .foregroundStyle(Color.white.opacity(0.78))
                                        .lineLimit(rowLineLimit)
                                }

                                Spacer(minLength: 8)

                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.bold))
                                        .foregroundStyle(.white)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isResolvingStream || castManager.isConnecting)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityValue(isSelected ? "已连接" : "未连接")

                        if index < castManager.devices.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.12))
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
            isPreparingAirPlayStream: isPreparingAirPlayStream,
            airPlayErrorMessage: airPlayErrorMessage,
            isSearchingDLNA: castManager.isSearching,
            showsSearchBanner: showsSearchStatusBanner,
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
                    || isPreparingAirPlayStream
                    || castManager.isConnecting
                    || (showsSearchStatusBanner && castManager.isSearching)
                    || isDLNABuffering
                {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.84))
                        .accessibilityHidden(true)
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.92))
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
        let fillColor: Color = if usesOpaqueSurface {
            isPressed ? Color(red: 0.20, green: 0.21, blue: 0.25) : Color(red: 0.135, green: 0.145, blue: 0.180)
        } else {
            Color.black.opacity(isPressed ? 0.42 : 0.28)
        }
        return shape
            .fill(fillColor)
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(usesOpaqueSurface ? 0.28 : (isPressed ? 0.22 : 0.14)),
                    lineWidth: usesOpaqueSurface ? 0.9 : 0.6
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
            _ = request.localPlayer?.togglePlayback()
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

    private func prepareAirPlayDirectStreamIfNeeded() {
        guard !isPreparingAirPlayStream, let ensureDirect = request.ensureAirPlayDirectStream else { return }
        isPreparingAirPlayStream = true
        airPlayErrorMessage = nil
        Task { @MainActor in
            defer { isPreparingAirPlayStream = false }
            airPlayErrorMessage = await ensureDirect()
        }
    }

    private func castToDLNADevice(_ device: DLNADevice) {
        guard !isResolvingStream, !castManager.isConnecting else { return }
        isResolvingStream = true
        localFeedbackMessage = "正在准备投屏画面…"
        Task { @MainActor in
            defer { isResolvingStream = false }
            do {
                let media = try await request.resolveMedia()
                let currentTime = request.currentPlaybackTime()
                try await castManager.cast(
                    media: media,
                    startTime: currentTime,
                    to: device,
                    metadata: request.activeCastMetadata
                )
                request.pauseLocalPlayback()
                Haptics.success()
                localFeedbackMessage = nil
            } catch {
                localFeedbackMessage = error.localizedDescription
            }
        }
    }
}
