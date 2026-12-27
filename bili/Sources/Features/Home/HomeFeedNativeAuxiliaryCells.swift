import SwiftUI
import UIKit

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

        configureHomeFeedInteractiveCardAccessibility()
        accessibilityLabel = "上次看到这里，轻点获取新推荐"

        registerForHomeFeedCardSurfaceTraitChanges { cell in
            cell.refreshColors()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        applyHomeFeedPressedVisual(isPressed, to: cardContainer, reduceMotion: reduceMotion, style: .markerCard)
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

