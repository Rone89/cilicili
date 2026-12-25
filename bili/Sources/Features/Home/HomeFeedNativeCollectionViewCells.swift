import SwiftUI
import UIKit

// MARK: - Dynamic Alpha Multiplication Helper

private extension UIColor {
    /// Multiplies the resolved dynamic color's intrinsic alpha (e.g. `separator` ~0.29, `tertiarySystemFill` ~0.12)
    /// to match SwiftUI's `Color(.separator).opacity(factor)` instead of overwriting alpha with `withAlphaComponent`.
    func biliMultipliedAlpha(_ factor: CGFloat, traits: UITraitCollection) -> UIColor {
        let resolved = resolvedColor(with: traits)
        let clamped = min(max(factor, 0), 1)
        return resolved.withAlphaComponent(resolved.cgColor.alpha * clamped)
    }
}

// MARK: - Style Snapshot & Cover Request Alignment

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

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let doubleTitle = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let singleTitle = AppTypography.Role.homeSingleTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let author = AppTypography.Role.homeCardAuthor.uiFont(contentSizeCategory: contentSizeCategory)
        let baseMeta = AppTypography.Role.homeCardMeta.uiFont(contentSizeCategory: contentSizeCategory)
        let meta = Self.monospacedDigitFont(from: baseMeta)
        let caption2Size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits).pointSize
        let durationBadge = UIFont.monospacedDigitSystemFont(ofSize: caption2Size, weight: .semibold)
        let statBadge = UIFont.monospacedDigitSystemFont(ofSize: caption2Size, weight: .medium)

        self.doubleTitleFont = doubleTitle
        self.singleTitleFont = singleTitle
        self.authorFont = author
        self.metaFont = meta
        self.durationBadgeFont = durationBadge
        self.statBadgeFont = statBadge
        // Measure true CJK (PingFang SC) 2-line height rather than Latin UIFont.lineHeight alone,
        // matching SwiftUI StableVideoTitleText's natural 2-line height (~41pt vs Latin 35pt at 14pt).
        self.doubleTitleTwoLineHeight = Self.measureTwoLineCJKHeight(font: doubleTitle, lineSpacing: 1.5)
        self.authorLineHeight = ceil(max(author.lineHeight, Self.measureSingleLineCJKHeight(font: author)))
        self.metaLineHeight = ceil(max(meta.lineHeight, Self.measureSingleLineCJKHeight(font: meta)))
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

@MainActor protocol HomeFeedPressHighlightableCell: UICollectionViewCell {
    var contextMenuPreviewView: UIView { get }
    var previewCornerRadius: CGFloat { get }
    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool)
}

// MARK: - Shared Pure UIKit Cover View

@MainActor final class HomeFeedNativeCoverView: UIView {
    private let imageView = UIImageView()
    private let placeholderIconView = UIImageView()
    private let scrimLayer = CAGradientLayer()
    private let viewCountPill = UIView()
    private let viewCountIconView = UIImageView()
    private let viewCountLabel = UILabel()
    private let durationPill = UIView()
    private let durationLabel = UILabel()

    private var currentRequestKey: String?
    private var loadTask: Task<Void, Never>?
    private var metadataInset: CGFloat = 8
    private var showsViewCount = false
    private var showsDuration = false
    private var displayScale: CGFloat = 3
    private var viewCountPillSize: CGSize = .zero
    private var durationPillSize: CGSize = .zero
    private var forcesHighContrast = false
    private var cornerRadiusValue: CGFloat = 15
    private var masksTopCornersOnly = false

    private static let placeholderIconConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    private static let playRectSymbolImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        return UIImage(systemName: "play.rectangle", withConfiguration: config)
    }()
    private static let videoPlaceholderImage: UIImage? = {
        UIImage(systemName: "play.rectangle.fill", withConfiguration: placeholderIconConfig)
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        clipsToBounds = true
        layer.cornerCurve = .continuous

        placeholderIconView.image = Self.videoPlaceholderImage
        placeholderIconView.tintColor = .tertiaryLabel
        placeholderIconView.contentMode = .center
        addSubview(placeholderIconView)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)

        scrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrimLayer.isHidden = true
        layer.addSublayer(scrimLayer)

        viewCountPill.clipsToBounds = true
        viewCountPill.isHidden = true
        addSubview(viewCountPill)

        viewCountIconView.image = Self.playRectSymbolImage
        viewCountIconView.tintColor = .white
        viewCountIconView.contentMode = .scaleAspectFit
        viewCountPill.addSubview(viewCountIconView)

        viewCountLabel.textColor = .white
        viewCountLabel.numberOfLines = 1
        viewCountLabel.lineBreakMode = .byTruncatingTail
        viewCountPill.addSubview(viewCountLabel)

        durationPill.clipsToBounds = true
        durationPill.isHidden = true
        addSubview(durationPill)

        durationLabel.textColor = .white
        durationLabel.numberOfLines = 1
        durationLabel.lineBreakMode = .byTruncatingTail
        durationLabel.adjustsFontSizeToFitWidth = true
        durationLabel.minimumScaleFactor = 0.85
        durationPill.addSubview(durationLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: HomeFeedNativeCoverView, _) in
            view.refreshBorderColor()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func resetForReuse() {
        loadTask?.cancel()
        loadTask = nil
        currentRequestKey = nil
        imageView.image = nil
        placeholderIconView.isHidden = false
        updateOverlayVisibility()
    }

    func applyCornerStyle(radius: CGFloat, topCornersOnly: Bool, displayScale: CGFloat) {
        self.cornerRadiusValue = radius
        self.masksTopCornersOnly = topCornersOnly
        self.displayScale = max(displayScale, 1)
        layer.cornerRadius = radius
        layer.maskedCorners =
            topCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer.borderWidth = max(0.5, 1 / max(displayScale, 1))
        refreshBorderColor()
    }

    func configure(
        request: HomeFeedNativeCoverRequest,
        viewText: String,
        durationText: String,
        allowsViewCount: Bool,
        allowsDuration: Bool,
        metadataInset: CGFloat,
        style: HomeFeedNativeStyleSnapshot
    ) {
        self.metadataInset = metadataInset
        self.forcesHighContrast = style.forcesHighContrastCoverBadges

        let showView = allowsViewCount && style.showsVideoCoverStats && !viewText.isEmpty && !viewText.hasPrefix("-")
        let showDuration =
            allowsDuration && style.showsVideoCoverDurationBadges && !durationText.isEmpty && durationText != "--:--"
        self.showsViewCount = showView
        self.showsDuration = showDuration

        let backingAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
            forcesHighContrast: forcesHighContrast)
        let strokeAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
            forcesHighContrast: forcesHighContrast)
        let pillBorderWidth: CGFloat = forcesHighContrast ? 0.75 : 0.5

        if showView || showDuration {
            let scrimOpacity = VideoCoverLegibilityPolicy.resolvedBottomScrimOpacity(
                baseOpacity: showView ? 0.64 : 0.58, forcesHighContrast: forcesHighContrast)
            scrimLayer.colors = [
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(scrimOpacity * 0.45).cgColor,
                UIColor.black.withAlphaComponent(scrimOpacity).cgColor,
            ]
            scrimLayer.locations = [0.0, 0.55, 1.0]
        }

        if showView {
            viewCountPill.backgroundColor = UIColor.black.withAlphaComponent(backingAlpha)
            viewCountPill.layer.borderColor = UIColor.white.withAlphaComponent(strokeAlpha).cgColor
            viewCountPill.layer.borderWidth = pillBorderWidth
            if viewCountLabel.font != style.statBadgeFont { viewCountLabel.font = style.statBadgeFont }
            if viewCountLabel.text != viewText { viewCountLabel.text = viewText }
            let textSize = viewCountLabel.sizeThatFits(CGSize(width: 120, height: 24))
            let iconW: CGFloat = 12
            let h = ceil(max(textSize.height, 12) + 5)
            let w = ceil(6 + iconW + 3 + textSize.width + 6)
            viewCountPillSize = CGSize(width: w, height: h)
        } else {
            viewCountPillSize = .zero
        }

        if showDuration {
            durationPill.backgroundColor = UIColor.black.withAlphaComponent(backingAlpha)
            durationPill.layer.borderColor = UIColor.white.withAlphaComponent(strokeAlpha).cgColor
            durationPill.layer.borderWidth = pillBorderWidth
            if durationLabel.font != style.durationBadgeFont { durationLabel.font = style.durationBadgeFont }
            if durationLabel.text != durationText { durationLabel.text = durationText }
            let maxW = VideoCoverLegibilityPolicy.resolvedDurationMaxWidth(
                baseMaxWidth: 96, isAccessibilitySize: style.isAccessibilitySize) ?? 140
            let textSize = durationLabel.sizeThatFits(CGSize(width: maxW - 12, height: 24))
            let h = ceil(max(textSize.height, 12) + 5)
            let w = min(ceil(textSize.width + 12), maxW)
            durationPillSize = CGSize(width: w, height: h)
        } else {
            durationPillSize = .zero
        }

        if currentRequestKey != request.cacheKey {
            loadTask?.cancel()
            loadTask = nil
            currentRequestKey = request.cacheKey
            loadCoverImage(request: request)
        }

        updateOverlayVisibility()
        setNeedsLayout()
    }

    private func updateOverlayVisibility() {
        let hasImage = imageView.image != nil
        scrimLayer.isHidden = !hasImage || (!showsViewCount && !showsDuration)
        viewCountPill.isHidden = !hasImage || !showsViewCount
        durationPill.isHidden = !hasImage || !showsDuration
    }

    private func loadCoverImage(request: HomeFeedNativeCoverRequest) {
        let memoryStore = RemoteImageDecodedMemoryStore.shared
        let syncCached =
            request.primaryURL.flatMap {
                memoryStore.image(for: $0, scale: request.displayScale, targetPixelSize: request.targetPixelSize)
            }
            ?? request.fallbackURL.flatMap {
                memoryStore.image(for: $0, scale: request.displayScale, targetPixelSize: request.targetPixelSize)
            }
        if let syncCached {
            imageView.image = syncCached
            placeholderIconView.isHidden = true
            updateOverlayVisibility()
            return
        }
        imageView.image = nil
        placeholderIconView.isHidden = false
        updateOverlayVisibility()
        guard let url = request.primaryURL ?? request.fallbackURL else { return }
        let expectedKey = request.cacheKey
        let fallbackURL = request.fallbackURL
        let scale = request.displayScale
        let targetPixelSize = request.targetPixelSize
        loadTask = Task { [weak self] in
            let loaded = await RemoteImageCache.shared.load(
                url: url, scale: scale, targetPixelSize: targetPixelSize, priority: .visible)
            let resolved: UIImage?
            if let loaded {
                resolved = loaded
            } else if let fallbackURL, fallbackURL != url, !Task.isCancelled {
                resolved = await RemoteImageCache.shared.load(
                    url: fallbackURL, scale: scale, targetPixelSize: targetPixelSize, priority: .visible)
            } else {
                resolved = nil
            }
            guard let self, !Task.isCancelled, self.currentRequestKey == expectedKey else { return }
            if let resolved {
                self.imageView.image = resolved
                self.placeholderIconView.isHidden = true
                self.updateOverlayVisibility()
            }
        }
    }

    private func refreshBorderColor() {
        layer.borderColor = UIColor.separator.biliMultipliedAlpha(0.72, traits: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        imageView.frame = b
        placeholderIconView.frame = CGRect(x: (b.width - 28) * 0.5, y: (b.height - 28) * 0.5, width: 28, height: 28)

        if !scrimLayer.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let scrimHeight = b.height * 0.40
            scrimLayer.frame = CGRect(x: 0, y: b.height - scrimHeight, width: b.width, height: scrimHeight)
            CATransaction.commit()
        }

        let bottomPad = max(metadataInset - 2, 0)
        if showsDuration {
            let w = min(durationPillSize.width, max(b.width - metadataInset * 2, 1))
            let h = durationPillSize.height
            durationPill.frame = CGRect(
                x: b.width - metadataInset - w, y: b.height - bottomPad - h, width: w, height: h)
            durationPill.layer.cornerRadius = h * 0.5
            durationLabel.frame = CGRect(x: 6, y: 0, width: max(w - 12, 1), height: h)
        }
        if showsViewCount {
            let maxAvail =
                showsDuration
                ? max(durationPill.frame.minX - 5 - metadataInset, 1)
                : max(b.width - metadataInset * 2, 1)
            let w = min(viewCountPillSize.width, maxAvail)
            let h = viewCountPillSize.height
            viewCountPill.frame = CGRect(x: metadataInset, y: b.height - bottomPad - h, width: w, height: h)
            viewCountPill.layer.cornerRadius = h * 0.5
            viewCountIconView.frame = CGRect(x: 6, y: (h - 11) * 0.5, width: 12, height: 11)
            viewCountLabel.frame = CGRect(x: 21, y: 0, width: max(w - 27, 1), height: h)
        }
    }
}

