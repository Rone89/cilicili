import SwiftUI
import UIKit

struct HomeFeedNativeStyleSnapshot: Equatable {
    let contentSizeCategory: UIContentSizeCategory
    let isAccessibilitySize: Bool
    let displayScale: CGFloat
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let increasedContrast: Bool
    let showsVideoCoverStats: Bool
    let showsVideoCoverDurationBadges: Bool
    let appTintColor: UIColor
    let appTintFillColor: UIColor
    let softBadgeTextColor: UIColor

    let doubleTitleFont: UIFont
    let singleTitleFont: UIFont
    let authorFont: UIFont
    let metaFont: UIFont
    let durationBadgeFont: UIFont
    let statBadgeFont: UIFont
    let doubleTitleTwoLineHeight: CGFloat
    let authorLineHeight: CGFloat
    let metaLineHeight: CGFloat

    private struct TypographyMetrics {
        let doubleTitleFont: UIFont
        let singleTitleFont: UIFont
        let authorFont: UIFont
        let metaFont: UIFont
        let durationBadgeFont: UIFont
        let statBadgeFont: UIFont
        let doubleTitleTwoLineHeight: CGFloat
        let authorLineHeight: CGFloat
        let metaLineHeight: CGFloat
    }

    @MainActor private static var typographyMetricsCache: [UIContentSizeCategory: TypographyMetrics] = [:]
    @MainActor private static var cachedSnapshots: [HomeFeedNativeStyleSnapshot] = []
    private static let maxCachedSnapshots = 8

