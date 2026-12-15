import SwiftUI

enum MediaShadowLevel {
    case control, subtle, regular, prominent
    var radius: CGFloat {
        switch self {
        case .control: 8
        case .subtle: 6
        case .regular: 10
        case .prominent: 14
        }
    }
    var yOffset: CGFloat {
        switch self {
        case .control: 3
        case .subtle: 2
        case .regular: 4
        case .prominent: 6
        }
    }
    func opacity(colorScheme: ColorScheme) -> Double {
        switch (self, colorScheme) {
        case (.control, .light), (.subtle, .light): 0.08
        case (.control, .dark): 0.14
        case (.regular, .light): 0.11
        case (.prominent, .light): 0.15
        case (.subtle, .dark): 0.18
        case (.regular, .dark): 0.24
        case (.prominent, .dark): 0.30
        case (_, _): 0.18
        }
    }
}

private struct MediaShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let level: MediaShadowLevel
    let opacityScale: Double
    func body(content: Content) -> some View {
        content.shadow(
            color: .black.opacity(level.opacity(colorScheme: colorScheme) * opacityScale), radius: level.radius, x: 0,
            y: level.yOffset)
    }
}

extension View {
    func mediaShadow(_ level: MediaShadowLevel = .regular, opacityScale: Double = 1) -> some View {
        modifier(MediaShadowModifier(level: level, opacityScale: opacityScale))
    }
    func videoCoverSurface(
        cornerRadius: CGFloat, shadowLevel: MediaShadowLevel? = nil, emphasizesBorder: Bool = false,
        shadowOpacityScale: Double = 1, borderOpacityScale: Double = 1, appliesUnifiedBorder: Bool = true
    ) -> some View {
        videoCoverSurface(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), shadowLevel: shadowLevel,
            emphasizesBorder: emphasizesBorder, shadowOpacityScale: shadowOpacityScale,
            borderOpacityScale: borderOpacityScale, appliesUnifiedBorder: appliesUnifiedBorder)
    }
    func videoCoverSurface<CoverShape: InsettableShape>(
        in shape: CoverShape, shadowLevel: MediaShadowLevel? = nil, emphasizesBorder: Bool = false,
        shadowOpacityScale: Double = 1, borderOpacityScale: Double = 1, appliesUnifiedBorder: Bool = true
    ) -> some View {
        modifier(
            VideoCoverSurfaceModifier(
                shape: shape, shadowLevel: shadowLevel, emphasizesBorder: emphasizesBorder,
                shadowOpacityScale: shadowOpacityScale, borderOpacityScale: borderOpacityScale,
                appliesUnifiedBorder: appliesUnifiedBorder))
    }
    func unifiedVideoCoverBorder<BorderShape: Shape>(in shape: BorderShape, opacityScale: Double = 1) -> some View {
        modifier(UnifiedVideoCoverBorderModifier(shape: shape, opacityScale: opacityScale))
    }
}

private struct VideoCoverSurfaceModifier<CoverShape: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let shape: CoverShape
    let shadowLevel: MediaShadowLevel?
    let emphasizesBorder: Bool
    let shadowOpacityScale, borderOpacityScale: Double
    let appliesUnifiedBorder: Bool
    @ViewBuilder func body(content: Content) -> some View {
        let baseSurface = content.background(Color(.secondarySystemGroupedBackground)).clipShape(shape)
        if appliesUnifiedBorder {
            baseSurface.unifiedVideoCoverBorder(in: shape, opacityScale: borderOpacityScale)
        } else {
            let outerOpacity = (emphasizesBorder ? 1.18 : 1.0) * borderOpacityScale
            let outerColor =
                colorScheme == .dark
                ? Color.white.opacity(0.18 * outerOpacity) : Color.black.opacity(0.10 * outerOpacity)
            let innerColor = Color.white.opacity((colorScheme == .dark ? 0.10 : 0.34) * borderOpacityScale)
            baseSurface.overlay { shape.strokeBorder(outerColor, lineWidth: emphasizesBorder ? 0.9 : 0.7) }.overlay {
                shape.inset(by: 1).strokeBorder(innerColor, lineWidth: 0.6)
            }
        }
    }
}

private struct UnifiedVideoCoverBorderModifier<BorderShape: Shape>: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    let shape: BorderShape
    let opacityScale: Double
    func body(content: Content) -> some View {
        let lineWidth = max(0.5, 1 / max(displayScale, 1))
        content.overlay {
            shape.stroke(Color(.separator).opacity(0.72 * min(max(opacityScale, 0), 1)), lineWidth: lineWidth).padding(
                lineWidth * 0.5)
        }
    }
}

