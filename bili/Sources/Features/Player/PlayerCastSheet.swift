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

nonisolated enum PlayerCastConsolePolicy {
    static let minimumPickerDetentHeight: CGFloat = 320
    static let pausedArtworkScale: CGFloat = 0.935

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

    static func resolvedPickerDetent(
        belowVideoHeight: CGFloat?,
        portraitMaxFraction: CGFloat?
    ) -> PresentationDetent {
        if let belowVideoHeight, belowVideoHeight.isFinite, belowVideoHeight > 0 {
            return .height(max(belowVideoHeight.rounded(.down), minimumPickerDetentHeight))
        }
        if let portraitMaxFraction, portraitMaxFraction.isFinite, portraitMaxFraction > 0.25, portraitMaxFraction < 0.95 {
            return .fraction(portraitMaxFraction)
        }
        return .medium
    }

    static func preferredPortraitDetent(
        isAnyCastActive: Bool,
        pickerDetent: PresentationDetent
    ) -> PresentationDetent {
        isAnyCastActive ? .large : pickerDetent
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

// MARK: - Native AirPlay Route Picker

struct PlayerAirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = .systemBlue
    var prioritizesVideoDevices = true
    var onWillBeginPresentingRoutes: (() -> Void)? = nil
    var onDidEndPresentingRoutes: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onWillBeginPresentingRoutes: onWillBeginPresentingRoutes,
            onDidEndPresentingRoutes: onDidEndPresentingRoutes
        )
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = prioritizesVideoDevices
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        context.coordinator.onWillBeginPresentingRoutes = onWillBeginPresentingRoutes
        context.coordinator.onDidEndPresentingRoutes = onDidEndPresentingRoutes
        uiView.prioritizesVideoDevices = prioritizesVideoDevices
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
        uiView.delegate = context.coordinator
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

// MARK: - Native System Volume View (AirPlay HIG `sliders.md`)

private struct PlayerAirPlaySystemVolumeView: UIViewRepresentable {
    func makeUIView(context _: Context) -> CenteredVolumeContainerView {
        CenteredVolumeContainerView()
    }

    func updateUIView(_ uiView: CenteredVolumeContainerView, context _: Context) {
        uiView.applyAppearance()
    }

    final class CenteredVolumeContainerView: UIView {
        private let volumeView = MPVolumeView(frame: .zero)

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            volumeView.showsVolumeSlider = true
            volumeView.backgroundColor = .clear
            volumeView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(volumeView)
            NSLayoutConstraint.activate([
                volumeView.leadingAnchor.constraint(equalTo: leadingAnchor),
                volumeView.trailingAnchor.constraint(equalTo: trailingAnchor),
                volumeView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
                volumeView.heightAnchor.constraint(equalToConstant: 28),
            ])
            applyAppearance()
        }

        required init?(coder: NSCoder) { nil }

        func applyAppearance() {
            overrideUserInterfaceStyle = .dark
            volumeView.overrideUserInterfaceStyle = .dark
            volumeView.tintColor = .white
        }
    }
}

// MARK: - Apple Music Elastic Slider (VOD Scrub & DLNA TV Volume)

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
                    .fill(Color.white.opacity(highContrast ? 0.34 : 0.24))
                    .frame(height: trackHeight)
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isDisabled ? 0.45 : (isDragging ? 1.0 : 0.92)))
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
        .frame(height: 28)
        .opacity(isDisabled ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(accessibilityValueText)
        .accessibilityAdjustableAction { direction in
            guard !isDisabled else { return }
            let span = range.upperBound - range.lowerBound
            let delta = max(span * accessibilityStep, 1)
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
        min(max((resolvedDiameter * 0.41).rounded(.toNearestOrEven), 13), max(metrics.iconSize - 1, 13))
    }

    /// `airplayvideo` has ~0.5pt upward SF Symbol bounding-box shift plus top-heavy
    /// screen rectangle mass over a small bottom triangle; nudging down optically centers it.
    private var opticalVerticalOffset: CGFloat {
        max(0.9, min(resolvedDiameter * 0.03, 1.25))
    }

    var body: some View {
        let isActive = castManager.isAnyCastActive
        let hitInset = max((44 - resolvedDiameter) / 2, 0)
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "airplayvideo")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(isActive ? appTintColor : Color.white)
                .offset(y: opticalVerticalOffset)
                .frame(width: resolvedDiameter, height: resolvedDiameter)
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
        .accessibilityHint("轻点打开投屏控台，支持 AirPlay 与局域网 DLNA")
        .accessibilityValue(isActive ? "已连接" : "未连接")
        .accessibilityIdentifier("ui.player.cast.button")
    }
}

