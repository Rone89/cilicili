import SwiftUI
import UIKit

struct VideoDetailNativeInfoSpec {
    let descriptionStore: VideoDetailDescriptionRenderStore
    let defaultExpanded: Bool
    var showsTags: Bool = LibraryStore.defaultShowsVideoDetailTags
    let commentTimestampJumpContext: CommentTimestampJumpContext?
}

struct VideoDetailTagChipLayout: Equatable {
    let tag: VideoTag
    let frame: CGRect
    let iconSystemName: String?
    let iconSize: CGFloat
    let titleText: String
    let accessibilityLabel: String
}

struct VideoDetailTagsFlowLayout: Equatable {
    let chips: [VideoDetailTagChipLayout]
    let totalHeight: CGFloat
    let font: UIFont
    let iconPointSize: CGFloat
    var isEmpty: Bool { chips.isEmpty }
}

@MainActor enum VideoDetailTagsFlowLayoutCalculator {
    static let horizontalSpacing: CGFloat = 8
    static let verticalSpacing: CGFloat = 8
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 6
    static let iconSpacing: CGFloat = 4

    static func iconSystemName(for tag: VideoTag) -> String? {
        switch tag.kind {
        case .bgm: "music.note"
        case .topic: "number"
        case .common: tag.safeJumpHTTPURL != nil ? "arrow.up.right" : nil
        }
    }

    static func accessibilityLabel(for tag: VideoTag) -> String {
        switch tag.kind {
        case .bgm: "音乐标签：\(tag.displayTitle)"
        case .topic: "话题标签：\(tag.displayTitle)"
        case .common: tag.safeJumpHTTPURL != nil ? "活动链接标签：\(tag.displayTitle)" : "视频标签：\(tag.displayTitle)"
        }
    }

    struct TagPrimaryAction: Equatable {
        let url: URL
        let menuTitle: String
        let menuSystemImage: String
        let isNativeTopic: Bool
        var isNativeMusic: Bool = false
    }

    static func resolvedPrimaryAction(for tag: VideoTag) -> TagPrimaryAction? {
        if tag.kind == .bgm {
            if let jumpURL = tag.safeJumpHTTPURL, AppLinkRouter.musicRoute(from: jumpURL) != nil {
                return TagPrimaryAction(
                    url: jumpURL,
                    menuTitle: "打开音乐详情",
                    menuSystemImage: "music.note",
                    isNativeTopic: false,
                    isNativeMusic: true)
            }
            if let musicID = tag.musicID, !musicID.isEmpty,
                let musicURL = AppLinkRouter.canonicalMusicURL(musicID: musicID, musicTitle: tag.copyableTitle)
            {
                return TagPrimaryAction(
                    url: musicURL,
                    menuTitle: "打开音乐详情",
                    menuSystemImage: "music.note",
                    isNativeTopic: false,
                    isNativeMusic: true)
            }
        }
        if tag.kind == .topic {
            if let jumpURL = tag.safeJumpHTTPURL, AppLinkRouter.topicRoute(from: jumpURL) != nil {
                return TagPrimaryAction(
                    url: jumpURL,
                    menuTitle: "打开话题页",
                    menuSystemImage: "number",
                    isNativeTopic: true)
            }
            if let id = tag.tagID, id > 0,
                let fallbackURL = AppLinkRouter.canonicalTopicURL(topicID: id, topicName: tag.displayTitle)
            {
                return TagPrimaryAction(
                    url: fallbackURL,
                    menuTitle: "打开话题页",
                    menuSystemImage: "number",
                    isNativeTopic: true)
            }
        }
        if let jumpURL = tag.safeJumpHTTPURL {
            return TagPrimaryAction(
                url: jumpURL,
                menuTitle: "在浏览器中打开",
                menuSystemImage: "safari",
                isNativeTopic: false)
        }
        return nil
    }

    static func accessibilityHint(for tag: VideoTag) -> String {
        guard let primaryAction = resolvedPrimaryAction(for: tag) else {
            return "轻点搜索此标签，长按查看更多选项"
        }
        if primaryAction.isNativeMusic {
            return "轻点打开音乐详情，长按查看更多选项"
        }
        return primaryAction.isNativeTopic ? "轻点打开话题页，长按查看更多选项" : "轻点打开链接，长按查看更多选项"
    }

