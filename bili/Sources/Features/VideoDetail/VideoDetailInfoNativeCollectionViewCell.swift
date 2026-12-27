import SwiftUI
import UIKit

struct VideoDetailNativeInfoSpec {
    let descriptionStore: VideoDetailDescriptionRenderStore
    let defaultExpanded: Bool
    let commentTimestampJumpContext: CommentTimestampJumpContext?
}

struct VideoDetailNativeInfoMeasuredLayout {
    let totalHeight: CGFloat
    let inset: CGFloat
    let contentWidth: CGFloat
    let isResolved: Bool
    let isExpanded: Bool
    let canToggle: Bool
    let titleWidth: CGFloat
    let titleHeight: CGFloat
    let metadataY: CGFloat
    let metadataHeight: CGFloat
    let headerHeight: CGFloat
    let showsExpandedContent: Bool
    let showsChargingChip: Bool
    let chargingChipHeight: CGFloat
    let chargingChipWidth: CGFloat
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let titleAttributedText: NSAttributedString?
    let metadataAttributedText: NSAttributedString?
    let descriptionAttributedText: NSAttributedString?
    let titleText: String
    let descriptionText: String
    let headerAccessibilityLabel: String
}

struct VideoDetailExpandedContentLayout {
    let showsChargingChip: Bool
    let chargingChipWidth: CGFloat
    let chargingChipHeight: CGFloat
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let descriptionAttributedText: NSAttributedString?
    let endY: CGFloat
}

@MainActor enum VideoDetailExpandedContentLayoutCalculator {
    static let chipDescriptionSpacing: CGFloat = 8

    static func measure(
        isChargingExclusive: Bool,
        hasDescriptionContent: Bool,
        descriptionText: String,
        startY: CGFloat,
        contentWidth: CGFloat,
        captionFont: UIFont,
        contentSizeCategory: UIContentSizeCategory,
        appThemeTintColor: UIColor,
        timestampDurationLimitSeconds: Int?
    ) -> VideoDetailExpandedContentLayout {
        var cursorY = startY
        var showsChargingChip = false
        var chargingChipWidth: CGFloat = 0
        var chargingChipHeight: CGFloat = 0
        var showsDescription = false
        var descriptionY: CGFloat = 0
        var descriptionHeight: CGFloat = 0
        var descriptionAttr: NSAttributedString?

        if isChargingExclusive {
            showsChargingChip = true
            let textWidth = ceil(("充电专属" as NSString).size(withAttributes: [.font: captionFont]).width)
            chargingChipWidth = min(contentWidth, 9 + 12 + 4 + textWidth + 9)
            chargingChipHeight = ceil(captionFont.lineHeight) + 10
            cursorY += chargingChipHeight
        }
        if hasDescriptionContent {
            if showsChargingChip { cursorY += chipDescriptionSpacing }
            showsDescription = true
            descriptionY = cursorY
            let bodyFont = AppTypography.Role.videoDetailBody.uiFont(contentSizeCategory: contentSizeCategory)
            let input = BiliEmoteRenderInput(
                content: nil, inlineEmotes: [:], plainText: descriptionText, baseFont: bodyFont,
                textColor: UIColor(CommentPalette.authorName), accentColor: appThemeTintColor,
                linkColor: appThemeTintColor, leadingName: nil, leadingNameColor: .secondaryLabel,
                leadingNameFont: nil, emoteSize: bodyFont.lineHeight, lineLimit: nil, lineSpacing: 3.5,
                timestampDurationLimitSeconds: timestampDurationLimitSeconds)
            let attr = BiliLinkedText.cachedAttributedString(for: input)
            descriptionAttr = attr
            let measured = attr.boundingRect(
                with: CGSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            descriptionHeight = max(ceil(measured.height), ceil(bodyFont.lineHeight))
            cursorY += descriptionHeight
        }

        return VideoDetailExpandedContentLayout(
            showsChargingChip: showsChargingChip,
            chargingChipWidth: chargingChipWidth,
            chargingChipHeight: chargingChipHeight,
            showsDescription: showsDescription,
            descriptionY: descriptionY,
            descriptionHeight: descriptionHeight,
            descriptionAttributedText: descriptionAttr,
            endY: cursorY
        )
    }
}

@MainActor enum VideoDetailNativeInfoLayoutCalculator {
    static let bottomSpacingBridge: CGFloat = 0
    static let headerExpandedSpacing: CGFloat = VideoDetailSummarySpacingPolicy.metadataToInlineDescription
    private static let chevronWidth: CGFloat = 24
    private static let chevronHeight: CGFloat = 22
    private static let titleChevronSpacing: CGFloat = 6
    private static let titleMetaSpacing: CGFloat = VideoDetailSummarySpacingPolicy.titleToMetadata
    private static let sizingTitleLabel = UILabel()