enum VideoCoverBadgeShadow {
    static let storageKey = "cc.bili.display.videoCoverBadgeShadowOpacity.v1"
    static let defaultOpacity = 0.0
    static let opacityRange: ClosedRange<Double> = 0...1
    static func normalized(_ opacity: Double) -> Double {
        min(max(opacity, opacityRange.lowerBound), opacityRange.upperBound)
    }
}

enum VideoCoverBottomScrimSettings {
    static let storageKey = "cc.bili.display.videoCoverBottomScrimEnabled.v1"
    static let defaultIsEnabled = true
}

enum VideoCoverDurationBadgeSettings {
    static let storageKey = "cc.bili.display.videoCoverDurationBadgesEnabled.v1"
    static let defaultIsEnabled = false
}

nonisolated enum VideoCoverAspectRatio: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case sixteenByNine = "16:9"
    case sixteenByTen = "16:10"
    case fourByThree = "4:3"

    static let storageKey = "cc.bili.display.videoCoverAspectRatio.v1"
    static let defaultValue: Self = .sixteenByNine

    var id: String { rawValue }
    var title: String { rawValue }

    /// Width-to-height ratio (e.g. `16/9`, `16/10`, `4/3`).
    var ratio: CGFloat {
        switch self {
        case .sixteenByNine: 16.0 / 9.0
        case .sixteenByTen: 16.0 / 10.0
        case .fourByThree: 4.0 / 3.0
        }
    }

    var heightToWidthRatio: CGFloat { 1.0 / ratio }

    func height(forWidth width: CGFloat) -> CGFloat {
        (max(width, 0) * heightToWidthRatio).rounded()
    }

    func size(forWidth width: CGFloat) -> CGSize {
        let clampedWidth = max(width, 0)
        return CGSize(width: clampedWidth, height: height(forWidth: clampedWidth))
    }

    var compactRowCoverSize: CGSize { size(forWidth: 140) }
    var libraryRowCoverSize: CGSize { size(forWidth: 92) }
    var dynamicCompactCoverSize: CGSize { size(forWidth: 118) }

    static func normalized(_ rawValue: String?) -> Self {
        guard let rawValue, let value = Self(rawValue: rawValue) else { return defaultValue }
        return value
    }
}

extension EnvironmentValues {
    @Entry var showsVideoCoverDurationBadges = VideoCoverDurationBadgeSettings.defaultIsEnabled
    @Entry var showsVideoCoverStats = false
    @Entry var videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
}

enum VideoCoverBadgeContrastBacking {
    static let storageKey = "cc.bili.display.videoCoverBadgeContrastBackingOpacity.v1"
    static let defaultOpacity = 0.35
    static let opacityRange: ClosedRange<Double> = 0...0.8
    static func normalized(_ opacity: Double) -> Double {
        min(max(opacity, opacityRange.lowerBound), opacityRange.upperBound)
    }
}

nonisolated enum VideoCoverLegibilityPolicy {
    static let usesMicroCapsuleInStandardMode = true
    static let standardMicroCapsuleOpacity: Double = 0.62
    static let highContrastCapsuleOpacity: Double = 0.88

    static func resolvedCapsuleBackingOpacity(forcesHighContrast: Bool) -> Double {
        forcesHighContrast ? highContrastCapsuleOpacity : standardMicroCapsuleOpacity
    }

    static func resolvedCapsuleStrokeOpacity(forcesHighContrast: Bool) -> Double {
        forcesHighContrast ? 0.36 : 0.22
    }

    static func resolvedBottomScrimOpacity(baseOpacity: Double, forcesHighContrast: Bool) -> Double {
        forcesHighContrast ? max(baseOpacity, 0.78) : baseOpacity
    }

    static func resolvedDurationMaxWidth(baseMaxWidth: CGFloat, isAccessibilitySize: Bool) -> CGFloat? {
        isAccessibilitySize ? nil : baseMaxWidth
    }
}

