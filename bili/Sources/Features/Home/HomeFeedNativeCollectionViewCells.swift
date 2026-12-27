import SwiftUI
import UIKit

@MainActor final class HomeFeedDoubleColumnNativeCell: HomeFeedNativeVideoCardCellBase {
    static let reuseIdentifier = "HomeFeedDoubleColumnNativeCell"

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

    override var previewCornerRadius: CGFloat { isBordered ? 16 : 15 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardContainer.clipsToBounds = true
        cardContainer.layer.cornerCurve = .continuous

        publishTimeLabel.textColor = CommentPalette.secondaryMetaUI
        publishTimeLabel.lineBreakMode = .byTruncatingTail
        publishTimeLabel.textAlignment = .right
        publishTimeLabel.adjustsFontSizeToFitWidth = true
        publishTimeLabel.minimumScaleFactor = 0.85
        publishTimeLabel.numberOfLines = 1
        cardContainer.addSubview(publishTimeLabel)

        registerForHomeFeedCardSurfaceTraitChanges { cell in
            cell.refreshCardSurfaceColors()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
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
        applyVideoCardAccessibility(summary: display.accessibilitySummary, actions: accessibilityActions)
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

@MainActor final class HomeFeedSingleColumnNativeCell: HomeFeedNativeVideoCardCellBase {
    static let reuseIdentifier = "HomeFeedSingleColumnNativeCell"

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

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardContainer.backgroundColor = .clear
        titleLabel.numberOfLines = HomeSingleColumnTitlePolicy.defaultLineLimit

        trailingMetaLabel.textColor = CommentPalette.secondaryMetaUI
        trailingMetaLabel.lineBreakMode = .byTruncatingTail
        trailingMetaLabel.textAlignment = .right
        cardContainer.addSubview(trailingMetaLabel)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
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
        applyVideoCardAccessibility(summary: display.accessibilitySummary, actions: accessibilityActions)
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

@MainActor final class HomeFeedBorderedSingleColumnNativeCell: HomeFeedNativeVideoCardCellBase {
    static let reuseIdentifier = "HomeFeedBorderedSingleColumnNativeCell"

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

    override var previewCornerRadius: CGFloat { 20 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        cardContainer.backgroundColor = .secondarySystemGroupedBackground
        cardContainer.layer.cornerRadius = 20
        cardContainer.layer.cornerCurve = .continuous
        cardContainer.layer.borderWidth = 0.5
        cardContainer.clipsToBounds = true

        authorLabel.numberOfLines = 1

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

        registerForHomeFeedCardSurfaceTraitChanges { cell in
            cell.refreshBorderColor()
        }
        refreshBorderColor()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        lastConfigureSignature = nil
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
        applyVideoCardAccessibility(summary: display.accessibilitySummary, actions: accessibilityActions)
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