// MARK: - Shared UP Badge Image Cache

@MainActor private enum HomeFeedUPBadgeAsset {
    static let image: UIImage? = UIImage(named: "BilibiliUPBadge")?.withRenderingMode(.alwaysTemplate)
}

// MARK: - Double Column / Bordered Double Column Video Card Cell

@MainActor final class HomeFeedDoubleColumnNativeCell: UICollectionViewCell, HomeFeedPressHighlightableCell {
    static let reuseIdentifier = "HomeFeedDoubleColumnNativeCell"

    private let cardContainer = UIView()
    private let coverView = HomeFeedNativeCoverView()
    private let titleLabel = UILabel()
    private let upBadgeView = UIImageView()
    private let authorLabel = UILabel()
    private let publishTimeLabel = UILabel()

    private var isBordered = false
    private var coverAspectRatio: CGFloat = 16.0 / 9.0
    private var styleSnapshot: HomeFeedNativeStyleSnapshot?
    private var lastConfigureSignature: ConfigureSignature?

    private struct ConfigureSignature: Equatable {
        let cellID: String
        let title: String
        let authorName: String
        let publishTimeText: String
        let viewText: String
        let durationText: String
        let coverRequestKey: String
        let isBordered: Bool
        let coverAspectRatio: CGFloat
        let style: HomeFeedNativeStyleSnapshot
    }

    var contextMenuPreviewView: UIView { cardContainer }
    var previewCornerRadius: CGFloat { isBordered ? 16 : 15 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.clipsToBounds = true
        cardContainer.layer.cornerCurve = .continuous
        contentView.addSubview(cardContainer)

        cardContainer.addSubview(coverView)

        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = CommentPalette.bodyTextUI
        cardContainer.addSubview(titleLabel)

        upBadgeView.image = HomeFeedUPBadgeAsset.image
        upBadgeView.tintColor = CommentPalette.secondaryMetaUI
        upBadgeView.contentMode = .scaleAspectFit
        cardContainer.addSubview(upBadgeView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(authorLabel)

        publishTimeLabel.textColor = CommentPalette.secondaryMetaUI
        publishTimeLabel.lineBreakMode = .byTruncatingTail
        publishTimeLabel.textAlignment = .right
        publishTimeLabel.adjustsFontSizeToFitWidth = true
        publishTimeLabel.minimumScaleFactor = 0.85
        publishTimeLabel.numberOfLines = 1
        cardContainer.addSubview(publishTimeLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: HomeFeedDoubleColumnNativeCell, _) in
            cell.refreshCardSurfaceColors()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
        coverView.resetForReuse()
        cardContainer.transform = .identity
        cardContainer.alpha = 1
        accessibilityCustomActions = nil
    }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        let apply = {
            self.cardContainer.alpha = isPressed ? 0.94 : 1.0
            self.cardContainer.transform =
                (!reduceMotion && isPressed) ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        }
        if reduceMotion {
            apply()
        } else {
            UIView.animate(
                withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply)
        }
    }

    func configure(
        cell: HomeVideoCellModel,
        metrics: HomeFeedLayoutMetrics,
        coverProfile: HomeFeedCoverPrefetchProfile,
        style: HomeFeedNativeStyleSnapshot,
        accessibilityActions: [UIAccessibilityCustomAction]
    ) {
        let bordered = metrics.mode == .borderedDoubleColumn
        let display = cell.display
        let request = HomeFeedNativeCoverRequest.make(display: display, profile: coverProfile)
        let signature = ConfigureSignature(
            cellID: cell.id,
            title: display.title,
            authorName: display.authorName,
            publishTimeText: display.publishTimeText,
            viewText: display.viewText,
            durationText: display.durationText,
            coverRequestKey: request.cacheKey,
            isBordered: bordered,
            coverAspectRatio: metrics.coverAspectRatio.ratio,
            style: style
        )
        accessibilityLabel = display.accessibilitySummary
        accessibilityCustomActions = accessibilityActions.isEmpty ? nil : accessibilityActions
        guard signature != lastConfigureSignature else { return }
        lastConfigureSignature = signature

        self.isBordered = bordered
        self.coverAspectRatio = metrics.coverAspectRatio.ratio
        self.styleSnapshot = style

        if bordered {
            cardContainer.backgroundColor = .secondarySystemGroupedBackground
            cardContainer.layer.cornerRadius = 16
            cardContainer.layer.borderWidth = 0.5
        } else {
            cardContainer.backgroundColor = .clear
            cardContainer.layer.cornerRadius = 0
            cardContainer.layer.borderWidth = 0
        }
        refreshCardSurfaceColors()

        coverView.applyCornerStyle(
            radius: bordered ? 16 : 15, topCornersOnly: bordered, displayScale: style.displayScale)
        coverView.configure(
            request: request,
            viewText: display.viewText,
            durationText: display.durationText,
            allowsViewCount: true,
            allowsDuration: true,
            metadataInset: 8,
            style: style)

        titleLabel.attributedText = HomeFeedNativeLayoutCalculator.titleAttributedString(
            display.title, font: style.doubleTitleFont)

        authorLabel.font = style.authorFont
        authorLabel.numberOfLines = style.isAccessibilitySize ? 2 : 1
        authorLabel.text = display.authorName

        publishTimeLabel.font = style.metaFont
        publishTimeLabel.text = display.publishTimeText
        publishTimeLabel.textAlignment = style.isAccessibilitySize ? .left : .right

        setNeedsLayout()
    }

