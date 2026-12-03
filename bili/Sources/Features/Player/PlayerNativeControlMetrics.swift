import SwiftUI

struct PlayerNativeControlMetrics: Equatable {
    let controlHeight: CGFloat
    let progressControlHeight: CGFloat
    let sliderVisualScale: CGFloat
    let iconSize: CGFloat
    let timeFont: Font
    let stackSpacing: CGFloat
    let groupSpacing: CGFloat
    let controlSpacing: CGFloat
    let timeLabelWidth: CGFloat
    let qualityButtonMaxWidth: CGFloat
    let qualityHorizontalPadding: CGFloat
    let horizontalEdgeInset: CGFloat
    let maxChromeWidth: CGFloat?

    init(
        controlHeight: CGFloat,
        progressControlHeight: CGFloat,
        sliderVisualScale: CGFloat,
        iconSize: CGFloat,
        timeFont: Font,
        stackSpacing: CGFloat,
        groupSpacing: CGFloat,
        controlSpacing: CGFloat,
        timeLabelWidth: CGFloat,
        qualityButtonMaxWidth: CGFloat,
        qualityHorizontalPadding: CGFloat,
        horizontalEdgeInset: CGFloat = 20,
        maxChromeWidth: CGFloat? = nil
    ) {
        self.controlHeight = controlHeight
        self.progressControlHeight = progressControlHeight
        self.sliderVisualScale = sliderVisualScale
        self.iconSize = iconSize
        self.timeFont = timeFont
        self.stackSpacing = stackSpacing
        self.groupSpacing = groupSpacing
        self.controlSpacing = controlSpacing
        self.timeLabelWidth = timeLabelWidth
        self.qualityButtonMaxWidth = qualityButtonMaxWidth
        self.qualityHorizontalPadding = qualityHorizontalPadding
        self.horizontalEdgeInset = horizontalEdgeInset
        self.maxChromeWidth = maxChromeWidth
    }

    var iconOnlyControlSize: CGFloat {
        controlHeight * 0.68
    }

    static let portrait = PlayerNativeControlMetrics(
        controlHeight: 34,
        progressControlHeight: 26,
        sliderVisualScale: 0.90,
        iconSize: 15,
        timeFont: .caption.monospacedDigit(),
        stackSpacing: 6,
        groupSpacing: 12,
        controlSpacing: 8,
        timeLabelWidth: 108,
        qualityButtonMaxWidth: 112,
        qualityHorizontalPadding: 9,
        horizontalEdgeInset: 20,
        maxChromeWidth: nil
    )

    static let livePortrait = PlayerNativeControlMetrics(
        controlHeight: 36,
        progressControlHeight: 26,
        sliderVisualScale: 0.90,
        iconSize: 15,
        timeFont: .caption.monospacedDigit(),
        stackSpacing: 7,
        groupSpacing: 12,
        controlSpacing: 8,
        timeLabelWidth: 104,
        qualityButtonMaxWidth: 112,
        qualityHorizontalPadding: 9,
        horizontalEdgeInset: 20,
        maxChromeWidth: nil
    )

    static let landscape = PlayerNativeControlMetrics(
        controlHeight: 40,
        progressControlHeight: 28,
        sliderVisualScale: 0.96,
        iconSize: 17,
        timeFont: .caption.monospacedDigit(),
        stackSpacing: 8,
        groupSpacing: 14,
        controlSpacing: 10,
        timeLabelWidth: 96,
        qualityButtonMaxWidth: 112,
        qualityHorizontalPadding: 11,
        horizontalEdgeInset: 28,
        maxChromeWidth: 960
    )

    private static let mediumFullscreenFallback = PlayerNativeControlMetrics(
        controlHeight: 38,
        progressControlHeight: 28,
        sliderVisualScale: 0.94,
        iconSize: 16,
        timeFont: .caption.monospacedDigit(),
        stackSpacing: 8,
        groupSpacing: 14,
        controlSpacing: 8,
        timeLabelWidth: 112,
        qualityButtonMaxWidth: 104,
        qualityHorizontalPadding: 10,
        horizontalEdgeInset: 20,
        maxChromeWidth: nil
    )

