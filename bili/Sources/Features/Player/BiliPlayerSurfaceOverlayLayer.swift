import Foundation
import SwiftUI
import UIKit

struct BiliPlayerSurfaceChromeState {
    let presentation: BiliPlayerPresentation
    let surfaceOverlay: AnyView?
    let rotationSnapshot, seekSnapshot, appBackgroundRecoverySnapshot: PlaybackTransitionSnapshot?
    let rotationFallbackCoverURL: URL?
    let rotationSnapshotOpacity, seekSnapshotOpacity, appBackgroundRecoverySnapshotOpacity: Double
    let constrainsRotationSnapshotToVideoAspect, showsPlayerLoadingChrome, isBuffering, isPlaying: Bool
    let hasPresentedPlayback, showsInlineLoadingProgress, isUserSeeking, showsActivePlaybackControls: Bool
    let playbackControlsOpacity: Double
    let playbackControlsAllowsHitTesting: Bool
    let topLeadingControlsAccessory, topCenterControlsAccessory, topTrailingControlsAccessory: AnyView?
    let isFullscreenActive: Bool
    let controlsBottomLift, controlsHorizontalInset: CGFloat
    let contentInsets: EdgeInsets
    let errorMessage: String?
    fileprivate var showsSeekSnapshot: Bool { seekSnapshot != nil && (isUserSeeking || seekSnapshotOpacity > 0) }
    fileprivate var seekSnapshotDisplayOpacity: Double { isUserSeeking ? 1 : seekSnapshotOpacity }
    fileprivate var showsRotationSnapshot: Bool { rotationSnapshotOpacity > 0 && rotationSnapshot != nil }
    fileprivate var showsAppBackgroundRecoverySnapshot: Bool {
        appBackgroundRecoverySnapshotOpacity > 0 && appBackgroundRecoverySnapshot != nil
    }
}

extension View {
    @ViewBuilder func biliPlayerCompactGlassCircle(metrics: PlayerNativeControlMetrics, isEnabled: Bool = true)
        -> some View {
        buttonStyle(.plain).contentShape(Circle())
            .biliPlayerClearGlass(interactive: true, in: Circle(), isEnabled: isEnabled)
            .biliPlayerExpandedHitTarget(metrics: metrics)
    }
    @ViewBuilder func biliPlayerCompactGlassCapsule(metrics: PlayerNativeControlMetrics, isEnabled: Bool = true)
        -> some View {
        buttonStyle(.plain).contentShape(Capsule())
            .biliPlayerClearGlass(interactive: true, in: Capsule(), isEnabled: isEnabled)
            .biliPlayerExpandedHitTarget(metrics: metrics)
    }
    @ViewBuilder func biliPlayerClearGlass<S: Shape>(interactive: Bool, in shape: S, isEnabled: Bool = true)
        -> some View {
        if isEnabled { modifier(BiliPlayerClearGlassModifier(interactive: interactive, shape: shape)) } else { self }
    }
    func biliPlayerExpandedHitTarget(horizontal: CGFloat = 4, vertical: CGFloat = 8) -> some View {
        padding(.horizontal, horizontal).padding(.vertical, vertical).contentShape(Rectangle())
            .padding(.horizontal, -horizontal).padding(.vertical, -vertical)
    }
    @ViewBuilder func biliPlayerExpandedHitTarget(metrics: PlayerNativeControlMetrics) -> some View {
        let inset = max((44 - metrics.controlHeight) / 2, 0)
        if inset == 0 { self } else { biliPlayerExpandedHitTarget(horizontal: inset, vertical: inset) }
    }
}

private struct BiliPlayerClearGlassModifier<GlassShape: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let interactive: Bool
    let shape: GlassShape
    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency || colorSchemeContrast == .increased {
            content.background(Color.black.opacity(0.78), in: shape).overlay {
                shape.stroke(Color.white.opacity(0.32), lineWidth: 0.75)
            }
        } else if #available(iOS 26, *) {
            content.glassEffect(.clear.interactive(interactive), in: shape)
        } else { content.background(.ultraThinMaterial, in: shape) }
    }
}