    static func makeTitleAttributedString(
        text: String, font: UIFont, lineLimit: Int?, textColor: UIColor = .label
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = StableVideoTitleText.lineBreakMode(for: lineLimit)
        paragraph.lineBreakStrategy = StableVideoTitleText.lineBreakStrategy(for: text)
        return NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph])
    }

    static func makeMetadataAttributedString(
        presentation: VideoDetailInfoPresentation, hidesOwnerInMetadata: Bool,
        contentSizeCategory: UIContentSizeCategory
    ) -> NSAttributedString {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let footnoteBase = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
        let ownerFont = UIFont.systemFont(ofSize: footnoteBase.pointSize, weight: .semibold)
        let captionFont = monospacedDigitFont(from: UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits))
        let authorColor = UIColor(CommentPalette.authorName)
        let metaColor = UIColor(CommentPalette.secondaryMeta)

        if !hidesOwnerInMetadata, let ownerName = presentation.ownerName, !ownerName.isEmpty {
            let result = NSMutableAttributedString(
                string: ownerName, attributes: [.font: ownerFont, .foregroundColor: authorColor])
            if !presentation.detailMetadataText.isEmpty {
                result.append(
                    NSAttributedString(
                        string: " · \(presentation.detailMetadataText)",
                        attributes: [.font: captionFont, .foregroundColor: metaColor]))
            }
            return result
        }
        let text = presentation.detailMetadataText.isEmpty ? "视频详情" : presentation.detailMetadataText
        return NSAttributedString(string: text, attributes: [.font: captionFont, .foregroundColor: metaColor])
    }

    static func titleExceedsCollapsedLineLimit(
        text: String,
        font: UIFont,
        lineSpacing: CGFloat = 2,
        width: CGFloat,
        lineLimit: Int = VideoDetailOverviewMetadataPolicy.collapsedTitleLineLimit
    ) -> Bool {
        guard lineLimit > 0, width > 1 else { return false }
        let fullAttr = makeTitleAttributedString(text: text, font: font, lineLimit: nil)
        sizingTitleLabel.attributedText = fullAttr
        sizingTitleLabel.numberOfLines = 0
        let unboundedHeight = sizingTitleLabel.sizeThatFits(
            CGSize(width: ceil(width), height: CGFloat.greatestFiniteMagnitude)).height

        let cappedAttr = makeTitleAttributedString(text: text, font: font, lineLimit: lineLimit)
        sizingTitleLabel.attributedText = cappedAttr
        sizingTitleLabel.numberOfLines = lineLimit
        let cappedHeight = sizingTitleLabel.sizeThatFits(
            CGSize(width: ceil(width), height: CGFloat.greatestFiniteMagnitude)).height
        return unboundedHeight > cappedHeight + 1.0
    }

    static func measure(
        store: VideoDetailDescriptionRenderStore,
        isExpanded: Bool,
        defaultExpanded: Bool,
        omitsExpandedContent: Bool = false,
        layoutWidth: CGFloat,
        standardHorizontalInset: CGFloat,
        isDuoUnfoldedInnerDisplay: Bool,
        contentSizeCategory: UIContentSizeCategory,
        appThemeTintColor: UIColor,
        timestampDurationLimitSeconds: Int?
    ) -> VideoDetailNativeInfoMeasuredLayout {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let contentWidth = max(PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset), 1)
        let titleFont = AppTypography.Role.videoDetailTitle.uiFont(contentSizeCategory: contentSizeCategory)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)

        guard store.hasResolvedDetailMetadata else {
            let trimmedTitle = store.titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            let lineLimit = VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: defaultExpanded)
            let titleAttr: NSAttributedString?
            let titleHeight: CGFloat
            if trimmedTitle.isEmpty {
                titleAttr = nil
                titleHeight = 18
            } else {
                let attr = makeTitleAttributedString(text: store.titleText, font: titleFont, lineLimit: lineLimit)
                titleAttr = attr
                titleHeight = measureTextHeight(
                    attributedString: attr, font: titleFont, lineSpacing: 2, width: contentWidth, lineLimit: lineLimit)
            }
            let metaY = titleHeight + titleMetaSpacing
            let metaHeight: CGFloat = 24
            let total = ceil(metaY + metaHeight + bottomSpacingBridge)
            return VideoDetailNativeInfoMeasuredLayout(
                totalHeight: total, inset: inset, contentWidth: contentWidth, isResolved: false,
                isExpanded: defaultExpanded, canToggle: false, titleWidth: contentWidth, titleHeight: titleHeight,
                metadataY: metaY, metadataHeight: metaHeight, headerHeight: metaY + metaHeight,
                showsExpandedContent: false, showsChargingChip: false, chargingChipHeight: 0, chargingChipWidth: 0,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0, titleAttributedText: titleAttr,
                metadataAttributedText: nil, descriptionAttributedText: nil, titleText: store.titleText,
                descriptionText: "", headerAccessibilityLabel: store.titleText)
        }

        let allowsCollapse = !defaultExpanded
        let effectiveExpanded = !allowsCollapse || isExpanded
        let presentation = VideoDetailInfoPresentation(store: store, isExpanded: effectiveExpanded)
        let usesWideOwnerStrip = VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
            contentWidth: contentWidth, isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay)
        let titleExceedsCollapsed =
            allowsCollapse && !presentation.hasExpandedContent
            ? titleExceedsCollapsedLineLimit(text: presentation.titleText, font: titleFont, width: contentWidth)
            : false
        let canToggle = VideoDetailResolvedInfoContent.canToggleExpansion(
            allowsCollapse: allowsCollapse, presentation: presentation,
            titleExceedsCollapsedLimit: titleExceedsCollapsed)

        let titleWidth = canToggle ? max(contentWidth - titleChevronSpacing - chevronWidth, 1) : contentWidth
        let lineLimit = VideoDetailInfoTitleText.resolvedLineLimit(isExpanded: effectiveExpanded)
        let titleAttr = makeTitleAttributedString(
            text: presentation.titleText, font: titleFont, lineLimit: lineLimit)
        let titleHeight = measureTextHeight(
            attributedString: titleAttr, font: titleFont, lineSpacing: 2, width: titleWidth, lineLimit: lineLimit)
        let titleRowHeight = max(titleHeight, canToggle ? chevronHeight : 0)

        let metaAttr = makeMetadataAttributedString(
            presentation: presentation, hidesOwnerInMetadata: usesWideOwnerStrip,
            contentSizeCategory: contentSizeCategory)
        let metaY = titleRowHeight + titleMetaSpacing
        let metaHeight = max(ceil(captionFont.lineHeight), 18)
        let headerHeight = max(metaY + metaHeight, canToggle ? 44 : 0)

        let showsExpandedContent = !omitsExpandedContent && effectiveExpanded && presentation.hasExpandedContent
        let expanded =
            if showsExpandedContent {
                VideoDetailExpandedContentLayoutCalculator.measure(
                    isChargingExclusive: presentation.isChargingExclusive,
                    hasDescriptionContent: presentation.hasDescriptionContent,
                    descriptionText: presentation.descriptionText,
                    startY: headerHeight + headerExpandedSpacing,
                    contentWidth: contentWidth,
                    captionFont: captionFont,
                    contentSizeCategory: contentSizeCategory,
                    appThemeTintColor: appThemeTintColor,
                    timestampDurationLimitSeconds: timestampDurationLimitSeconds
                )
            } else {
                VideoDetailExpandedContentLayout(
                    showsChargingChip: false, chargingChipWidth: 0, chargingChipHeight: 0,
                    showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                    descriptionAttributedText: nil, endY: headerHeight
                )
            }

        let totalHeight = ceil(expanded.endY + bottomSpacingBridge)
        let a11yLabel = "\(presentation.titleText)，\(presentation.metadataText)，\(effectiveExpanded ? "收起视频详情" : "展开视频详情")"

        return VideoDetailNativeInfoMeasuredLayout(
            totalHeight: totalHeight, inset: inset, contentWidth: contentWidth, isResolved: true,
            isExpanded: effectiveExpanded, canToggle: canToggle, titleWidth: titleWidth, titleHeight: titleHeight,
            metadataY: metaY, metadataHeight: metaHeight, headerHeight: headerHeight,
            showsExpandedContent: showsExpandedContent, showsChargingChip: expanded.showsChargingChip,
            chargingChipHeight: expanded.chargingChipHeight, chargingChipWidth: expanded.chargingChipWidth,
            showsDescription: expanded.showsDescription, descriptionY: expanded.descriptionY,
            descriptionHeight: expanded.descriptionHeight, titleAttributedText: titleAttr,
            metadataAttributedText: metaAttr, descriptionAttributedText: expanded.descriptionAttributedText,
            titleText: presentation.titleText, descriptionText: presentation.descriptionText,
            headerAccessibilityLabel: a11yLabel)
    }

    private static func measureTextHeight(
        attributedString: NSAttributedString, font: UIFont, lineSpacing: CGFloat, width: CGFloat, lineLimit: Int?
    ) -> CGFloat {
        guard attributedString.length > 0 else { return ceil(font.lineHeight) }
        sizingTitleLabel.numberOfLines = lineLimit ?? 0
        sizingTitleLabel.attributedText = attributedString
        let measured = sizingTitleLabel.sizeThatFits(
            CGSize(width: ceil(width), height: CGFloat.greatestFiniteMagnitude))
        let natural = max(ceil(measured.height), ceil(font.lineHeight))
        guard let lineLimit, lineLimit > 0 else { return natural }
        let capped = ceil(font.lineHeight * CGFloat(lineLimit) + lineSpacing * CGFloat(max(lineLimit - 1, 0)))
        return min(natural, capped)
    }

    private static func monospacedDigitFont(from font: UIFont) -> UIFont {
        let descriptor = font.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }
}