    private func refreshCardSurfaceColors() {
        guard isBordered else {
            cardContainer.layer.borderColor = nil
            return
        }
        let alpha: CGFloat = (styleSnapshot?.increasedContrast == true) ? 0.42 : 0.16
        cardContainer.layer.borderColor =
            UIColor.separator.biliMultipliedAlpha(alpha, traits: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        cardContainer.frame = b
        guard let style = styleSnapshot, b.width > 1 else { return }

        let coverHeight = b.width / max(coverAspectRatio, 0.1)
        coverView.frame = CGRect(x: 0, y: 0, width: b.width, height: coverHeight)

        let textInsetX: CGFloat = isBordered ? 10 : 2
        let textWidth = max(b.width - textInsetX * 2, 1)
        let titleY = coverHeight + 8
        let titleSize = titleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let renderedTitleHeight = min(ceil(titleSize.height), style.doubleTitleTwoLineHeight)
        titleLabel.frame = CGRect(x: textInsetX, y: titleY, width: textWidth, height: renderedTitleHeight)

        let metaY = titleY + style.doubleTitleTwoLineHeight + 5
        let badgeSize: CGFloat = 14
        if style.isAccessibilitySize {
            let authorSize = authorLabel.sizeThatFits(
                CGSize(width: max(textWidth - badgeSize - 5, 1), height: style.authorLineHeight * 2))
            let authorH = ceil(authorSize.height)
            upBadgeView.frame = CGRect(
                x: textInsetX, y: metaY + (style.authorLineHeight - badgeSize) * 0.5,
                width: badgeSize, height: badgeSize)
            authorLabel.frame = CGRect(
                x: textInsetX + badgeSize + 5, y: metaY,
                width: max(textWidth - badgeSize - 5, 1), height: authorH)
            publishTimeLabel.frame = CGRect(
                x: textInsetX, y: metaY + authorH + 3, width: textWidth, height: style.metaLineHeight)
        } else {
            let rowHeight = max(style.authorLineHeight, max(style.metaLineHeight, badgeSize))
            let timeSize = publishTimeLabel.sizeThatFits(CGSize(width: textWidth * 0.5, height: rowHeight))
            let timeW = min(ceil(timeSize.width), textWidth * 0.45)
            publishTimeLabel.frame = CGRect(
                x: textInsetX + textWidth - timeW,
                y: metaY + (rowHeight - style.metaLineHeight) * 0.5,
                width: timeW,
                height: style.metaLineHeight)
            upBadgeView.frame = CGRect(
                x: textInsetX, y: metaY + (rowHeight - badgeSize) * 0.5, width: badgeSize, height: badgeSize)
            let authorX = textInsetX + badgeSize + 5
            let authorW = max(publishTimeLabel.frame.minX - 6 - authorX, 1)
            authorLabel.frame = CGRect(
                x: authorX,
                y: metaY + (rowHeight - style.authorLineHeight) * 0.5,
                width: authorW,
                height: style.authorLineHeight)
        }
    }
}

// MARK: - Single Column Video Card Cell (YouTube Style)

@MainActor final class HomeFeedSingleColumnNativeCell: UICollectionViewCell, HomeFeedPressHighlightableCell {
    static let reuseIdentifier = "HomeFeedSingleColumnNativeCell"

    private let cardContainer = UIView()
    private let coverView = HomeFeedNativeCoverView()
    private let titleLabel = UILabel()
    private let upBadgeView = UIImageView()
    private let authorLabel = UILabel()
    private let trailingMetaLabel = UILabel()

    private var coverAspectRatio: CGFloat = 16.0 / 9.0
    private var topPadding: CGFloat = 0
    private var bottomPadding: CGFloat = 14
    private var precomputedTitleHeight: CGFloat = 22
    private var styleSnapshot: HomeFeedNativeStyleSnapshot?
    private var lastConfigureSignature: ConfigureSignature?

    private struct ConfigureSignature: Equatable {
        let cellID: String
        let title: String
        let leadingMeta: String
        let trailingMeta: String
        let viewText: String
        let durationText: String
        let coverRequestKey: String
        let coverAspectRatio: CGFloat
        let isFirstCell: Bool
        let isMultiColumn: Bool
        let style: HomeFeedNativeStyleSnapshot
    }