    nonisolated static func adaptive(
        for containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        verticalSizeClass: UserInterfaceSizeClass? = nil,
        isFullscreen: Bool = false,
        isLandscapeFullscreen: Bool = false,
        isLive: Bool = false
    ) -> PlayerNativeControlMetrics {
        let width = containerSize.width
        guard width > 0 else {
            if isLandscapeFullscreen || verticalSizeClass == .compact {
                return .landscape
            }
            if isLive {
                return .livePortrait
            }
            return isFullscreen ? .mediumFullscreenFallback : .portrait
        }

        let height = containerSize.height > 0 ? containerSize.height : 900
        let adaptiveInset = AdaptiveLayoutPolicy.horizontalInset(
            for: width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: height,
            adaptiveEnabled: true
        )

        if (width >= 1120 && (isFullscreen || isLandscapeFullscreen))
            || (!isFullscreen && width >= 960) {
            return PlayerNativeControlMetrics(
                controlHeight: 44,
                progressControlHeight: 30,
                sliderVisualScale: 1.0,
                iconSize: 18,
                timeFont: .footnote.monospacedDigit(),
                stackSpacing: 10,
                groupSpacing: 16,
                controlSpacing: 10,
                timeLabelWidth: 104,
                qualityButtonMaxWidth: 104,
                qualityHorizontalPadding: 12,
                horizontalEdgeInset: max(adaptiveInset, 32),
                maxChromeWidth: 960
            )
        }

        if isLandscapeFullscreen || verticalSizeClass == .compact {
            return PlayerNativeControlMetrics(
                controlHeight: 40,
                progressControlHeight: 28,
                sliderVisualScale: 0.96,
                iconSize: 17,
                timeFont: .caption.monospacedDigit(),
                stackSpacing: 8,
                groupSpacing: 14,
                controlSpacing: 10,
                timeLabelWidth: 96,
                qualityButtonMaxWidth: 112,
                qualityHorizontalPadding: 11,
                horizontalEdgeInset: width >= 840 ? 28 : max(adaptiveInset, 20),
                maxChromeWidth: 960
            )
        }

        if isFullscreen || width >= 560 {
            return PlayerNativeControlMetrics(
                controlHeight: 38,
                progressControlHeight: 28,
                sliderVisualScale: 0.94,
                iconSize: 16,
                timeFont: .caption.monospacedDigit(),
                stackSpacing: 8,
                groupSpacing: 14,
                controlSpacing: 8,
                timeLabelWidth: 112,
                qualityButtonMaxWidth: 104,
                qualityHorizontalPadding: 10,
                horizontalEdgeInset: adaptiveInset,
                maxChromeWidth: width >= 720 ? 880 : nil
            )
        }

        if width >= 414 {
            return PlayerNativeControlMetrics(
                controlHeight: isLive ? 36 : 34,
                progressControlHeight: 26,
                sliderVisualScale: 0.90,
                iconSize: 15,
                timeFont: .caption.monospacedDigit(),
                stackSpacing: 6,
                groupSpacing: 12,
                controlSpacing: 8,
                timeLabelWidth: 108,
                qualityButtonMaxWidth: 112,
                qualityHorizontalPadding: 9,
                horizontalEdgeInset: 20,
                maxChromeWidth: nil
            )
        }

        return PlayerNativeControlMetrics(
            controlHeight: isLive ? 34 : 32,
            progressControlHeight: 24,
            sliderVisualScale: 0.86,
            iconSize: 14,
            timeFont: .caption2.monospacedDigit(),
            stackSpacing: 6,
            groupSpacing: 10,
            controlSpacing: 6,
            timeLabelWidth: 104,
            qualityButtonMaxWidth: 68,
            qualityHorizontalPadding: 8,
            horizontalEdgeInset: 16,
            maxChromeWidth: nil
        )
    }

    func sized(controlHeight: CGFloat, iconSize: CGFloat) -> PlayerNativeControlMetrics {
        PlayerNativeControlMetrics(
            controlHeight: controlHeight,
            progressControlHeight: progressControlHeight,
            sliderVisualScale: sliderVisualScale,
            iconSize: iconSize,
            timeFont: timeFont,
            stackSpacing: stackSpacing,
            groupSpacing: groupSpacing,
            controlSpacing: controlSpacing,
            timeLabelWidth: timeLabelWidth,
            qualityButtonMaxWidth: qualityButtonMaxWidth,
            qualityHorizontalPadding: qualityHorizontalPadding,
            horizontalEdgeInset: horizontalEdgeInset,
            maxChromeWidth: maxChromeWidth
        )
    }
}

private struct PlayerNativeControlMetricsKey: EnvironmentKey {
    static let defaultValue = PlayerNativeControlMetrics.portrait
}

extension EnvironmentValues {
    var playerNativeControlMetrics: PlayerNativeControlMetrics {
        get { self[PlayerNativeControlMetricsKey.self] }
        set { self[PlayerNativeControlMetricsKey.self] = newValue }
    }
}