// MARK: - Cast Source Descriptor

struct PlayerCastMediaRequest {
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
        return PlayerCastMediaRequest(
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

// MARK: - Dynamic Portrait Sheet Presentation Helper

extension View {
    func appPlayerCastVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        anchorsToSplitCommentsColumn: Bool = false,
        anchorsToSplitPlayerColumn: Bool = false,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppPlayerCastVideoSheetModifier(
                isPresented: isPresented,
                context: context,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn,
                sheetContent: content
            )
        )
    }
}

private struct AppPlayerCastVideoSheetModifier<SheetContent: View>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var castManager = DLNACastSessionManager.shared
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let anchorsToSplitCommentsColumn: Bool
    let anchorsToSplitPlayerColumn: Bool
    let sheetContent: () -> SheetContent

    @State private var selectedDetent: PresentationDetent = .medium

    private var pickerDetent: PresentationDetent {
        PlayerCastConsolePolicy.resolvedPickerDetent(
            belowVideoHeight: context.belowVideoDetentHeight,
            portraitMaxFraction: context.portraitVideoSheetMaxFraction
        )
    }

    private var availableDetents: Set<PresentationDetent> {
        [pickerDetent, .large]
    }

    func body(content: Content) -> some View {
        let detentBinding = Binding<PresentationDetent>(
            get: {
                availableDetents.contains(selectedDetent)
                    ? selectedDetent
                    : PlayerCastConsolePolicy.preferredPortraitDetent(
                        isAnyCastActive: castManager.isAnyCastActive,
                        pickerDetent: pickerDetent
                    )
            },
            set: { newValue in
                selectedDetent = availableDetents.contains(newValue) ? newValue : pickerDetent
            }
        )

        content
            .onChange(of: isPresented) { _, presented in
                if presented {
                    castManager.refreshAirPlayRouteStatus()
                    selectedDetent = PlayerCastConsolePolicy.preferredPortraitDetent(
                        isAnyCastActive: castManager.isAnyCastActive,
                        pickerDetent: pickerDetent
                    )
                }
            }
            .onChange(of: castManager.isAnyCastActive) { _, isActive in
                guard isPresented else { return }
                let target = PlayerCastConsolePolicy.preferredPortraitDetent(
                    isAnyCastActive: isActive,
                    pickerDetent: pickerDetent
                )
                withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88)) {
                    selectedDetent = target
                }
            }
            .onChange(of: pickerDetent) { _, newPicker in
                guard isPresented else { return }
                if !castManager.isAnyCastActive {
                    selectedDetent = newPicker
                }
            }
            .appFullWidthVideoSheet(
                isPresented: $isPresented,
                context: context,
                kind: .mediumOrLarge,
                allowBackgroundInteraction: true,
                customDetents: availableDetents,
                selectedDetent: detentBinding,
                overrideColorScheme: .dark,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn
            ) {
                sheetContent()
            }
    }
}

// MARK: - Landscape Standalone Cast Drawer Overlay

struct PlayerCastLandscapeDrawerOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let request: PlayerCastMediaRequest
    let close: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let panelWidth = min(max(proxy.size.width * 0.42, 344), 396)
            let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets ?? .zero
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                panel(width: panelWidth)
                    .padding(.top, max(insets.top, 8))
                    .padding(.bottom, max(insets.bottom, 8))
                    .padding(.trailing, max(insets.right, 10))
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
    }

    private func panel(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let usesOpaqueSurface = PlayerCastConsolePolicy.prefersOpaqueAccessibilitySurface(
            reduceTransparency: reduceTransparency,
            colorSchemeContrast: colorSchemeContrast
        )
        return PlayerCastSheet(
            request: request,
            usesLandscapePanel: true,
            embedsNavigationStack: false,
            onClose: close
        )
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                Color.white.opacity(usesOpaqueSurface ? 0.30 : 0.16),
                lineWidth: usesOpaqueSurface ? 1.1 : 0.75
            )
        }
        .shadow(color: .black.opacity(0.46), radius: 24, x: 0, y: 10)
        .environment(\.colorScheme, .dark)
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
            Color(red: 0.078, green: 0.082, blue: 0.102)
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
                                .scaleEffect(1.22)
                                .blur(radius: 42)
                                .saturation(1.38)
                        } placeholder: {
                            Color.clear
                        }
                    }
                    .opacity(0.76)
                }
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.36),
                        Color.black.opacity(0.58),
                        Color.black.opacity(0.82),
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
                ? [Color(red: 0.22, green: 0.09, blue: 0.18), Color(red: 0.06, green: 0.06, blue: 0.09)]
                : [Color(red: 0.12, green: 0.14, blue: 0.24), Color(red: 0.05, green: 0.06, blue: 0.09)],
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

        VStack(spacing: 4) {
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
            .foregroundStyle(Color.white.opacity(0.66))
        }
    }
}

// MARK: - Unified Apple Music-Style Cast Sheet (AirPlay + LAN DLNA)