    static func measure(
        tags: [VideoTag],
        contentWidth: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> VideoDetailTagsFlowLayout {
        let font = AppTypography.Role.commentMeta.uiFont(contentSizeCategory: contentSizeCategory)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let caption2Font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let iconPointSize = min(max(caption2Font.pointSize, 10), 22)
        guard !tags.isEmpty, contentWidth > 1 else {
            return VideoDetailTagsFlowLayout(chips: [], totalHeight: 0, font: font, iconPointSize: iconPointSize)
        }

        let maxRowWidth = max(contentWidth, 1)
        let chipHeight = ceil(font.lineHeight) + verticalPadding * 2
        let iconBoxSize = ceil(iconPointSize)
        let textAttributes: [NSAttributedString.Key: Any] = [.font: font]

        var chips: [VideoDetailTagChipLayout] = []
        chips.reserveCapacity(tags.count)
        var cursorX: CGFloat = 0
        var cursorY: CGFloat = 0

        for tag in tags {
            let title = tag.displayTitle
            guard !title.isEmpty else { continue }
            let iconName = iconSystemName(for: tag)
            let iconWidth = iconName != nil ? (iconBoxSize + iconSpacing) : 0
            let measuredRect = (title as NSString).boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: textAttributes,
                context: nil)
            let measuredTextWidth = ceil(measuredRect.width) + 1
            let rawChipWidth = horizontalPadding * 2 + iconWidth + measuredTextWidth
            let chipWidth = min(maxRowWidth, max(rawChipWidth, horizontalPadding * 2))

            if cursorX > 0, cursorX + chipWidth > maxRowWidth + 0.01 {
                cursorX = 0
                cursorY += chipHeight + verticalSpacing
            }

            let frame = CGRect(x: cursorX, y: cursorY, width: chipWidth, height: chipHeight)
            chips.append(
                VideoDetailTagChipLayout(
                    tag: tag,
                    frame: frame,
                    iconSystemName: iconName,
                    iconSize: iconBoxSize,
                    titleText: title,
                    accessibilityLabel: accessibilityLabel(for: tag)))
            cursorX += chipWidth + horizontalSpacing
        }

        guard !chips.isEmpty else {
            return VideoDetailTagsFlowLayout(chips: [], totalHeight: 0, font: font, iconPointSize: iconPointSize)
        }
        let totalHeight = ceil(cursorY + chipHeight)
        return VideoDetailTagsFlowLayout(
            chips: chips, totalHeight: totalHeight, font: font, iconPointSize: iconPointSize)
    }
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
    let showsBVIDChip: Bool
    let bvidText: String?
    let bvidChipFrame: CGRect
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let showsTags: Bool
    let tagsY: CGFloat
    let tagsLayout: VideoDetailTagsFlowLayout?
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
    let showsBVIDChip: Bool
    let bvidText: String?
    let bvidChipFrame: CGRect
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let descriptionAttributedText: NSAttributedString?
    let showsTags: Bool
    let tagsY: CGFloat
    let tagsLayout: VideoDetailTagsFlowLayout?
    let endY: CGFloat
}

@MainActor enum VideoDetailExpandedContentLayoutCalculator {
    static let chipHorizontalSpacing: CGFloat = 8
    static let chipVerticalSpacing: CGFloat = 8
    static let chipHorizontalPadding: CGFloat = 9
    static let chipVerticalPadding: CGFloat = 5
    static let chipIconSpacing: CGFloat = 4
    static let chipDescriptionSpacing: CGFloat = 8
    static let contentTagsSpacing: CGFloat = 8

    static func bvidIconSize(contentSizeCategory: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let caption2Font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        return min(max(ceil(caption2Font.pointSize), 12), 20)
    }