    @MainActor private static func resolvedTypographyMetrics(
        for contentSizeCategory: UIContentSizeCategory
    ) -> TypographyMetrics {
        if let cached = typographyMetricsCache[contentSizeCategory] {
            return cached
        }
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let doubleTitle = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let singleTitle = AppTypography.Role.homeSingleTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let author = AppTypography.Role.homeCardAuthor.uiFont(contentSizeCategory: contentSizeCategory)
        let baseMeta = AppTypography.Role.homeCardMeta.uiFont(contentSizeCategory: contentSizeCategory)
        let meta = monospacedDigitFont(from: baseMeta)
        let caption2Size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits).pointSize
        let durationBadge = UIFont.monospacedDigitSystemFont(ofSize: caption2Size, weight: .semibold)
        let statBadge = UIFont.monospacedDigitSystemFont(ofSize: caption2Size, weight: .medium)
        // Measure true CJK (PingFang SC) 2-line height rather than Latin UIFont.lineHeight alone,
        // matching SwiftUI StableVideoTitleText's natural 2-line height (~41pt vs Latin 35pt at 14pt).
        let metrics = TypographyMetrics(
            doubleTitleFont: doubleTitle,
            singleTitleFont: singleTitle,
            authorFont: author,
            metaFont: meta,
            durationBadgeFont: durationBadge,
            statBadgeFont: statBadge,
            doubleTitleTwoLineHeight: measureTwoLineCJKHeight(font: doubleTitle, lineSpacing: 1.5),
            authorLineHeight: ceil(max(author.lineHeight, measureSingleLineCJKHeight(font: author))),
            metaLineHeight: ceil(max(meta.lineHeight, measureSingleLineCJKHeight(font: meta)))
        )
        typographyMetricsCache[contentSizeCategory] = metrics
        return metrics
    }

    @MainActor static func cached(
        contentSizeCategory: UIContentSizeCategory,
        displayScale: CGFloat,
        reduceMotion: Bool,
        reduceTransparency: Bool,
        increasedContrast: Bool,
        showsVideoCoverStats: Bool,
        showsVideoCoverDurationBadges: Bool,
        appTintColor: UIColor,
        appTintFillColor: UIColor,
        softBadgeTextColor: UIColor
    ) -> HomeFeedNativeStyleSnapshot {
        let clampedScale = max(displayScale, 1)
        if let hit = cachedSnapshots.first(where: {
            $0.contentSizeCategory == contentSizeCategory
                && $0.displayScale == clampedScale
                && $0.reduceMotion == reduceMotion
                && $0.reduceTransparency == reduceTransparency
                && $0.increasedContrast == increasedContrast
                && $0.showsVideoCoverStats == showsVideoCoverStats
                && $0.showsVideoCoverDurationBadges == showsVideoCoverDurationBadges
                && $0.appTintColor.isEqual(appTintColor)
                && $0.appTintFillColor.isEqual(appTintFillColor)
                && $0.softBadgeTextColor.isEqual(softBadgeTextColor)
        }) {
            return hit
        }
        let created = HomeFeedNativeStyleSnapshot(
            contentSizeCategory: contentSizeCategory,
            displayScale: clampedScale,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            increasedContrast: increasedContrast,
            showsVideoCoverStats: showsVideoCoverStats,
            showsVideoCoverDurationBadges: showsVideoCoverDurationBadges,
            appTintColor: appTintColor,
            appTintFillColor: appTintFillColor,
            softBadgeTextColor: softBadgeTextColor
        )
        if cachedSnapshots.count >= maxCachedSnapshots {
            cachedSnapshots.removeFirst()
        }
        cachedSnapshots.append(created)
        return created
    }

    @MainActor init(
        contentSizeCategory: UIContentSizeCategory,
        displayScale: CGFloat,
        reduceMotion: Bool,
        reduceTransparency: Bool,
        increasedContrast: Bool,
        showsVideoCoverStats: Bool,
        showsVideoCoverDurationBadges: Bool,
        appTintColor: UIColor,
        appTintFillColor: UIColor,
        softBadgeTextColor: UIColor
    ) {
        self.contentSizeCategory = contentSizeCategory
        self.isAccessibilitySize = contentSizeCategory.isAccessibilityCategory
        self.displayScale = max(displayScale, 1)
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        self.increasedContrast = increasedContrast
        self.showsVideoCoverStats = showsVideoCoverStats
        self.showsVideoCoverDurationBadges = showsVideoCoverDurationBadges
        self.appTintColor = appTintColor
        self.appTintFillColor = appTintFillColor
        self.softBadgeTextColor = softBadgeTextColor

        let metrics = Self.resolvedTypographyMetrics(for: contentSizeCategory)
        self.doubleTitleFont = metrics.doubleTitleFont
        self.singleTitleFont = metrics.singleTitleFont
        self.authorFont = metrics.authorFont
        self.metaFont = metrics.metaFont
        self.durationBadgeFont = metrics.durationBadgeFont
        self.statBadgeFont = metrics.statBadgeFont
        self.doubleTitleTwoLineHeight = metrics.doubleTitleTwoLineHeight
        self.authorLineHeight = metrics.authorLineHeight
        self.metaLineHeight = metrics.metaLineHeight
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.contentSizeCategory == rhs.contentSizeCategory
            && lhs.displayScale == rhs.displayScale
            && lhs.reduceMotion == rhs.reduceMotion
            && lhs.reduceTransparency == rhs.reduceTransparency
            && lhs.increasedContrast == rhs.increasedContrast
            && lhs.showsVideoCoverStats == rhs.showsVideoCoverStats
            && lhs.showsVideoCoverDurationBadges == rhs.showsVideoCoverDurationBadges
            && lhs.appTintColor.isEqual(rhs.appTintColor)
            && lhs.appTintFillColor.isEqual(rhs.appTintFillColor)
            && lhs.softBadgeTextColor.isEqual(rhs.softBadgeTextColor)
    }

    var forcesHighContrastCoverBadges: Bool { reduceTransparency || increasedContrast }

    @MainActor private static let cjkMetricsSizingLabel: UILabel = {
        let label = UILabel()
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    @MainActor private static func measureTwoLineCJKHeight(font: UIFont, lineSpacing: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        cjkMetricsSizingLabel.numberOfLines = 2
        cjkMetricsSizingLabel.attributedText = NSAttributedString(
            string: "测试\n测试",
            attributes: [.font: font, .paragraphStyle: paragraph])
        let measured = cjkMetricsSizingLabel.sizeThatFits(CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        return ceil(max(measured.height, font.lineHeight * 2 + lineSpacing))
    }

    @MainActor private static func measureSingleLineCJKHeight(font: UIFont) -> CGFloat {
        cjkMetricsSizingLabel.numberOfLines = 1
        cjkMetricsSizingLabel.attributedText = NSAttributedString(string: "测试", attributes: [.font: font])
        let measured = cjkMetricsSizingLabel.sizeThatFits(CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        return ceil(max(measured.height, font.lineHeight))
    }

    private static func monospacedDigitFont(from base: UIFont) -> UIFont {
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }
}

nonisolated struct HomeFeedNativeCoverRequest: Equatable {
    let primaryURL: URL?
    let fallbackURL: URL?
    let targetPixelSize: Int
    let displayScale: CGFloat
    let cacheKey: String

    static func make(
        display: VideoCardDisplayModel,
        profile: HomeFeedCoverPrefetchProfile
    ) -> HomeFeedNativeCoverRequest {
        let scale = profile.resolvedDisplayScale
        let targetPixelSize = profile.targetPixelSize
        if let rawSource = display.sourceCoverURL?.absoluteString,
            let source = profile.source(for: rawSource)
        {
            return HomeFeedNativeCoverRequest(
                primaryURL: source.url,
                fallbackURL: source.fallbackURL,
                targetPixelSize: targetPixelSize,
                displayScale: scale,
                cacheKey: "\(source.url.absoluteString)|\(targetPixelSize)|\(Int(scale.rounded()))"
            )
        }
        let primary = display.coverURL ?? display.sourceCoverURL
        let fallback = display.sourceCoverURL
        return HomeFeedNativeCoverRequest(
            primaryURL: primary,
            fallbackURL: fallback,
            targetPixelSize: targetPixelSize,
            displayScale: scale,
            cacheKey: "\(primary?.absoluteString ?? "")|\(targetPixelSize)|\(Int(scale.rounded()))"
        )
    }
}

// MARK: - Deterministic Layout Calculator

@MainActor enum HomeFeedNativeLayoutCalculator {
    private static let sizingLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = HomeSingleColumnTitlePolicy.defaultLineLimit
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private struct SingleTitleHeightKey: Hashable {
        let cellID: String
        let titleHash: Int
        let widthKey: Int
        let fontSizeKey: Int
        let lineLimit: Int
    }

    private static var singleTitleHeightCache: [SingleTitleHeightKey: CGFloat] = [:]
    private static let maxTitleCacheEntries = 600

    static func clearCaches() {
        singleTitleHeightCache.removeAll(keepingCapacity: false)
    }

    static func titleAttributedString(
        _ title: String,
        font: UIFont,
        textColor: UIColor = CommentPalette.bodyTextUI,
        lineSpacing: CGFloat = 1.5
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .natural
        paragraph.hyphenationFactor = 0
        paragraph.lineBreakStrategy = StableVideoTitleText.lineBreakStrategy(for: title)
        if lineSpacing > 0 { paragraph.lineSpacing = lineSpacing }
        return NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ])
    }

    static func measureSingleColumnTitleHeight(
        cellID: String,
        title: String,
        width: CGFloat,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        let clampedWidth = max(floor(width), 1)
        let lineLimit = HomeSingleColumnTitlePolicy.defaultLineLimit
        let key = SingleTitleHeightKey(
            cellID: cellID,
            titleHash: title.hashValue,
            widthKey: Int(clampedWidth),
            fontSizeKey: Int((style.singleTitleFont.pointSize * 10).rounded()),
            lineLimit: lineLimit
        )
        if let cached = singleTitleHeightCache[key] { return cached }
        sizingLabel.numberOfLines = lineLimit
        sizingLabel.attributedText = titleAttributedString(title, font: style.singleTitleFont)
        let measured = sizingLabel.sizeThatFits(CGSize(width: clampedWidth, height: .greatestFiniteMagnitude))
        let resolved = ceil(max(measured.height, style.singleTitleFont.lineHeight))
        if singleTitleHeightCache.count >= maxTitleCacheEntries {
            singleTitleHeightCache.removeAll(keepingCapacity: true)
        }
        singleTitleHeightCache[key] = resolved
        return resolved
    }

    static func doubleColumnCardHeight(
        coverWidth: CGFloat,
        aspectRatio: CGFloat,
        isBordered: Bool,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        let coverHeight = coverWidth / max(aspectRatio, 0.1)
        let authorRowHeight: CGFloat =
            style.isAccessibilitySize
            ? (style.authorLineHeight * 2 + 3 + style.metaLineHeight)
            : max(style.authorLineHeight, max(style.metaLineHeight, 14))
        let bottomInset: CGFloat = isBordered ? 10 : 0
        return ceil(coverHeight + 8 + style.doubleTitleTwoLineHeight + 5 + authorRowHeight + bottomInset)
    }

    static func singleColumnCardHeight(
        cellID: String,
        title: String,
        cardWidth: CGFloat,
        aspectRatio: CGFloat,
        isFirstCell: Bool,
        isMultiColumn: Bool,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        let coverHeight = cardWidth / max(aspectRatio, 0.1)
        let titleHeight = measureSingleColumnTitleHeight(
            cellID: cellID, title: title, width: cardWidth, style: style)
        let metaRowHeight: CGFloat =
            style.isAccessibilitySize
            ? (style.authorLineHeight * 2 + 3 + style.metaLineHeight * 2)
            : max(style.authorLineHeight, max(style.metaLineHeight, 14))
        let topPad: CGFloat = isMultiColumn ? 0 : (isFirstCell ? 0 : 9)
        let bottomPad: CGFloat = isMultiColumn ? 0 : 14
        return ceil(topPad + coverHeight + 8 + titleHeight + 5 + metaRowHeight + bottomPad)
    }

    static func borderedSingleColumnCardHeight(
        coverSize: CGSize,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        let baseHeight = max(coverSize.height + 20, 108)
        let textColumnMinHeight =
            style.doubleTitleTwoLineHeight + 8 + style.authorLineHeight + 4 + style.metaLineHeight + 20
        return ceil(max(baseHeight, textColumnMinHeight))
    }

    static func lastSeenMarkerHeight(
        metrics: HomeFeedLayoutMetrics,
        itemWidth: CGFloat,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        if metrics.mode.isDoubleColumn {
            return doubleColumnCardHeight(
                coverWidth: itemWidth,
                aspectRatio: metrics.coverAspectRatio.ratio,
                isBordered: metrics.mode == .borderedDoubleColumn,
                style: style)
        }
        let verticalPadding: CGFloat = metrics.mode == .borderedSingleColumn ? 12 : 16
        let contentHeight: CGFloat = style.isAccessibilitySize ? 64 : 44
        return contentHeight + verticalPadding
    }

    static func skeletonCardHeight(
        metrics: HomeFeedLayoutMetrics,
        itemWidth: CGFloat,
        style: HomeFeedNativeStyleSnapshot
    ) -> CGFloat {
        switch metrics.mode {
        case .doubleColumn:
            return doubleColumnCardHeight(
                coverWidth: itemWidth, aspectRatio: metrics.coverAspectRatio.ratio, isBordered: false, style: style)
        case .borderedDoubleColumn:
            return doubleColumnCardHeight(
                coverWidth: itemWidth, aspectRatio: metrics.coverAspectRatio.ratio, isBordered: true, style: style)
        case .borderedSingleColumn:
            let coverSize = metrics.borderedSingleColumnCoverSize ?? metrics.coverAspectRatio.compactRowCoverSize
            return borderedSingleColumnCardHeight(coverSize: coverSize, style: style)
        case .singleColumn:
            let coverHeight = itemWidth / max(metrics.coverAspectRatio.ratio, 0.1)
            return ceil(9 + coverHeight + 8 + 17 + 5 + 14 + 14)
        }
    }
}

// MARK: - Press Highlight & Context Menu Protocol

