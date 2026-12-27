import AVKit
import Combine
import MediaPlayer
import SwiftUI
import UIKit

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

struct PlayerCastAirPlayVolumeRow: View {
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

struct PlayerCastElasticSlider: View {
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
        PlayerControlIcon.pointSize("tv.badge.wifi", base: min(metrics.iconSize, resolvedDiameter * 0.46))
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
                    .imageScale(.medium)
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

extension View {
    func playerCastAdaptiveGlass<S: InsettableShape>(interactive: Bool, in shape: S) -> some View {
        modifier(PlayerCastAdaptiveGlassModifier(interactive: interactive, shape: shape))
    }
}

struct PlayerCastCoverArtwork: View {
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

struct PlayerCastLocalTransportBridge<Content: View>: View {
    @ObservedObject var player: PlayerStateViewModel
    let content: (Bool) -> Content

    var body: some View {
        content(player.isPlaying || player.wantsAutoplay)
    }
}

struct PlayerCastLocalScrubberRow: View {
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