@MainActor final class VideoDetailInfoNativeCollectionViewCell: UICollectionViewCell, UIContextMenuInteractionDelegate {
    private let headerTapButton = UIControl()
    private let titleLabel = UILabel()
    private let chevronImageView = UIImageView()
    private let metadataLabel = UILabel()
    private let titleSkeletonView = UIView()
    private let metaSkeleton1 = UIView()
    private let metaSkeleton2 = UIView()
    private let metaSkeleton3 = UIView()
    private let expandedContainerView = UIView()
    private let chargingChipView = UIView()
    private let chargingChipIcon = UIImageView()
    private let chargingChipLabel = UILabel()
    private let descriptionLabel = BiliInteractiveAttributedLabel()

    private var headerMenuInteraction: UIContextMenuInteraction?
    private var descriptionMenuInteraction: UIContextMenuInteraction?
    private var currentLayout: VideoDetailNativeInfoMeasuredLayout?
    private var onToggleExpand: (() -> Void)?
    private var onURLTap: ((URL) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let bg = UIColor(VideoDetailTheme.background)
        backgroundColor = bg
        contentView.backgroundColor = bg
        contentView.clipsToBounds = true

        headerTapButton.backgroundColor = .clear
        headerTapButton.addTarget(self, action: #selector(handleHeaderTap), for: .touchUpInside)
        contentView.addSubview(headerTapButton)

        titleLabel.backgroundColor = bg
        titleLabel.isOpaque = true
        titleLabel.numberOfLines = 1
        titleLabel.isUserInteractionEnabled = false
        headerTapButton.addSubview(titleLabel)

        chevronImageView.contentMode = .center
        chevronImageView.tintColor = UIColor(CommentPalette.secondaryMeta)
        chevronImageView.isUserInteractionEnabled = false
        chevronImageView.isAccessibilityElement = false
        headerTapButton.addSubview(chevronImageView)

        metadataLabel.backgroundColor = bg
        metadataLabel.isOpaque = true
        metadataLabel.numberOfLines = 1
        metadataLabel.lineBreakMode = .byTruncatingTail
        metadataLabel.isUserInteractionEnabled = false
        headerTapButton.addSubview(metadataLabel)

        let skeletonFill = UIColor(Color(.tertiarySystemFill).opacity(0.64))
        titleSkeletonView.backgroundColor = skeletonFill
        titleSkeletonView.layer.cornerRadius = 5
        titleSkeletonView.layer.cornerCurve = .continuous
        titleSkeletonView.isUserInteractionEnabled = false
        contentView.addSubview(titleSkeletonView)

        for chip in [metaSkeleton1, metaSkeleton2, metaSkeleton3] {
            chip.backgroundColor = skeletonFill
            chip.layer.cornerRadius = 5.5
            chip.layer.cornerCurve = .continuous
            chip.isUserInteractionEnabled = false
            contentView.addSubview(chip)
        }

        expandedContainerView.backgroundColor = .clear
        expandedContainerView.clipsToBounds = true
        contentView.addSubview(expandedContainerView)

        chargingChipView.backgroundColor = UIColor(Color(uiColor: .secondarySystemFill).opacity(0.65))
        chargingChipView.clipsToBounds = true
        expandedContainerView.addSubview(chargingChipView)

        chargingChipIcon.tintColor = UIColor(CommentPalette.secondaryMeta)
        chargingChipIcon.contentMode = .scaleAspectFit
        chargingChipView.addSubview(chargingChipIcon)

        chargingChipLabel.text = "充电专属"
        chargingChipLabel.textColor = UIColor(CommentPalette.secondaryMeta)
        chargingChipLabel.numberOfLines = 1
        chargingChipView.addSubview(chargingChipLabel)

        descriptionLabel.backgroundColor = bg
        descriptionLabel.isOpaque = true
        descriptionLabel.numberOfLines = 0
        descriptionLabel.lineBreakMode = .byWordWrapping
        descriptionLabel.isUserInteractionEnabled = true
        expandedContainerView.addSubview(descriptionLabel)

        let headerMenu = UIContextMenuInteraction(delegate: self)
        headerTapButton.addInteraction(headerMenu)
        headerMenuInteraction = headerMenu

        let descMenu = UIContextMenuInteraction(delegate: self)
        descriptionLabel.addInteraction(descMenu)
        descriptionMenuInteraction = descMenu

        accessibilityIdentifier = "video.detail.summary"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleHeaderTap() {
        guard currentLayout?.canToggle == true else { return }
        Haptics.light()
        onToggleExpand?()
    }

    func configure(
        layout: VideoDetailNativeInfoMeasuredLayout,
        contentSizeCategory: UIContentSizeCategory,
        animatedChevron: Bool,
        onToggleExpand: @escaping () -> Void,
        onURLTap: @escaping (URL) -> Void
    ) {
        let wasExpanded = currentLayout?.isExpanded
        currentLayout = layout
        self.onToggleExpand = onToggleExpand
        self.onURLTap = onURLTap

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let caption2Font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)

        if !layout.isResolved {
            headerTapButton.isUserInteractionEnabled = false
            headerTapButton.isAccessibilityElement = false
            chevronImageView.isHidden = true
            metadataLabel.isHidden = true
            expandedContainerView.isHidden = true

            if let titleAttr = layout.titleAttributedText {
                titleLabel.isHidden = false
                titleLabel.numberOfLines = layout.isExpanded ? 0 : VideoDetailOverviewMetadataPolicy.collapsedTitleLineLimit
                titleLabel.attributedText = titleAttr
                titleSkeletonView.isHidden = true
            } else {
                titleLabel.isHidden = true
                titleSkeletonView.isHidden = false
            }
            metaSkeleton1.isHidden = false
            metaSkeleton2.isHidden = false
            metaSkeleton3.isHidden = false
            setNeedsLayout()
            return
        }

        titleSkeletonView.isHidden = true
        metaSkeleton1.isHidden = true
        metaSkeleton2.isHidden = true
        metaSkeleton3.isHidden = true

        headerTapButton.isUserInteractionEnabled = true
        headerTapButton.isAccessibilityElement = layout.canToggle
        headerTapButton.accessibilityTraits = layout.canToggle ? .button : .staticText
        headerTapButton.accessibilityLabel = layout.headerAccessibilityLabel
        headerTapButton.accessibilityIdentifier = layout.canToggle ? "ui.videoDetail.info.expandToggle" : nil

        titleLabel.isHidden = false
        titleLabel.numberOfLines = layout.isExpanded ? 0 : VideoDetailOverviewMetadataPolicy.collapsedTitleLineLimit
        titleLabel.attributedText = layout.titleAttributedText

        chevronImageView.isHidden = !layout.canToggle
        if layout.canToggle {
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: captionFont.pointSize, weight: .semibold)
            chevronImageView.image = UIImage(systemName: "chevron.down", withConfiguration: symbolConfig)
            let targetTransform = layout.isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
            if animatedChevron, wasExpanded != nil, wasExpanded != layout.isExpanded,
                !UIAccessibility.isReduceMotionEnabled
            {
                UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                    self.chevronImageView.transform = targetTransform
                }
            } else {
                chevronImageView.transform = targetTransform
            }
        }