    var contextMenuPreviewView: UIView { cardContainer }
    var previewCornerRadius: CGFloat { 16 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = .clear
        contentView.addSubview(cardContainer)
        cardContainer.addSubview(coverView)

        titleLabel.numberOfLines = HomeSingleColumnTitlePolicy.defaultLineLimit
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = CommentPalette.bodyTextUI
        cardContainer.addSubview(titleLabel)

        upBadgeView.image = HomeFeedUPBadgeAsset.image
        upBadgeView.tintColor = CommentPalette.secondaryMetaUI
        upBadgeView.contentMode = .scaleAspectFit
        cardContainer.addSubview(upBadgeView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(authorLabel)

        trailingMetaLabel.textColor = CommentPalette.secondaryMetaUI
        trailingMetaLabel.lineBreakMode = .byTruncatingTail
        trailingMetaLabel.textAlignment = .right
        cardContainer.addSubview(trailingMetaLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
        coverView.resetForReuse()
        cardContainer.transform = .identity
        cardContainer.alpha = 1
        accessibilityCustomActions = nil
    }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        let apply = {
            self.cardContainer.alpha = isPressed ? 0.94 : 1.0
            self.cardContainer.transform =
                (!reduceMotion && isPressed) ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        }
        if reduceMotion {
            apply()
        } else {
            UIView.animate(
                withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply)
        }
    }

    func configure(
        cell: HomeVideoCellModel,
        isFirstCell: Bool,
        isMultiColumn: Bool,
        cardWidth: CGFloat,
        metrics: HomeFeedLayoutMetrics,
        coverProfile: HomeFeedCoverPrefetchProfile,
        style: HomeFeedNativeStyleSnapshot,
        accessibilityActions: [UIAccessibilityCustomAction]
    ) {
        let display = cell.display
        let leadingMeta = [display.authorName, display.recommendReasonText].filter { !$0.isEmpty }.joined(separator: " · ")
        let trailingMeta = [
            display.viewText.isEmpty ? "" : "\(display.viewText)次观看",
            display.publishTimeText,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let request = HomeFeedNativeCoverRequest.make(display: display, profile: coverProfile)
        let signature = ConfigureSignature(
            cellID: cell.id,
            title: display.title,
            leadingMeta: leadingMeta,
            trailingMeta: trailingMeta,
            viewText: display.viewText,
            durationText: display.durationText,
            coverRequestKey: request.cacheKey,
            coverAspectRatio: metrics.coverAspectRatio.ratio,
            isFirstCell: isFirstCell,
            isMultiColumn: isMultiColumn,
            style: style
        )
        accessibilityLabel = display.accessibilitySummary
        accessibilityCustomActions = accessibilityActions.isEmpty ? nil : accessibilityActions
        guard signature != lastConfigureSignature else { return }
        lastConfigureSignature = signature

        self.coverAspectRatio = metrics.coverAspectRatio.ratio
        self.topPadding = isMultiColumn ? 0 : (isFirstCell ? 0 : 9)
        self.bottomPadding = isMultiColumn ? 0 : 14
        self.styleSnapshot = style
        self.precomputedTitleHeight = HomeFeedNativeLayoutCalculator.measureSingleColumnTitleHeight(
            cellID: cell.id, title: display.title, width: cardWidth, style: style)

        coverView.applyCornerStyle(radius: 16, topCornersOnly: false, displayScale: style.displayScale)
        coverView.configure(
            request: request,
            viewText: display.viewText,
            durationText: display.durationText,
            allowsViewCount: true,
            allowsDuration: true,
            metadataInset: 10,
            style: style)

        titleLabel.attributedText = HomeFeedNativeLayoutCalculator.titleAttributedString(
            display.title, font: style.singleTitleFont)

        authorLabel.font = style.authorFont
        authorLabel.numberOfLines = style.isAccessibilitySize ? 2 : 1
        authorLabel.text = leadingMeta

        trailingMetaLabel.font = style.metaFont
        trailingMetaLabel.numberOfLines = style.isAccessibilitySize ? 2 : 1
        trailingMetaLabel.textAlignment = style.isAccessibilitySize ? .left : .right
        trailingMetaLabel.text = trailingMeta
        trailingMetaLabel.isHidden = trailingMeta.isEmpty

        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        cardContainer.frame = CGRect(
            x: 0, y: topPadding, width: b.width, height: max(b.height - topPadding - bottomPadding, 1))
        guard let style = styleSnapshot, b.width > 1 else { return }

        let coverHeight = b.width / max(coverAspectRatio, 0.1)
        coverView.frame = CGRect(x: 0, y: 0, width: b.width, height: coverHeight)

        let titleY = coverHeight + 8
        titleLabel.frame = CGRect(x: 0, y: titleY, width: b.width, height: precomputedTitleHeight)

        let metaY = titleY + precomputedTitleHeight + 5
        let badgeSize: CGFloat = 13
        if style.isAccessibilitySize {
            let authorSize = authorLabel.sizeThatFits(
                CGSize(width: max(b.width - badgeSize - 4, 1), height: style.authorLineHeight * 2))
            let authorH = ceil(authorSize.height)
            upBadgeView.frame = CGRect(
                x: 0, y: metaY + (style.authorLineHeight - badgeSize) * 0.5, width: badgeSize, height: badgeSize)
            authorLabel.frame = CGRect(
                x: badgeSize + 4, y: metaY, width: max(b.width - badgeSize - 4, 1), height: authorH)
            if !trailingMetaLabel.isHidden {
                let trailingSize = trailingMetaLabel.sizeThatFits(
                    CGSize(width: b.width, height: style.metaLineHeight * 2))
                trailingMetaLabel.frame = CGRect(
                    x: 0, y: metaY + authorH + 3, width: b.width, height: ceil(trailingSize.height))
            }
        } else {
            let rowHeight = max(style.authorLineHeight, max(style.metaLineHeight, badgeSize))
            var trailingWidth: CGFloat = 0
            if !trailingMetaLabel.isHidden {
                let size = trailingMetaLabel.sizeThatFits(CGSize(width: b.width * 0.6, height: rowHeight))
                trailingWidth = min(ceil(size.width), b.width * 0.55)
                trailingMetaLabel.frame = CGRect(
                    x: b.width - trailingWidth,
                    y: metaY + (rowHeight - style.metaLineHeight) * 0.5,
                    width: trailingWidth,
                    height: style.metaLineHeight)
            }
            upBadgeView.frame = CGRect(
                x: 0, y: metaY + (rowHeight - badgeSize) * 0.5, width: badgeSize, height: badgeSize)
            let authorX = badgeSize + 4
            let trailingReserve = trailingWidth > 0 ? (trailingWidth + 8) : 0
            authorLabel.frame = CGRect(
                x: authorX,
                y: metaY + (rowHeight - style.authorLineHeight) * 0.5,
                width: max(b.width - trailingReserve - authorX, 1),
                height: style.authorLineHeight)
        }
    }
}

// MARK: - Bordered Single Column Compact Video Card Cell

@MainActor final class HomeFeedBorderedSingleColumnNativeCell: UICollectionViewCell, HomeFeedPressHighlightableCell {
    static let reuseIdentifier = "HomeFeedBorderedSingleColumnNativeCell"

    private let cardContainer = UIView()
    private let coverView = HomeFeedNativeCoverView()
    private let titleLabel = UILabel()
    private let upBadgeView = UIImageView()
    private let authorLabel = UILabel()
    private let viewIconView = UIImageView()
    private let viewCountLabel = UILabel()
    private let publishTimeLabel = UILabel()

    private var coverSize: CGSize = VideoCoverAspectRatio.defaultValue.compactRowCoverSize
    private var styleSnapshot: HomeFeedNativeStyleSnapshot?
    private var lastConfigureSignature: ConfigureSignature?

    private static let playRectIcon: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        return UIImage(systemName: "play.rectangle", withConfiguration: config)
    }()

    private struct ConfigureSignature: Equatable {
        let cellID: String
        let title: String
        let authorName: String
        let viewText: String
        let publishTimeText: String
        let durationText: String
        let coverRequestKey: String
        let coverSize: CGSize
        let style: HomeFeedNativeStyleSnapshot
    }

    var contextMenuPreviewView: UIView { cardContainer }
    var previewCornerRadius: CGFloat { 20 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = .secondarySystemGroupedBackground
        cardContainer.layer.cornerRadius = 20
        cardContainer.layer.cornerCurve = .continuous
        cardContainer.layer.borderWidth = 0.5
        cardContainer.clipsToBounds = true
        contentView.addSubview(cardContainer)

        cardContainer.addSubview(coverView)

        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = CommentPalette.bodyTextUI
        cardContainer.addSubview(titleLabel)

        upBadgeView.image = HomeFeedUPBadgeAsset.image
        upBadgeView.tintColor = CommentPalette.secondaryMetaUI
        upBadgeView.contentMode = .scaleAspectFit
        cardContainer.addSubview(upBadgeView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(authorLabel)

        viewIconView.image = Self.playRectIcon
        viewIconView.tintColor = CommentPalette.secondaryMetaUI
        viewIconView.contentMode = .scaleAspectFit
        cardContainer.addSubview(viewIconView)

        viewCountLabel.textColor = CommentPalette.secondaryMetaUI
        viewCountLabel.numberOfLines = 1
        viewCountLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(viewCountLabel)

        publishTimeLabel.textColor = CommentPalette.secondaryMetaUI
        publishTimeLabel.numberOfLines = 1
        publishTimeLabel.textAlignment = .right
        publishTimeLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(publishTimeLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: HomeFeedBorderedSingleColumnNativeCell, _) in
            cell.refreshBorderColor()
        }
        refreshBorderColor()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
        coverView.resetForReuse()
        cardContainer.transform = .identity
        cardContainer.alpha = 1
        accessibilityCustomActions = nil
    }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        let apply = {
            self.cardContainer.alpha = isPressed ? 0.94 : 1.0
            self.cardContainer.transform =
                (!reduceMotion && isPressed) ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        }
        if reduceMotion {
            apply()
        } else {
            UIView.animate(
                withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply)
        }
    }

    func configure(
        cell: HomeVideoCellModel,
        metrics: HomeFeedLayoutMetrics,
        coverProfile: HomeFeedCoverPrefetchProfile,
        style: HomeFeedNativeStyleSnapshot,
        accessibilityActions: [UIAccessibilityCustomAction]
    ) {
        let display = cell.display
        let resolvedCoverSize = metrics.borderedSingleColumnCoverSize ?? metrics.coverAspectRatio.compactRowCoverSize
        let request = HomeFeedNativeCoverRequest.make(display: display, profile: coverProfile)
        let signature = ConfigureSignature(
            cellID: cell.id,
            title: display.title,
            authorName: display.authorName,
            viewText: display.viewText,
            publishTimeText: display.publishTimeText,
            durationText: display.durationText,
            coverRequestKey: request.cacheKey,
            coverSize: resolvedCoverSize,
            style: style
        )
        accessibilityLabel = display.accessibilitySummary
        accessibilityCustomActions = accessibilityActions.isEmpty ? nil : accessibilityActions
        guard signature != lastConfigureSignature else { return }
        lastConfigureSignature = signature

        self.coverSize = resolvedCoverSize
        self.styleSnapshot = style

        coverView.applyCornerStyle(radius: 10, topCornersOnly: false, displayScale: style.displayScale)
        coverView.configure(
            request: request,
            viewText: "",
            durationText: display.durationText,
            allowsViewCount: false,
            allowsDuration: true,
            metadataInset: 6,
            style: style)

        titleLabel.attributedText = HomeFeedNativeLayoutCalculator.titleAttributedString(
            display.title, font: style.doubleTitleFont)

        let hasAuthor = !display.authorName.isEmpty
        upBadgeView.isHidden = !hasAuthor
        authorLabel.isHidden = !hasAuthor
        authorLabel.font = style.authorFont
        authorLabel.text = display.authorName

        let hasView = !display.viewText.isEmpty
        viewIconView.isHidden = !hasView
        viewCountLabel.isHidden = !hasView
        viewCountLabel.font = style.metaFont
        viewCountLabel.text = display.viewText

        publishTimeLabel.isHidden = display.publishTimeText.isEmpty
        publishTimeLabel.font = style.metaFont
        publishTimeLabel.text = display.publishTimeText

        setNeedsLayout()
    }

