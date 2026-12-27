import SwiftUI
import UIKit

struct PortraitFeedActionSlotButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var highlightWidth: CGFloat? = PortraitFeedSwipeBottomActionPillLayout.pressHighlightWidth
    var highlightHeight: CGFloat = PortraitFeedSwipeBottomActionPillLayout.pressHighlightHeight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: highlightWidth, height: highlightHeight)
                        .padding(.horizontal, highlightWidth == nil ? 4 : 0)
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.90 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

/// Mounts the portrait player's native `.toolbar` items:
/// - Top bar: leading collapse chevron (`⌄`) and trailing settings (`⚙️`, in swipe-feed mode) or cast (`📺`, in single-video portrait mode).
/// - Bottom bar (swipe-feed mode only): 3 logical Liquid Glass groups — Back (`‹`), fixed-width Like/Comment/Coin/Favorite capsule
///   with optional stacked 11 pt counts underneath each icon, and Danmaku (`弹+`).
struct PortraitFeedSwipeBottomActionPill: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    var screenWidth: CGFloat = PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
    let onLike: () -> Void
    let onComment: () -> Void
    let onCoin: () -> Void
    let onFavorite: () -> Void

    var body: some View {
        let interaction = interactionStore.interactionState
        let layout = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: screenWidth)
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        HStack(spacing: 0) {
            actionButton(
                systemName: interaction.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                count: counts?.likes,
                accessibilityValue: counts?.likeAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isLiked,
                accessibilityLabel: interaction.isLiked ? "取消点赞" : "点赞",
                accessibilityIdentifier: "ui.player.portraitFeed.like",
                isDisabled: interactionStore.isMutatingLike,
                action: onLike
            )
            actionButton(
                systemName: "ellipsis.bubble",
                count: counts?.replies,
                accessibilityValue: counts?.replyAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: false,
                accessibilityLabel: "评论",
                accessibilityIdentifier: "ui.player.portraitFeed.comments",
                isDisabled: false,
                action: onComment
            )
            actionButton(
                systemName: interaction.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                count: counts?.coins,
                accessibilityValue: counts?.coinAccessibilityValue(userCoinCount: interaction.coinCount)
                    ?? (interaction.coinCount >= 2 ? "已投满 2 枚" : ""),
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isCoined,
                accessibilityLabel: interaction.isCoined ? "已投币" : "投币",
                accessibilityIdentifier: "ui.player.portraitFeed.coin",
                isDisabled: interactionStore.isMutatingCoin,
                action: onCoin
            )
            actionButton(
                systemName: interaction.isFavorited ? "star.fill" : "star",
                count: counts?.favorites,
                accessibilityValue: counts?.favoriteAccessibilityValue ?? "",
                countFontSize: countFontSize,
                layout: layout,
                isActive: interaction.isFavorited,
                accessibilityLabel: interaction.isFavorited ? "已收藏" : "收藏",
                accessibilityIdentifier: "ui.player.portraitFeed.favorite",
                isDisabled: interactionStore.isMutatingFavorite,
                action: onFavorite
            )
        }
        .padding(.horizontal, layout.horizontalPadding)
        .frame(
            width: layout.totalWidth,
            height: PortraitFeedSwipeBottomActionPillLayout.pillHeight
        )
        .biliPlayerClearGlass(interactive: true, in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ui.player.portraitFeed.interactionToolbar")
    }

    @ViewBuilder
    private func actionButton(
        systemName: String, count: String?, accessibilityValue: String,
        countFontSize: CGFloat, layout: PortraitFeedSwipeBottomActionPillLayout.Metrics, isActive: Bool,
        accessibilityLabel: String, accessibilityIdentifier: String,
        isDisabled: Bool, action: @escaping () -> Void
    ) -> some View {
        let iconSize = count == nil
            ? PortraitFeedSwipeBottomActionPillLayout.iconOnlySize
            : PortraitFeedSwipeBottomActionPillLayout.stackedIconSize
        let icon = Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(isActive ? appTintColor : Color.white)
        let inactiveOpacity = colorSchemeContrast == .increased
            ? PortraitFeedSwipeBottomActionPillLayout.increasedContrastCountOpacity
            : PortraitFeedSwipeBottomActionPillLayout.inactiveCountOpacity
        let countColor: Color = isActive ? appTintColor : Color.white.opacity(inactiveOpacity)
        let button = Button {
            Haptics.light()
            action()
        } label: {
            VStack(spacing: count == nil ? 0 : PortraitFeedSwipeBottomActionPillLayout.stackedCountSpacing) {
                if reduceMotion {
                    icon
                } else {
                    icon.contentTransition(.symbolEffect(.replace))
                }
                if let count {
                    Text(verbatim: count)
                        .font(.system(size: countFontSize, weight: isActive ? .semibold : .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(countColor)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .frame(
                width: layout.slotWidth,
                height: PortraitFeedSwipeBottomActionPillLayout.pillHeight
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PortraitFeedActionSlotButtonStyle(highlightWidth: layout.pressHighlightWidth))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.52 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)

        if !accessibilityValue.isEmpty {
            button.accessibilityValue(Text(accessibilityValue))
        } else {
            button
        }
    }
}

/// Offscreen `@3x` image renderer for Duo vertical-rail action buttons when interaction counts are visible.
/// SwiftUI scrapes any `Text` inside a `.bottomBar` `Button` label into `UIBarButtonItem.title`, which widens the
/// item (`~54 pt`) and causes iOS 27.1's vertical bar engine on iPhone Duo to demote the entire toolbar back to a
/// horizontal bottom bar. Rendering the stacked symbol + count as a pure `UIImage` keeps `UIBarButtonItem.title == nil`.
/// On iOS 27.1 Duo, vertical-rail `UIKitBarItemHost` allows width expansion to `42 pt` (`40 pt` image + `2 pt` inset)
/// while clamping host height to `36 pt` (`34 pt` unscaled interior). Sizing the canvas to `40 × 34 pt` yields crisp
/// 1:1 `@3x` rendering with zero clipping/downscaling, a 2.5 pt icon-to-count gap, and full 10–10.5 pt legibility.
@MainActor enum PortraitFeedVerticalRailIconRenderer {
    static let canvasSize = CGSize(width: 40, height: 34)
    static let symbolPointSize: CGFloat = 13.5
    static let symbolBoxHeight: CGFloat = 16.0
    static let verticalSpacing: CGFloat = 2.5
    static let maximumCountFontSize: CGFloat = 10.5
    static let minimumCountFontSize: CGFloat = 10.0
    static let inactiveCountOpacity: CGFloat = 0.70
    static let increasedContrastCountOpacity: CGFloat = 0.94
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 128
        return cache
    }()

    static func image(
        symbolName: String,
        count: String,
        isActive: Bool,
        tintColor: Color,
        increasedContrast: Bool,
        countFontSize: CGFloat,
        displayScale: CGFloat
    ) -> UIImage {
        let safeScale = displayScale.isFinite && displayScale > 0 ? displayScale : 3
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let resolvedTint = UIColor(tintColor).resolvedColor(with: darkTraits)
        let iconUIColor: UIColor = isActive ? resolvedTint : .white
        let countUIColor: UIColor = isActive
            ? resolvedTint
            : UIColor.white.withAlphaComponent(increasedContrast ? increasedContrastCountOpacity : inactiveCountOpacity)
        let countWeight: UIFont.Weight = isActive ? .semibold : .medium
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        resolvedTint.getRed(&r, green: &g, blue: &b, alpha: &a)
        let clampedBaseSize = min(max(countFontSize, minimumCountFontSize), maximumCountFontSize)
        let cacheKey =
            "\(symbolName)|\(count)|\(isActive ? 1 : 0)|\(increasedContrast ? 1 : 0)|\(Int((r * 255).rounded())),\(Int((g * 255).rounded())),\(Int((b * 255).rounded()))|\(Int((clampedBaseSize * 10).rounded()))|\(Int((safeScale * 10).rounded()))"
            as NSString
        if let cached = cache.object(forKey: cacheKey) {
            return cached
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = safeScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let rendered = renderer.image { _ in
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .semibold)
            let symbolImage = UIImage(systemName: symbolName, withConfiguration: symbolConfig)?
                .withTintColor(iconUIColor, renderingMode: .alwaysOriginal)

            var activeFontSize = clampedBaseSize
            var textFont = roundedMonospacedFont(size: activeFontSize, weight: countWeight)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: textFont,
                .foregroundColor: countUIColor,
            ]
            let nsCount = count as NSString
            var textSize = nsCount.size(withAttributes: attributes)
            let maxTextWidth = canvasSize.width - 2
            if textSize.width > maxTextWidth, textSize.width > 0 {
                attributes[.kern] = -0.3
                textSize = nsCount.size(withAttributes: attributes)
            }
            if textSize.width > maxTextWidth, textSize.width > 0 {
                let ratio = maxTextWidth / textSize.width
                activeFontSize = max(minimumCountFontSize, ((activeFontSize * ratio) * 2).rounded(.down) / 2)
                textFont = roundedMonospacedFont(size: activeFontSize, weight: countWeight)
                attributes[.font] = textFont
                textSize = nsCount.size(withAttributes: attributes)
            }

            let totalHeight = symbolBoxHeight + verticalSpacing + ceil(textSize.height)
            let topY = max(0, ((canvasSize.height - totalHeight) * 0.5).rounded(.down))

            if let symbolImage, symbolImage.size.width > 0, symbolImage.size.height > 0 {
                let maxSymbolWidth = canvasSize.width - 8
                let scaleFactor = min(
                    1,
                    min(maxSymbolWidth / symbolImage.size.width, symbolBoxHeight / symbolImage.size.height))
                let drawWidth = symbolImage.size.width * scaleFactor
                let drawHeight = symbolImage.size.height * scaleFactor
                let drawRect = CGRect(
                    x: (canvasSize.width - drawWidth) * 0.5,
                    y: topY + (symbolBoxHeight - drawHeight) * 0.5,
                    width: drawWidth,
                    height: drawHeight)
                symbolImage.draw(in: drawRect)
            }

            let textOrigin = CGPoint(
                x: max(0, (canvasSize.width - textSize.width) * 0.5),
                y: min(canvasSize.height - ceil(textSize.height), topY + symbolBoxHeight + verticalSpacing))
            nsCount.draw(at: textOrigin, withAttributes: attributes)
        }.withRenderingMode(.alwaysOriginal)

        cache.setObject(rendered, forKey: cacheKey)
        return rendered
    }

    private static func roundedMonospacedFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        var descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        descriptor = descriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]]
        ])
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// Single vertical-rail toolbar button for Like / Comment / Coin / Favorite when iPhone Duo mounts the swipe-feed
/// `.bottomBar` on its right vertical rail; consecutive items are natively merged into one vertical glass capsule.
struct PortraitFeedVerticalRailActionButton: View {
    enum Kind { case like, comment, coin, favorite }
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .caption2) private var scaledCountFontSize: CGFloat = PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize
    let kind: Kind
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    let counts: PortraitFeedInteractionCounts?
    let action: () -> Void

    var body: some View {
        let interaction = interactionStore.interactionState
        let countFontSize = PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: scaledCountFontSize)
        let spec: (symbol: String, count: String?, a11yValue: String, isActive: Bool, a11yLabel: String, a11yID: String, isDisabled: Bool) = {
            switch kind {
            case .like:
                return (
                    interaction.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    counts?.likes, counts?.likeAccessibilityValue ?? "",
                    interaction.isLiked,
                    interaction.isLiked ? "取消点赞" : "点赞",
                    "ui.player.portraitFeed.like",
                    interactionStore.isMutatingLike)
            case .comment:
                return (
                    "ellipsis.bubble",
                    counts?.replies, counts?.replyAccessibilityValue ?? "",
                    false, "评论", "ui.player.portraitFeed.comments", false)
            case .coin:
                return (
                    interaction.isCoined ? BiliCoinSymbol.filled : BiliCoinSymbol.outline,
                    counts?.coins,
                    counts?.coinAccessibilityValue(userCoinCount: interaction.coinCount)
                        ?? (interaction.coinCount >= 2 ? "已投满 2 枚" : ""),
                    interaction.isCoined,
                    interaction.isCoined ? "已投币" : "投币",
                    "ui.player.portraitFeed.coin",
                    interactionStore.isMutatingCoin)
            case .favorite:
                return (
                    interaction.isFavorited ? "star.fill" : "star",
                    counts?.favorites, counts?.favoriteAccessibilityValue ?? "",
                    interaction.isFavorited,
                    interaction.isFavorited ? "已收藏" : "收藏",
                    "ui.player.portraitFeed.favorite",
                    interactionStore.isMutatingFavorite)
            }
        }()
        let button = Button {
            Haptics.light()
            action()
        } label: {
            if let count = spec.count {
                let rendered = PortraitFeedVerticalRailIconRenderer.image(
                    symbolName: spec.symbol,
                    count: count,
                    isActive: spec.isActive,
                    tintColor: appTintColor,
                    increasedContrast: colorSchemeContrast == .increased,
                    countFontSize: countFontSize,
                    displayScale: displayScale)
                Image(uiImage: rendered)
                    .renderingMode(.original)
            } else {
                let icon = Image(systemName: spec.symbol)
                    .font(.system(size: PortraitFeedSwipeBottomActionPillLayout.iconOnlySize, weight: .semibold))
                    .foregroundStyle(spec.isActive ? appTintColor : Color.white)
                if reduceMotion {
                    icon
                } else {
                    icon.contentTransition(.symbolEffect(.replace))
                }
            }
        }
        .tint(.primary)
        .disabled(spec.isDisabled)
        .opacity(spec.isDisabled ? 0.52 : 1)
        .accessibilityLabel(spec.a11yLabel)
        .accessibilityAddTraits(spec.isActive ? .isSelected : [])
        .accessibilityIdentifier(spec.a11yID)

        if !spec.a11yValue.isEmpty {
            button.accessibilityValue(Text(spec.a11yValue))
        } else {
            button
        }
    }
}