    static func measure(
        isChargingExclusive: Bool,
        hasDescriptionContent: Bool,
        descriptionText: String,
        tags: [VideoTag] = [],
        startY: CGFloat,
        contentWidth: CGFloat,
        captionFont: UIFont,
        contentSizeCategory: UIContentSizeCategory,
        appThemeTintColor: UIColor,
        timestampDurationLimitSeconds: Int?,
        bvidText: String? = nil
    ) -> VideoDetailExpandedContentLayout {
        var cursorY = startY
        var showsChargingChip = false
        var chargingChipWidth: CGFloat = 0
        var chargingChipHeight: CGFloat = 0
        var showsBVIDChip = false
        let normalizedBVID = VideoDetailOverviewMetadataPolicy.copyableBVIDText(from: bvidText ?? "")
        var bvidChipFrame: CGRect = .zero
        var showsDescription = false
        var descriptionY: CGFloat = 0
        var descriptionHeight: CGFloat = 0
        var descriptionAttr: NSAttributedString?
        var showsTags = false
        var tagsY: CGFloat = 0
        var tagsLayout: VideoDetailTagsFlowLayout?

        if isChargingExclusive {
            showsChargingChip = true
            let textWidth = ceil(("充电专属" as NSString).size(withAttributes: [.font: captionFont]).width)
            chargingChipWidth = min(contentWidth, chipHorizontalPadding + 12 + chipIconSpacing + textWidth + chipHorizontalPadding)
            chargingChipHeight = ceil(captionFont.lineHeight) + chipVerticalPadding * 2
            cursorY = startY + chargingChipHeight
        }
        if let normalizedBVID {
            showsBVIDChip = true
            let bvidFont = VideoDetailNativeInfoLayoutCalculator.monospacedDigitFont(from: captionFont)
            let iconSize = bvidIconSize(contentSizeCategory: contentSizeCategory)
            let textWidth = ceil((normalizedBVID as NSString).size(withAttributes: [.font: bvidFont]).width) + 1
            let bvidChipWidth = min(
                contentWidth,
                chipHorizontalPadding + iconSize + chipIconSpacing + textWidth + chipHorizontalPadding)
            let bvidChipHeight = ceil(bvidFont.lineHeight) + chipVerticalPadding * 2
            if showsChargingChip {
                let candidateX = chargingChipWidth + chipHorizontalSpacing
                if candidateX + bvidChipWidth <= contentWidth + 0.01 {
                    bvidChipFrame = CGRect(x: candidateX, y: startY, width: bvidChipWidth, height: bvidChipHeight)
                    cursorY = startY + max(chargingChipHeight, bvidChipHeight)
                } else {
                    let wrappedY = startY + chargingChipHeight + chipVerticalSpacing
                    bvidChipFrame = CGRect(x: 0, y: wrappedY, width: bvidChipWidth, height: bvidChipHeight)
                    cursorY = wrappedY + bvidChipHeight
                }
            } else {
                bvidChipFrame = CGRect(x: 0, y: startY, width: bvidChipWidth, height: bvidChipHeight)
                cursorY = startY + bvidChipHeight
            }
        }
        let hasAnyTopChip = showsChargingChip || showsBVIDChip
        if hasDescriptionContent {
            if hasAnyTopChip { cursorY += chipDescriptionSpacing }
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
        if !tags.isEmpty {
            let measuredTags = VideoDetailTagsFlowLayoutCalculator.measure(
                tags: tags, contentWidth: contentWidth, contentSizeCategory: contentSizeCategory)
            if !measuredTags.isEmpty {
                if hasAnyTopChip || showsDescription { cursorY += contentTagsSpacing }
                showsTags = true
                tagsY = cursorY
                tagsLayout = measuredTags
                cursorY += measuredTags.totalHeight
            }
        }

        return VideoDetailExpandedContentLayout(
            showsChargingChip: showsChargingChip,
            chargingChipWidth: chargingChipWidth,
            chargingChipHeight: chargingChipHeight,
            showsBVIDChip: showsBVIDChip,
            bvidText: normalizedBVID,
            bvidChipFrame: bvidChipFrame,
            showsDescription: showsDescription,
            descriptionY: descriptionY,
            descriptionHeight: descriptionHeight,
            descriptionAttributedText: descriptionAttr,
            showsTags: showsTags,
            tagsY: tagsY,
            tagsLayout: tagsLayout,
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
        showsTags: Bool? = nil,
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
                showsBVIDChip: false, bvidText: nil, bvidChipFrame: .zero,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                showsTags: false, tagsY: 0, tagsLayout: nil, titleAttributedText: titleAttr,
                metadataAttributedText: nil, descriptionAttributedText: nil, titleText: store.titleText,
                descriptionText: "", headerAccessibilityLabel: store.titleText)
        }

        let allowsCollapse = !defaultExpanded
        let effectiveExpanded = !allowsCollapse || isExpanded
        let presentation = VideoDetailInfoPresentation(
            store: store, isExpanded: effectiveExpanded, showsTags: showsTags)
        _ = isDuoUnfoldedInnerDisplay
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
            presentation: presentation, hidesOwnerInMetadata: true,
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
                    tags: presentation.visibleTags,
                    startY: headerHeight + headerExpandedSpacing,
                    contentWidth: contentWidth,
                    captionFont: captionFont,
                    contentSizeCategory: contentSizeCategory,
                    appThemeTintColor: appThemeTintColor,
                    timestampDurationLimitSeconds: timestampDurationLimitSeconds,
                    bvidText: presentation.copyableBVID
                )
            } else {
                VideoDetailExpandedContentLayout(
                    showsChargingChip: false, chargingChipWidth: 0, chargingChipHeight: 0,
                    showsBVIDChip: false, bvidText: nil, bvidChipFrame: .zero,
                    showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                    descriptionAttributedText: nil, showsTags: false, tagsY: 0, tagsLayout: nil, endY: headerHeight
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
            showsBVIDChip: expanded.showsBVIDChip, bvidText: expanded.bvidText, bvidChipFrame: expanded.bvidChipFrame,
            showsDescription: expanded.showsDescription, descriptionY: expanded.descriptionY,
            descriptionHeight: expanded.descriptionHeight, showsTags: expanded.showsTags,
            tagsY: expanded.tagsY, tagsLayout: expanded.tagsLayout, titleAttributedText: titleAttr,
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

    static func monospacedDigitFont(from font: UIFont) -> UIFont {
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

@MainActor private final class VideoDetailBVIDChipButton: UIButton {
    private let iconImageView = UIImageView()
    private let titleTextLabel = UILabel()
    private var bvid: String?
    private var iconSize: CGFloat = 12
    private var onCopyBVID: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemFill
        layer.cornerCurve = .continuous
        clipsToBounds = true

        iconImageView.contentMode = .scaleAspectFit
        iconImageView.tintColor = UIColor(CommentPalette.secondaryMeta)
        iconImageView.isUserInteractionEnabled = false
        iconImageView.isAccessibilityElement = false
        addSubview(iconImageView)

        titleTextLabel.textColor = UIColor(CommentPalette.secondaryMeta)
        titleTextLabel.numberOfLines = 1
        titleTextLabel.lineBreakMode = .byTruncatingTail
        titleTextLabel.isUserInteractionEnabled = false
        titleTextLabel.isAccessibilityElement = false
        addSubview(titleTextLabel)

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "video.detail.intro.copyBVID"
        accessibilityHint = "轻点复制 BV 号"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? .secondarySystemFill : .tertiarySystemFill
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return false }
        return bounds.insetBy(dx: -4, dy: -4).contains(point)
    }

    func configure(
        bvid: String?,
        captionFont: UIFont,
        iconPointSize: CGFloat,
        iconSize: CGFloat,
        onCopyBVID: @escaping (String) -> Void
    ) {
        guard let bvid, !bvid.isEmpty else {
            self.bvid = nil
            self.onCopyBVID = nil
            isHidden = true
            return
        }
        self.bvid = bvid
        self.iconSize = iconSize
        self.onCopyBVID = onCopyBVID
        isHidden = false

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: iconPointSize, weight: .semibold)
        iconImageView.image = UIImage(systemName: "doc.on.doc", withConfiguration: symbolConfig)
        titleTextLabel.font = VideoDetailNativeInfoLayoutCalculator.monospacedDigitFont(from: captionFont)
        titleTextLabel.text = bvid
        accessibilityLabel = "复制 BV 号，\(bvid)"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        let hPad = VideoDetailExpandedContentLayoutCalculator.chipHorizontalPadding
        let iconSpacing = VideoDetailExpandedContentLayoutCalculator.chipIconSpacing
        iconImageView.frame = CGRect(
            x: hPad, y: (bounds.height - iconSize) * 0.5, width: iconSize, height: iconSize)
        let textX = iconImageView.frame.maxX + iconSpacing
        let textWidth = max(bounds.width - textX - hPad, 1)
        titleTextLabel.frame = CGRect(x: textX, y: 0, width: textWidth, height: bounds.height)
    }

    @objc private func handleTap() {
        guard let bvid else { return }
        UIPasteboard.general.string = bvid
        Haptics.success()
        onCopyBVID?(bvid)
    }
}