    private func refreshBorderColor() {
        cardContainer.layer.borderColor =
            UIColor.separator.biliMultipliedAlpha(0.16, traits: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        cardContainer.frame = b
        guard let style = styleSnapshot, b.width > 1 else { return }

        let pad: CGFloat = 10
        coverView.frame = CGRect(x: pad, y: pad, width: coverSize.width, height: coverSize.height)

        let textX = pad + coverSize.width + 12
        let textWidth = max(b.width - textX - pad, 1)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let renderedTitleH = min(ceil(titleSize.height), style.doubleTitleTwoLineHeight)
        titleLabel.frame = CGRect(x: textX, y: pad, width: textWidth, height: renderedTitleH)

        let columnBottom = max(b.height - pad, pad + coverSize.height)
        let statsRowH = max(style.metaLineHeight, 13)
        let statsY = columnBottom - statsRowH
        let authorRowH = max(style.authorLineHeight, 13)
        let authorY = statsY - 4 - authorRowH

        if !authorLabel.isHidden {
            let badgeSize: CGFloat = 13
            upBadgeView.frame = CGRect(
                x: textX, y: authorY + (authorRowH - badgeSize) * 0.5, width: badgeSize, height: badgeSize)
            authorLabel.frame = CGRect(
                x: textX + badgeSize + 4,
                y: authorY + (authorRowH - style.authorLineHeight) * 0.5,
                width: max(textWidth - badgeSize - 4, 1),
                height: style.authorLineHeight)
        }

        var timeWidth: CGFloat = 0
        if !publishTimeLabel.isHidden {
            let size = publishTimeLabel.sizeThatFits(CGSize(width: textWidth * 0.55, height: statsRowH))
            timeWidth = min(ceil(size.width), textWidth * 0.5)
            publishTimeLabel.frame = CGRect(
                x: textX + textWidth - timeWidth,
                y: statsY + (statsRowH - style.metaLineHeight) * 0.5,
                width: timeWidth,
                height: style.metaLineHeight)
        }

        if !viewCountLabel.isHidden {
            let iconW: CGFloat = 13
            viewIconView.frame = CGRect(
                x: textX, y: statsY + (statsRowH - 12) * 0.5, width: iconW, height: 12)
            let countX = textX + iconW + 4
            let reserve = timeWidth > 0 ? (timeWidth + 6) : 0
            viewCountLabel.frame = CGRect(
                x: countX,
                y: statsY + (statsRowH - style.metaLineHeight) * 0.5,
                width: max(textX + textWidth - reserve - countX, 1),
                height: style.metaLineHeight)
        }
    }
}

// MARK: - Last Seen Marker Native Cell

@MainActor final class HomeFeedLastSeenMarkerNativeCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeFeedLastSeenMarkerNativeCell"

    private let cardContainer = UIView()

    // Double-column mode views
    private let coverContainer = UIView()
    private let coverGradientLayer = CAGradientLayer()
    private let iconCircle = UIView()
    private let iconImageView = UIImageView()
    private let cardTitleLabel = UILabel()
    private let cardSubtitleIconView = UIImageView()
    private let cardSubtitleLabel = UILabel()

    // Single-column pill mode views
    private let leadingDivider = UIView()
    private let trailingDivider = UIView()
    private let pillContainer = UIView()
    private let pillTextLabel = UILabel()
    private let pillSubLabel = UILabel()

    private var mode: HomeFeedLayout = .doubleColumn
    private var coverAspectRatio: CGFloat = 16.0 / 9.0
    private var styleSnapshot: HomeFeedNativeStyleSnapshot?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.clipsToBounds = true
        cardContainer.layer.cornerCurve = .continuous
        contentView.addSubview(cardContainer)

        // Double-column artwork
        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.backgroundColor = .secondarySystemGroupedBackground
        coverGradientLayer.startPoint = CGPoint(x: 0, y: 0)
        coverGradientLayer.endPoint = CGPoint(x: 1, y: 1)
        coverContainer.layer.addSublayer(coverGradientLayer)
        cardContainer.addSubview(coverContainer)

        iconCircle.layer.cornerRadius = 22
        iconCircle.clipsToBounds = true
        coverContainer.addSubview(iconCircle)

        iconImageView.image = UIImage(
            systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        iconImageView.contentMode = .center
        iconCircle.addSubview(iconImageView)

        cardTitleLabel.numberOfLines = 2
        cardTitleLabel.textColor = CommentPalette.bodyTextUI
        cardContainer.addSubview(cardTitleLabel)

        cardSubtitleIconView.image = UIImage(
            systemName: "arrow.clockwise.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        cardSubtitleIconView.contentMode = .scaleAspectFit
        cardContainer.addSubview(cardSubtitleIconView)

        cardSubtitleLabel.numberOfLines = 1
        cardSubtitleLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(cardSubtitleLabel)

        // Single-column pill views
        leadingDivider.backgroundColor = .separator
        trailingDivider.backgroundColor = .separator
        cardContainer.addSubview(leadingDivider)
        cardContainer.addSubview(trailingDivider)

        pillContainer.clipsToBounds = true
        cardContainer.addSubview(pillContainer)

        pillTextLabel.numberOfLines = 1
        pillTextLabel.textAlignment = .center
        pillContainer.addSubview(pillTextLabel)

        pillSubLabel.numberOfLines = 1
        pillSubLabel.textAlignment = .center
        pillContainer.addSubview(pillSubLabel)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "上次看到这里，轻点获取新推荐"

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: HomeFeedLastSeenMarkerNativeCell, _) in
            cell.refreshColors()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        let apply = {
            self.cardContainer.alpha = isPressed ? 0.88 : 1.0
            self.cardContainer.transform =
                (!reduceMotion && isPressed) ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
        }
        if reduceMotion {
            apply()
        } else {
            UIView.animate(
                withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply)
        }
    }

    func configure(metrics: HomeFeedLayoutMetrics, style: HomeFeedNativeStyleSnapshot) {
        self.mode = metrics.mode
        self.coverAspectRatio = metrics.coverAspectRatio.ratio
        self.styleSnapshot = style

        let isDouble = metrics.mode.isDoubleColumn
        coverContainer.isHidden = !isDouble
        cardTitleLabel.isHidden = !isDouble
        cardSubtitleIconView.isHidden = !isDouble
        cardSubtitleLabel.isHidden = !isDouble

        leadingDivider.isHidden = isDouble || style.isAccessibilitySize
        trailingDivider.isHidden = isDouble || style.isAccessibilitySize
        pillContainer.isHidden = isDouble

        if isDouble {
            let isBordered = metrics.mode == .borderedDoubleColumn
            cardContainer.backgroundColor = isBordered ? .secondarySystemGroupedBackground : .clear
            cardContainer.layer.cornerRadius = isBordered ? 16 : 0
            cardContainer.layer.borderWidth = isBordered ? 0.5 : 0

            coverContainer.layer.cornerRadius = isBordered ? 16 : 15
            coverContainer.layer.maskedCorners =
                isBordered
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            coverContainer.layer.borderWidth = max(0.5, 1 / style.displayScale)

            cardTitleLabel.attributedText = HomeFeedNativeLayoutCalculator.titleAttributedString(
                HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle, font: style.doubleTitleFont)
            cardSubtitleLabel.font = style.authorFont
            cardSubtitleLabel.text = HomeFeedMarkerAndPaginationPolicy.doubleColumnCardSubtitle
        } else {
            cardContainer.backgroundColor = .clear
            cardContainer.layer.cornerRadius = 0
            cardContainer.layer.borderWidth = 0
            pillContainer.backgroundColor =
                metrics.mode == .singleColumn ? .secondarySystemBackground : .secondarySystemGroupedBackground
            pillContainer.layer.borderWidth = style.increasedContrast ? 1 : 0.5

            let metaFont = UIFont.systemFont(ofSize: style.metaFont.pointSize, weight: .medium)
            if style.isAccessibilitySize {
                pillTextLabel.font = metaFont
                pillTextLabel.textColor = CommentPalette.secondaryMetaUI
                pillTextLabel.text = HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle
                pillSubLabel.isHidden = false
                pillSubLabel.attributedText = makeRefreshAttributedLabel(
                    text: HomeFeedMarkerAndPaginationPolicy.doubleColumnCardSubtitle,
                    font: metaFont,
                    color: style.softBadgeTextColor,
                    iconLeading: true)
            } else {
                pillSubLabel.isHidden = true
                let combined = NSMutableAttributedString(
                    string: HomeFeedMarkerAndPaginationPolicy.doubleColumnCardTitle + " · ",
                    attributes: [
                        .font: metaFont,
                        .foregroundColor: CommentPalette.secondaryMetaUI,
                    ])
                combined.append(
                    makeRefreshAttributedLabel(
                        text: "轻点刷新", font: metaFont, color: style.softBadgeTextColor, iconLeading: false))
                pillTextLabel.attributedText = combined
            }
        }

        refreshColors()
        setNeedsLayout()
    }