struct PlayerCastSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ObservedObject private var castManager = DLNACastSessionManager.shared

    let request: PlayerCastMediaRequest
    var usesLandscapePanel = false
    var embedsNavigationStack = false
    var usesBelowVideoSheetPresentation = false
    var onClose: (() -> Void)? = nil

    @State private var isShowingDeviceSwitcher = false
    @State private var landscapeTab: LandscapeTab = .console
    @State private var isResolvingStream = false
    @State private var isPreparingAirPlayStream = false
    @State private var airPlayErrorMessage: String?
    @State private var localFeedbackMessage: String?
    @State private var isScrubbingDLNA = false
    @State private var scrubbingDLNASeconds: Double = 0
    @State private var dlnaVolumeValue: Double = 50
    @State private var highlightAirPlayDock = false

    private enum LandscapeTab {
        case console
        case devices
    }

    private var activeRoute: PlayerCastActiveRoute {
        PlayerCastConsolePolicy.activeRoute(
            dlnaDeviceName: castManager.activeDevice?.friendlyName,
            airPlayRouteName: castManager.airPlayRouteName
        )
    }

    private var isEffectivelyLive: Bool {
        activeRoute.isDLNA ? castManager.isCastLive : request.isLive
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
                coverURL: request.coverURL,
                fallbackURL: request.coverFallbackURL,
                isLive: isEffectivelyLive
            )

            if usesLandscapePanel {
                landscapeRoot
            } else {
                portraitRoot
            }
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
                landscapeTab = .devices
            } else {
                landscapeTab = .console
            }
        }
        .onDisappear {
            castManager.stopDiscovery()
        }
        .onChange(of: castManager.isAirPlayRouteActive) { _, isActive in
            if isActive {
                prepareAirPlayDirectStreamIfNeeded()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    isShowingDeviceSwitcher = false
                    landscapeTab = .console
                }
            } else {
                airPlayErrorMessage = nil
                if !activeRoute.isActive {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                        isShowingDeviceSwitcher = false
                        landscapeTab = .devices
                    }
                }
            }
        }
        .onChange(of: castManager.activeDevice?.id) { _, newID in
            if newID != nil {
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                    isShowingDeviceSwitcher = false
                    landscapeTab = .console
                }
            } else if !activeRoute.isActive {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher = false
                    landscapeTab = .devices
                }
            }
        }
        .onChange(of: castManager.volume) { _, newValue in
            dlnaVolumeValue = Double(newValue)
        }
    }

    // MARK: - Portrait Root (3 States: Picker / Console / In-Place Switcher)

    private var portraitRoot: some View {
        VStack(spacing: 0) {
            portraitTopBar
                .padding(.top, 16)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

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
            if activeRoute.isActive && !isShowingDeviceSwitcher {
                activeRoutePill
            } else {
                Text(activeRoute.isActive ? "切换投屏设备" : "投屏到设备")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !activeRoute.isActive || isShowingDeviceSwitcher {
                refreshIconButton
            }

            closeIconButton(
                action: {
                    if isShowingDeviceSwitcher && activeRoute.isActive {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                            isShowingDeviceSwitcher = false
                        }
                    } else {
                        closeSheet()
                    }
                },
                label: (isShowingDeviceSwitcher && activeRoute.isActive) ? "返回遥控台" : "关闭投屏面板"
            )
        }
    }

    private var activeRoutePill: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(appTintColor)
                .frame(width: 7, height: 7)
            Text(activeRoute.deviceName ?? "正在投屏")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if let badge = activeRoute.protocolBadge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .biliPlayerLegibleClearGlass(interactive: false, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("当前投屏设备 \(activeRoute.deviceName ?? "")，\(activeRoute.protocolBadge ?? "")")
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

    // MARK: - Portrait State 1: Disconnected Picker (Below Video)

    private var portraitDisconnectedPickerBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                compactMediaHeaderRow(showsPlayToggle: false)
                statusNoticeBanner
                airPlayDeviceGroup
                dlnaDeviceGroup
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: - Portrait State 2: Now Casting Console (Apple Music Immersive `.large`)

    private var portraitNowCastingConsoleBody: some View {
        withCurrentPlayingState { isPlaying in
            GeometryReader { proxy in
                let isTightHeight = proxy.size.height < 560
                let content = VStack(spacing: 0) {
                    statusNoticeBanner
                        .padding(.bottom, activeStatusBannerText == nil ? 0 : 8)

                    Spacer(minLength: isTightHeight ? 6 : 14)

                    // Hero 16:9 Artwork with Apple Music play/pause breathing zoom
                    PlayerCastCoverArtwork(
                        coverURL: request.coverURL,
                        fallbackURL: request.coverFallbackURL,
                        cornerRadius: 18,
                        placeholderIconSize: 30
                    )
                    .frame(maxWidth: min(proxy.size.width - 48, isTightHeight ? 320 : 380))
                    .scaleEffect(
                        PlayerCastConsolePolicy.artworkScale(
                            isPlaying: isPlaying,
                            reduceMotion: reduceMotion
                        )
                    )
                    .shadow(
                        color: .black.opacity(isPlaying ? 0.56 : 0.34),
                        radius: isPlaying ? 26 : 12,
                        x: 0,
                        y: isPlaying ? 16 : 6
                    )
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.80),
                        value: isPlaying
                    )

                    Spacer(minLength: isTightHeight ? 14 : 24)

                    // Title + UP主/Quality + Progressive Disclosure `···` Menu
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(request.title)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(request.metadataSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        consoleOverflowMenuButton
                    }

                    // Progress Scrubber (VOD) or Live Status Pill
                    scrubberSection(compact: false)
                        .padding(.top, isTightHeight ? 16 : 22)

                    // Thumb-Zone Transport Controls
                    transportControlsRow(isPlaying: isPlaying, compact: false)
                        .padding(.top, isTightHeight ? 14 : 20)

                    // Volume Bar (MPVolumeView for AirPlay / Elastic Slider for DLNA)
                    volumeSection(compact: false)
                        .padding(.top, isTightHeight ? 14 : 20)

                    Spacer(minLength: isTightHeight ? 10 : 18)

                    // Persistent Apple Music-Style 3-Button Bottom Dock
                    portraitBottomDock
                        .padding(.bottom, 14)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)

                if isTightHeight {
                    ScrollView(showsIndicators: false) { content }
                } else {
                    content
                }
            }
        }
    }

    // MARK: - Portrait State 3: In-Place Device Switcher (Collapsed Hero + Persistent Dock)

    private var portraitInPlaceDeviceSwitcherBody: some View {
        VStack(spacing: 0) {
            compactMediaHeaderRow(showsPlayToggle: true)
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 10)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    statusNoticeBanner
                    airPlayDeviceGroup
                    dlnaDeviceGroup
                }
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 16)
            }

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 0.5)

            portraitBottomDock
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 14)
        }
    }

    // MARK: - Portrait Bottom 3-Button Dock

    private var portraitBottomDock: some View {
        HStack(spacing: 12) {
            // Slot 1: Native AirPlay Route Picker
            VStack(spacing: 4) {
                PlayerAirPlayRoutePickerView(
                    tintColor: .white,
                    activeTintColor: UIColor(appTintColor),
                    prioritizesVideoDevices: true,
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
                .frame(width: 44, height: 28)
                .accessibilityIdentifier("ui.player.cast.airPlayPicker")

                Text("AirPlay")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.86))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if (activeRoute.isAirPlay && !isShowingDeviceSwitcher) || highlightAirPlayDock {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(highlightAirPlayDock ? 0.28 : 0.16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(highlightAirPlayDock ? 0.46 : 0.24), lineWidth: 0.75)
                        }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: highlightAirPlayDock)

            // Slot 2: In-Place Device Switcher
            Button {
                Haptics.light()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                    isShowingDeviceSwitcher.toggle()
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "tv")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 28)
                    Text("切换设备")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .biliPlayerLegibleClearGlass(
                interactive: true,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                isEnabled: isShowingDeviceSwitcher
            )
            .accessibilityLabel("切换投屏设备")
            .accessibilityIdentifier("ui.player.cast.switchDevice")

            // Slot 3: Exit Casting
            Button {
                Haptics.light()
                handleExitCasting()
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 44, height: 28)
                    Text("退出投屏")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.86))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出投屏")
            .accessibilityIdentifier("ui.player.cast.disconnect")
        }
    }

    // MARK: - Landscape Fullscreen Right-Side Drawer

    private var landscapeRoot: some View {
        VStack(spacing: 0) {
            landscapeHeaderBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            Rectangle()
                .fill(Color.white.opacity(usesOpaqueSurface ? 0.22 : 0.10))
                .frame(height: 0.6)

            if activeRoute.isActive && landscapeTab == .console {
                landscapeConsoleBody
            } else {
                landscapeDevicesBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var landscapeHeaderBar: some View {
        HStack(spacing: 8) {
            if activeRoute.isActive {
                HStack(spacing: 2) {
                    landscapeSegmentButton(title: "遥控台", tab: .console)
                    landscapeSegmentButton(title: "切换设备", tab: .devices)
                }
                .padding(3)
                .background(Color.white.opacity(usesOpaqueSurface ? 0.18 : 0.12), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                }
            } else {
                Text("投屏到设备")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }

            Spacer(minLength: 6)

            if !activeRoute.isActive || landscapeTab == .devices {
                refreshIconButton
            }
            closeIconButton(action: closeSheet, label: "关闭投屏抽屉")
        }
    }

    private func landscapeSegmentButton(title: String, tab: LandscapeTab) -> some View {
        let isSelected = landscapeTab == tab
        return Button {
            Haptics.light()
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88)) {
                landscapeTab = tab
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .white : Color.white.opacity(0.68))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    if isSelected {
                        Capsule().fill(Color.white.opacity(0.24))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var landscapeConsoleBody: some View {
        withCurrentPlayingState { isPlaying in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    statusNoticeBanner

                    // Compact horizontal hero
                    HStack(alignment: .center, spacing: 10) {
                        PlayerCastCoverArtwork(
                            coverURL: request.coverURL,
                            fallbackURL: request.coverFallbackURL,
                            cornerRadius: 10,
                            placeholderIconSize: 18
                        )
                        .frame(width: 86)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(request.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(appTintColor)
                                    .frame(width: 6, height: 6)
                                Text("\(activeRoute.deviceName ?? "") · \(activeRoute.protocolBadge ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(Color.white.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 2)
                        consoleOverflowMenuButton
                    }

                    scrubberSection(compact: true)

                    transportControlsRow(isPlaying: isPlaying, compact: true)

                    volumeSection(compact: true)

                    // Compact footer actions
                    HStack(spacing: 10) {
                        if activeRoute.isDLNA {
                            Button {
                                Haptics.light()
                                Task { await castManager.toggleLocalProxyAndRecast() }
                            } label: {
                                Label(
                                    castManager.usesLocalProxy ? "代理已开" : "中转代理",
                                    systemImage: castManager.usesLocalProxy ? "checkmark.shield.fill" : "shield"
                                )
                                .font(.caption.weight(.medium))
                                .foregroundStyle(castManager.usesLocalProxy ? appTintColor : Color.white.opacity(0.86))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(contentCardBackground(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        } else {
                            HStack(spacing: 6) {
                                PlayerAirPlayRoutePickerView(
                                    tintColor: .white,
                                    activeTintColor: UIColor(appTintColor),
                                    prioritizesVideoDevices: true,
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
                                .frame(width: 28, height: 28)
                                Text("切换输出")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.88))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(contentCardBackground(cornerRadius: 12))
                        }

                        Button {
                            Haptics.light()
                            handleExitCasting()
                        } label: {
                            Text("退出投屏")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                        .biliPlayerLegibleClearGlass(
                            interactive: true,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .accessibilityIdentifier("ui.player.cast.disconnect")
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private var landscapeDevicesBody: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                if !activeRoute.isActive {
                    compactMediaHeaderRow(showsPlayToggle: false)
                }
                statusNoticeBanner
                airPlayDeviceGroup
                dlnaDeviceGroup
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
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
                        castManager.usesLocalProxy ? "关闭局域网中转代理" : "开启局域网中转代理（防 403）",
                        systemImage: castManager.usesLocalProxy ? "checkmark.circle.fill" : "network.badge.shield.half.filled"
                    )
                }
            } else if airPlayErrorMessage != nil {
                Button {
                    Haptics.light()
                    prepareAirPlayDirectStreamIfNeeded()
                } label: {
                    Label("重试 AirPlay 直连流", systemImage: "arrow.triangle.2.circlepath")
                }
            }

            Button {
                Haptics.light()
                castManager.startDiscovery()
                localFeedbackMessage = "正在重新搜索局域网设备…"
            } label: {
                Label("重新搜索局域网设备", systemImage: "arrow.clockwise")
            }

            Divider()

            Button(role: .destructive) {
                Haptics.light()
                handleExitCasting()
            } label: {
                Label("退出投屏", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
        }
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .biliPlayerExpandedHitTarget(horizontal: 6, vertical: 6)
        .accessibilityLabel("更多投屏选项")
        .accessibilityIdentifier("ui.player.cast.moreMenu")
    }

    @ViewBuilder
    private func scrubberSection(compact: Bool) -> some View {
        if isEffectivelyLive {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                Text("LIVE 直播中")
                    .font((compact ? Font.caption : Font.footnote).weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(request.qualityTitle ?? "实时流")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.68))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, compact ? 8 : 10)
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

        return VStack(spacing: 4) {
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
            .foregroundStyle(Color.white.opacity(0.66))
        }
    }

    private func transportControlsRow(isPlaying: Bool, compact: Bool) -> some View {
        let primarySize: CGFloat = compact ? 52 : 64
        let secondarySize: CGFloat = compact ? 42 : 48
        let spacing: CGFloat = compact ? 26 : 36

        return HStack(spacing: spacing) {
            Button {
                Haptics.light()
                seekCurrentCast(by: -15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: compact ? 22 : 26, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: secondarySize, height: secondarySize)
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
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 22 : 27, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: isPlaying ? 0 : 1.5)
                    .frame(width: primarySize, height: primarySize)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
            .accessibilityLabel(isPlaying ? "暂停投屏" : "继续播放")
            .accessibilityIdentifier("ui.player.cast.playPause")

            Button {
                Haptics.light()
                seekCurrentCast(by: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: compact ? 22 : 26, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: secondarySize, height: secondarySize)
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
    private func volumeSection(compact: Bool) -> some View {
        if activeRoute.isDLNA {
            if castManager.activeDevice?.renderingControlURL != nil {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.66))
                        .accessibilityHidden(true)

                    PlayerCastElasticSlider(
                        value: $dlnaVolumeValue,
                        range: 0...100,
                        accessibilityLabelText: "电视音量",
                        accessibilityValueText: "\(Int(dlnaVolumeValue.rounded()))%",
                        accessibilityStep: 0.05,
                        onEditingChanged: { editing in
                            if !editing {
                                Task { await castManager.setVolume(Int(dlnaVolumeValue.rounded())) }
                            }
                        }
                    )

                    Image(systemName: "speaker.wave.3.fill")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.66))
                        .accessibilityHidden(true)

                    Text("\(Int(dlnaVolumeValue.rounded()))%")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.66))
                        .frame(width: 34, alignment: .trailing)
                }
            }
        } else if activeRoute.isAirPlay {
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.66))
                    .accessibilityHidden(true)

                PlayerAirPlaySystemVolumeView()
                    .frame(height: compact ? 28 : 32)
                    .accessibilityLabel("隔空播放系统音量")

                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.66))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 4 : 6)
            .background(contentCardBackground(cornerRadius: 14))
        }
    }

    private func compactMediaHeaderRow(showsPlayToggle: Bool) -> some View {
        withCurrentPlayingState { isPlaying in
            HStack(spacing: 12) {
                PlayerCastCoverArtwork(
                    coverURL: request.coverURL,
                    fallbackURL: request.coverFallbackURL,
                    cornerRadius: 10,
                    placeholderIconSize: 16
                )
                .frame(width: 72)
                .onTapGesture {
                    guard activeRoute.isActive, isShowingDeviceSwitcher else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                        isShowingDeviceSwitcher = false
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(request.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let deviceName = activeRoute.deviceName {
                        Text("正在投屏 · \(deviceName)")
                            .font(.caption)
                            .foregroundStyle(appTintColor)
                            .lineLimit(1)
                    } else {
                        Text(request.metadataSubtitle)
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard activeRoute.isActive, isShowingDeviceSwitcher else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
                        isShowingDeviceSwitcher = false
                    }
                }

                Spacer(minLength: 4)

                if showsPlayToggle && activeRoute.isActive {
                    Button {
                        Haptics.light()
                        toggleCurrentCastPlayback()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: isPlaying ? 0 : 1)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
                    .biliPlayerExpandedHitTarget(horizontal: 4, vertical: 4)
                    .accessibilityLabel(isPlaying ? "暂停投屏" : "继续播放")
                }
            }
            .padding(10)
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    // MARK: - Device Groups (Content Layer — Non-Glass Surfaces)

    private var airPlayDeviceGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Apple 隔空播放")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.62))
                .padding(.horizontal, 4)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 34, height: 34)
                    if isPreparingAirPlayStream {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: "airplayvideo")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(activeRoute.isAirPlay ? appTintColor : .white)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("隔空播放（AirPlay）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text(airPlayStatusSubtitle)
                        .font(.caption)
                        .foregroundStyle(airPlayErrorMessage != nil ? Color.orange : Color.white.opacity(0.66))
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                PlayerAirPlayRoutePickerView(
                    tintColor: .white,
                    activeTintColor: UIColor(appTintColor),
                    prioritizesVideoDevices: true,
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
                .frame(width: 44, height: 44)
                .accessibilityIdentifier("ui.player.cast.airPlayPicker")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    private var dlnaDeviceGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("局域网 DLNA 设备")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.62))
                Spacer()
                if castManager.isSearching && !castManager.devices.isEmpty {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else if !castManager.devices.isEmpty {
                    Text("已发现 \(castManager.devices.count) 台")
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.50))
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if castManager.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if castManager.isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                                Text("正在搜索同一 Wi-Fi 下的 DLNA 设备…")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.white.opacity(0.84))
                            }
                        } else {
                            Text(castManager.searchErrorMessage ?? "未发现可用的局域网 DLNA 设备")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.86))
                            Text("请确保手机与电视或投影仪连接同一 Wi-Fi，并开启电视端的 DLNA / 投屏服务。")
                                .font(.caption)
                                .foregroundStyle(Color.white.opacity(0.58))
                                .fixedSize(horizontal: false, vertical: true)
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
                                        .fill(Color.white.opacity(0.12))
                                        .frame(width: 34, height: 34)
                                    Image(systemName: isSelected ? "tv.fill" : "tv")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(isSelected ? appTintColor : .white)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.friendlyName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(device.subtitleText)
                                        .font(.caption)
                                        .foregroundStyle(Color.white.opacity(0.62))
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 8)

                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.bold))
                                        .foregroundStyle(appTintColor)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isResolvingStream || castManager.isConnecting)

                        if index < castManager.devices.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.10))
                                .frame(height: 0.5)
                                .padding(.leading, 60)
                        }
                    }
                }
            }
            .background(contentCardBackground(cornerRadius: 16))
        }
    }

    private var activeStatusBannerText: String? {
        if isResolvingStream {
            return "正在获取可投屏视频流…"
        }
        if isPreparingAirPlayStream {
            return "正在切换为 AirPlay 直连视频流…"
        }
        if let airPlayErrorMessage, !airPlayErrorMessage.isEmpty {
            return "AirPlay 直连失败：\(airPlayErrorMessage)"
        }
        return localFeedbackMessage ?? castManager.statusMessage
    }

    @ViewBuilder
    private var statusNoticeBanner: some View {
        if let message = activeStatusBannerText, !message.isEmpty {
            HStack(spacing: 8) {
                if isResolvingStream || isPreparingAirPlayStream || castManager.isConnecting {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(contentCardBackground(cornerRadius: 12))
        }
    }

    private func contentCardBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return shape
            .fill(usesOpaqueSurface ? Color(red: 0.135, green: 0.145, blue: 0.180) : Color.white.opacity(0.09))
            .overlay {
                shape.strokeBorder(
                    Color.white.opacity(usesOpaqueSurface ? 0.24 : 0.11),
                    lineWidth: usesOpaqueSurface ? 0.9 : 0.5
                )
            }
    }

    // MARK: - Helpers & Actions

    private var airPlayStatusSubtitle: String {
        if isPreparingAirPlayStream {
            return "正在切换为直连视频流…"
        }
        if let airPlayErrorMessage, !airPlayErrorMessage.isEmpty {
            return "直连视频流获取失败：\(airPlayErrorMessage)"
        }
        if let route = castManager.airPlayRouteName {
            return "已连接：\(route)（直连视频流）"
        }
        return "默认直连视频流，轻点右侧图标选择设备"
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

    private func handleExitCasting() {
        if activeRoute.isDLNA {
            localFeedbackMessage = nil
            Task {
                await castManager.disconnect(stopRemote: true)
            }
        } else if activeRoute.isAirPlay {
            request.pauseLocalPlayback()
            localFeedbackMessage = "已暂停播放；轻点「AirPlay」选回 iPhone 即可断开隔空播放"
            highlightAirPlayDock = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                highlightAirPlayDock = false
            }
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
        localFeedbackMessage = "正在获取可投屏视频流…"
        Task { @MainActor in
            defer { isResolvingStream = false }
            do {
                let media = try await request.resolveMedia()
                let currentTime = request.currentPlaybackTime()
                try await castManager.cast(media: media, startTime: currentTime, to: device)
                request.pauseLocalPlayback()
                Haptics.success()
                localFeedbackMessage = nil
            } catch {
                localFeedbackMessage = error.localizedDescription
            }
        }
    }
}