struct VideoCoverDurationBadge: View {
    enum Style { case capsule, lightweight }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsVideoCoverDurationBadges) private var showsVideoCoverDurationBadges
    let duration: String
    private let maxWidth: CGFloat
    private let style: Style
    init(_ duration: String, maxWidth: CGFloat = 96, style: Style = .capsule) {
        self.duration = duration
        self.maxWidth = maxWidth
        self.style = style
    }
    var body: some View {
        if showsVideoCoverDurationBadges {
            let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
            let effectiveMaxWidth = VideoCoverLegibilityPolicy.resolvedDurationMaxWidth(
                baseMaxWidth: maxWidth, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
            let base = Text(duration).monospacedDigit().lineLimit(1).truncationMode(.tail)
                .allowsTightening(true)
            switch style {
            case .capsule:
                base.font(.caption2.weight(.semibold)).foregroundStyle(Color.white).padding(
                    .horizontal, 6.5
                ).padding(.vertical, 3.5).videoCoverBadgeBackground(style: .clear, in: Capsule()).fixedSize(
                    horizontal: true, vertical: false
                ).frame(maxWidth: effectiveMaxWidth, alignment: .trailing).clipped()
                    .accessibilityLabel("视频时长 \(duration)")
            case .lightweight:
                if VideoCoverLegibilityPolicy.usesMicroCapsuleInStandardMode || forcesHighContrast {
                    let backing = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
                        forcesHighContrast: forcesHighContrast)
                    let stroke = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
                        forcesHighContrast: forcesHighContrast)
                    base.font(.caption2.weight(.semibold)).foregroundStyle(Color.white)
                        .padding(.horizontal, 6).padding(.vertical, 2.5)
                        .background(Color.black.opacity(backing), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(
                                Color.white.opacity(stroke), lineWidth: forcesHighContrast ? 0.75 : 0.5)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: effectiveMaxWidth, alignment: .trailing).clipped()
                        .accessibilityLabel("视频时长 \(duration)")
                } else {
                    base.font(.caption2.weight(.semibold)).foregroundStyle(Color.white).shadow(
                        color: .black.opacity(0.50), radius: 2, x: 0, y: 1
                    ).fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: effectiveMaxWidth, alignment: .trailing).clipped()
                        .accessibilityLabel("视频时长 \(duration)")
                }
            }
        }
    }
}

struct VideoCoverPlayBadge: View {
    var size: CGFloat = 40
    var iconSize: CGFloat = 15
    var body: some View {
        Image(systemName: "play.fill").font(.system(size: iconSize, weight: .bold)).videoCoverBadgeForeground(
            opacity: 0
        ).offset(x: 1).frame(width: size, height: size).videoCoverBadgeBackground(style: .clear, in: Circle())
            .accessibilityHidden(true)
    }
}

struct VideoCoverBottomScrim: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    var opacity: Double = 0.58
    var heightFraction: CGFloat = 0.40
    var body: some View {
        let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
        let effectiveOpacity = VideoCoverLegibilityPolicy.resolvedBottomScrimOpacity(
            baseOpacity: opacity, forcesHighContrast: forcesHighContrast)
        let fadeStart = max(0, 1.0 - min(max(Double(heightFraction), 0.12), 0.9))
        let midLocation = fadeStart + (1.0 - fadeStart) * 0.55
        LinearGradient(
            stops: [
                .init(color: .clear, location: fadeStart),
                .init(color: Color.black.opacity(effectiveOpacity * 0.45), location: midLocation),
                .init(color: Color.black.opacity(effectiveOpacity), location: 1.0),
            ], startPoint: .top, endPoint: .bottom
        ).allowsHitTesting(false).accessibilityHidden(true)
    }
}

enum VideoCoverBadgeGlassStyle { case clear, regular }

private struct VideoCoverBadgeBackgroundModifier<BadgeShape: InsettableShape>: ViewModifier {
    let shape: BadgeShape
    let style: VideoCoverBadgeGlassStyle
    func body(content: Content) -> some View {
        content.videoCoverReadableBacking(style: style, in: shape)
    }
}

private struct VideoCoverReadableBackingModifier<BadgeShape: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @AppStorage(VideoCoverBadgeContrastBacking.storageKey) private var contrastOpacity = VideoCoverBadgeContrastBacking
        .defaultOpacity
    let shape: BadgeShape
    let style: VideoCoverBadgeGlassStyle
    func body(content: Content) -> some View {
        let normalized = VideoCoverBadgeContrastBacking.normalized(contrastOpacity)
        let baseBacking = VideoCoverBadgeContrastBacking.normalized(normalized + (style == .clear ? 0.08 : 0.02))
        let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
        let backing = forcesHighContrast ? max(baseBacking, 0.86) : baseBacking
        let stroke = forcesHighContrast ? 0.32 : (style == .clear ? 0.20 : 0.14)
        content.background { shape.fill(Color.black.opacity(backing)) }.overlay {
            shape.strokeBorder(Color.white.opacity(stroke), lineWidth: forcesHighContrast ? 0.75 : 0.5)
        }
    }
}

extension View {
    func videoCoverBadgeBackground<S: InsettableShape>(style: VideoCoverBadgeGlassStyle, in shape: S) -> some View {
        modifier(VideoCoverBadgeBackgroundModifier(shape: shape, style: style))
    }
    func videoCoverBadgeForeground(opacity _: Double) -> some View { biliLiquidGlassForeground(shadowOpacity: 0) }
    func videoCoverReadableBacking<S: InsettableShape>(style: VideoCoverBadgeGlassStyle, in shape: S) -> some View {
        modifier(VideoCoverReadableBackingModifier(shape: shape, style: style))
    }
}

enum VideoCoverStatsSettings { static let storageKey = "cc.bili.display.videoCoverStatsEnabled.v1" }

