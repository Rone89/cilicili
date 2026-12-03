import SwiftUI

enum PlayerNativeProgressStyle: Equatable {
    case standard
    case telegram
    case bottomEdgeHairline

    var usesEdgeToEdgeBottomAlignment: Bool {
        self == .bottomEdgeHairline
    }
}

struct PlayerNativeProgressSlider: View {
    static let bottomEdgeIdleTrackHeight: CGFloat = 8.0
    static let bottomEdgeEditingTrackHeight: CGFloat = 13.0
    static let bottomEdgeLayoutHeight: CGFloat = 28.0
    static let bottomEdgeHitHeight: CGFloat = 44.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerScrubProgressOnlyActive) private var isExternallyScrubbing
    @ObservedObject var clock: PlayerPlaybackClock
    let canSeek: Bool
    let sliderVisualScale: CGFloat
    let style: PlayerNativeProgressStyle
    let onScrubStart: (Double) -> Void
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    let onScrubCancelled: () -> Void

    @State private var scrubbingState = PlayerNativeProgressScrubbingState()
    @State private var scrubStartTask: Task<Void, Never>?
    @State private var scrubChangeTask: Task<Void, Never>?
    @State private var pendingScrubChangeProgress: Double?
    @State private var hasDeliveredScrubStart = false
    private let scrubChangeReportDelta = 0.001
    private let scrubStartFeedbackDelayNanoseconds: UInt64 = 0
    private let scrubChangeFeedbackDelayNanoseconds: UInt64 = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                if !clock.highEnergyValues.isEmpty {
                    PlayerHighEnergyCurveView(
                        values: clock.highEnergyValues,
                        progress: displayProgress
                    )
                    .frame(width: proxy.size.width, height: 18)
                    .offset(y: style.usesEdgeToEdgeBottomAlignment ? -9 : -10)
                    .opacity(scrubbingState.isEditing || isExternallyScrubbing ? 0.95 : 0.65)
                }

                progressTrack(width: proxy.size.width)

                if style == .standard {
                    standardThumb
                        .biliPlayerClearGlass(interactive: false, in: Circle())
                        .offset(x: thumbLeadingOffset(width: proxy.size.width))
                        .opacity(scrubbingState.isEditing ? 1 : 0.001)
                        .allowsHitTesting(false)
                }

                PlayerNativeProgressGestureCaptureLayer(
                    isEnabled: effectiveCanSeek,
                    verticalHitPadding: style.usesEdgeToEdgeBottomAlignment
                        ? -max((Self.bottomEdgeHitHeight - Self.bottomEdgeLayoutHeight) / 2, 0)
                        : -8,
                    usesFineScrubbing: style.usesEdgeToEdgeBottomAlignment,
                    onScrubChanged: { progress in
                        updateScrub(at: progress)
                    },
                    onScrubEnded: { progress in
                        finishScrub(at: progress)
                    }
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .disabled(!effectiveCanSeek)
        .onChange(of: effectiveCanSeek) { _, canSeek in
            if !canSeek {
                cancelPendingScrubStart()
                cancelPendingScrubChange()
                if scrubbingState.isEditing {
                    onScrubCancelled()
                }
                scrubbingState.reset()
            }
        }
        .onDisappear {
            cancelPendingScrubStart()
            cancelPendingScrubChange()
        }
        .transaction { transaction in
            if !style.usesEdgeToEdgeBottomAlignment {
                transaction.animation = nil
            }
        }
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(Int((displayProgress * 100).rounded()))%")
    }

    @ViewBuilder
    private func progressTrack(width: CGFloat) -> some View {
        if style == .bottomEdgeHairline {
            let isEditing = isVisuallyEditing
            let height = trackHeight
            let fillWidth = max(0, width * CGFloat(displayProgress))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(isEditing ? 0.34 : 0.28))

                Capsule()
                    .fill(Color.white.opacity(isEditing ? 1.0 : 0.96))
                    .frame(width: fillWidth, height: height)
                    .animation(nil, value: displayProgress)
            }
            .frame(width: width, height: height, alignment: .leading)
            .clipShape(Capsule())
            .biliPlayerClearGlass(interactive: isEditing, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(
                        Color.white.opacity(isEditing ? 0.48 : 0.24),
                        lineWidth: 0.5
                    )
            }
            .shadow(
                color: Color.black.opacity(isEditing ? 0.30 : 0.20),
                radius: isEditing ? 6 : 2,
                y: isEditing ? 2 : 1
            )
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isEditing)
            .allowsHitTesting(false)
        } else {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(style == .telegram ? Color.clear : Color.white.opacity(0.28))
                    .frame(width: width, height: trackHeight)

                if style == .telegram {
                    Rectangle()
                        .fill(.white)
                        .frame(width: width * CGFloat(displayProgress), height: trackHeight)
                } else {
                    Capsule()
                        .fill(.white.opacity(0.96))
                        .frame(width: width * CGFloat(displayProgress), height: trackHeight)
                }
            }
            .frame(width: width, height: trackHeight)
            .clipShape(Capsule())
            .modifier(TelegramProgressTrackGlassModifier(
                isEnabled: style == .telegram,
                isInteractive: isVisuallyEditing
            ))
            .allowsHitTesting(false)
        }
    }

    private var isVisuallyEditing: Bool {
        scrubbingState.isEditing || isExternallyScrubbing
    }

    private var standardThumb: some View {
        Circle()
            .fill(.white.opacity(0.16))
            .frame(width: thumbWidth, height: thumbHeight)
            .overlay {
                Circle()
                    .stroke(.white.opacity(0.62), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
    }

    static func resolvedTrackHeight(
        for style: PlayerNativeProgressStyle,
        isEditing: Bool,
        sliderVisualScale: CGFloat
    ) -> CGFloat {
        switch style {
        case .bottomEdgeHairline:
            return isEditing ? bottomEdgeEditingTrackHeight : bottomEdgeIdleTrackHeight
        case .telegram:
            return isEditing ? 10 : 8
        case .standard:
            return max(2, 2.5 * sliderVisualScale)
        }
    }

    private var trackHeight: CGFloat {
        Self.resolvedTrackHeight(
            for: style,
            isEditing: isVisuallyEditing,
            sliderVisualScale: sliderVisualScale
        )
    }

    private var thumbWidth: CGFloat {
        return 16 * min(max(sliderVisualScale / 0.82, 1), 1.15)
    }

    private var thumbHeight: CGFloat {
        return thumbWidth
    }

    private func thumbLeadingOffset(width: CGFloat) -> CGFloat {
        Self.thumbLeadingOffset(
            progress: displayProgress,
            width: width,
            thumbDiameter: thumbWidth
        )
    }

    static func thumbLeadingOffset(
        progress: Double,
        width: CGFloat,
        thumbDiameter: CGFloat
    ) -> CGFloat {
        guard width > 0, thumbDiameter > 0 else { return 0 }
        let clampedProgress = min(max(progress, 0), 1)
        let proposedOffset = width * CGFloat(clampedProgress) - thumbDiameter / 2
        return min(max(proposedOffset, 0), max(width - thumbDiameter, 0))
    }

    private var displayProgress: Double {
        min(max(scrubbingState.isEditing ? scrubbingState.editingProgress : clock.displayProgress, 0), 1)
    }

    private var effectiveCanSeek: Bool {
        canSeek && (clock.duration ?? 0) > 0
    }

    private func updateScrub(at progress: Double) {
        let didBegin = beginScrub(at: progress)
        if !didBegin, hasDeliveredScrubStart {
            scheduleScrubChanged(progress)
        }
    }

    @discardableResult
    private func beginScrub(at progress: Double) -> Bool {
        var didBegin = false
        scrubbingState.beginScrub(
            at: progress,
            canSeek: effectiveCanSeek,
            onScrubStart: { progress in
                didBegin = true
                scheduleScrubStart(at: progress)
            }
        )
        return didBegin
    }

    private func scheduleScrubStart(at progress: Double) {
        cancelPendingScrubStart()
        guard scrubbingState.isEditing else { return }
        if style.usesEdgeToEdgeBottomAlignment {
            Haptics.light()
        }
        onScrubStart(progress)
        hasDeliveredScrubStart = true
    }

    private func finishScrub(at progress: Double) {
        let shouldHapticCommit = style.usesEdgeToEdgeBottomAlignment && scrubbingState.isEditing && effectiveCanSeek
        let pendingStartProgress = scrubbingState.editingProgress
        scrubStartTask?.cancel()
        scrubStartTask = nil
        cancelPendingScrubChange()
        if scrubbingState.isEditing, !hasDeliveredScrubStart {
            onScrubStart(pendingStartProgress)
        }
        hasDeliveredScrubStart = false
        scrubbingState.finishScrub(
            at: progress,
            canSeek: effectiveCanSeek,
            onScrubEnded: onScrubEnded
        )
        if shouldHapticCommit {
            Haptics.light()
        }
    }

    private func cancelPendingScrubStart() {
        scrubStartTask?.cancel()
        scrubStartTask = nil
        hasDeliveredScrubStart = false
    }

    private func scheduleScrubChanged(_ progress: Double) {
        guard scrubbingState.shouldReportChange(
            at: progress,
            minimumDelta: scrubChangeReportDelta
        ) else { return }
        cancelPendingScrubChange()
        onScrubChanged(progress)
    }

    private func cancelPendingScrubChange() {
        scrubChangeTask?.cancel()
        scrubChangeTask = nil
        pendingScrubChangeProgress = nil
    }
}

private struct TelegramProgressTrackGlassModifier: ViewModifier {
    let isEnabled: Bool
    let isInteractive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.biliPlayerClearGlass(interactive: isInteractive, in: Capsule())
        } else {
            content
        }
    }
}