        metadataLabel.isHidden = false
        metadataLabel.attributedText = layout.metadataAttributedText

        expandedContainerView.isHidden = !layout.showsExpandedContent
        if layout.showsExpandedContent {
            chargingChipView.isHidden = !layout.showsChargingChip
            if layout.showsChargingChip {
                let boltConfig = UIImage.SymbolConfiguration(pointSize: caption2Font.pointSize, weight: .semibold)
                chargingChipIcon.image = UIImage(systemName: "bolt.fill", withConfiguration: boltConfig)
                chargingChipLabel.font = captionFont
            }
            descriptionLabel.isHidden = !layout.showsDescription
            if layout.showsDescription {
                descriptionLabel.attributedText = layout.descriptionAttributedText
                descriptionLabel.preferredMaxLayoutWidth = layout.contentWidth
                descriptionLabel.onLinkTap = { [weak self] url in self?.onURLTap?(url) }
            }
        } else {
            descriptionLabel.onLinkTap = nil
        }

        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout else { return }
        let x = layout.inset
        let contentW = layout.contentWidth

        headerTapButton.frame = CGRect(x: x, y: 0, width: contentW, height: layout.headerHeight)
        if !layout.isResolved {
            if !titleLabel.isHidden {
                titleLabel.frame = CGRect(x: 0, y: 0, width: contentW, height: layout.titleHeight)
            } else {
                titleSkeletonView.frame = CGRect(x: x, y: 0, width: contentW, height: 18)
            }
            let chipY = layout.metadataY + (24 - 11) * 0.5
            metaSkeleton1.frame = CGRect(x: x, y: chipY, width: 72, height: 11)
            metaSkeleton2.frame = CGRect(x: metaSkeleton1.frame.maxX + 8, y: chipY, width: 84, height: 11)
            metaSkeleton3.frame = CGRect(x: metaSkeleton2.frame.maxX + 8, y: chipY, width: 58, height: 11)
            return
        }