nonisolated struct PlayerControlsOverlayPresentation: Equatable {
    let isProgressOnlyScrubbing, showsAuxiliaryChrome: Bool
    let auxiliaryChromeOpacity: Double
    let auxiliaryChromeAllowsHitTesting, showsPlaybackControlsContainer, showsControlButtonRow: Bool
    let playbackControlsContainerOpacity: Double
    let playbackControlsContainerAllowsHitTesting: Bool
    static func resolve(
        showsActivePlaybackControls: Bool, playbackControlsOpacity: Double, playbackControlsAllowsHitTesting: Bool,
        activeScrubSource: PlayerScrubInteractionSource?, allowsProgressOnlyOverlay: Bool) -> Self {
        let isProgressOnlyScrubbing = allowsProgressOnlyOverlay && activeScrubSource != nil
        let showsAuxiliaryChrome = showsActivePlaybackControls && !isProgressOnlyScrubbing
        return Self(isProgressOnlyScrubbing: isProgressOnlyScrubbing, showsAuxiliaryChrome: showsAuxiliaryChrome,
            auxiliaryChromeOpacity: isProgressOnlyScrubbing ? 0 : playbackControlsOpacity,
            auxiliaryChromeAllowsHitTesting: !isProgressOnlyScrubbing && playbackControlsAllowsHitTesting,
            showsPlaybackControlsContainer: showsActivePlaybackControls || isProgressOnlyScrubbing,
            showsControlButtonRow: showsAuxiliaryChrome,
            playbackControlsContainerOpacity: isProgressOnlyScrubbing ? 1 : playbackControlsOpacity,
            playbackControlsContainerAllowsHitTesting: activeScrubSource.map { $0 == .nativeProgress }
                ?? playbackControlsAllowsHitTesting)
    }
}

struct BiliPlayerControlsOverlayLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerNativeControlMetrics) private var controlMetrics
    @AppStorage(LibraryStore.playerControlEdgeScrimEnabledKey) private var isEdgeScrimEnabled = true
    @ObservedObject private var scrubState: PlayerScrubChromeState
    let state: BiliPlayerSurfaceChromeState
    let playbackControls: AnyView
    let usesFullscreenSafeArea, usesEdgeToEdgeBottomProgress, allowsProgressOnlyOverlay: Bool
    private static let idleScrubState = PlayerScrubChromeState()
    init(state: BiliPlayerSurfaceChromeState, playbackControls: AnyView, usesFullscreenSafeArea: Bool = false,
        usesEdgeToEdgeBottomProgress: Bool = false, scrubState: PlayerScrubChromeState? = nil,
        allowsProgressOnlyOverlay: Bool = true) {
        self.state = state
        self.playbackControls = playbackControls
        self.usesFullscreenSafeArea = usesFullscreenSafeArea
        self.usesEdgeToEdgeBottomProgress = usesEdgeToEdgeBottomProgress
        self._scrubState = ObservedObject(wrappedValue: scrubState ?? Self.idleScrubState)
        self.allowsProgressOnlyOverlay = allowsProgressOnlyOverlay
    }
    var body: some View {
        let safeInsets = currentFullscreenSafeAreaInsets(
            isFullscreenActive: state.isFullscreenActive || usesFullscreenSafeArea)
        let topInset = max(safeInsets.top, state.contentInsets.top)
        let leadingInset = max(safeInsets.leading, state.contentInsets.leading)
        let bottomInset = max(safeInsets.bottom, state.contentInsets.bottom)
        let trailingInset = max(safeInsets.trailing, state.contentInsets.trailing)
        let baseHPad = controlMetrics.horizontalEdgeInset + state.controlsHorizontalInset
        let leadingPad = baseHPad + leadingInset
        let trailingPad = baseHPad + trailingInset
        let presentation = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: state.showsActivePlaybackControls,
            playbackControlsOpacity: state.playbackControlsOpacity,
            playbackControlsAllowsHitTesting: state.playbackControlsAllowsHitTesting,
            activeScrubSource: scrubState.activeSource, allowsProgressOnlyOverlay: allowsProgressOnlyOverlay)
        let hasTopChrome = state.topLeadingControlsAccessory != nil || state.topCenterControlsAccessory != nil
            || state.topTrailingControlsAccessory != nil
        let topPad: CGFloat = usesFullscreenChromeSpacing ? 14 : 10
        let topGlideOffset: CGFloat = reduceMotion ? 0 : (1 - presentation.auxiliaryChromeOpacity) * -4
        let bottomGlideOffset: CGFloat = reduceMotion ? 0 : (1 - presentation.playbackControlsContainerOpacity) * 6
        let topChromeTransition: AnyTransition = reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4))
        let bottomControlsTransition: AnyTransition = reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6))
        ZStack(alignment: .bottom) {
            Group {
                if isEdgeScrimEnabled, presentation.showsAuxiliaryChrome {
                    PlayerControlEdgeScrimLayer(contentInsets: state.contentInsets, showsTopScrim: hasTopChrome)
                        .transition(.opacity).zIndex(1)
                }
                if presentation.showsAuxiliaryChrome, let topLeading = state.topLeadingControlsAccessory {
                    topLeading.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.top, topPad + topInset).padding(.leading, leadingPad)
                        .offset(y: topGlideOffset).transition(topChromeTransition).zIndex(8)
                }
                if presentation.showsAuxiliaryChrome, let topCenter = state.topCenterControlsAccessory {
                    topCenter.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, max(topPad, safeInsets.top)).padding(.leading, leadingPad)
                        .padding(.trailing, trailingPad)
                        .offset(y: topGlideOffset).transition(topChromeTransition).zIndex(8)
                }
                if presentation.showsAuxiliaryChrome, let topTrailing = state.topTrailingControlsAccessory {
                    topTrailing.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, topPad + topInset).padding(.trailing, trailingPad)
                        .offset(y: topGlideOffset).transition(topChromeTransition).zIndex(8)
                }
            }.opacity(presentation.auxiliaryChromeOpacity)
                .allowsHitTesting(presentation.auxiliaryChromeAllowsHitTesting)
            if presentation.showsPlaybackControlsContainer {
                Group {
                    if usesEdgeToEdgeBottomProgress {
                        let clearance: CGFloat = bottomInset > 0 ? 2 : (usesFullscreenChromeSpacing ? 10 : 6)
                        playbackControls.environment(\.playerBottomEdgeButtonRowInsets,
                            EdgeInsets(top: 0, leading: leadingPad, bottom: clearance, trailing: trailingPad)
                        ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, state.controlsBottomLift + bottomInset)
                    } else {
                        let bottomPad: CGFloat = bottomInset > 0 ? 4 : (usesFullscreenChromeSpacing ? 10 : 8)
                        playbackControls.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.leading, leadingPad).padding(.trailing, trailingPad)
                            .padding(.bottom, bottomPad + state.controlsBottomLift + bottomInset)
                    }
                }.environment(\.playerScrubProgressOnlyActive, presentation.isProgressOnlyScrubbing)
                    .environment(\.playerShowsControlButtonRow, presentation.showsControlButtonRow)
                    .opacity(presentation.playbackControlsContainerOpacity)
                    .offset(y: bottomGlideOffset)
                    .allowsHitTesting(presentation.playbackControlsContainerAllowsHitTesting)
                    .transition(bottomControlsTransition).zIndex(7)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
    }
    private var usesFullscreenChromeSpacing: Bool {
        state.presentation == .fullScreen || state.isFullscreenActive || usesFullscreenSafeArea
    }
    private func currentFullscreenSafeAreaInsets(isFullscreenActive: Bool) -> EdgeInsets {
        guard isFullscreenActive, let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets
        else { return EdgeInsets() }
        return EdgeInsets(top: max(insets.top, 0), leading: max(insets.left, 0), bottom: max(insets.bottom, 0),
            trailing: max(insets.right, 0))
    }
}