/// Option-A centered clear Liquid Glass pill placed directly beneath a 16:9 landscape video in swipe-feed mode.
struct PortraitFeedLandscapeFullscreenButton: View {
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: PortraitFeedChromePolicy.rotateSymbolName)
                    .font(.system(size: 13.5, weight: .semibold))
                Text("全屏观看")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .frame(height: PortraitFeedChromePolicy.landscapeFullscreenButtonHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Capsule())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("全屏观看")
        .accessibilityHint("旋转进入横屏全屏播放")
        .accessibilityIdentifier("ui.player.portraitFeed.rotate")
    }
}

/// Subtle centered clear glass play button shown when playback is paused in swipe-feed mode (where the bottom
/// pause button is omitted), providing both paused state feedback and an accessible tap-to-resume target.
struct PortraitFeedPausedCenterPlayButton: View {
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.96))
                .offset(x: 2)
                .frame(width: 60, height: 60)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .biliPlayerLegibleClearGlass(interactive: true, in: Circle())
        .accessibilityLabel("继续播放")
        .accessibilityIdentifier("ui.player.portraitFeed.pausedResume")
    }
}

/// Uploader and title above the portrait player's progress bar, as in the official client: avatar with a follow
/// Uploader row above the bottom progress bar: avatar menu with bottom-trailing follow badge (matching
/// `VideoDetailActionStrip.ownerMenu`), uploader name, expandable title, and optional content notice.
/// No standalone follow button is shown; the rest of the row leaves taps and swipes to the player underneath.