        titleLabel.frame = CGRect(x: 0, y: 0, width: layout.titleWidth, height: layout.titleHeight)
        if !chevronImageView.isHidden {
            chevronImageView.frame = CGRect(x: contentW - 24, y: 0, width: 24, height: 22)
        }
        metadataLabel.frame = CGRect(x: 0, y: layout.metadataY, width: contentW, height: layout.metadataHeight)

        if layout.showsExpandedContent {
            let expandedTop = layout.headerHeight + VideoDetailNativeInfoLayoutCalculator.headerExpandedSpacing
            let expandedHeight = max(layout.totalHeight - VideoDetailNativeInfoLayoutCalculator.bottomSpacingBridge - expandedTop, 0)
            expandedContainerView.frame = CGRect(x: x, y: expandedTop, width: contentW, height: expandedHeight)

            if layout.showsChargingChip {
                chargingChipView.frame = CGRect(
                    x: 0, y: 0, width: layout.chargingChipWidth, height: layout.chargingChipHeight)
                chargingChipView.layer.cornerRadius = layout.chargingChipHeight * 0.5
                chargingChipIcon.frame = CGRect(x: 9, y: (layout.chargingChipHeight - 12) * 0.5, width: 12, height: 12)
                chargingChipLabel.frame = CGRect(
                    x: chargingChipIcon.frame.maxX + 4, y: 0,
                    width: max(layout.chargingChipWidth - 9 - 12 - 4 - 9, 1), height: layout.chargingChipHeight)
            }
            if layout.showsDescription {
                let localDescY = max(layout.descriptionY - expandedTop, 0)
                descriptionLabel.frame = CGRect(x: 0, y: localDescY, width: contentW, height: layout.descriptionHeight)
            }
        }
    }

    // MARK: - UIContextMenuInteractionDelegate

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let layout = currentLayout, layout.isResolved else { return nil }
        let title: String
        let copyText: String
        if interaction === descriptionMenuInteraction {
            guard layout.showsDescription, !layout.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            title = "复制简介"
            copyText = layout.descriptionText
        } else {
            guard !layout.titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            title = "复制标题"
            copyText = layout.titleText
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copyAction = UIAction(title: title, image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = copyText
                Haptics.success()
                UIAccessibility.post(notification: .announcement, argument: "已\(title)")
            }
            return UIMenu(title: "", children: [copyAction])
        }
    }
}