private struct PlayerControlEdgeScrimLayer: View {
    let contentInsets: EdgeInsets
    var showsTopScrim = true
    var body: some View {
        GeometryReader { proxy in
            let visibleWidth = max(1, proxy.size.width - contentInsets.leading - contentInsets.trailing)
            let visibleHeight = max(1, proxy.size.height - contentInsets.top - contentInsets.bottom)
            VStack(spacing: 0) {
                if showsTopScrim {
                    LinearGradient(stops: [.init(color: .black.opacity(0.64), location: 0),
                            .init(color: .black.opacity(0.36), location: 0.45),
                            .init(color: .black.opacity(0.10), location: 0.78), .init(color: .clear, location: 1),
                        ], startPoint: .top, endPoint: .bottom
                    ).frame(width: visibleWidth, height: min(max(visibleHeight * 0.24, 80), 132))
                        .frame(maxWidth: .infinity, alignment: .top)
                }
                Spacer(minLength: 0)
                LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black.opacity(0.18), location: 0.52),
                        .init(color: .black.opacity(0.44), location: 1), ], startPoint: .top, endPoint: .bottom
                ).frame(width: visibleWidth, height: min(max(visibleHeight * 0.28, 72), 148))
                    .frame(maxWidth: .infinity, alignment: .bottom)
            }.padding(contentInsets)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private func currentPlayerNetworkUnavailable() -> Bool {
    #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-player-offline") { return true }
    #endif
    return NetworkPathSnapshot.shared.networkUnavailable == true
}

struct BiliPlayerSurfaceOverlayLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var networkUnavailable = false
    let state: BiliPlayerSurfaceChromeState
    let speedBoostModel: PlayerSpeedBoostModel
    let seekPreviewModel: PlayerSeekPreviewModel
    var onUnlockSpeedBoost: (() -> Void)? = nil
    var body: some View {
        let topAccessoryPadding = max(0, state.contentInsets.top) + (state.presentation == .embedded ? 10 : 16)
        ZStack {
            Group {
                if let surfaceOverlay = state.surfaceOverlay {
                    surfaceOverlay.frame(maxWidth: .infinity, maxHeight: .infinity).zIndex(1)
                }
                if state.showsPlayerLoadingChrome {
                    DelayedLoadingContent {
                        HStack(spacing: 8) {
                            ProgressView().progressViewStyle(.circular).controlSize(.small).tint(.white)
                                .accessibilityHidden(true)
                            Text(state.isBuffering ? "缓冲中" : "加载中").font(.caption2.weight(.semibold))
                        }.biliLiquidGlassForeground(shadowOpacity: 0.20).padding(.horizontal, 14).padding(.vertical, 9)
                            .biliPlayerClearGlass(interactive: false, in: Capsule())
                    }.padding(state.presentation == .embedded ? 12 : 16).zIndex(2)
                }
                if let errorMessage = state.errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                        Text(errorMessage).font(.footnote).multilineTextAlignment(.center)
                    }.padding().background(.black.opacity(0.72)).foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityElement(children: .combine).accessibilityIdentifier("ui.player.error")
                        .padding(state.presentation == .embedded ? 10 : 16).zIndex(3)
                }
                if state.showsSeekSnapshot {
                    PlayerRotationTransitionSnapshotView(snapshot: state.seekSnapshot, constrainsToVideoAspect: false
                    ).background(Color.black).opacity(state.seekSnapshotDisplayOpacity).zIndex(5)
                }
                if state.showsAppBackgroundRecoverySnapshot {
                    PlayerRotationTransitionSnapshotView(snapshot: state.appBackgroundRecoverySnapshot,
                        constrainsToVideoAspect: state.constrainsRotationSnapshotToVideoAspect
                    ).background(Color.black).opacity(state.appBackgroundRecoverySnapshotOpacity).zIndex(6)
                }
                if state.showsRotationSnapshot {
                    PlayerRotationTransitionSnapshotView(snapshot: state.rotationSnapshot,
                        constrainsToVideoAspect: state.constrainsRotationSnapshotToVideoAspect
                    ).background(Color.black).opacity(state.rotationSnapshotOpacity).zIndex(7)
                }
                if state.showsInlineLoadingProgress, !state.isUserSeeking, !networkUnavailable {
                    PlayerInlineLoadingIndicator(message: "正在缓冲").padding(.top, topAccessoryPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.opacity.combined(with: .scale(scale: 0.96))).zIndex(6)
                }
                PlayerSeekPreviewOverlayHost(seekPreviewModel: seekPreviewModel).zIndex(6)
            }.allowsHitTesting(false)
            PlayerSpeedBoostOverlayHost(speedBoostModel: speedBoostModel, topAccessoryPadding: topAccessoryPadding,
                onUnlockSpeedBoost: onUnlockSpeedBoost).zIndex(8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { networkUnavailable = currentPlayerNetworkUnavailable() }
            .onReceive(NotificationCenter.default.publisher(for: .biliPlaybackConnectivityDidChange)) { _ in
                networkUnavailable = currentPlayerNetworkUnavailable()
            }.transaction { transaction in if reduceMotion { transaction.animation = nil } }
    }
}