@MainActor private final class VideoDetailTagChipButton: UIButton {
    private let iconImageView = UIImageView()
    private let titleTextLabel = UILabel()
    private var chipLayout: VideoDetailTagChipLayout?
    private var onTapTag: ((VideoTag) -> Void)?
    private var onCopyTag: ((VideoTag) -> Void)?
    private var onSearchTag: ((VideoTag) -> Void)?
    private var onOpenURLTag: ((URL) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemFill
        layer.cornerCurve = .continuous
        clipsToBounds = true

        iconImageView.contentMode = .scaleAspectFit
        iconImageView.isUserInteractionEnabled = false
        iconImageView.isAccessibilityElement = false
        addSubview(iconImageView)

        titleTextLabel.textColor = .secondaryLabel
        titleTextLabel.numberOfLines = 1
        titleTextLabel.lineBreakMode = .byTruncatingTail
        titleTextLabel.isUserInteractionEnabled = false
        titleTextLabel.isAccessibilityElement = false
        addSubview(titleTextLabel)

        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        isContextMenuInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? .secondarySystemFill : .tertiarySystemFill
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return false }
        let expandX = VideoDetailTagsFlowLayoutCalculator.horizontalSpacing * 0.5
        let expandY = VideoDetailTagsFlowLayoutCalculator.verticalSpacing * 0.5
        return bounds.insetBy(dx: -expandX, dy: -expandY).contains(point)
    }

    func configure(
        chip: VideoDetailTagChipLayout,
        font: UIFont,
        iconPointSize: CGFloat,
        appThemeTintColor: UIColor,
        onTapTag: @escaping (VideoTag) -> Void,
        onCopyTag: @escaping (VideoTag) -> Void,
        onSearchTag: @escaping (VideoTag) -> Void,
        onOpenURLTag: @escaping (URL) -> Void
    ) {
        chipLayout = chip
        self.onTapTag = onTapTag
        self.onCopyTag = onCopyTag
        self.onSearchTag = onSearchTag
        self.onOpenURLTag = onOpenURLTag

        titleTextLabel.font = font
        titleTextLabel.text = chip.titleText

        if let iconName = chip.iconSystemName {
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: iconPointSize, weight: .semibold)
            iconImageView.image = UIImage(systemName: iconName, withConfiguration: symbolConfig)
            iconImageView.tintColor = appThemeTintColor
            iconImageView.isHidden = false
        } else {
            iconImageView.image = nil
            iconImageView.isHidden = true
        }

        accessibilityLabel = chip.accessibilityLabel
        accessibilityHint = VideoDetailTagsFlowLayoutCalculator.accessibilityHint(for: chip.tag)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        let hPad = VideoDetailTagsFlowLayoutCalculator.horizontalPadding
        let iconSpacing = VideoDetailTagsFlowLayoutCalculator.iconSpacing
        let iconSize = chipLayout?.iconSize ?? 12
        var cursorX = hPad
        if !iconImageView.isHidden {
            iconImageView.frame = CGRect(
                x: cursorX, y: (bounds.height - iconSize) * 0.5, width: iconSize, height: iconSize)
            cursorX += iconSize + iconSpacing
        }
        let textWidth = max(bounds.width - cursorX - hPad, 1)
        titleTextLabel.frame = CGRect(x: cursorX, y: 0, width: textWidth, height: bounds.height)
    }

    @objc private func handleTap() {
        guard let tag = chipLayout?.tag else { return }
        Haptics.light()
        onTapTag?(tag)
    }

    private func capsuleTargetedPreview() -> UITargetedPreview? {
        guard !bounds.isEmpty else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height * 0.5)
        return UITargetedPreview(view: self, parameters: parameters)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        capsuleTargetedPreview()
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        capsuleTargetedPreview()
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let tag = chipLayout?.tag else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIAction] = [
                UIAction(title: "复制标签名", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                    self?.onCopyTag?(tag)
                },
                UIAction(title: "搜索此标签", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
                    self?.onSearchTag?(tag)
                },
            ]
            if let primaryAction = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: tag) {
                actions.append(
                    UIAction(
                        title: primaryAction.menuTitle,
                        image: UIImage(systemName: primaryAction.menuSystemImage)
                    ) { [weak self] _ in
                        self?.onOpenURLTag?(primaryAction.url)
                    })
            }
            return UIMenu(title: "", children: actions)
        }
    }
}

