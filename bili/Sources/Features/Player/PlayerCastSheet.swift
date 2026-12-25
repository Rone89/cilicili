import AVKit
import Combine
import MediaPlayer
import SwiftUI
import UIKit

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