    private func makeRefreshAttributedLabel(
        text: String, font: UIFont, color: UIColor, iconLeading: Bool
    ) -> NSAttributedString {
        let attachment = NSTextAttachment()
        let config = UIImage.SymbolConfiguration(pointSize: max(font.pointSize - 1, 10), weight: .semibold)
        attachment.image = UIImage(systemName: "arrow.clockwise", withConfiguration: config)?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        let iconStr = NSAttributedString(attachment: attachment)
        let textStr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let result = NSMutableAttributedString()
        if iconLeading {
            result.append(iconStr)
            result.append(NSAttributedString(string: " ", attributes: [.font: font]))
            result.append(textStr)
        } else {
            result.append(textStr)
            result.append(NSAttributedString(string: " ", attributes: [.font: font]))
            result.append(iconStr)
        }
        return result
    }

    private func refreshColors() {
        guard let style = styleSnapshot else { return }
        let tint = style.appTintColor.resolvedColor(with: traitCollection)
        let softText = style.softBadgeTextColor.resolvedColor(with: traitCollection)
        let tertiaryFill = UIColor.tertiarySystemFill.biliMultipliedAlpha(0.45, traits: traitCollection)
        coverGradientLayer.colors = [
            tint.withAlphaComponent(0.09).cgColor,
            tertiaryFill.cgColor,
        ]
        iconCircle.backgroundColor = tint.withAlphaComponent(0.14)
        iconCircle.layer.borderWidth = style.increasedContrast ? 1 : 0
        iconCircle.layer.borderColor = tint.withAlphaComponent(0.65).cgColor
        iconImageView.tintColor = tint
        cardSubtitleIconView.tintColor = softText
        cardSubtitleLabel.textColor = softText
        coverContainer.layer.borderColor =
            UIColor.separator.biliMultipliedAlpha(0.72, traits: traitCollection).cgColor
        let borderAlpha: CGFloat = style.increasedContrast ? 0.5 : 0.22
        pillContainer.layer.borderColor =
            UIColor.separator.biliMultipliedAlpha(borderAlpha, traits: traitCollection).cgColor
        if mode == .borderedDoubleColumn {
            let cardAlpha: CGFloat = style.increasedContrast ? 0.42 : 0.16
            cardContainer.layer.borderColor =
                UIColor.separator.biliMultipliedAlpha(cardAlpha, traits: traitCollection).cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        cardContainer.frame = b
        guard let style = styleSnapshot, b.width > 1 else { return }

        if mode.isDoubleColumn {
            let isBordered = mode == .borderedDoubleColumn
            let coverHeight = b.width / max(coverAspectRatio, 0.1)
            coverContainer.frame = CGRect(x: 0, y: 0, width: b.width, height: coverHeight)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            coverGradientLayer.frame = coverContainer.bounds
            CATransaction.commit()
            iconCircle.frame = CGRect(
                x: (b.width - 44) * 0.5, y: (coverHeight - 44) * 0.5, width: 44, height: 44)
            iconImageView.frame = iconCircle.bounds

            let textInsetX: CGFloat = isBordered ? 10 : 2
            let textWidth = max(b.width - textInsetX * 2, 1)
            let titleY = coverHeight + 8
            let titleSize = cardTitleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
            cardTitleLabel.frame = CGRect(
                x: textInsetX, y: titleY, width: textWidth,
                height: min(ceil(titleSize.height), style.doubleTitleTwoLineHeight))

            let subY = titleY + style.doubleTitleTwoLineHeight + 5
            let rowH = max(style.authorLineHeight, 14)
            cardSubtitleIconView.frame = CGRect(
                x: textX(textInsetX), y: subY + (rowH - 14) * 0.5, width: 14, height: 14)
            cardSubtitleLabel.frame = CGRect(
                x: textInsetX + 19,
                y: subY + (rowH - style.authorLineHeight) * 0.5,
                width: max(textWidth - 19, 1),
                height: style.authorLineHeight)
        } else {
            let hairline = 1 / style.displayScale
            if style.isAccessibilitySize {
                let textH = ceil(pillTextLabel.sizeThatFits(CGSize(width: b.width - 30, height: 40)).height)
                let subH = ceil(pillSubLabel.sizeThatFits(CGSize(width: b.width - 30, height: 40)).height)
                let pillH = max(textH + 4 + subH + 16, 44)
                pillContainer.frame = CGRect(x: 0, y: (b.height - pillH) * 0.5, width: b.width, height: pillH)
                pillContainer.layer.cornerRadius = pillH * 0.5
                pillTextLabel.frame = CGRect(x: 15, y: 8, width: max(b.width - 30, 1), height: textH)
                pillSubLabel.frame = CGRect(x: 15, y: 8 + textH + 4, width: max(b.width - 30, 1), height: subH)
            } else {
                let textSize = pillTextLabel.sizeThatFits(CGSize(width: b.width - 40, height: 38))
                let pillW = min(ceil(textSize.width + 30), b.width)
                let pillH = max(ceil(textSize.height + 16), 38)
                let pillX = (b.width - pillW) * 0.5
                let pillY = (b.height - pillH) * 0.5
                pillContainer.frame = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
                pillContainer.layer.cornerRadius = pillH * 0.5
                pillTextLabel.frame = CGRect(x: 15, y: 0, width: max(pillW - 30, 1), height: pillH)

                let divY = b.height * 0.5
                let leadingW = max(pillX - 12, 0)
                leadingDivider.frame = CGRect(x: 0, y: divY, width: leadingW, height: hairline)
                let trailingX = pillContainer.frame.maxX + 12
                trailingDivider.frame = CGRect(
                    x: trailingX, y: divY, width: max(b.width - trailingX, 0), height: hairline)
            }
        }
    }

    private func textX(_ value: CGFloat) -> CGFloat { value }
}

// MARK: - Skeleton Native Cell

@MainActor final class HomeFeedSkeletonNativeCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeFeedSkeletonNativeCell"

    private let cardContainer = UIView()
    private let coverBlock = UIView()
    private let titleLine1 = UIView()
    private let titleLine2 = UIView()
    private let metaBadge = UIView()
    private let metaAuthor = UIView()
    private let metaTrailing = UIView()
    private let compactStatsLeading = UIView()
    private let compactStatsTrailing = UIView()

    private var mode: HomeFeedLayout = .doubleColumn
    private var coverAspectRatio: CGFloat = 16.0 / 9.0
    private var compactCoverSize: CGSize = VideoCoverAspectRatio.defaultValue.compactRowCoverSize
    private var reduceMotion = false