/// Flow container with reusable chip button pool and gap-tap interception so tapping whitespace
/// between chips never triggers a parent collapse action.
@MainActor final class VideoDetailTagsFlowContainerView: UIView, UIGestureRecognizerDelegate {
    private var chipButtons: [VideoDetailTagChipButton] = []
    private var currentLayout: VideoDetailTagsFlowLayout?
    private var onURLTap: ((URL) -> Void)?
    private var onTagSearch: ((String) -> Void)?
    private var onToast: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityIdentifier = "video.detail.tags"
        let gapGuard = UITapGestureRecognizer(target: self, action: #selector(handleGapTap))
        gapGuard.cancelsTouchesInView = false
        gapGuard.delegate = self
        addGestureRecognizer(gapGuard)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func handleGapTap() {
        // Intentionally absorbed to prevent accidental collapse gestures when tapping chip gaps.
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let touchedView = touch.view else { return false }
        return touchedView === self
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled, self.point(inside: point, with: event) else {
            return nil
        }
        if let hit = super.hitTest(point, with: event) {
            return hit
        }
        return currentLayout?.isEmpty == false ? self : nil
    }

    func configure(
        layout: VideoDetailTagsFlowLayout?,
        appThemeTintColor: UIColor,
        onURLTap: @escaping (URL) -> Void,
        onTagSearch: @escaping (String) -> Void,
        onToast: ((String) -> Void)? = nil
    ) {
        self.onURLTap = onURLTap
        self.onTagSearch = onTagSearch
        self.onToast = onToast
        guard let layout, !layout.isEmpty else {
            currentLayout = nil
            isHidden = true
            for button in chipButtons { button.isHidden = true }
            return
        }
        currentLayout = layout
        isHidden = false

        let previousButtonCount = chipButtons.count
        while chipButtons.count < layout.chips.count {
            let button = VideoDetailTagChipButton()
            addSubview(button)
            chipButtons.append(button)
        }

        for (index, button) in chipButtons.enumerated() {
            if index < layout.chips.count {
                let chip = layout.chips[index]
                let wasButtonHidden = button.isHidden || index >= previousButtonCount
                button.isHidden = false
                if wasButtonHidden || button.frame.isEmpty {
                    UIView.performWithoutAnimation {
                        button.frame = chip.frame
                        button.layoutIfNeeded()
                    }
                } else {
                    button.frame = chip.frame
                }
                button.configure(
                    chip: chip,
                    font: layout.font,
                    iconPointSize: layout.iconPointSize,
                    appThemeTintColor: appThemeTintColor,
                    onTapTag: { [weak self] tag in
                        guard let self else { return }
                        if let primaryAction = VideoDetailTagsFlowLayoutCalculator.resolvedPrimaryAction(for: tag) {
                            self.onURLTap?(primaryAction.url)
                        } else {
                            self.onTagSearch?(tag.copyableTitle)
                        }
                    },
                    onCopyTag: { [weak self] tag in
                        UIPasteboard.general.string = tag.copyableTitle
                        Haptics.success()
                        if let onToast = self?.onToast {
                            onToast("已复制「\(tag.copyableTitle)」")
                        } else {
                            UIAccessibility.post(notification: .announcement, argument: "已复制标签名")
                        }
                    },
                    onSearchTag: { [weak self] tag in
                        self?.onTagSearch?(tag.copyableTitle)
                    },
                    onOpenURLTag: { [weak self] url in
                        self?.onURLTap?(url)
                    })
            } else {
                button.isHidden = true
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout else { return }
        for (index, chip) in layout.chips.enumerated() where index < chipButtons.count {
            chipButtons[index].frame = chip.frame
        }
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
    private let bvidChipButton = VideoDetailBVIDChipButton()
    private let descriptionLabel = BiliInteractiveAttributedLabel()
    private let tagsFlowView = VideoDetailTagsFlowContainerView()

    private var headerMenuInteraction: UIContextMenuInteraction?
    private var descriptionMenuInteraction: UIContextMenuInteraction?
    private var currentLayout: VideoDetailNativeInfoMeasuredLayout?
    private var onToggleExpand: (() -> Void)?
    private var onURLTap: ((URL) -> Void)?
    private var onTagSearch: ((String) -> Void)?
    private var onToast: ((String) -> Void)?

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

        expandedContainerView.addSubview(bvidChipButton)

        descriptionLabel.backgroundColor = bg
        descriptionLabel.isOpaque = true
        descriptionLabel.numberOfLines = 0
        descriptionLabel.lineBreakMode = .byWordWrapping
        descriptionLabel.isUserInteractionEnabled = true
        expandedContainerView.addSubview(descriptionLabel)

        expandedContainerView.addSubview(tagsFlowView)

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
        appThemeTintColor: UIColor = UIColor(AppThemeTintColor.color(for: LibraryStore.defaultAppTintColorHex)),
        animatedChevron: Bool,
        onToggleExpand: @escaping () -> Void,
        onURLTap: @escaping (URL) -> Void,
        onTagSearch: @escaping (String) -> Void = { _ in },
        onToast: ((String) -> Void)? = nil
    ) {
        let wasExpanded = currentLayout?.isExpanded
        currentLayout = layout
        self.onToggleExpand = onToggleExpand
        self.onURLTap = onURLTap
        self.onTagSearch = onTagSearch
        self.onToast = onToast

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
            bvidChipButton.configure(
                bvid: layout.showsBVIDChip ? layout.bvidText : nil,
                captionFont: captionFont,
                iconPointSize: caption2Font.pointSize,
                iconSize: VideoDetailExpandedContentLayoutCalculator.bvidIconSize(
                    contentSizeCategory: contentSizeCategory),
                onCopyBVID: { [weak self] bvid in
                    if let onToast = self?.onToast {
                        onToast("已复制 \(bvid)")
                    } else {
                        UIAccessibility.post(notification: .announcement, argument: "已复制 \(bvid)")
                    }
                })
            descriptionLabel.isHidden = !layout.showsDescription
            if layout.showsDescription {
                descriptionLabel.attributedText = layout.descriptionAttributedText
                descriptionLabel.preferredMaxLayoutWidth = layout.contentWidth
                descriptionLabel.onLinkTap = { [weak self] url in self?.onURLTap?(url) }
            }
            let tagsFlowWasHiddenOrEmpty = tagsFlowView.isHidden || tagsFlowView.frame.isEmpty
            tagsFlowView.configure(
                layout: layout.showsTags ? layout.tagsLayout : nil,
                appThemeTintColor: appThemeTintColor,
                onURLTap: { [weak self] url in self?.onURLTap?(url) },
                onTagSearch: { [weak self] keyword in self?.onTagSearch?(keyword) },
                onToast: onToast)
            if layout.showsTags, let tagsLayout = layout.tagsLayout, tagsFlowWasHiddenOrEmpty {
                let expandedTop = layout.headerHeight + VideoDetailNativeInfoLayoutCalculator.headerExpandedSpacing
                let localTagsY = max(layout.tagsY - expandedTop, 0)
                UIView.performWithoutAnimation {
                    if expandedContainerView.frame.width < 1 {
                        let expandedHeight = max(
                            layout.totalHeight - VideoDetailNativeInfoLayoutCalculator.bottomSpacingBridge - expandedTop,
                            0)
                        expandedContainerView.frame = CGRect(
                            x: layout.inset, y: expandedTop, width: layout.contentWidth, height: expandedHeight)
                    }
                    tagsFlowView.frame = CGRect(
                        x: 0, y: localTagsY, width: layout.contentWidth, height: tagsLayout.totalHeight)
                    tagsFlowView.layoutIfNeeded()
                }
            }
        } else {
            bvidChipButton.configure(
                bvid: nil, captionFont: captionFont, iconPointSize: caption2Font.pointSize, iconSize: 12,
                onCopyBVID: { _ in })
            descriptionLabel.onLinkTap = nil
            tagsFlowView.configure(
                layout: nil, appThemeTintColor: appThemeTintColor, onURLTap: { _ in }, onTagSearch: { _ in },
                onToast: nil)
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
            if layout.showsBVIDChip {
                let localBVIDY = max(layout.bvidChipFrame.minY - expandedTop, 0)
                bvidChipButton.frame = CGRect(
                    x: layout.bvidChipFrame.minX, y: localBVIDY,
                    width: layout.bvidChipFrame.width, height: layout.bvidChipFrame.height)
            }
            if layout.showsDescription {
                let localDescY = max(layout.descriptionY - expandedTop, 0)
                descriptionLabel.frame = CGRect(x: 0, y: localDescY, width: contentW, height: layout.descriptionHeight)
            }
            if layout.showsTags, let tagsLayout = layout.tagsLayout {
                let localTagsY = max(layout.tagsY - expandedTop, 0)
                tagsFlowView.frame = CGRect(x: 0, y: localTagsY, width: contentW, height: tagsLayout.totalHeight)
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
    let showsBVIDChip: Bool
    let bvidText: String?
    let bvidChipFrame: CGRect
    let showsDescription: Bool
    let descriptionY: CGFloat
    let descriptionHeight: CGFloat
    let descriptionAttributedText: NSAttributedString?
    let showsTags: Bool
    let tagsY: CGFloat
    let tagsLayout: VideoDetailTagsFlowLayout?
    let descriptionText: String
}

@MainActor enum VideoDetailNativeExpandedDescriptionLayoutCalculator {
    static let topPadding: CGFloat = 0
    static let bottomPadding: CGFloat = 0

    static func measure(
        store: VideoDetailDescriptionRenderStore,
        showsTags: Bool? = nil,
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
                showsBVIDChip: false, bvidText: nil, bvidChipFrame: .zero,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                descriptionAttributedText: nil, showsTags: false, tagsY: 0, tagsLayout: nil, descriptionText: "")
        }
        let presentation = VideoDetailInfoPresentation(store: store, isExpanded: true, showsTags: showsTags)
        guard presentation.hasExpandedContent else {
            return VideoDetailNativeExpandedDescriptionLayout(
                totalHeight: 0, inset: inset, contentWidth: contentWidth, hasContent: false,
                showsChargingChip: false, chargingChipWidth: 0, chargingChipHeight: 0,
                showsBVIDChip: false, bvidText: nil, bvidChipFrame: .zero,
                showsDescription: false, descriptionY: 0, descriptionHeight: 0,
                descriptionAttributedText: nil, showsTags: false, tagsY: 0, tagsLayout: nil, descriptionText: "")
        }

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let expanded = VideoDetailExpandedContentLayoutCalculator.measure(
            isChargingExclusive: presentation.isChargingExclusive,
            hasDescriptionContent: presentation.hasDescriptionContent,
            descriptionText: presentation.descriptionText,
            tags: presentation.visibleTags,
            startY: topPadding,
            contentWidth: contentWidth,
            captionFont: captionFont,
            contentSizeCategory: contentSizeCategory,
            appThemeTintColor: appThemeTintColor,
            timestampDurationLimitSeconds: timestampDurationLimitSeconds,
            bvidText: presentation.copyableBVID
        )

        return VideoDetailNativeExpandedDescriptionLayout(
            totalHeight: ceil(expanded.endY + bottomPadding), inset: inset, contentWidth: contentWidth, hasContent: true,
            showsChargingChip: expanded.showsChargingChip, chargingChipWidth: expanded.chargingChipWidth,
            chargingChipHeight: expanded.chargingChipHeight,
            showsBVIDChip: expanded.showsBVIDChip, bvidText: expanded.bvidText, bvidChipFrame: expanded.bvidChipFrame,
            showsDescription: expanded.showsDescription,
            descriptionY: expanded.descriptionY, descriptionHeight: expanded.descriptionHeight,
            descriptionAttributedText: expanded.descriptionAttributedText,
            showsTags: expanded.showsTags, tagsY: expanded.tagsY, tagsLayout: expanded.tagsLayout,
            descriptionText: presentation.descriptionText)
    }
}

@MainActor final class VideoDetailExpandedDescriptionCollectionViewCell: UICollectionViewCell,
    UIContextMenuInteractionDelegate
{
    private let chargingChipView = UIView()
    private let chargingChipIcon = UIImageView()
    private let chargingChipLabel = UILabel()
    private let bvidChipButton = VideoDetailBVIDChipButton()
    private let descriptionLabel = BiliInteractiveAttributedLabel()
    private let tagsFlowView = VideoDetailTagsFlowContainerView()
    private var currentLayout: VideoDetailNativeExpandedDescriptionLayout?
    private var onURLTap: ((URL) -> Void)?
    private var onTagSearch: ((String) -> Void)?
    private var onToast: ((String) -> Void)?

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

        contentView.addSubview(bvidChipButton)

        descriptionLabel.backgroundColor = bg
        descriptionLabel.isOpaque = true
        descriptionLabel.numberOfLines = 0
        descriptionLabel.lineBreakMode = .byWordWrapping
        descriptionLabel.isUserInteractionEnabled = true
        contentView.addSubview(descriptionLabel)

        contentView.addSubview(tagsFlowView)

        descriptionLabel.addInteraction(UIContextMenuInteraction(delegate: self))
        accessibilityIdentifier = "video.detail.expandedDescription"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        layout: VideoDetailNativeExpandedDescriptionLayout,
        contentSizeCategory: UIContentSizeCategory,
        appThemeTintColor: UIColor = UIColor(AppThemeTintColor.color(for: LibraryStore.defaultAppTintColorHex)),
        onURLTap: @escaping (URL) -> Void,
        onTagSearch: @escaping (String) -> Void = { _ in },
        onToast: ((String) -> Void)? = nil
    ) {
        currentLayout = layout
        self.onURLTap = onURLTap
        self.onTagSearch = onTagSearch
        self.onToast = onToast

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let caption2Font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)

        chargingChipView.isHidden = !layout.showsChargingChip
        if layout.showsChargingChip {
            let boltConfig = UIImage.SymbolConfiguration(pointSize: caption2Font.pointSize, weight: .semibold)
            chargingChipIcon.image = UIImage(systemName: "bolt.fill", withConfiguration: boltConfig)
            chargingChipLabel.font = captionFont
        }
        bvidChipButton.configure(
            bvid: layout.showsBVIDChip ? layout.bvidText : nil,
            captionFont: captionFont,
            iconPointSize: caption2Font.pointSize,
            iconSize: VideoDetailExpandedContentLayoutCalculator.bvidIconSize(
                contentSizeCategory: contentSizeCategory),
            onCopyBVID: { [weak self] bvid in
                if let onToast = self?.onToast {
                    onToast("已复制 \(bvid)")
                } else {
                    UIAccessibility.post(notification: .announcement, argument: "已复制 \(bvid)")
                }
            })

        descriptionLabel.isHidden = !layout.showsDescription
        if layout.showsDescription {
            descriptionLabel.attributedText = layout.descriptionAttributedText
            descriptionLabel.preferredMaxLayoutWidth = layout.contentWidth
            descriptionLabel.onLinkTap = { [weak self] url in self?.onURLTap?(url) }
        } else {
            descriptionLabel.onLinkTap = nil
        }

        let tagsFlowWasHiddenOrEmpty = tagsFlowView.isHidden || tagsFlowView.frame.isEmpty
        tagsFlowView.configure(
            layout: layout.showsTags ? layout.tagsLayout : nil,
            appThemeTintColor: appThemeTintColor,
            onURLTap: { [weak self] url in self?.onURLTap?(url) },
            onTagSearch: { [weak self] keyword in self?.onTagSearch?(keyword) },
            onToast: onToast)
        if layout.showsTags, let tagsLayout = layout.tagsLayout, tagsFlowWasHiddenOrEmpty {
            UIView.performWithoutAnimation {
                tagsFlowView.frame = CGRect(
                    x: layout.inset, y: layout.tagsY, width: layout.contentWidth, height: tagsLayout.totalHeight)
                tagsFlowView.layoutIfNeeded()
            }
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
        if layout.showsBVIDChip {
            bvidChipButton.frame = CGRect(
                x: x + layout.bvidChipFrame.minX, y: layout.bvidChipFrame.minY,
                width: layout.bvidChipFrame.width, height: layout.bvidChipFrame.height)
        }
        if layout.showsDescription {
            descriptionLabel.frame = CGRect(
                x: x, y: layout.descriptionY, width: layout.contentWidth, height: layout.descriptionHeight)
        }
        if layout.showsTags, let tagsLayout = layout.tagsLayout {
            tagsFlowView.frame = CGRect(x: x, y: layout.tagsY, width: layout.contentWidth, height: tagsLayout.totalHeight)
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