private struct PlayerSpeedBoostOverlayHost: View {
    @ObservedObject var speedBoostModel: PlayerSpeedBoostModel
    let topAccessoryPadding: CGFloat
    let onUnlockSpeedBoost: (() -> Void)?
    var body: some View {
        if speedBoostModel.isIndicatorVisible {
            PlayerSpeedBoostIndicator(phase: speedBoostModel.phase, displayedRate: speedBoostModel.displayedRate,
                displayedRateTitle: speedBoostModel.displayedRateTitle,
                isLockTargetHighlighted: speedBoostModel.isLockTargetHighlighted, onUnlock: onUnlockSpeedBoost
            ).allowsHitTesting(speedBoostModel.phase == .locked && onUnlockSpeedBoost != nil)
                .padding(.top, topAccessoryPadding).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }
}

private struct PlayerSeekPreviewOverlayHost: View {
    @ObservedObject var seekPreviewModel: PlayerSeekPreviewModel
    var body: some View {
        if let presentation = seekPreviewModel.presentation {
            PlayerSeekPreviewOverlay(presentation: presentation)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }
}

nonisolated enum PlayerOfflineNotice {
    static func message(isBuffering: Bool) -> String { isBuffering ? "网络已断开，等待网络恢复" : "网络已断开" }
}

private struct PlayerOfflineNoticeOverlay: View {
    let isBuffering: Bool
    let bottomPadding: CGFloat
    @State private var networkUnavailable = false
    var body: some View {
        ZStack {
            if networkUnavailable {
                Label(PlayerOfflineNotice.message(isBuffering: isBuffering), systemImage: "wifi.slash")
                    .font(.caption.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 10)
                    .padding(.vertical, 6).biliPlayerClearGlass(interactive: false, in: Capsule())
                    .accessibilityElement(children: .combine).accessibilityIdentifier("player.network.disconnected")
                    .padding(.horizontal, 12).padding(.bottom, bottomPadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
            .onAppear { networkUnavailable = currentPlayerNetworkUnavailable() }
            .onReceive(NotificationCenter.default.publisher(for: .biliPlaybackConnectivityDidChange)) { _ in
                networkUnavailable = currentPlayerNetworkUnavailable()
            }
    }
}

struct PlayerProgressBoundsPreferenceKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

extension View {
    func playerOfflineNotice(isBuffering: Bool, isPresented: Bool = true, bottomInset: CGFloat = 0) -> some View {
        overlayPreferenceValue(PlayerProgressBoundsPreferenceKey.self) { progressBounds in
            if isPresented {
                GeometryReader { proxy in
                    let bottomPadding = progressBounds.map { max(8, proxy.size.height - proxy[$0].minY + 8) }
                        ?? (bottomInset + VideoDetailPinnedProgressBar.height + 8)
                    PlayerOfflineNoticeOverlay(isBuffering: isBuffering, bottomPadding: bottomPadding)
                }.allowsHitTesting(false)
            }
        }
    }
}

struct PlayerInlineLoadingIndicator: View {
    let message: String
    var body: some View {
        DelayedLoadingContent {
            HStack(spacing: 8) {
                ProgressView().progressViewStyle(.circular).controlSize(.small).tint(.white).accessibilityHidden(true)
                Text(message).font(.caption2.weight(.semibold))
            }.biliLiquidGlassForeground(shadowOpacity: 0.20).padding(.horizontal, 12).padding(.vertical, 8)
                .frame(height: 30).biliPlayerClearGlass(interactive: false, in: Capsule()).allowsHitTesting(false)
        }
    }
}

struct PlayerLoadingPlaceholder: View {
    let progress: Double
    let message: String
    let isFinishing: Bool
    var secondaryMessage: String? = nil
    var showsChromeSkeleton = false
    var showsProgress = true
    private var accessibilityMessage: String {
        if isFinishing { return "即将开始播放" }
        return secondaryMessage.map { "\(message)，\($0)" } ?? message
    }
    var body: some View {
        ZStack {
            Color.black
            if showsProgress {
                DelayedLoadingContent {
                    ProgressView().progressViewStyle(.circular).controlSize(.regular).tint(.white)
                        .accessibilityLabel(accessibilityMessage)
                }
            }
            if showsChromeSkeleton { PlayerLoadingChromeSkeleton() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PlayerLoadingChromeSkeleton: View {
    private let metrics = PlayerNativeControlMetrics.portrait
    var body: some View {
        let circle = Circle().fill(Color.white.opacity(0.16))
            .frame(width: metrics.controlHeight, height: metrics.controlHeight)
        ZStack {
            circle.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, 10)
                .padding(.leading, 20)
            VStack(spacing: metrics.stackSpacing) {
                Capsule().fill(Color.white.opacity(0.20)).frame(height: 3)
                    .frame(height: metrics.progressControlHeight, alignment: .center)
                HStack(spacing: metrics.controlSpacing) {
                    circle
                    Capsule().fill(Color.white.opacity(0.14))
                        .frame(width: metrics.timeLabelWidth, height: metrics.controlHeight)
                    Spacer(minLength: 0)
                    Capsule().fill(Color.white.opacity(0.14))
                        .frame(width: metrics.qualityButtonMaxWidth, height: metrics.controlHeight)
                    circle
                    circle
                }.frame(height: metrics.controlHeight)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.horizontal, 20)
                .padding(.bottom, 8)
        }.opacity(0.36).allowsHitTesting(false).accessibilityHidden(true)
    }
}