nonisolated enum VideoCoverPlayBadgeVisibilityPolicy {
    static func showsPlayBadge(showsDurationBadge: Bool) -> Bool {
        !showsDurationBadge
    }
}

struct VideoCoverMetaOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.showsVideoCoverStats) private var showsVideoCoverStats
    @Environment(\.showsVideoCoverDurationBadges) private var showsVideoCoverDurationBadges
    let viewText: String
    var durationText = ""
    var usesLightweightDuration = false
    var horizontalPadding: CGFloat = 8
    var bottomPadding: CGFloat = 6
    var playBadge: VideoCoverPlayBadge?
    private var showsViewCount: Bool { showsVideoCoverStats && !viewText.isEmpty && !viewText.hasPrefix("-") }
    private var showsDuration: Bool { showsVideoCoverDurationBadges && !durationText.isEmpty }
    private var visiblePlayBadge: VideoCoverPlayBadge? {
        guard let playBadge, VideoCoverPlayBadgeVisibilityPolicy.showsPlayBadge(showsDurationBadge: showsDuration) else {
            return nil
        }
        return playBadge
    }
    var body: some View {
        let forcesHighContrast = reduceTransparency || colorSchemeContrast == .increased
        let backing = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(forcesHighContrast: forcesHighContrast)
        let stroke = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(forcesHighContrast: forcesHighContrast)
        let activePlayBadge = visiblePlayBadge
        if showsViewCount || showsDuration || activePlayBadge != nil {
            ZStack(alignment: .bottom) {
                VideoCoverBottomScrim(opacity: showsViewCount ? 0.64 : 0.58)
                if let activePlayBadge {
                    activePlayBadge.padding(horizontalPadding).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: showsViewCount ? .center : .bottomLeading)
                }
                if showsViewCount || showsDuration {
                    HStack(spacing: 5) {
                        if showsViewCount {
                            HStack(spacing: 3) {
                                Image(systemName: "play.rectangle")
                                Text(viewText)
                            }.font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2.5)
                                .background(Color.black.opacity(backing), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(
                                        Color.white.opacity(stroke), lineWidth: forcesHighContrast ? 0.75 : 0.5)
                                }
                                .lineLimit(1).accessibilityElement(children: .ignore).accessibilityLabel("播放量 \(viewText)")
                        }
                        if showsDuration {
                            Spacer(minLength: 0)
                            VideoCoverDurationBadge(
                                durationText, style: usesLightweightDuration || showsViewCount ? .lightweight : .capsule
                            ).layoutPriority(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, horizontalPadding).padding(
                        .bottom, bottomPadding)
                }
            }.allowsHitTesting(false)
        }
    }
}

struct AdaptiveVideoCoverImage: View {
    enum Style { case exactCrop, maxSide }
    let display: VideoCardDisplayModel
    let style: Style
    var fixedSize: CGSize?
    var maximumPixelLength = 1280
    var showsViewCount = true
    var showsDurationBadge = true
    var usesLightweightDuration = false
    var metadataInset: CGFloat = 8
    var playBadge: VideoCoverPlayBadge?
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        if let fixedSize {
            remoteImage(fitting: fixedSize).frame(width: fixedSize.width, height: fixedSize.height).clipped()
        } else {
            GeometryReader { proxy in
                if proxy.size.width > 1, proxy.size.height > 1 {
                    remoteImage(fitting: proxy.size).frame(width: proxy.size.width, height: proxy.size.height).clipped()
                } else {
                    BiliMediaPlaceholder(style: .video, iconSize: 18)
                }
            }
        }
    }
    @ViewBuilder private func remoteImage(fitting size: CGSize) -> some View {
        let thumbURL =
            style == .exactCrop
            ? display.coverThumbnailURL(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength)
            : display.largeThumbnailURL(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength)
        let fallback =
            style == .exactCrop
            ? (display.sourceCoverURL
                ?? display.largeThumbnailURL(fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength))
            : display.sourceCoverURL
        CachedRemoteImage(
            url: thumbURL, fallbackURL: fallback,
            targetPixelSize: display.coverTargetPixelSize(
                fitting: size, scale: displayScale, maximumPixelLength: maximumPixelLength), animatesAppearance: false
        ) { image in
            image.resizable().scaledToFill().frame(width: size.width, height: size.height).clipped().overlay {
                VideoCoverMetaOverlay(
                    viewText: showsViewCount ? display.viewText : "",
                    durationText: showsDurationBadge && display.durationText != "--:--" ? display.durationText : "",
                    usesLightweightDuration: usesLightweightDuration, horizontalPadding: metadataInset,
                    bottomPadding: max(metadataInset - 2, 0), playBadge: playBadge)
            }
        } phasePlaceholder: { phase, _ in
            BiliMediaPlaceholder(style: .video, phase: phase, showsSpinner: phase == .loading, iconSize: 18)
        }
    }
}