struct VideoDetailNativeExpandedDescriptionLayout {
    let totalHeight: CGFloat
    let inset: CGFloat
    let contentWidth: CGFloat
    let hasContent: Bool
    let showsChargingChip: Bool
    let chargingChipWidth: CGFloat
    let chargingChipHeight: CGFloat
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let descriptionAttributedText: NSAttributedString?
    let descriptionText: String
}

@MainActor enum VideoDetailNativeExpandedDescriptionLayoutCalculator {
    static let topPadding: CGFloat = 0
    static let bottomPadding: CGFloat = 0

    static func measure(
        store: VideoDetailDescriptionRenderStore,
        layoutWidth: CGFloat,
        standardHorizontalInset: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        appThemeTintColor: UIColor,
        timestampDurationLimitSeconds: Int?
    ) -> VideoDetailNativeExpandedDescriptionLayout {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let contentWidth = max(PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset), 1)
        guard store.hasResolvedDetailMetadata else {
            return VideoDetailNativeExpandedDescriptionLayout(
                totalHeight: 0, inset: inset, contentWidth: contentWidth, hasContent: false,
                showsChargingChip: false, chargingChipWidth: 0, chargingChipHeight: 0,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                descriptionAttributedText: nil, descriptionText: "")
        }
        let presentation = VideoDetailInfoPresentation(store: store, isExpanded: true)
        guard presentation.hasExpandedContent else {
            return VideoDetailNativeExpandedDescriptionLayout(
                totalHeight: 0, inset: inset, contentWidth: contentWidth, hasContent: false,
                showsChargingChip: false, chargingChipWidth: 0, chargingChipHeight: 0,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                descriptionAttributedText: nil, descriptionText: "")
        }

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let expanded = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: presentation.isChargingExclusive,
            hasDescriptionContent: presentation.hasDescriptionContent,
            descriptionText: presentation.descriptionText,
            startY: topPadding,
            contentWidth: contentWidth,
            captionFont: captionFont,
            contentSizeCategory: contentSizeCategory,
            appThemeTintColor: appThemeTintColor,
            timestampDurationLimitSeconds: timestampDurationLimitSeconds
        )

        return VideoDetailNativeExpandedDescriptionLayout(
            totalHeight: ceil(expanded.endY + bottomPadding), inset: inset, contentWidth: contentWidth, hasContent: true,
            showsChargingChip: expanded.showsChargingChip, chargingChipWidth: expanded.chargingChipWidth,
            chargingChipHeight: expanded.chargingChipHeight, showsDescription: expanded.showsDescription,
            descriptionY: expanded.descriptionY, descriptionHeight: expanded.descriptionHeight,
            descriptionAttributedText: expanded.descriptionAttributedText,
            descriptionText: presentation.descriptionText)
    }
}

