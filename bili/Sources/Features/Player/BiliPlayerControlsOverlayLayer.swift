import SwiftUI
import UIKit

nonisolated struct PlayerControlsOverlayPresentation: Equatable {
    let isProgressOnlyScrubbing: Bool
    let showsAuxiliaryChrome: Bool
    let auxiliaryChromeOpacity: Double
    let auxiliaryChromeAllowsHitTesting: Bool
    let showsPlaybackControlsContainer: Bool
    let showsControlButtonRow: Bool
    let playbackControlsContainerOpacity: Double
    let playbackControlsContainerAllowsHitTesting: Bool

    static func resolve(
        showsActivePlaybackControls: Bool,
        playbackControlsOpacity: Double,
        playbackControlsAllowsHitTesting: Bool,
        activeScrubSource: PlayerScrubInteractionSource?,
        allowsProgressOnlyOverlay: Bool
    ) -> Self {
        let isProgressOnlyScrubbing = allowsProgressOnlyOverlay && activeScrubSource != nil
        let showsAuxiliaryChrome = showsActivePlaybackControls && !isProgressOnlyScrubbing
        let auxiliaryChromeOpacity = isProgressOnlyScrubbing ? 0 : playbackControlsOpacity
        let auxiliaryChromeAllowsHitTesting = !isProgressOnlyScrubbing && playbackControlsAllowsHitTesting
        let showsPlaybackControlsContainer = showsActivePlaybackControls || isProgressOnlyScrubbing
        let showsControlButtonRow = showsActivePlaybackControls && !isProgressOnlyScrubbing
        let playbackControlsContainerOpacity = isProgressOnlyScrubbing ? 1 : playbackControlsOpacity
        let playbackControlsContainerAllowsHitTesting: Bool
        if let activeScrubSource {
            playbackControlsContainerAllowsHitTesting = activeScrubSource == .nativeProgress
        } else {
            playbackControlsContainerAllowsHitTesting = playbackControlsAllowsHitTesting
        }
        return Self(
            isProgressOnlyScrubbing: isProgressOnlyScrubbing,
            showsAuxiliaryChrome: showsAuxiliaryChrome,
            auxiliaryChromeOpacity: auxiliaryChromeOpacity,
            auxiliaryChromeAllowsHitTesting: auxiliaryChromeAllowsHitTesting,
            showsPlaybackControlsContainer: showsPlaybackControlsContainer,
            showsControlButtonRow: showsControlButtonRow,
            playbackControlsContainerOpacity: playbackControlsContainerOpacity,
            playbackControlsContainerAllowsHitTesting: playbackControlsContainerAllowsHitTesting
        )
    }
}

struct BiliPlayerControlsOverlayLayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerNativeControlMetrics) private var controlMetrics
    @AppStorage(LibraryStore.playerControlEdgeScrimEnabledKey) private var isEdgeScrimEnabled = true
    @ObservedObject private var scrubState: PlayerScrubChromeState
    let state: BiliPlayerSurfaceChromeState
    let playbackControls: AnyView
    let usesFullscreenSafeArea: Bool
    let usesEdgeToEdgeBottomProgress: Bool
    let allowsProgressOnlyOverlay: Bool

    private static let idleScrubState = PlayerScrubChromeState()

    init(
        state: BiliPlayerSurfaceChromeState,
        playbackControls: AnyView,
        usesFullscreenSafeArea: Bool = false,
        usesEdgeToEdgeBottomProgress: Bool = false,
        scrubState: PlayerScrubChromeState? = nil,
        allowsProgressOnlyOverlay: Bool = true
    ) {
        self.state = state
        self.playbackControls = playbackControls
        self.usesFullscreenSafeArea = usesFullscreenSafeArea
        self.usesEdgeToEdgeBottomProgress = usesEdgeToEdgeBottomProgress
        self._scrubState = ObservedObject(wrappedValue: scrubState ?? Self.idleScrubState)
        self.allowsProgressOnlyOverlay = allowsProgressOnlyOverlay
    }

    var body: some View {
        let safeAreaInsets = PlayerControlsSafeAreaInsets.current(
            isFullscreenActive: state.isFullscreenActive || usesFullscreenSafeArea
        )
        let topInset = max(safeAreaInsets.top, state.contentInsets.top)
        let leadingInset = max(safeAreaInsets.leading, state.contentInsets.leading)
        let bottomInset = max(safeAreaInsets.bottom, state.contentInsets.bottom)
        let trailingInset = max(safeAreaInsets.trailing, state.contentInsets.trailing)
        let leadingControlsPadding = horizontalControlsPadding + state.controlsHorizontalInset + leadingInset
        let trailingControlsPadding = horizontalControlsPadding + state.controlsHorizontalInset + trailingInset
        let presentation = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: state.showsActivePlaybackControls,
            playbackControlsOpacity: state.playbackControlsOpacity,
            playbackControlsAllowsHitTesting: state.playbackControlsAllowsHitTesting,
            activeScrubSource: scrubState.activeSource,
            allowsProgressOnlyOverlay: allowsProgressOnlyOverlay
        )
        let hasTopChrome = state.topLeadingControlsAccessory != nil
            || state.topCenterControlsAccessory != nil
            || state.topTrailingControlsAccessory != nil
        ZStack(alignment: .bottom) {
            Group {
                if isEdgeScrimEnabled, presentation.showsAuxiliaryChrome {
                    PlayerControlEdgeScrimLayer(
                        contentInsets: state.contentInsets,
                        showsTopScrim: hasTopChrome
                    )
                        .transition(.opacity)
                        .zIndex(1)
                }

                if presentation.showsAuxiliaryChrome, let topLeadingControlsAccessory = state.topLeadingControlsAccessory {
                    topLeadingControlsAccessory
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.top, topControlsPadding + topInset)
                        .padding(.leading, leadingControlsPadding)
                        .transition(.opacity)
                        .zIndex(8)
                }

                if !presentation.isProgressOnlyScrubbing, let topCenterControlsAccessory = state.topCenterControlsAccessory {
                    topCenterControlsAccessory
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, max(topControlsPadding, safeAreaInsets.top))
                        .padding(.leading, leadingControlsPadding)
                        .padding(.trailing, trailingControlsPadding)
                        .transition(.opacity)
                        .zIndex(8)
                }

                if presentation.showsAuxiliaryChrome, let topTrailingControlsAccessory = state.topTrailingControlsAccessory {
                    topTrailingControlsAccessory
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, topControlsPadding + topInset)
                        .padding(.trailing, trailingControlsPadding)
                        .transition(.opacity)
                        .zIndex(8)
                }
            }
            .opacity(presentation.auxiliaryChromeOpacity)
            .allowsHitTesting(presentation.auxiliaryChromeAllowsHitTesting)

            if presentation.showsPlaybackControlsContainer {
                Group {
                    if usesEdgeToEdgeBottomProgress {
                        let bottomEdgeLeadingPadding = bottomEdgeHorizontalPadding + state.controlsHorizontalInset + leadingInset
                        let bottomEdgeTrailingPadding = bottomEdgeHorizontalPadding + state.controlsHorizontalInset + trailingInset
                        playbackControls
                            .environment(
                                \.playerBottomEdgeButtonRowInsets,
                                EdgeInsets(
                                    top: 0,
                                    leading: bottomEdgeLeadingPadding,
                                    bottom: bottomEdgeButtonRowClearance(bottomInset: bottomInset),
                                    trailing: bottomEdgeTrailingPadding
                                )
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, state.controlsBottomLift + bottomInset)
                    } else {
                        playbackControls
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.leading, leadingControlsPadding)
                            .padding(.trailing, trailingControlsPadding)
                            .padding(.bottom, bottomControlsPadding(bottomInset: bottomInset) + state.controlsBottomLift + bottomInset)
                    }
                }
                .environment(\.playerScrubProgressOnlyActive, presentation.isProgressOnlyScrubbing)
                .environment(\.playerShowsControlButtonRow, presentation.showsControlButtonRow)
                .opacity(presentation.playbackControlsContainerOpacity)
                .allowsHitTesting(presentation.playbackControlsContainerAllowsHitTesting)
                .transition(.opacity)
                .zIndex(7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
            }
        }
    }

    private var usesFullscreenChromeSpacing: Bool {
        state.presentation == .fullScreen || state.isFullscreenActive || usesFullscreenSafeArea
    }

    private var topControlsPadding: CGFloat {
        usesFullscreenChromeSpacing ? 14 : 10
    }

    private var horizontalControlsPadding: CGFloat {
        controlMetrics.horizontalEdgeInset
    }

    private var bottomEdgeHorizontalPadding: CGFloat {
        controlMetrics.horizontalEdgeInset
    }

    private func bottomControlsPadding(bottomInset: CGFloat) -> CGFloat {
        if bottomInset > 0 {
            return 4
        }
        return usesFullscreenChromeSpacing ? 10 : 8
    }

    private func bottomEdgeButtonRowClearance(bottomInset: CGFloat) -> CGFloat {
        if bottomInset > 0 {
            return 2
        }
        return usesFullscreenChromeSpacing ? 10 : 6
    }
}

private struct PlayerControlEdgeScrimLayer: View {
    let contentInsets: EdgeInsets
    var showsTopScrim: Bool = true

    var body: some View {
        GeometryReader { proxy in
            let visibleWidth = max(1, proxy.size.width - contentInsets.leading - contentInsets.trailing)
            let visibleHeight = max(1, proxy.size.height - contentInsets.top - contentInsets.bottom)
            let topHeight = min(max(visibleHeight * 0.24, 80), 132)
            let bottomHeight = min(max(visibleHeight * 0.28, 72), 148)

            VStack(spacing: 0) {
                if showsTopScrim {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.64), location: 0),
                            .init(color: .black.opacity(0.36), location: 0.45),
                            .init(color: .black.opacity(0.10), location: 0.78),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: visibleWidth, height: topHeight)
                    .frame(maxWidth: .infinity, alignment: .top)
                }

                Spacer(minLength: 0)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.18), location: 0.52),
                        .init(color: .black.opacity(0.44), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: visibleWidth, height: bottomHeight)
                .frame(maxWidth: .infinity, alignment: .bottom)
            }
            .padding(.top, contentInsets.top)
            .padding(.bottom, contentInsets.bottom)
            .padding(.leading, contentInsets.leading)
            .padding(.trailing, contentInsets.trailing)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PlayerControlsSafeAreaInsets {
    let top: CGFloat
    let leading: CGFloat
    let bottom: CGFloat
    let trailing: CGFloat

    static func current(isFullscreenActive: Bool) -> PlayerControlsSafeAreaInsets {
        guard isFullscreenActive,
              let insets = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets
        else { return .zero }

        return PlayerControlsSafeAreaInsets(
            top: max(insets.top, 0),
            leading: max(insets.left, 0),
            bottom: max(insets.bottom, 0),
            trailing: max(insets.right, 0)
        )
    }

    private static let zero = PlayerControlsSafeAreaInsets(
        top: 0,
        leading: 0,
        bottom: 0,
        trailing: 0
    )
}