    private static let blockFillColor = UIColor { traits in
        UIColor.tertiarySystemFill.biliMultipliedAlpha(0.64, traits: traits)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "正在加载视频"

        cardContainer.clipsToBounds = true
        cardContainer.layer.cornerCurve = .continuous
        contentView.addSubview(cardContainer)

        let blocks = [
            coverBlock, titleLine1, titleLine2, metaBadge, metaAuthor, metaTrailing,
            compactStatsLeading, compactStatsTrailing,
        ]
        for block in blocks {
            block.backgroundColor = Self.blockFillColor
            block.layer.cornerCurve = .continuous
            cardContainer.addSubview(block)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardContainer.layer.removeAnimation(forKey: "home.skeleton.pulse")
        cardContainer.alpha = 1
    }

    func configure(metrics: HomeFeedLayoutMetrics, reduceMotion: Bool) {
        self.mode = metrics.mode
        self.coverAspectRatio = metrics.coverAspectRatio.ratio
        self.compactCoverSize = metrics.borderedSingleColumnCoverSize ?? metrics.coverAspectRatio.compactRowCoverSize
        self.reduceMotion = reduceMotion

        let isBorderedCard = metrics.mode == .borderedSingleColumn || metrics.mode == .borderedDoubleColumn
        cardContainer.backgroundColor = isBorderedCard ? .secondarySystemGroupedBackground : .clear
        cardContainer.layer.cornerRadius =
            metrics.mode == .borderedSingleColumn ? 20 : (metrics.mode == .borderedDoubleColumn ? 16 : 0)
        cardContainer.layer.borderWidth = isBorderedCard ? 0.5 : 0
        cardContainer.layer.borderColor =
            isBorderedCard ? UIColor.separator.biliMultipliedAlpha(0.16, traits: traitCollection).cgColor : nil

        titleLine2.isHidden = metrics.mode == .singleColumn
        metaTrailing.isHidden = metrics.mode == .borderedSingleColumn
        compactStatsLeading.isHidden = metrics.mode != .borderedSingleColumn
        compactStatsTrailing.isHidden = metrics.mode != .borderedSingleColumn

        updatePulseAnimation()
        setNeedsLayout()
    }

    func updatePulseAnimation() {
        if reduceMotion {
            cardContainer.layer.removeAnimation(forKey: "home.skeleton.pulse")
            cardContainer.alpha = 1
            return
        }
        guard cardContainer.layer.animation(forKey: "home.skeleton.pulse") == nil else { return }
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.56
        anim.duration = 0.9
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cardContainer.layer.add(anim, forKey: "home.skeleton.pulse")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        cardContainer.frame = b
        guard b.width > 1 else { return }

        switch mode {
        case .doubleColumn, .borderedDoubleColumn:
            let isBordered = mode == .borderedDoubleColumn
            let coverHeight = b.width / max(coverAspectRatio, 0.1)
            coverBlock.frame = CGRect(x: 0, y: 0, width: b.width, height: coverHeight)
            coverBlock.layer.cornerRadius = isBordered ? 16 : 15
            coverBlock.layer.maskedCorners =
                isBordered
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

            let insetX: CGFloat = isBordered ? 10 : 2
            let w = max(b.width - insetX * 2, 1)
            let y1 = coverHeight + 8
            titleLine1.frame = CGRect(x: insetX, y: y1, width: w, height: 14)
            titleLine1.layer.cornerRadius = 5
            titleLine2.frame = CGRect(x: insetX, y: y1 + 19, width: min(104, w * 0.65), height: 14)
            titleLine2.layer.cornerRadius = 5

            let metaY = y1 + 37 + 5
            metaBadge.frame = CGRect(x: insetX, y: metaY, width: 14, height: 14)
            metaBadge.layer.cornerRadius = 3
            metaAuthor.frame = CGRect(x: insetX + 19, y: metaY + 1, width: min(82, max(w - 70, 32)), height: 12)
            metaAuthor.layer.cornerRadius = 6
            metaTrailing.frame = CGRect(x: insetX + w - 40, y: metaY + 1, width: 40, height: 12)
            metaTrailing.layer.cornerRadius = 6

        case .singleColumn:
            let topPad: CGFloat = 9
            let coverHeight = b.width / max(coverAspectRatio, 0.1)
            coverBlock.frame = CGRect(x: 0, y: topPad, width: b.width, height: coverHeight)
            coverBlock.layer.cornerRadius = 16
            coverBlock.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]

            let y1 = topPad + coverHeight + 8
            titleLine1.frame = CGRect(x: 0, y: y1, width: b.width, height: 17)
            titleLine1.layer.cornerRadius = 5

            let metaY = y1 + 22
            metaBadge.frame = CGRect(x: 0, y: metaY, width: 13, height: 13)
            metaBadge.layer.cornerRadius = 3
            metaAuthor.frame = CGRect(x: 19, y: metaY + 0.5, width: 88, height: 12)
            metaAuthor.layer.cornerRadius = 6
            metaTrailing.frame = CGRect(x: b.width - 78, y: metaY + 0.5, width: 78, height: 12)
            metaTrailing.layer.cornerRadius = 6

        case .borderedSingleColumn:
            let pad: CGFloat = 10
            coverBlock.frame = CGRect(x: pad, y: pad, width: compactCoverSize.width, height: compactCoverSize.height)
            coverBlock.layer.cornerRadius = 10
            coverBlock.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
            ]

            let textX = pad + compactCoverSize.width + 12
            let textW = max(b.width - textX - pad, 1)
            titleLine1.frame = CGRect(x: textX, y: pad, width: textW, height: 14)
            titleLine1.layer.cornerRadius = 5
            titleLine2.frame = CGRect(x: textX, y: pad + 19, width: min(136, textW * 0.72), height: 14)
            titleLine2.layer.cornerRadius = 5

            let bottomY = max(b.height - pad, pad + compactCoverSize.height)
            compactStatsLeading.frame = CGRect(x: textX, y: bottomY - 11, width: 58, height: 11)
            compactStatsLeading.layer.cornerRadius = 5.5
            compactStatsTrailing.frame = CGRect(x: textX + textW - 52, y: bottomY - 11, width: 52, height: 11)
            compactStatsTrailing.layer.cornerRadius = 5.5

            let authorY = bottomY - 11 - 4 - 13
            metaBadge.frame = CGRect(x: textX, y: authorY, width: 13, height: 13)
            metaBadge.layer.cornerRadius = 3
            metaAuthor.frame = CGRect(x: textX + 17, y: authorY + 0.5, width: min(96, max(textW - 17, 24)), height: 12)
            metaAuthor.layer.cornerRadius = 6
        }
    }
}

// MARK: - Footer Native Cell (Loading More / Retry)

@MainActor final class HomeFeedFooterNativeCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeFeedFooterNativeCell"

    enum Mode: Equatable {
        case loadingMore
        case retry(String)
    }

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let loadingLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private var onRetry: (() -> Void)?
    private var currentMode: Mode = .loadingMore

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        loadingLabel.text = "正在加载更多"
        loadingLabel.font = .preferredFont(forTextStyle: .footnote)
        loadingLabel.textColor = .secondaryLabel
        contentView.addSubview(loadingLabel)

        retryButton.addTarget(self, action: #selector(handleRetryTap), for: .touchUpInside)
        retryButton.accessibilityIdentifier = "home.feed.loadMoreRetry"
        retryButton.accessibilityLabel = "更多内容加载失败，点按重试"
        contentView.addSubview(retryButton)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(mode: Mode, style: HomeFeedNativeStyleSnapshot, onRetry: @escaping () -> Void) {
        self.currentMode = mode
        self.onRetry = onRetry

        switch mode {
        case .loadingMore:
            spinner.isHidden = false
            loadingLabel.isHidden = false
            retryButton.isHidden = true
            if !spinner.isAnimating { spinner.startAnimating() }
        case .retry(let errorMessage):
            spinner.stopAnimating()
            spinner.isHidden = true
            loadingLabel.isHidden = true
            retryButton.isHidden = false
            retryButton.accessibilityHint = errorMessage

            var config = UIButton.Configuration.filled()
            config.baseBackgroundColor = .secondarySystemGroupedBackground
            config.baseForegroundColor = .label
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            config.image = UIImage(
                systemName: "arrow.clockwise",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
            config.imagePlacement = .trailing
            config.imagePadding = 8
            var title = AttributedString("更多内容加载失败，点按重试")
            title.font = .subheadline.weight(.semibold)
            config.attributedTitle = title
            config.background.strokeColor =
                UIColor.separator.biliMultipliedAlpha(style.increasedContrast ? 0.5 : 0.22, traits: traitCollection)
            config.background.strokeWidth = style.increasedContrast ? 1 : 0.5
            retryButton.configuration = config
            retryButton.tintColor = style.appTintColor
        }
        setNeedsLayout()
    }

    @objc private func handleRetryTap() {
        Haptics.light()
        onRetry?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        switch currentMode {
        case .loadingMore:
            let labelSize = loadingLabel.sizeThatFits(CGSize(width: b.width - 40, height: b.height))
            let spinnerSize = spinner.intrinsicContentSize
            let totalW = spinnerSize.width + 8 + labelSize.width
            let startX = (b.width - totalW) * 0.5
            spinner.frame = CGRect(
                x: startX, y: (b.height - spinnerSize.height) * 0.5,
                width: spinnerSize.width, height: spinnerSize.height)
            loadingLabel.frame = CGRect(
                x: startX + spinnerSize.width + 8, y: (b.height - labelSize.height) * 0.5,
                width: labelSize.width, height: labelSize.height)
        case .retry:
            let h = max(HomeFeedMarkerAndPaginationPolicy.retryFooterMinimumHeight, 44)
            retryButton.frame = CGRect(x: 0, y: (b.height - h) * 0.5, width: b.width, height: h)
        }
    }
}

// MARK: - Empty / Failed State Native Cell

@MainActor final class HomeFeedEmptyStateNativeCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeFeedEmptyStateNativeCell"

    enum State: Equatable {
        case empty
        case failed(String)
    }

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let reloadButton = UIButton(type: .system)
    private var onReload: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .scaleAspectFit
        contentView.addSubview(iconView)

        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        contentView.addSubview(titleLabel)

        messageLabel.font = .preferredFont(forTextStyle: .subheadline)
        messageLabel.textColor = .secondaryLabel
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 4
        contentView.addSubview(messageLabel)

        reloadButton.addTarget(self, action: #selector(handleReloadTap), for: .touchUpInside)
        contentView.addSubview(reloadButton)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(state: State, style: HomeFeedNativeStyleSnapshot, onReload: @escaping () -> Void) {
        self.onReload = onReload
        let iconConfig = UIImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        switch state {
        case .empty:
            iconView.image = UIImage(systemName: "play.rectangle", withConfiguration: iconConfig)
            titleLabel.text = "暂无内容"
            messageLabel.text = "下拉刷新或切换频道再试。"
        case .failed(let message):
            iconView.image = UIImage(systemName: "wifi.exclamationmark", withConfiguration: iconConfig)
            titleLabel.text = "加载失败"
            messageLabel.text = message
        }

        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = style.appTintFillColor
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        var title = AttributedString("重新加载")
        title.font = .subheadline.weight(.semibold)
        config.attributedTitle = title
        reloadButton.configuration = config

        setNeedsLayout()
    }

    @objc private func handleReloadTap() {
        Haptics.light()
        onReload?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        let maxTextW = max(b.width - 48, 1)
        let iconSide: CGFloat = 48
        let titleSize = titleLabel.sizeThatFits(CGSize(width: maxTextW, height: 80))
        let msgSize = messageLabel.sizeThatFits(CGSize(width: maxTextW, height: 140))
        let btnSize = reloadButton.sizeThatFits(CGSize(width: maxTextW, height: 48))
        let btnH = max(btnSize.height, 44)

        let totalH = iconSide + 14 + ceil(titleSize.height) + 8 + ceil(msgSize.height) + 20 + btnH
        let startY = max((b.height - totalH) * 0.42, 72)

        iconView.frame = CGRect(x: (b.width - iconSide) * 0.5, y: startY, width: iconSide, height: iconSide)
        let titleY = iconView.frame.maxY + 14
        titleLabel.frame = CGRect(x: 24, y: titleY, width: maxTextW, height: ceil(titleSize.height))
        let msgY = titleLabel.frame.maxY + 8
        messageLabel.frame = CGRect(x: 24, y: msgY, width: maxTextW, height: ceil(msgSize.height))
        let btnY = messageLabel.frame.maxY + 20
        let btnW = min(max(ceil(btnSize.width), 132), maxTextW)
        reloadButton.frame = CGRect(x: (b.width - btnW) * 0.5, y: btnY, width: btnW, height: btnH)
    }
}

// MARK: - Pure UIKit Context Menu & Accessibility Actions Builder

@MainActor enum HomeFeedNativeContextMenuBuilder {
    static func blockTitle(for video: VideoItem) -> String {
        let name = video.owner?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty || name == "Unknown" || name == "未知用户" ? "屏蔽该 UP？" : "屏蔽「\(name)」？"
    }

    static func makeMenu(
        for video: VideoItem,
        cardMenuActions: HomeVideoCardMenuActions?,
        recommendationFeedback: HomeRecommendationFeedbackActions?
    ) -> UIMenu? {
        guard
            HomeVideoCardContextMenuPolicy.hasAnyMenuAction(
                for: video, cardMenuActions: cardMenuActions, recommendationFeedback: recommendationFeedback)
        else { return nil }

        var sections = [UIMenuElement]()
        if let cardMenuActions {
            var primaryItems = [UIMenuElement]()
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                primaryItems.append(
                    UIAction(title: "添加到稍后再看", image: UIImage(systemName: "clock.badge.plus")) { _ in
                        Task { await cardMenuActions.addToWatchLater(video) }
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                primaryItems.append(
                    UIAction(title: "查看 UP 主空间", image: UIImage(systemName: "person.crop.rectangle")) { _ in
                        cardMenuActions.openOwnerSpace(owner)
                    })
            }
            if !primaryItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: primaryItems))
            }

            var copyItems = [UIMenuElement]()
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "复制视频链接", image: UIImage(systemName: "link")) { _ in
                        cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                    })
            }
            if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                copyItems.append(
                    UIAction(title: "复制 BV 号", image: UIImage(systemName: "number")) { _ in
                        cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                copyItems.append(
                    UIAction(title: "分享视频", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                        Haptics.light()
                        if let onShare = cardMenuActions.onShareVideo {
                            onShare(shareURL, video.title)
                        } else {
                            presentSystemShareSheet(url: shareURL, title: video.title)
                        }
                    })
            }
            if !copyItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: copyItems))
            }

            if recommendationFeedback == nil, let localFeedback = cardMenuActions.localNegativeFeedback {
                var localItems = [UIMenuElement]()
                if let explain = localFeedback.explainRecommendation {
                    localItems.append(
                        UIAction(title: "查看推荐依据", image: UIImage(systemName: "sparkles")) { _ in
                            explain(video)
                        })
                }
                localItems.append(
                    UIAction(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown")) { _ in
                        localFeedback.dislikeVideo(video)
                    })
                if let regionTitle = localFeedback.reduceRegionTitle?(video),
                    let reduceRegion = localFeedback.reduceRegion
                {
                    localItems.append(
                        UIAction(title: "减少推荐「\(regionTitle)」分区", image: UIImage(systemName: "minus.circle")) { _ in
                            reduceRegion(video)
                        })
                }
                if let owner = video.owner, owner.mid > 0, let blockOwner = localFeedback.blockOwnerLocally {
                    localItems.append(
                        UIAction(
                            title: "仅在本机屏蔽该 UP",
                            image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: [.destructive]
                        ) { _ in blockOwner(owner) })
                }
                if !localItems.isEmpty {
                    sections.append(UIMenu(options: .displayInline, children: localItems))
                }
            }
        }

        if let actions = recommendationFeedback {
            var negativeItems = [UIMenuElement]()
            let attributes: UIMenuElement.Attributes = actions.isBusy ? [.disabled] : []
            if actions.canSubmit, let feedback = video.recommendationFeedback, feedback.hasReasons {
                let groups = [RecommendationFeedbackKind.dislike, .feedback].compactMap { kind -> UIMenu? in
                    let reasons = feedback.reasons(for: kind).map { reason in
                        UIAction(title: reason.name!, attributes: attributes) { _ in
                            Task { await actions.submit(video, kind, reason) }
                        }
                    }
                    guard !reasons.isEmpty else { return nil }
                    return UIMenu(title: kind == .dislike ? "不想看" : "反馈", options: .displayInline, children: reasons)
                }
                negativeItems.append(
                    UIMenu(title: "不感兴趣", image: UIImage(systemName: "hand.thumbsdown"), children: groups))
            }
            if let owner = video.owner, owner.mid > 0 {
                var blockActions: [UIMenuElement] = [
                    UIAction(
                        title: "仅在本机屏蔽", image: UIImage(systemName: "iphone"),
                        attributes: attributes.union(.destructive)
                    ) { _ in Task { await actions.block(owner, false) } }
                ]
                if actions.canSynchronizeBlock {
                    blockActions.append(
                        UIAction(
                            title: "拉黑并同步到 Bilibili", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                            attributes: attributes.union(.destructive)
                        ) { _ in Task { await actions.block(owner, true) } })
                }
                let blockSubmenu = UIMenu(
                    title: blockTitle(for: video) + "\n之后首页推荐将不再显示该 UP 的内容。",
                    options: .displayInline,
                    children: blockActions)
                negativeItems.append(
                    UIMenu(
                        title: "屏蔽该 UP", image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                        children: [blockSubmenu]))
            }
            if !negativeItems.isEmpty {
                sections.append(UIMenu(options: .displayInline, children: negativeItems))
            }
        }
        return sections.isEmpty ? nil : UIMenu(children: sections)
    }

    static func makeAccessibilityActions(
        for video: VideoItem,
        cardMenuActions: HomeVideoCardMenuActions?,
        recommendationFeedback: HomeRecommendationFeedbackActions?
    ) -> [UIAccessibilityCustomAction] {
        var result: [UIAccessibilityCustomAction] = []
        if let cardMenuActions {
            if cardMenuActions.canAddWatchLater, (video.aid ?? 0) > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "添加到稍后再看") { _ in
                        Task { await cardMenuActions.addToWatchLater(video) }
                        return true
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "查看 UP 主空间") { _ in
                        cardMenuActions.openOwnerSpace(owner)
                        return true
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "复制视频链接") { _ in
                        cardMenuActions.onCopyText(shareURL.absoluteString, "已复制视频链接")
                        return true
                    })
            }
            if let bvid = HomeVideoCardContextMenuPolicy.normalizedBVID(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "复制 BV 号") { _ in
                        cardMenuActions.onCopyText(bvid, "已复制 \(bvid)")
                        return true
                    })
            }
            if let shareURL = HomeVideoCardContextMenuPolicy.shareURL(for: video) {
                result.append(
                    UIAccessibilityCustomAction(name: "分享视频") { _ in
                        Haptics.light()
                        if let onShare = cardMenuActions.onShareVideo {
                            onShare(shareURL, video.title)
                        } else {
                            presentSystemShareSheet(url: shareURL, title: video.title)
                        }
                        return true
                    })
            }
        }
        if let actions = recommendationFeedback, !actions.isBusy {
            if actions.canSubmit, let feedback = video.recommendationFeedback,
                let firstReason = feedback.reasons(for: .dislike).first ?? feedback.reasons(for: .feedback).first
            {
                let kind: RecommendationFeedbackKind =
                    feedback.reasons(for: .dislike).isEmpty ? .feedback : .dislike
                result.append(
                    UIAccessibilityCustomAction(name: "不感兴趣") { _ in
                        Task { await actions.submit(video, kind, firstReason) }
                        return true
                    })
            }
            if let owner = video.owner, owner.mid > 0 {
                result.append(
                    UIAccessibilityCustomAction(name: "仅在本机屏蔽该 UP") { _ in
                        Task { await actions.block(owner, false) }
                        return true
                    })
            }
        }
        return result
    }

    private static func presentSystemShareSheet(url: URL, title: String) {
        guard let root = UIApplication.shared.playbackDetailForegroundKeyWindow?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        let items: [Any] = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [url] : [title, url]
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }
}