@MainActor final class VideoDetailExpandedDescriptionCollectionViewCell: UICollectionViewCell,
    UIContextMenuInteractionDelegate
{
    private let chargingChipView = UIView()
    private let chargingChipIcon = UIImageView()
    private let chargingChipLabel = UILabel()
    private let descriptionLabel = BiliInteractiveAttributedLabel()
    private var currentLayout: VideoDetailNativeExpandedDescriptionLayout?
    private var onURLTap: ((URL) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let bg = UIColor(VideoDetailTheme.background)
        backgroundColor = bg
        contentView.backgroundColor = bg
        contentView.clipsToBounds = true

        chargingChipView.backgroundColor = UIColor(Color(uiColor: .secondarySystemFill).opacity(0.65))
        chargingChipView.clipsToBounds = true
        contentView.addSubview(chargingChipView)

        chargingChipIcon.tintColor = UIColor(CommentPalette.secondaryMeta)
        chargingChipIcon.contentMode = .scaleAspectFit
        chargingChipView.addSubview(chargingChipIcon)

        chargingChipLabel.text = "充电专属"
        chargingChipLabel.textColor = UIColor(CommentPalette.secondaryMeta)
        chargingChipLabel.numberOfLines = 1
        chargingChipView.addSubview(chargingChipLabel)

        descriptionLabel.backgroundColor = bg
        descriptionLabel.isOpaque = true
        descriptionLabel.numberOfLines = 0
        descriptionLabel.lineBreakMode = .byWordWrapping
        descriptionLabel.isUserInteractionEnabled = true
        contentView.addSubview(descriptionLabel)

        descriptionLabel.addInteraction(UIContextMenuInteraction(delegate: self))
        accessibilityIdentifier = "video.detail.expandedDescription"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        layout: VideoDetailNativeExpandedDescriptionLayout,
        contentSizeCategory: UIContentSizeCategory,
        onURLTap: @escaping (URL) -> Void
    ) {
        currentLayout = layout
        self.onURLTap = onURLTap

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let caption2Font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)

        chargingChipView.isHidden = !layout.showsChargingChip
        if layout.showsChargingChip {
            let boltConfig = UIImage.SymbolConfiguration(pointSize: caption2Font.pointSize, weight: .semibold)
            chargingChipIcon.image = UIImage(systemName: "bolt.fill", withConfiguration: boltConfig)
            chargingChipLabel.font = captionFont
        }

        descriptionLabel.isHidden = !layout.showsDescription
        if layout.showsDescription {
            descriptionLabel.attributedText = layout.descriptionAttributedText
            descriptionLabel.preferredMaxLayoutWidth = layout.contentWidth
            descriptionLabel.onLinkTap = { [weak self] url in self?.onURLTap?(url) }
        } else {
            descriptionLabel.onLinkTap = nil
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout, layout.hasContent else { return }
        let x = layout.inset
        if layout.showsChargingChip {
            chargingChipView.frame = CGRect(
                x: x, y: VideoDetailNativeExpandedDescriptionLayoutCalculator.topPadding,
                width: layout.chargingChipWidth, height: layout.chargingChipHeight)
            chargingChipView.layer.cornerRadius = layout.chargingChipHeight * 0.5
            chargingChipIcon.frame = CGRect(x: 9, y: (layout.chargingChipHeight - 12) * 0.5, width: 12, height: 12)
            chargingChipLabel.frame = CGRect(
                x: chargingChipIcon.frame.maxX + 4, y: 0,
                width: max(layout.chargingChipWidth - 9 - 12 - 4 - 9, 1), height: layout.chargingChipHeight)
        }
        if layout.showsDescription {
            descriptionLabel.frame = CGRect(
                x: x, y: layout.descriptionY, width: layout.contentWidth, height: layout.descriptionHeight)
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let layout = currentLayout, layout.showsDescription,
            !layout.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let copyText = layout.descriptionText
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copyAction = UIAction(title: "复制简介", image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = copyText
                Haptics.success()
                UIAccessibility.post(notification: .announcement, argument: "已复制简介")
            }
            return UIMenu(title: "", children: [copyAction])
        }
    }
}
