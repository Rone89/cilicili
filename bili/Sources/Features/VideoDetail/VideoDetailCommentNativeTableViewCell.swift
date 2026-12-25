import Combine
import SwiftUI
import UIKit

struct VideoDetailCommentNativeTypographyCache {
    let contentSizeCategory: UIContentSizeCategory
    let authorFont: UIFont
    let metaFont: UIFont
    let bodyFont: UIFont
    let bodyEmoteSize: CGFloat
    let replyBodyFont: UIFont
    let replyNameFont: UIFont
    let replyEmoteSize: CGFloat
    let replyActionFont: UIFont
    let replyChevronPointSize: CGFloat
    let likeFont: UIFont
    let likeSymbolPointSize: CGFloat
    let captionFont: UIFont
    let captionMediumFont: UIFont
    let caption2Font: UIFont
    let caption2MediumFont: UIFont
    let caption2SemiboldFont: UIFont
    let plusBadgeFont: UIFont

    init(contentSizeCategory: UIContentSizeCategory) {
        self.contentSizeCategory = contentSizeCategory
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        authorFont = AppTypography.Role.commentAuthor.uiFont(contentSizeCategory: contentSizeCategory)
        metaFont = Self.monospacedDigitFont(
            from: AppTypography.Role.commentMeta.uiFont(contentSizeCategory: contentSizeCategory))
        bodyFont = AppTypography.Role.commentBody.uiFont(contentSizeCategory: contentSizeCategory)
        bodyEmoteSize = 21 * bodyFont.pointSize / AppTypography.Role.commentBody.pointSize
        replyBodyFont = AppTypography.Role.metadata.uiFont(contentSizeCategory: contentSizeCategory)
        replyNameFont = AppTypography.Role.commentPreviewAuthor.uiFont(contentSizeCategory: contentSizeCategory)
        replyEmoteSize = 18 * replyBodyFont.pointSize / AppTypography.Role.metadata.pointSize

        let footnoteBase = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits)
        replyActionFont = Self.monospacedDigitFont(
            from: UIFont.systemFont(ofSize: footnoteBase.pointSize, weight: .medium))

        let captionBase = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        captionFont = captionBase
        captionMediumFont = UIFont.systemFont(ofSize: captionBase.pointSize, weight: .medium)
        likeFont = Self.monospacedDigitFont(from: captionMediumFont)
        likeSymbolPointSize = max(captionBase.pointSize - 1, 10)

        let caption2Base = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        caption2Font = caption2Base
        caption2MediumFont = UIFont.systemFont(ofSize: caption2Base.pointSize, weight: .medium)
        caption2SemiboldFont = UIFont.systemFont(ofSize: caption2Base.pointSize, weight: .semibold)
        replyChevronPointSize = caption2Base.pointSize

        let title3Base = UIFont.preferredFont(forTextStyle: .title3, compatibleWith: traits)
        plusBadgeFont = UIFont.systemFont(ofSize: title3Base.pointSize, weight: .bold)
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

struct VideoDetailCommentNativePictureTileSpec {
    let item: CompactDynamicImageDisplayItem
    let frame: CGRect
    let cornerRadius: CGFloat
    let primaryURL: URL?
    let fallbackURL: URL?
    let targetPixelSize: Int
    let requestKey: String
    let badgeText: String?
    let overflowCountText: String?
    let accessibilityLabel: String
}

struct VideoDetailCommentNativeReplyPreviewSpec {
    let reply: Comment
    let input: BiliEmoteRenderInput
    let attributedText: NSAttributedString
    let missingImageURLs: [URL]
    let lineLimit: Int?
    let frame: CGRect
}

struct VideoDetailCommentNativeChipSpec {
    let title: String
    let textColor: UIColor
    let backgroundColor: UIColor
    let cornerRadius: CGFloat
    let frame: CGRect
    let jumpURL: URL?
}

struct VideoDetailCommentNativeVoteCardSpec {
    let title: String
    let subtitle: String?
    let url: URL?
    let frame: CGRect
}

struct VideoDetailCommentNativeVoteOptionSpec {
    let badgeText: String
    let badgeColor: UIColor
    let descText: String
    let url: URL?
    let frame: CGRect
    let badgeWidth: CGFloat
}

struct VideoDetailCommentNativeMeasuredLayout {
    let commentID: Int
    let totalHeight: CGFloat
    let tableWidth: CGFloat
    let horizontalPadding: CGFloat
    let likeButtonTrailingPadding: CGFloat
    let style: CommentSectionStyle
    let avatarFrame: CGRect
    let contentX: CGFloat
    let bodyFullWidth: CGFloat
    let headerY: CGFloat
    let headerHeight: CGFloat
    let headerMaxX: CGFloat
    let showsUPBadge: Bool
    let showsPinnedBadge: Bool
    let pinnedBadgeSize: CGSize
    let timeText: String
    let timeSize: CGSize
    let bodyInput: BiliEmoteRenderInput
    let bodyAttributedText: NSAttributedString
    let bodyMissingImageURLs: [URL]
    let bodyLineLimit: Int?
    let hasInlineExpandPreview: Bool
    let bodyFrame: CGRect
    let showsTranslationToggle: Bool
    let isTranslated: Bool
    let isTranslationLoading: Bool
    let translationButtonFrame: CGRect
    let voteOptionSpec: VideoDetailCommentNativeVoteOptionSpec?
    let voteCardSpec: VideoDetailCommentNativeVoteCardSpec?
    let chipSpecs: [VideoDetailCommentNativeChipSpec]
    let chipsContainerFrame: CGRect
    let chipsContentWidth: CGFloat
    let totalImageCount: Int
    let mosaicContainerFrame: CGRect
    let mosaicCornerRadius: CGFloat
    let pictureTiles: [VideoDetailCommentNativePictureTileSpec]
    let previewItems: [ZoomyImagePreviewItem]
    let showsReplyContainer: Bool
    let replyContainerFrame: CGRect
    let replyPreviews: [VideoDetailCommentNativeReplyPreviewSpec]
    let showsReplyCountAction: Bool
    let replyCountTitle: String
    let replyCountIsUpReplied: Bool
    let replyCountButtonFrame: CGRect
}

@MainActor enum VideoDetailCommentNativeLayoutCalculator {
    static let verticalPadding: CGFloat = 12
    private static let sizingLabel: UILabel = {
        let label = UILabel()
        return label
    }()
    private static let textHeightCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 600
        return cache
    }()
    static var textHeightCacheHitCountForTesting = 0
    static func clearTextHeightCache() {
        textHeightCache.removeAllObjects()
    }

    static func measure(
        displayItem: VideoDetailCommentDisplayItem,
        isTextExpanded: Bool,
        tableWidth: CGFloat,
        horizontalPadding: CGFloat,
        likeButtonTrailingPadding: CGFloat,
        style: CommentSectionStyle,
        ownerMID: Int?,
        typography: VideoDetailCommentNativeTypographyCache,
        appTintUIColor: UIColor,
        collapseLineLimit: Int,
        inlineReplyExpandThreshold: Int,
        videoDurationSeconds: Int?,
        displayScale: CGFloat
    ) -> VideoDetailCommentNativeMeasuredLayout {
        let comment = displayItem.comment
        let display = displayItem.display
        let topY = verticalPadding
        let avatarSize = CommentRowMetrics.avatarSize
        let avatarFrame = CGRect(x: horizontalPadding, y: topY, width: avatarSize, height: avatarSize)
        let contentX = horizontalPadding + CommentRowMetrics.contentLeadingOffset
        let bodyFullWidth = max(tableWidth - horizontalPadding * 2 - CommentRowMetrics.contentLeadingOffset, 1)
        let headerMaxX = max(contentX + 80, contentX + bodyFullWidth - max(likeButtonTrailingPadding, 0))

        let headerHeight = max(ceil(typography.authorFont.lineHeight), 22)
        let showsUPBadge = display.isVideoUploader(ownerMID: ownerMID)
        let showsPinnedBadge = display.isPinned
        let pinnedBadgeSize: CGSize = {
            guard showsPinnedBadge else { return .zero }
            let textSize = ("置顶" as NSString).size(withAttributes: [.font: typography.caption2SemiboldFont])
            return CGSize(width: ceil(textSize.width) + 10, height: ceil(textSize.height) + 3)
        }()
        let timeSize: CGSize = {
            guard !display.timeText.isEmpty else { return .zero }
            let sz = (display.timeText as NSString).size(withAttributes: [.font: typography.metaFont])
            return CGSize(width: ceil(sz.width), height: ceil(sz.height))
        }()

        let translationEntry =
            comment.canTranslate ? CommentTranslationStore.shared.entry(for: comment.rpid) : nil
        let isTranslated = translationEntry?.showsTranslated == true && translationEntry?.translatedContent != nil
        let isTranslationLoading = translationEntry?.isLoading == true
        let displayedContent = isTranslated ? translationEntry?.translatedContent : comment.content

        let canCollapse = !isTextExpanded && collapseLineLimit > 0
        let effectiveLineLimit: Int? = canCollapse ? collapseLineLimit : nil
        let bodyInput = BiliEmoteRenderInput(
            content: displayedContent,
            inlineEmotes: [:],
            plainText: nil,
            baseFont: typography.bodyFont,
            textColor: CommentPalette.bodyTextUI,
            accentColor: appTintUIColor,
            linkColor: appTintUIColor,
            expandTintColor: appTintUIColor,
            leadingName: nil,
            leadingNameColor: CommentPalette.previewAuthorNameUI,
            leadingNameFont: nil,
            showsLeadingUPBadge: false,
            emoteSize: typography.bodyEmoteSize,
            lineLimit: effectiveLineLimit,
            lineSpacing: CommentTypography.bodyLineSpacing,
            timestampDurationLimitSeconds: videoDurationSeconds)
        let bodyRender = BiliLinkedText.cachedRenderResult(for: bodyInput)
        let inlinePreview: NSAttributedString? = {
            guard canCollapse else { return nil }
            return BiliLinkedText.cachedInlinePreview(
                bodyRender, width: bodyFullWidth, lineLimit: collapseLineLimit, tint: appTintUIColor)
        }()
        let resolvedBodyAttr = inlinePreview ?? bodyRender.attributedString
        let bodyHeightCacheKey =
            inlinePreview != nil ? "\(bodyRender.key)|inline|\(collapseLineLimit)" : bodyRender.key
        let bodyHeight = measureAttributedTextHeight(
            resolvedBodyAttr, width: bodyFullWidth, lineLimit: effectiveLineLimit,
            lineBreakMode: bodyInput.lineBreakMode, lineBreakStrategy: bodyInput.lineBreakStrategy,
            fallbackLineHeight: typography.bodyFont.lineHeight, cacheKey: bodyHeightCacheKey)
        let bodyY = topY + headerHeight + 4
        let bodyFrame = CGRect(x: contentX, y: bodyY, width: bodyFullWidth, height: bodyHeight)
        var cursorY = bodyFrame.maxY

        // Optional Translation Toggle Row
        let showsTranslationToggle = comment.canTranslate
        var translationButtonFrame = CGRect.zero
        if showsTranslationToggle {
            let title = isTranslated ? "查看原文" : "翻译"
            let titleW = ceil((title as NSString).size(withAttributes: [.font: typography.captionMediumFont]).width)
            let btnW = min(bodyFullWidth, 16 + 4 + titleW + 10)
            let btnH = max(ceil(typography.captionMediumFont.lineHeight) + 12, 30)
            translationButtonFrame = CGRect(x: contentX, y: cursorY + 4, width: btnW, height: btnH)
            cursorY = translationButtonFrame.maxY
        }

        // Optional Rich Metadata (Vote Option, Vote Card, UP-Liked & Card Label Chips)
        let trimmedVoteOptionDesc = comment.voteOption?.desc.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasVoteOption = !trimmedVoteOptionDesc.isEmpty
        let embeddedVote = displayedContent?.vote ?? comment.content?.vote
        let hasEmbeddedVote = embeddedVote.map { !$0.title.isEmpty || $0.id > 0 } ?? false
        let showsFallbackUpLikedBadge = comment.isUpLiked && !comment.hasUpLikedCardLabel
        let hasChips = showsFallbackUpLikedBadge || !comment.cardLabels.isEmpty

        var voteOptionSpec: VideoDetailCommentNativeVoteOptionSpec?
        var voteCardSpec: VideoDetailCommentNativeVoteCardSpec?
        var chipSpecs: [VideoDetailCommentNativeChipSpec] = []
        var chipsContainerFrame = CGRect.zero
        var chipsContentWidth: CGFloat = 0

        if hasVoteOption || hasEmbeddedVote || hasChips {
            cursorY += 6
            var addedRichItem = false

            if hasVoteOption, let option = comment.voteOption {
                let (badgeText, badgeColor): (String, UIColor) =
                    switch option.labelKind {
                    case .red: ("红方", .systemPink)
                    case .blue: ("蓝方", .systemBlue)
                    case .unspecified, .plain: ("投票", .secondaryLabel)
                    }
                let badgeW = ceil((badgeText as NSString).size(withAttributes: [.font: typography.caption2SemiboldFont]).width) + 10
                let rowH = max(ceil(typography.captionFont.lineHeight) + 6, 24)
                let url: URL? = {
                    guard let voteID = option.voteID, voteID > 0 else { return nil }
                    return URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(voteID)")
                }()
                let frame = CGRect(x: contentX, y: cursorY, width: bodyFullWidth, height: rowH)
                voteOptionSpec = VideoDetailCommentNativeVoteOptionSpec(
                    badgeText: badgeText, badgeColor: badgeColor, descText: trimmedVoteOptionDesc,
                    url: url, frame: frame, badgeWidth: badgeW)
                cursorY = frame.maxY
                addedRichItem = true
            }

            if hasEmbeddedVote, let vote = embeddedVote {
                if addedRichItem { cursorY += 6 }
                let title = vote.title.isEmpty ? "评论投票" : vote.title
                let subtitle = vote.count.map { "\(BiliFormatters.compactCount($0)) 人参与" }
                let textH = ceil(typography.captionMediumFont.lineHeight)
                    + (subtitle != nil ? ceil(typography.caption2Font.lineHeight) + 1 : 0)
                let cardH = max(textH, 28) + 14
                let url = vote.id > 0 ? URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(vote.id)") : nil
                let frame = CGRect(x: contentX, y: cursorY, width: bodyFullWidth, height: cardH)
                voteCardSpec = VideoDetailCommentNativeVoteCardSpec(
                    title: title, subtitle: subtitle, url: url, frame: frame)
                cursorY = frame.maxY
                addedRichItem = true
            }

            if hasChips {
                if addedRichItem { cursorY += 6 }
                let chipH = ceil(typography.caption2MediumFont.lineHeight) + 5
                var chipX: CGFloat = 0
                if showsFallbackUpLikedBadge {
                    let text = "UP主觉得很赞"
                    let w = ceil((text as NSString).size(withAttributes: [.font: typography.caption2MediumFont]).width) + 14
                    chipSpecs.append(
                        VideoDetailCommentNativeChipSpec(
                            title: text, textColor: CommentPalette.secondaryMetaUI,
                            backgroundColor: .secondarySystemFill, cornerRadius: chipH * 0.5,
                            frame: CGRect(x: chipX, y: 0, width: w, height: chipH), jumpURL: nil))
                    chipX += w + 6
                }
                for cardLabel in comment.cardLabels {
                    let text = cardLabel.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let w = ceil((text as NSString).size(withAttributes: [.font: typography.caption2MediumFont]).width) + 14
                    let jumpURL = cardLabel.jumpURL.flatMap { URL(string: $0.normalizedBiliURL()) }
                    chipSpecs.append(
                        VideoDetailCommentNativeChipSpec(
                            title: text, textColor: appTintUIColor,
                            backgroundColor: appTintUIColor.withAlphaComponent(0.10), cornerRadius: chipH * 0.5,
                            frame: CGRect(x: chipX, y: 0, width: w, height: chipH), jumpURL: jumpURL))
                    chipX += w + 6
                }
                if !chipSpecs.isEmpty {
                    chipsContentWidth = max(chipX - 6, 1)
                    chipsContainerFrame = CGRect(x: contentX, y: cursorY, width: bodyFullWidth, height: chipH)
                    cursorY = chipsContainerFrame.maxY
                }
            }
        }

        // Optional Comment Pictures Mosaic
        let visibleImages = display.pictures.filter { $0.normalizedURL != nil }
        let totalImageCount = visibleImages.count
        var mosaicContainerFrame = CGRect.zero
        var mosaicCornerRadius: CGFloat = 8
        var pictureTiles: [VideoDetailCommentNativePictureTileSpec] = []
        var previewItems: [ZoomyImagePreviewItem] = []

        if totalImageCount > 0 {
            cursorY += 10
            let allDisplayed = CompactDynamicImageDisplayItems.make(from: visibleImages)
            previewItems = CompactDynamicImageDisplayItems.previewItems(from: allDisplayed)
            let displayed = Array(allDisplayed.prefix(9))
            let scale = max(displayScale, 2)

            if totalImageCount == 1, let first = displayed.first {
                let singleW: CGFloat = 132
                let clampedRatio = min(max(first.aspectRatio, 0.55), 1.85)
                let singleH = ceil(min(max(singleW / clampedRatio, 78), 176))
                mosaicContainerFrame = CGRect(x: contentX, y: cursorY, width: singleW, height: singleH)
                mosaicCornerRadius = 8
                pictureTiles.append(
                    makePictureTileSpec(
                        item: first, totalCount: 1, frame: CGRect(x: 0, y: 0, width: singleW, height: singleH),
                        cornerRadius: 8, scale: scale))
            } else {
                let gridWidth = min(bodyFullWidth, CompactDynamicImageMosaicMetrics.maxMultiImageWidth)
                let spacing = DynamicImageGridMetrics.spacing
                let tileFrames: [CGRect]
                let gridHeight: CGFloat
                switch displayed.count {
                case 2:
                    gridHeight = ceil(gridWidth * 9 / 16)
                    let tileW = (gridWidth - spacing) * 0.5
                    tileFrames = [
                        CGRect(x: 0, y: 0, width: tileW, height: gridHeight),
                        CGRect(x: tileW + spacing, y: 0, width: tileW, height: gridHeight),
                    ]
                case 3:
                    gridHeight = ceil(gridWidth * 9 / 16)
                    let tileW = (gridWidth - spacing) * 0.5
                    let halfH = (gridHeight - spacing) * 0.5
                    tileFrames = [
                        CGRect(x: 0, y: 0, width: tileW, height: gridHeight),
                        CGRect(x: tileW + spacing, y: 0, width: tileW, height: halfH),
                        CGRect(x: tileW + spacing, y: halfH + spacing, width: tileW, height: halfH),
                    ]
                case 4:
                    gridHeight = ceil(gridWidth * 9 / 16)
                    let tileW = (gridWidth - spacing) * 0.5
                    let halfH = (gridHeight - spacing) * 0.5
                    tileFrames = [
                        CGRect(x: 0, y: 0, width: tileW, height: halfH),
                        CGRect(x: tileW + spacing, y: 0, width: tileW, height: halfH),
                        CGRect(x: 0, y: halfH + spacing, width: tileW, height: halfH),
                        CGRect(x: tileW + spacing, y: halfH + spacing, width: tileW, height: halfH),
                    ]
                default:
                    let rowCount = (displayed.count + 2) / 3
                    let squareSide = floor((gridWidth - spacing * 2) / 3)
                    gridHeight = CGFloat(rowCount) * squareSide + CGFloat(max(rowCount - 1, 0)) * spacing
                    var frames: [CGRect] = []
                    frames.reserveCapacity(displayed.count)
                    for rowIndex in 0..<rowCount {
                        let start = rowIndex * 3
                        let rowItemsCount = min(3, displayed.count - start)
                        let tileW = (gridWidth - spacing * CGFloat(max(rowItemsCount - 1, 0))) / CGFloat(rowItemsCount)
                        let rowY = CGFloat(rowIndex) * (squareSide + spacing)
                        for col in 0..<rowItemsCount {
                            frames.append(
                                CGRect(x: CGFloat(col) * (tileW + spacing), y: rowY, width: tileW, height: squareSide))
                        }
                    }
                    tileFrames = frames
                }
                mosaicContainerFrame = CGRect(x: contentX, y: cursorY, width: gridWidth, height: gridHeight)
                mosaicCornerRadius = min(CompactDynamicImageMosaicMetrics.groupCornerRadius, min(gridWidth, gridHeight) * 0.5)
                for (idx, item) in displayed.enumerated() where idx < tileFrames.count {
                    pictureTiles.append(
                        makePictureTileSpec(
                            item: item, totalCount: totalImageCount, frame: tileFrames[idx],
                            cornerRadius: 0, scale: scale))
                }
            }
            cursorY = mosaicContainerFrame.maxY
        }

        // Optional Inline Reply Preview Container
        var showsReplyContainer = false
        var replyContainerFrame = CGRect.zero
        var replyPreviewSpecs: [VideoDetailCommentNativeReplyPreviewSpec] = []
        var showsReplyCountAction = false
        var replyCountTitle = ""
        let replyCountIsUpReplied = display.isUpReplied
        var replyCountButtonFrame = CGRect.zero

        if display.visibleReplyCount > 0 {
            let resolution = CommentInlineReplyExpandPolicy.resolve(
                embeddedReplies: display.replyPreviews,
                visibleReplyCount: display.visibleReplyCount,
                threshold: inlineReplyExpandThreshold)
            let showsPreview = !resolution.visibleReplies.isEmpty
            showsReplyCountAction = resolution.showsReplyCountAction
            if showsPreview || showsReplyCountAction {
                showsReplyContainer = true
                cursorY += 8
                let hPad = CommentReplyPreviewContainerMetrics.horizontalPadding
                let vPad = CommentReplyPreviewContainerMetrics.verticalPadding
                let innerWidth = max(bodyFullWidth - hPad * 2, 1)
                var innerY: CGFloat = showsPreview ? vPad : 2
                let previewLineLimit: Int? = resolution.isFullyExpandedInline ? nil : 2

                for (idx, reply) in resolution.visibleReplies.enumerated() {
                    if idx > 0 { innerY += 4 }
                    let isOwner = (ownerMID ?? 0) > 0 && reply.member?.videoOwner?.mid == ownerMID
                    let replyInput = BiliEmoteRenderInput(
                        content: reply.content,
                        inlineEmotes: [:],
                        plainText: nil,
                        baseFont: typography.replyBodyFont,
                        textColor: CommentPalette.bodyTextUI,
                        accentColor: appTintUIColor,
                        linkColor: appTintUIColor,
                        expandTintColor: appTintUIColor,
                        leadingName: reply.member?.uname ?? "未知用户",
                        leadingNameColor: CommentPalette.previewAuthorNameUI,
                        leadingNameFont: typography.replyNameFont,
                        showsLeadingUPBadge: isOwner,
                        emoteSize: typography.replyEmoteSize,
                        lineLimit: previewLineLimit,
                        lineSpacing: CommentTypography.bodyLineSpacing,
                        timestampDurationLimitSeconds: videoDurationSeconds)
                    let replyRender = BiliLinkedText.cachedRenderResult(for: replyInput)
                    let replyH = measureAttributedTextHeight(
                        replyRender.attributedString, width: innerWidth, lineLimit: previewLineLimit,
                        lineBreakMode: previewLineLimit != nil ? .byTruncatingTail : replyInput.lineBreakMode,
                        lineBreakStrategy: replyInput.lineBreakStrategy,
                        fallbackLineHeight: typography.replyBodyFont.lineHeight, cacheKey: replyRender.key)
                    let frame = CGRect(x: hPad, y: innerY, width: innerWidth, height: replyH)
                    replyPreviewSpecs.append(
                        VideoDetailCommentNativeReplyPreviewSpec(
                            reply: reply, input: replyInput, attributedText: replyRender.attributedString,
                            missingImageURLs: replyRender.missingImageURLs, lineLimit: previewLineLimit, frame: frame))
                    innerY = frame.maxY
                }

                if showsReplyCountAction {
                    if showsPreview { innerY += 4 }
                    replyCountTitle = CommentReplyPreviewContainer<EmptyView>.replyCountTitle(
                        replyCount: display.visibleReplyCount, isUpReplied: replyCountIsUpReplied)
                    replyCountButtonFrame = CGRect(x: hPad, y: innerY, width: innerWidth, height: 34)
                    innerY = replyCountButtonFrame.maxY
                }
                let bottomPad: CGFloat = showsReplyCountAction ? 3 : vPad
                let containerH = ceil(innerY + bottomPad)
                replyContainerFrame = CGRect(x: contentX, y: cursorY, width: bodyFullWidth, height: containerH)
                cursorY = replyContainerFrame.maxY
            }
        }

        let totalHeight = max(ceil(cursorY + verticalPadding), 44)
        return VideoDetailCommentNativeMeasuredLayout(
            commentID: comment.id,
            totalHeight: totalHeight,
            tableWidth: tableWidth,
            horizontalPadding: horizontalPadding,
            likeButtonTrailingPadding: likeButtonTrailingPadding,
            style: style,
            avatarFrame: avatarFrame,
            contentX: contentX,
            bodyFullWidth: bodyFullWidth,
            headerY: topY,
            headerHeight: headerHeight,
            headerMaxX: headerMaxX,
            showsUPBadge: showsUPBadge,
            showsPinnedBadge: showsPinnedBadge,
            pinnedBadgeSize: pinnedBadgeSize,
            timeText: display.timeText,
            timeSize: timeSize,
            bodyInput: bodyInput,
            bodyAttributedText: resolvedBodyAttr,
            bodyMissingImageURLs: bodyRender.missingImageURLs,
            bodyLineLimit: effectiveLineLimit,
            hasInlineExpandPreview: inlinePreview != nil,
            bodyFrame: bodyFrame,
            showsTranslationToggle: showsTranslationToggle,
            isTranslated: isTranslated,
            isTranslationLoading: isTranslationLoading,
            translationButtonFrame: translationButtonFrame,
            voteOptionSpec: voteOptionSpec,
            voteCardSpec: voteCardSpec,
            chipSpecs: chipSpecs,
            chipsContainerFrame: chipsContainerFrame,
            chipsContentWidth: chipsContentWidth,
            totalImageCount: totalImageCount,
            mosaicContainerFrame: mosaicContainerFrame,
            mosaicCornerRadius: mosaicCornerRadius,
            pictureTiles: pictureTiles,
            previewItems: previewItems,
            showsReplyContainer: showsReplyContainer,
            replyContainerFrame: replyContainerFrame,
            replyPreviews: replyPreviewSpecs,
            showsReplyCountAction: showsReplyCountAction,
            replyCountTitle: replyCountTitle,
            replyCountIsUpReplied: replyCountIsUpReplied,
            replyCountButtonFrame: replyCountButtonFrame)
    }

    private static func makePictureTileSpec(
        item: CompactDynamicImageDisplayItem, totalCount: Int, frame: CGRect, cornerRadius: CGFloat, scale: CGFloat
    ) -> VideoDetailCommentNativePictureTileSpec {
        let normalized = item.image.normalizedURL
        let fallbackURL = normalized.flatMap(URL.init(string:))
        let targetPixelSize = String.biliThumbnailMaxPixelSide(fitting: frame.size, scale: scale)
        let primaryURL =
            normalized.flatMap { URL(string: $0.biliCoverThumbnailURL(fitting: frame.size, scale: scale)) }
            ?? fallbackURL
        let requestKey = "\(primaryURL?.absoluteString ?? fallbackURL?.absoluteString ?? "")|\(targetPixelSize)"
        let badgeText: String? = {
            if let mediaBadge = item.image.mediaBadgeText, !mediaBadge.isEmpty { return mediaBadge }
            if item.isLongImage { return "长图" }
            return nil
        }()
        let overflowText = (item.index == 8 && totalCount > 9) ? "+\(totalCount - 9)" : nil
        let a11y = totalCount > 1 ? "第 \(item.index + 1) 张图片，共 \(totalCount) 张" : "图片"
        return VideoDetailCommentNativePictureTileSpec(
            item: item, frame: frame, cornerRadius: cornerRadius, primaryURL: primaryURL,
            fallbackURL: fallbackURL, targetPixelSize: targetPixelSize, requestKey: requestKey,
            badgeText: badgeText, overflowCountText: overflowText, accessibilityLabel: a11y)
    }

    static func measureAttributedTextHeight(
        _ attributedText: NSAttributedString,
        width: CGFloat,
        lineLimit: Int?,
        lineBreakMode: NSLineBreakMode,
        lineBreakStrategy: NSParagraphStyle.LineBreakStrategy,
        fallbackLineHeight: CGFloat,
        cacheKey: String? = nil
    ) -> CGFloat {
        guard attributedText.length > 0 else { return ceil(fallbackLineHeight) }
        let widthBucket = Int(ceil(width))
        let fullCacheKey: NSString? =
            if let cacheKey, !cacheKey.isEmpty {
                "\(cacheKey)|\(widthBucket)|\(lineLimit ?? -1)|\(lineBreakMode.rawValue)|\(lineBreakStrategy.rawValue)"
                    as NSString
            } else {
                nil
            }
        if let fullCacheKey, let cached = textHeightCache.object(forKey: fullCacheKey) {
            textHeightCacheHitCountForTesting += 1
            return CGFloat(cached.doubleValue)
        }
        let raw = attributedText.string
        let resolvedHeight: CGFloat
        if !raw.contains("\u{FFFC}"), !raw.contains("\n"), !raw.contains("\r") {
            let singleLineSize = attributedText.size()
            if singleLineSize.width <= floor(width) - 4 {
                resolvedHeight = max(ceil(singleLineSize.height), ceil(fallbackLineHeight))
                if let fullCacheKey {
                    textHeightCache.setObject(NSNumber(value: Double(resolvedHeight)), forKey: fullCacheKey)
                }
                return resolvedHeight
            }
        }
        sizingLabel.numberOfLines = lineLimit ?? 0
        sizingLabel.lineBreakMode = lineBreakMode
        sizingLabel.lineBreakStrategy = lineBreakStrategy
        sizingLabel.attributedText = attributedText
        let measured = sizingLabel.sizeThatFits(CGSize(width: ceil(width), height: .greatestFiniteMagnitude))
        resolvedHeight = max(ceil(measured.height), ceil(fallbackLineHeight))
        if let fullCacheKey {
            textHeightCache.setObject(NSNumber(value: Double(resolvedHeight)), forKey: fullCacheKey)
        }
        return resolvedHeight
    }
}

private final class VideoDetailCommentExpandedHitControl: UIControl {
    var hitTestOutsets = UIEdgeInsets(top: 11, left: 6, bottom: 11, right: 6)
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = bounds.inset(
            by: UIEdgeInsets(
                top: -hitTestOutsets.top, left: -hitTestOutsets.left,
                bottom: -hitTestOutsets.bottom, right: -hitTestOutsets.right))
        return expanded.contains(point)
    }
}

private final class VideoDetailCommentPictureTileControl: UIControl {
    let imageView = ZoomyThumbnailUIImageView()
    let placeholderIconView = UIImageView()
    let badgePill = UILabel()
    let overflowLabel = UILabel()
    let sourceAnchor = ZoomySourceAnchor()
    var currentItemID: String = ""
    private var currentRequestKey: String?
    private var imageTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        clipsToBounds = true
        layer.cornerCurve = .continuous

        let iconConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        placeholderIconView.image = UIImage(systemName: "photo", withConfiguration: iconConfig)
        placeholderIconView.tintColor = .tertiaryLabel
        placeholderIconView.contentMode = .center
        placeholderIconView.isUserInteractionEnabled = false
        addSubview(placeholderIconView)

        imageView.backgroundColor = .clear
        imageView.clipsToBounds = true
        imageView.displayContentMode = .scaleAspectFill
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        badgePill.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        badgePill.textColor = .white
        badgePill.font = .systemFont(ofSize: 10, weight: .semibold)
        badgePill.textAlignment = .center
        badgePill.layer.cornerCurve = .continuous
        badgePill.clipsToBounds = true
        badgePill.isHidden = true
        badgePill.isUserInteractionEnabled = false
        addSubview(badgePill)

        overflowLabel.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        overflowLabel.textColor = .white
        overflowLabel.textAlignment = .center
        overflowLabel.layer.cornerCurve = .continuous
        overflowLabel.clipsToBounds = true
        overflowLabel.isHidden = true
        overflowLabel.isUserInteractionEnabled = false
        addSubview(overflowLabel)

        isAccessibilityElement = true
        accessibilityTraits = [.button, .image]
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reset() {
        imageTask?.cancel()
        imageTask = nil
        currentRequestKey = nil
        imageView.image = nil
        placeholderIconView.isHidden = false
        alpha = 1
    }

    func configure(
        spec: VideoDetailCommentNativePictureTileSpec,
        displayScale: CGFloat,
        plusBadgeFont: UIFont,
        previewGroup: ZoomyImagePreviewGroup
    ) {
        frame = spec.frame
        layer.cornerRadius = spec.cornerRadius
        imageView.layer.cornerRadius = spec.cornerRadius
        imageView.contentAlignment = spec.item.isLongImage ? .top : .center
        currentItemID = spec.item.id
        accessibilityLabel = spec.accessibilityLabel
        previewGroup.register(anchor: sourceAnchor, itemID: spec.item.id)
        alpha = previewGroup.isItemHidden(spec.item.id) ? 0 : 1

        if let badge = spec.badgeText, spec.overflowCountText == nil {
            badgePill.isHidden = false
            badgePill.text = badge
        } else {
            badgePill.isHidden = true
        }

        if let overflow = spec.overflowCountText {
            overflowLabel.isHidden = false
            overflowLabel.font = plusBadgeFont
            overflowLabel.text = overflow
        } else {
            overflowLabel.isHidden = true
        }

        if currentRequestKey != spec.requestKey || imageView.image == nil {
            imageTask?.cancel()
            imageTask = nil
            currentRequestKey = spec.requestKey

            let memoryStore = RemoteImageDecodedMemoryStore.shared
            let syncCached =
                spec.primaryURL.flatMap {
                    memoryStore.image(for: $0, scale: displayScale, targetPixelSize: spec.targetPixelSize)
                }
                ?? spec.fallbackURL.flatMap {
                    memoryStore.image(for: $0, scale: displayScale, targetPixelSize: spec.targetPixelSize)
                }
            if let syncCached {
                imageView.image = syncCached
                placeholderIconView.isHidden = true
                previewGroup.setImage(syncCached, for: spec.item.id, quality: .thumbnail)
            } else {
                imageView.image = nil
                placeholderIconView.isHidden = false
                if let url = spec.primaryURL ?? spec.fallbackURL {
                    let expectedKey = spec.requestKey
                    let fallback = spec.fallbackURL
                    let px = spec.targetPixelSize
                    let itemID = spec.item.id
                    imageTask = Task { [weak self, weak previewGroup] in
                        let loaded = await RemoteImageCache.shared.load(
                            url: url, scale: displayScale, targetPixelSize: px, priority: .visible)
                        let resolved: UIImage?
                        if let loaded {
                            resolved = loaded
                        } else if let fallback, fallback != url, !Task.isCancelled {
                            resolved = await RemoteImageCache.shared.load(
                                url: fallback, scale: displayScale, targetPixelSize: px, priority: .visible)
                        } else {
                            resolved = nil
                        }
                        guard let self, !Task.isCancelled, self.currentRequestKey == expectedKey else { return }
                        if let resolved {
                            self.imageView.image = resolved
                            self.placeholderIconView.isHidden = true
                            previewGroup?.setImage(resolved, for: itemID, quality: .thumbnail)
                        } else {
                            self.currentRequestKey = nil
                        }
                    }
                }
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        placeholderIconView.frame = bounds
        if let window {
            sourceAnchor.update(view: self, windowFrame: convert(bounds, to: window).integral)
        }
        if !badgePill.isHidden, let text = badgePill.text {
            let sz = (text as NSString).size(withAttributes: [.font: badgePill.font as Any])
            let w = ceil(sz.width) + 10
            let h = ceil(sz.height) + 4
            badgePill.frame = CGRect(x: bounds.width - w - 6, y: bounds.height - h - 6, width: w, height: h)
            badgePill.layer.cornerRadius = h * 0.5
        }
        if !overflowLabel.isHidden, let text = overflowLabel.text {
            let sz = (text as NSString).size(withAttributes: [.font: overflowLabel.font as Any])
            let w = ceil(sz.width) + 24
            let h = ceil(sz.height) + 12
            overflowLabel.frame = CGRect(
                x: (bounds.width - w) * 0.5, y: (bounds.height - h) * 0.5, width: w, height: h)
            overflowLabel.layer.cornerRadius = h * 0.5
        }
    }
}

@MainActor final class VideoDetailCommentNativeTableViewCell: UITableViewCell, UIContextMenuInteractionDelegate {
    private let fullRowTapButton = UIControl()
    private let avatarControl = VideoDetailCommentExpandedHitControl()
    private let avatarImageView = UIImageView()
    private let avatarPlaceholderView = UIImageView()

    private let authorLabel = UILabel()
    private let upBadgeImageView = UIImageView()
    private let pinnedBadgeLabel = UILabel()
    private let timeLabel = UILabel()

    private let likeControl = VideoDetailCommentExpandedHitControl()
    private let likeIconView = UIImageView()
    private let likeCountLabel = UILabel()

    private let bodyLabel = BiliInteractiveAttributedLabel()

    private let translationControl = UIControl()
    private let translationIconView = UIImageView()
    private let translationSpinner = UIActivityIndicatorView(style: .medium)
    private let translationTitleLabel = UILabel()

    private var voteOptionButton: UIControl?
    private var voteOptionBadgeLabel: UILabel?
    private var voteOptionDescLabel: UILabel?

    private var voteCardButton: UIControl?
    private var voteCardIconBox: UIView?
    private var voteCardIconView: UIImageView?
    private var voteCardTitleLabel: UILabel?
    private var voteCardSubtitleLabel: UILabel?
    private var voteCardChevronView: UIImageView?

    private var chipsScrollView: UIScrollView?
    private var chipControls: [UIButton] = []

    private var mosaicContainerView: UIView?
    private var pictureTilePool: [VideoDetailCommentPictureTileControl] = []
    private let previewGroup = ZoomyImagePreviewGroup()
    private var previewActiveCancellable: AnyCancellable?

    private let replyContainerView = UIView()
    private var replyPreviewLabels: [BiliInteractiveAttributedLabel] = []
    private var replyPreviewMenuInteractions: [ObjectIdentifier: Int] = [:]
    private let replyCountControl = UIControl()
    private let replyCountIconView = UIImageView()
    private let replyCountLabel = UILabel()
    private let replyCountChevronView = UIImageView()

    private let dividerView = UIView()

    private var currentDisplayItem: VideoDetailCommentDisplayItem?
    private var currentLayout: VideoDetailCommentNativeMeasuredLayout?
    private var currentTypography: VideoDetailCommentNativeTypographyCache?
    private var currentEnvironment: VideoDetailCommentsCellEnvironment?
    private var currentOwnerMID: Int?
    private var currentAvatarKey: String?
    private var avatarLoadTask: Task<Void, Never>?
    private var bodyEmoteTasks: [URL: Task<Void, Never>] = [:]
    private var replyEmoteTasks: [URL: Task<Void, Never>] = [:]

    private struct ConfigureSignature: Equatable {
        let displayItem: VideoDetailCommentDisplayItem
        let totalHeight: CGFloat
        let tableWidth: CGFloat
        let horizontalPadding: CGFloat
        let likeButtonTrailingPadding: CGFloat
        let style: CommentSectionStyle
        let ownerMID: Int?
        let contentSizeCategory: UIContentSizeCategory
        let appTintColor: Color
        let isTextExpanded: Bool
        let isTranslated: Bool
        let isTranslationLoading: Bool
        let longPressActionsEnabled: Bool
        let canFullRowTapReply: Bool
        let likeEntryKey: CommentLikeEntryKey?
        let likeDisplayState: CommentLikeDisplayState
    }

    private var likeEntryKey: CommentLikeEntryKey?
    private var likeDisplayState = CommentLikeDisplayState(isLiked: false, likeCount: 0)
    private var isMutatingLike = false
    private var lastConfigureSignature: ConfigureSignature?
    private(set) var configureSkipCountForTesting = 0

    private var onShowReplies: (() -> Void)?
    private var onShowReplyInThread: ((Comment) -> Void)?
    private var onReplyToComment: ((Comment) -> Void)?
    private var onExpandText: (() -> Void)?
    private var onTranslationStateChanged: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        fullRowTapButton.backgroundColor = .clear
        fullRowTapButton.addTarget(self, action: #selector(handleFullRowReplyTap), for: .touchUpInside)
        contentView.addSubview(fullRowTapButton)

        avatarControl.backgroundColor = .clear
        avatarControl.hitTestOutsets = UIEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        avatarControl.addTarget(self, action: #selector(handleAvatarTap), for: .touchUpInside)
        contentView.addSubview(avatarControl)

        avatarPlaceholderView.contentMode = .scaleAspectFit
        avatarPlaceholderView.tintColor = .tertiaryLabel
        avatarPlaceholderView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarPlaceholderView.isUserInteractionEnabled = false
        avatarControl.addSubview(avatarPlaceholderView)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.layer.cornerRadius = CommentRowMetrics.avatarSize * 0.5
        avatarImageView.isUserInteractionEnabled = false
        avatarControl.addSubview(avatarImageView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.isUserInteractionEnabled = false
        contentView.addSubview(authorLabel)

        upBadgeImageView.image = UIImage(named: "BilibiliUPBadge")?.withRenderingMode(.alwaysTemplate)
        upBadgeImageView.contentMode = .scaleAspectFit
        upBadgeImageView.isUserInteractionEnabled = false
        contentView.addSubview(upBadgeImageView)

        pinnedBadgeLabel.text = "置顶"
        pinnedBadgeLabel.textAlignment = .center
        pinnedBadgeLabel.textColor = CommentPalette.secondaryMetaUI
        pinnedBadgeLabel.backgroundColor = .secondarySystemFill
        pinnedBadgeLabel.layer.cornerRadius = 4
        pinnedBadgeLabel.layer.cornerCurve = .continuous
        pinnedBadgeLabel.clipsToBounds = true
        pinnedBadgeLabel.isUserInteractionEnabled = false
        contentView.addSubview(pinnedBadgeLabel)

        timeLabel.textColor = CommentPalette.secondaryMetaUI
        timeLabel.numberOfLines = 1
        timeLabel.isUserInteractionEnabled = false
        contentView.addSubview(timeLabel)

        likeControl.backgroundColor = .clear
        likeControl.hitTestOutsets = UIEdgeInsets(top: 11, left: 6, bottom: 11, right: 6)
        likeControl.addTarget(self, action: #selector(handleLikeTap), for: .touchUpInside)
        contentView.addSubview(likeControl)

        likeIconView.contentMode = .scaleAspectFit
        likeIconView.isUserInteractionEnabled = false
        likeControl.addSubview(likeIconView)

        likeCountLabel.numberOfLines = 1
        likeCountLabel.textAlignment = .right
        likeCountLabel.isUserInteractionEnabled = false
        likeControl.addSubview(likeCountLabel)

        bodyLabel.backgroundColor = .clear
        bodyLabel.isUserInteractionEnabled = true
        contentView.addSubview(bodyLabel)

        translationControl.backgroundColor = .clear
        translationControl.isHidden = true
        translationControl.addTarget(self, action: #selector(handleTranslationTap), for: .touchUpInside)
        contentView.addSubview(translationControl)

        translationIconView.contentMode = .scaleAspectFit
        translationIconView.isUserInteractionEnabled = false
        translationControl.addSubview(translationIconView)

        translationSpinner.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
        translationSpinner.hidesWhenStopped = true
        translationSpinner.isUserInteractionEnabled = false
        translationControl.addSubview(translationSpinner)

        translationTitleLabel.numberOfLines = 1
        translationTitleLabel.isUserInteractionEnabled = false
        translationControl.addSubview(translationTitleLabel)

        replyContainerView.backgroundColor = UIColor(Color(uiColor: .secondarySystemFill).opacity(0.62))
        replyContainerView.layer.cornerRadius = CommentReplyPreviewContainerMetrics.cornerRadius
        replyContainerView.layer.cornerCurve = .continuous
        replyContainerView.isHidden = true
        contentView.addSubview(replyContainerView)

        replyCountControl.backgroundColor = .clear
        replyCountControl.addTarget(self, action: #selector(handleShowRepliesTap), for: .touchUpInside)
        replyContainerView.addSubview(replyCountControl)

        replyCountIconView.contentMode = .scaleAspectFit
        replyCountIconView.isUserInteractionEnabled = false
        replyCountControl.addSubview(replyCountIconView)

        replyCountLabel.numberOfLines = 1
        replyCountLabel.lineBreakMode = .byTruncatingTail
        replyCountLabel.isUserInteractionEnabled = false
        replyCountControl.addSubview(replyCountLabel)

        replyCountChevronView.contentMode = .scaleAspectFit
        replyCountChevronView.isUserInteractionEnabled = false
        replyCountControl.addSubview(replyCountChevronView)

        dividerView.backgroundColor = .separator
        dividerView.isUserInteractionEnabled = false
        contentView.addSubview(dividerView)

        contentView.addInteraction(UIContextMenuInteraction(delegate: self))

        previewActiveCancellable = previewGroup.$activeItemID.sink { [weak self] activeID in
            guard let self else { return }
            for tile in self.pictureTilePool where !tile.isHidden {
                tile.alpha = (activeID != nil && tile.currentItemID == activeID) ? 0 : 1
            }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarLoadTask?.cancel()
        avatarLoadTask = nil
        currentAvatarKey = nil
        avatarImageView.image = nil
        avatarPlaceholderView.isHidden = false
        cancelEmoteTasks()
        for tile in pictureTilePool { tile.reset() }
        isMutatingLike = false
        lastConfigureSignature = nil
    }

    func applyExternalLikeStateChange(key: CommentLikeEntryKey, state: CommentLikeDisplayState) {
        guard likeEntryKey == key else { return }
        if likeDisplayState != state {
            likeDisplayState = state
            lastConfigureSignature = nil
            refreshLikeAppearance()
            setNeedsLayout()
        }
    }

    private func cancelEmoteTasks() {
        for task in bodyEmoteTasks.values { task.cancel() }
        bodyEmoteTasks.removeAll()
        for task in replyEmoteTasks.values { task.cancel() }
        replyEmoteTasks.removeAll()
    }

    func configure(
        displayItem: VideoDetailCommentDisplayItem,
        layout: VideoDetailCommentNativeMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        cellEnvironment: VideoDetailCommentsCellEnvironment,
        ownerMID: Int?,
        displayScale: CGFloat,
        longPressActionsEnabled: Bool? = nil,
        interactionAccountScope: String? = nil,
        showReplies: @escaping () -> Void,
        showReplyInThread: @escaping (Comment) -> Void,
        replyToComment: ((Comment) -> Void)?,
        onExpandText: (() -> Void)?,
        onTranslationStateChanged: @escaping () -> Void
    ) {
        currentDisplayItem = displayItem
        currentLayout = layout
        currentTypography = typography
        currentEnvironment = cellEnvironment
        currentOwnerMID = ownerMID
        self.onShowReplies = showReplies
        self.onShowReplyInThread = showReplyInThread
        self.onReplyToComment = replyToComment
        self.onExpandText = onExpandText
        self.onTranslationStateChanged = onTranslationStateChanged

        let comment = displayItem.comment
        let display = displayItem.display
        let resolvedLongPress =
            longPressActionsEnabled
            ?? UserDefaults.standard.bool(forKey: CommentInteractionSettings.longPressActionsEnabledKey)
        let canFullRowTapReply = !resolvedLongPress && replyToComment != nil
        let accountScope: String =
            interactionAccountScope ?? {
                let snap = cellEnvironment.dependencies.sessionStore.credentialSnapshot(
                    for: .interaction, multiAccountEnabled: cellEnvironment.libraryStore.multiAccountEnabled)
                return snap.accountMID.map(String.init) ?? "guest"
            }()
        let resolvedLikeKey: CommentLikeEntryKey? =
            if let target = cellEnvironment.commentLikeTarget, comment.rpid > 0 {
                CommentLikeEntryKey(accountScope: accountScope, oid: target.oid, type: target.type, rpid: comment.rpid)
            } else {
                nil
            }
        let resolvedLikeState = CommentLikeStateStore.shared.resolvedState(for: comment, key: resolvedLikeKey)
        let signature = ConfigureSignature(
            displayItem: displayItem,
            totalHeight: layout.totalHeight,
            tableWidth: layout.tableWidth,
            horizontalPadding: layout.horizontalPadding,
            likeButtonTrailingPadding: layout.likeButtonTrailingPadding,
            style: layout.style,
            ownerMID: ownerMID,
            contentSizeCategory: typography.contentSizeCategory,
            appTintColor: cellEnvironment.appTintColor,
            isTextExpanded: onExpandText == nil,
            isTranslated: layout.isTranslated,
            isTranslationLoading: layout.isTranslationLoading,
            longPressActionsEnabled: resolvedLongPress,
            canFullRowTapReply: canFullRowTapReply,
            likeEntryKey: resolvedLikeKey,
            likeDisplayState: resolvedLikeState)

        let hasPendingVisualAssets =
            !layout.bodyMissingImageURLs.isEmpty
            || layout.replyPreviews.contains(where: { !$0.missingImageURLs.isEmpty })
            || (display.avatarURLString != nil && avatarImageView.image == nil)
        if !hasPendingVisualAssets, lastConfigureSignature == signature {
            configureSkipCountForTesting += 1
            return
        }
        lastConfigureSignature = signature

        let appTintUIColor = UIColor(cellEnvironment.appTintColor)
        let rowBg = layout.style == .grouped ? UIColor(VideoDetailTheme.surface) : .clear
        contentView.backgroundColor = rowBg

        fullRowTapButton.isUserInteractionEnabled = canFullRowTapReply
        fullRowTapButton.isAccessibilityElement = canFullRowTapReply
        fullRowTapButton.accessibilityTraits = .button
        fullRowTapButton.accessibilityLabel = "回复 \(display.authorName) 的评论"
        fullRowTapButton.accessibilityHint = "轻点以回复"
        fullRowTapButton.accessibilityIdentifier = "dynamic.comment.reply.fullRow"

        // Avatar (Synchronous memory store lookup + async fallback)
        configureAvatar(display: display, scale: max(displayScale, 2))

        // Header
        if authorLabel.font != typography.authorFont { authorLabel.font = typography.authorFont }
        if authorLabel.text != display.authorName { authorLabel.text = display.authorName }

        upBadgeImageView.isHidden = !layout.showsUPBadge
        if layout.showsUPBadge { upBadgeImageView.tintColor = appTintUIColor }

        pinnedBadgeLabel.isHidden = !layout.showsPinnedBadge
        if layout.showsPinnedBadge, pinnedBadgeLabel.font != typography.caption2SemiboldFont {
            pinnedBadgeLabel.font = typography.caption2SemiboldFont
        }

        timeLabel.isHidden = layout.timeText.isEmpty
        if !layout.timeText.isEmpty {
            if timeLabel.font != typography.metaFont { timeLabel.font = typography.metaFont }
            if timeLabel.text != layout.timeText { timeLabel.text = layout.timeText }
        }

        // Like state
        likeEntryKey = resolvedLikeKey
        likeControl.isUserInteractionEnabled = resolvedLikeKey != nil
        likeControl.isAccessibilityElement = resolvedLikeKey != nil
        likeDisplayState = resolvedLikeState
        refreshLikeAppearance()

        // Body rich text
        bodyLabel.numberOfLines = layout.bodyLineLimit ?? 0
        bodyLabel.lineBreakMode = layout.bodyInput.lineBreakMode
        bodyLabel.lineBreakStrategy = layout.bodyInput.lineBreakStrategy
        bodyLabel.preferredMaxLayoutWidth = layout.bodyFullWidth
        bodyLabel.attributedText = layout.bodyAttributedText
        bodyLabel.onLinkTap = { [weak self] url in
            guard let self else { return }
            if url == InlineTextExpansion.link, let expand = self.onExpandText {
                expand()
            } else {
                self.handleURLTap(url)
            }
        }
        bodyLabel.onEmoteTap = { [weak self] preview in
            self?.currentEnvironment?.commentActionCoordinator?.presentEmotePreview(preview)
        }
        bodyLabel.onNonLinkTap = canFullRowTapReply ? { [weak self] in
            guard let self, let current = self.currentDisplayItem?.comment else { return }
            self.onReplyToComment?(current)
        } : nil
        bodyLabel.accessibilityCustomActions =
            (layout.hasInlineExpandPreview && onExpandText != nil)
            ? [
                UIAccessibilityCustomAction(name: InlineTextExpansion.title) { [weak self] _ in
                    self?.onExpandText?()
                    return true
                }
            ] : nil

        cancelEmoteTasks()
        loadMissingEmotes(layout.bodyMissingImageURLs, for: layout.bodyInput, into: bodyLabel, isReply: false)

        // Translation toggle
        translationControl.isHidden = !layout.showsTranslationToggle
        if layout.showsTranslationToggle {
            let tint = layout.isTranslated ? appTintUIColor : CommentPalette.secondaryMetaUI
            translationTitleLabel.font = typography.captionMediumFont
            translationTitleLabel.textColor = tint
            translationTitleLabel.text = layout.isTranslated ? "查看原文" : "翻译"
            translationControl.isEnabled = !layout.isTranslationLoading
            if layout.isTranslationLoading {
                translationIconView.isHidden = true
                translationSpinner.color = tint
                translationSpinner.startAnimating()
            } else {
                translationSpinner.stopAnimating()
                translationIconView.isHidden = false
                let cfg = UIImage.SymbolConfiguration(pointSize: typography.caption2Font.pointSize, weight: .semibold)
                translationIconView.image = UIImage(systemName: "translate", withConfiguration: cfg)
                translationIconView.tintColor = tint
            }
        }

        // Rich Metadata (lazy views)
        configureRichMetadata(layout: layout, typography: typography, appTintUIColor: appTintUIColor)

        // Pictures Mosaic (lazy pool)
        configurePictures(layout: layout, typography: typography, displayScale: max(displayScale, 2))

        // Inline Reply Previews
        configureReplyPreviews(
            layout: layout, typography: typography, appTintUIColor: appTintUIColor,
            repliesEnabled: layout.style.showsReplyPreviewContainer)

        setNeedsLayout()
    }

    private func configureAvatar(display: VideoDetailCommentDisplayModel, scale: CGFloat) {
        if let owner = display.authorOwner {
            avatarControl.isUserInteractionEnabled = true
            avatarControl.isAccessibilityElement = true
            avatarControl.accessibilityTraits = .button
            avatarControl.accessibilityLabel = "查看 \(owner.name) 的个人主页"
        } else {
            avatarControl.isUserInteractionEnabled = false
            avatarControl.isAccessibilityElement = false
        }

        let targetPx = Int(CommentRowMetrics.avatarSize * 3)
        let normalized = display.avatarURLString?.normalizedBiliURL()
        let fallbackURL = normalized.flatMap(URL.init(string:))
        let primaryURL =
            normalized.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: targetPx)) } ?? fallbackURL
        let key = "\(primaryURL?.absoluteString ?? fallbackURL?.absoluteString ?? "")|\(targetPx)"

        guard currentAvatarKey != key || avatarImageView.image == nil else { return }
        avatarLoadTask?.cancel()
        avatarLoadTask = nil
        currentAvatarKey = key

        guard let url = primaryURL ?? fallbackURL else {
            currentAvatarKey = nil
            avatarImageView.image = nil
            avatarPlaceholderView.isHidden = false
            return
        }

        let memoryStore = RemoteImageDecodedMemoryStore.shared
        let syncCached =
            primaryURL.flatMap { memoryStore.image(for: $0, scale: scale, targetPixelSize: targetPx) }
            ?? fallbackURL.flatMap { memoryStore.image(for: $0, scale: scale, targetPixelSize: targetPx) }
        if let syncCached {
            avatarImageView.image = syncCached
            avatarPlaceholderView.isHidden = true
            return
        }

        avatarImageView.image = nil
        avatarPlaceholderView.isHidden = false
        let expectedKey = key
        avatarLoadTask = Task { [weak self] in
            let loaded = await RemoteImageCache.shared.load(
                url: url, scale: scale, targetPixelSize: targetPx, priority: .visible)
            let resolved: UIImage?
            if let loaded {
                resolved = loaded
            } else if let fallbackURL, fallbackURL != url, !Task.isCancelled {
                resolved = await RemoteImageCache.shared.load(
                    url: fallbackURL, scale: scale, targetPixelSize: targetPx, priority: .visible)
            } else {
                resolved = nil
            }
            guard let self, !Task.isCancelled, self.currentAvatarKey == expectedKey else { return }
            if let resolved {
                self.avatarImageView.image = resolved
                self.avatarPlaceholderView.isHidden = true
            } else {
                self.currentAvatarKey = nil
            }
        }
    }

    private func refreshLikeAppearance() {
        guard let typography = currentTypography, let env = currentEnvironment else { return }
        let tint = likeDisplayState.isLiked ? UIColor(env.appTintColor) : CommentPalette.secondaryMetaUI
        let symbolName = likeDisplayState.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
        let cfg = UIImage.SymbolConfiguration(pointSize: typography.likeSymbolPointSize, weight: .medium, scale: .small)
        likeIconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
        likeIconView.tintColor = tint

        if let countText = CommentLikePresentationPolicy.visibleCountText(for: likeDisplayState.likeCount) {
            likeCountLabel.isHidden = false
            likeCountLabel.font = typography.likeFont
            likeCountLabel.textColor = tint
            likeCountLabel.text = countText
        } else {
            likeCountLabel.isHidden = true
            likeCountLabel.text = nil
        }

        likeControl.accessibilityLabel = likeDisplayState.isLiked ? "取消点赞评论" : "点赞评论"
        likeControl.accessibilityValue = CommentLikePresentationPolicy.accessibilityValue(
            for: likeDisplayState.likeCount)
        likeControl.accessibilityTraits = likeDisplayState.isLiked ? [.button, .selected] : .button
    }

    private func configureRichMetadata(
        layout: VideoDetailCommentNativeMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        appTintUIColor: UIColor
    ) {
        if let spec = layout.voteOptionSpec {
            let button: UIControl
            if let existing = voteOptionButton {
                button = existing
            } else {
                let created = UIControl()
                created.addTarget(self, action: #selector(handleVoteOptionTap), for: .touchUpInside)
                let badge = UILabel()
                badge.textAlignment = .center
                badge.clipsToBounds = true
                badge.layer.cornerCurve = .continuous
                created.addSubview(badge)
                let desc = UILabel()
                desc.numberOfLines = 1
                desc.lineBreakMode = .byTruncatingTail
                desc.textColor = .secondaryLabel
                created.addSubview(desc)
                contentView.addSubview(created)
                voteOptionButton = created
                voteOptionBadgeLabel = badge
                voteOptionDescLabel = desc
                button = created
            }
            button.isHidden = false
            button.isUserInteractionEnabled = spec.url != nil
            voteOptionBadgeLabel?.font = typography.caption2SemiboldFont
            voteOptionBadgeLabel?.text = spec.badgeText
            voteOptionBadgeLabel?.textColor = spec.badgeColor
            voteOptionBadgeLabel?.backgroundColor = spec.badgeColor.withAlphaComponent(0.12)
            voteOptionDescLabel?.font = typography.captionFont
            voteOptionDescLabel?.text = spec.descText
        } else {
            voteOptionButton?.isHidden = true
        }

        if let spec = layout.voteCardSpec {
            let button: UIControl
            if let existing = voteCardButton {
                button = existing
            } else {
                let created = UIControl()
                created.backgroundColor = .secondarySystemFill
                created.layer.cornerRadius = 8
                created.layer.cornerCurve = .continuous
                created.addTarget(self, action: #selector(handleVoteCardTap), for: .touchUpInside)

                let iconBox = UIView()
                iconBox.layer.cornerRadius = 6
                iconBox.layer.cornerCurve = .continuous
                iconBox.isUserInteractionEnabled = false
                created.addSubview(iconBox)

                let iconView = UIImageView()
                iconView.contentMode = .center
                iconView.isUserInteractionEnabled = false
                iconBox.addSubview(iconView)

                let titleLbl = UILabel()
                titleLbl.textColor = .label
                titleLbl.numberOfLines = 1
                titleLbl.lineBreakMode = .byTruncatingTail
                titleLbl.isUserInteractionEnabled = false
                created.addSubview(titleLbl)

                let subLbl = UILabel()
                subLbl.textColor = .secondaryLabel
                subLbl.numberOfLines = 1
                subLbl.isUserInteractionEnabled = false
                created.addSubview(subLbl)

                let chev = UIImageView()
                chev.tintColor = .tertiaryLabel
                chev.contentMode = .center
                chev.isUserInteractionEnabled = false
                created.addSubview(chev)

                contentView.addSubview(created)
                voteCardButton = created
                voteCardIconBox = iconBox
                voteCardIconView = iconView
                voteCardTitleLabel = titleLbl
                voteCardSubtitleLabel = subLbl
                voteCardChevronView = chev
                button = created
            }
            button.isHidden = false
            button.isUserInteractionEnabled = spec.url != nil
            voteCardIconBox?.backgroundColor = appTintUIColor.withAlphaComponent(0.12)
            let barCfg = UIImage.SymbolConfiguration(pointSize: typography.captionFont.pointSize, weight: .semibold)
            voteCardIconView?.image = UIImage(systemName: "chart.bar.fill", withConfiguration: barCfg)
            voteCardIconView?.tintColor = appTintUIColor
            voteCardTitleLabel?.font = typography.captionMediumFont
            voteCardTitleLabel?.text = spec.title
            if let sub = spec.subtitle {
                voteCardSubtitleLabel?.isHidden = false
                voteCardSubtitleLabel?.font = typography.caption2Font
                voteCardSubtitleLabel?.text = sub
            } else {
                voteCardSubtitleLabel?.isHidden = true
            }
            let chevCfg = UIImage.SymbolConfiguration(pointSize: typography.caption2Font.pointSize, weight: .semibold)
            voteCardChevronView?.image = UIImage(systemName: "chevron.right", withConfiguration: chevCfg)
        } else {
            voteCardButton?.isHidden = true
        }

        if !layout.chipSpecs.isEmpty {
            let scroll: UIScrollView
            if let existing = chipsScrollView {
                scroll = existing
            } else {
                let created = UIScrollView()
                created.showsHorizontalScrollIndicator = false
                created.showsVerticalScrollIndicator = false
                created.clipsToBounds = true
                contentView.addSubview(created)
                chipsScrollView = created
                scroll = created
            }
            scroll.isHidden = false
            while chipControls.count < layout.chipSpecs.count {
                let idx = chipControls.count
                let btn = UIButton(type: .custom)
                btn.tag = idx
                btn.clipsToBounds = true
                btn.layer.cornerCurve = .continuous
                btn.addTarget(self, action: #selector(handleChipTap(_:)), for: .touchUpInside)
                scroll.addSubview(btn)
                chipControls.append(btn)
            }
            for (idx, btn) in chipControls.enumerated() {
                if idx < layout.chipSpecs.count {
                    let spec = layout.chipSpecs[idx]
                    btn.isHidden = false
                    btn.titleLabel?.font = typography.caption2MediumFont
                    btn.setTitle(spec.title, for: .normal)
                    btn.setTitleColor(spec.textColor, for: .normal)
                    btn.backgroundColor = spec.backgroundColor
                    btn.layer.cornerRadius = spec.cornerRadius
                    btn.isUserInteractionEnabled = spec.jumpURL != nil
                } else {
                    btn.isHidden = true
                }
            }
        } else {
            chipsScrollView?.isHidden = true
        }
    }

    private func configurePictures(
        layout: VideoDetailCommentNativeMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        displayScale: CGFloat
    ) {
        guard !layout.pictureTiles.isEmpty else {
            mosaicContainerView?.isHidden = true
            return
        }
        let container: UIView
        if let existing = mosaicContainerView {
            container = existing
        } else {
            let created = UIView()
            created.backgroundColor = .clear
            created.clipsToBounds = true
            created.layer.cornerCurve = .continuous
            contentView.addSubview(created)
            mosaicContainerView = created
            container = created
        }
        container.isHidden = false
        container.layer.cornerRadius = layout.mosaicCornerRadius

        while pictureTilePool.count < layout.pictureTiles.count {
            let idx = pictureTilePool.count
            let tile = VideoDetailCommentPictureTileControl()
            tile.tag = idx
            tile.addTarget(self, action: #selector(handlePictureTileTap(_:)), for: .touchUpInside)
            container.addSubview(tile)
            pictureTilePool.append(tile)
        }
        for (idx, tile) in pictureTilePool.enumerated() {
            if idx < layout.pictureTiles.count {
                tile.isHidden = false
                tile.configure(
                    spec: layout.pictureTiles[idx], displayScale: displayScale,
                    plusBadgeFont: typography.plusBadgeFont, previewGroup: previewGroup)
            } else {
                tile.isHidden = true
                tile.reset()
            }
        }
    }

    private func configureReplyPreviews(
        layout: VideoDetailCommentNativeMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        appTintUIColor: UIColor,
        repliesEnabled: Bool
    ) {
        guard layout.showsReplyContainer else {
            replyContainerView.isHidden = true
            return
        }
        replyContainerView.isHidden = false
        replyContainerView.isUserInteractionEnabled = repliesEnabled

        while replyPreviewLabels.count < layout.replyPreviews.count {
            let idx = replyPreviewLabels.count
            let label = BiliInteractiveAttributedLabel()
            label.backgroundColor = .clear
            label.tag = idx
            let menu = UIContextMenuInteraction(delegate: self)
            label.addInteraction(menu)
            replyPreviewMenuInteractions[ObjectIdentifier(menu)] = idx
            replyContainerView.addSubview(label)
            replyPreviewLabels.append(label)
        }

        for (idx, label) in replyPreviewLabels.enumerated() {
            if idx < layout.replyPreviews.count {
                let spec = layout.replyPreviews[idx]
                label.isHidden = false
                label.numberOfLines = spec.lineLimit ?? 0
                label.lineBreakMode = spec.lineLimit != nil ? .byTruncatingTail : spec.input.lineBreakMode
                label.lineBreakStrategy = spec.input.lineBreakStrategy
                label.preferredMaxLayoutWidth = spec.frame.width
                label.attributedText = spec.attributedText
                label.onLinkTap = { [weak self] url in self?.handleURLTap(url) }
                label.onEmoteTap = { [weak self] preview in
                    self?.currentEnvironment?.commentActionCoordinator?.presentEmotePreview(preview)
                }
                let targetReply = spec.reply
                label.onNonLinkTap = { [weak self] in
                    self?.onShowReplyInThread?(targetReply)
                }
                loadMissingEmotes(spec.missingImageURLs, for: spec.input, into: label, isReply: true)
            } else {
                label.isHidden = true
                label.attributedText = nil
                label.onLinkTap = nil
                label.onNonLinkTap = nil
            }
        }

        replyCountControl.isHidden = !layout.showsReplyCountAction
        if layout.showsReplyCountAction {
            let actionColor = layout.replyCountIsUpReplied ? appTintUIColor : CommentPalette.replyActionUI
            let bubbleCfg = UIImage.SymbolConfiguration(
                pointSize: typography.replyActionFont.pointSize, weight: .medium)
            replyCountIconView.image = UIImage(
                systemName: "bubble.left.and.bubble.right", withConfiguration: bubbleCfg)
            replyCountIconView.tintColor = actionColor

            replyCountLabel.font = typography.replyActionFont
            replyCountLabel.textColor = actionColor
            replyCountLabel.text = layout.replyCountTitle

            let chevCfg = UIImage.SymbolConfiguration(
                pointSize: typography.replyChevronPointSize, weight: .semibold)
            replyCountChevronView.image = UIImage(systemName: "chevron.right", withConfiguration: chevCfg)
            replyCountChevronView.tintColor = actionColor

            replyCountControl.isAccessibilityElement = true
            replyCountControl.accessibilityTraits = .button
            replyCountControl.accessibilityLabel = layout.replyCountTitle
        }
    }

    private func loadMissingEmotes(
        _ urls: [URL],
        for input: BiliEmoteRenderInput,
        into label: BiliInteractiveAttributedLabel,
        isReply: Bool
    ) {
        guard !urls.isEmpty else { return }
        let expectedCommentID = currentDisplayItem?.id
        for url in urls {
            let existingTask = isReply ? replyEmoteTasks[url] : bodyEmoteTasks[url]
            guard existingTask == nil else { continue }
            let task = Task { [weak self, weak label] in
                _ = await BiliEmoteImageStore.shared.image(for: url)
                await MainActor.run {
                    guard let self, !Task.isCancelled, self.currentDisplayItem?.id == expectedCommentID else { return }
                    if isReply {
                        self.replyEmoteTasks[url] = nil
                    } else {
                        self.bodyEmoteTasks[url] = nil
                    }
                    guard let label else { return }
                    let baseKey = input.cacheKey
                    let refreshed = input.render(baseCacheKey: baseKey)
                    BiliLinkedText.cacheRenderResultIfComplete(refreshed, for: baseKey)
                    if !isReply, let layout = self.currentLayout, let limit = layout.bodyLineLimit {
                        let preview = BiliLinkedText.cachedInlinePreview(
                            refreshed, width: layout.bodyFullWidth, lineLimit: limit,
                            tint: input.expandTintColor)
                        label.attributedText = preview ?? refreshed.attributedString
                    } else {
                        label.attributedText = refreshed.attributedString
                    }
                }
            }
            if isReply {
                replyEmoteTasks[url] = task
            } else {
                bodyEmoteTasks[url] = task
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout, let typography = currentTypography else { return }
        let bounds = contentView.bounds

        fullRowTapButton.frame = bounds
        avatarControl.frame = layout.avatarFrame
        avatarPlaceholderView.frame = avatarControl.bounds.insetBy(dx: 1.5, dy: 1.5)
        avatarImageView.frame = avatarControl.bounds

        // Header Right: Like Button
        let iconSide: CGFloat = 15
        let countW: CGFloat
        if !likeCountLabel.isHidden, let txt = likeCountLabel.text {
            countW = ceil((txt as NSString).size(withAttributes: [.font: typography.likeFont]).width)
        } else {
            countW = 0
        }
        let likeVisualW = countW > 0 ? (iconSide + 3.5 + countW) : iconSide
        let likeControlW = max(likeVisualW, 20)
        let likeY = layout.headerY + (layout.headerHeight - 22) * 0.5
        likeControl.frame = CGRect(
            x: layout.headerMaxX - likeControlW, y: likeY, width: likeControlW, height: 22)
        if countW > 0 {
            likeCountLabel.frame = CGRect(x: likeControlW - countW, y: 0, width: countW, height: 22)
            likeIconView.frame = CGRect(
                x: likeCountLabel.frame.minX - 3.5 - iconSide, y: (22 - iconSide) * 0.5,
                width: iconSide, height: iconSide)
        } else {
            likeIconView.frame = CGRect(
                x: likeControlW - iconSide, y: (22 - iconSide) * 0.5, width: iconSide, height: iconSide)
        }

        // Header Left: Author + UP Badge + Pinned + Time (strictly bounded before likeControl.minX - 8)
        let maxLeftEnd = max(layout.contentX + 36, likeControl.frame.minX - 8)
        var reservedAfterAuthor: CGFloat = 0
        if layout.showsUPBadge { reservedAfterAuthor += 4 + 15 }
        if layout.showsPinnedBadge { reservedAfterAuthor += 6 + layout.pinnedBadgeSize.width }
        if !layout.timeText.isEmpty { reservedAfterAuthor += 6 + layout.timeSize.width }

        let availableForAuthor = max(maxLeftEnd - layout.contentX - reservedAfterAuthor, 28)
        let naturalAuthorW = ceil(
            ((authorLabel.text ?? "") as NSString).size(withAttributes: [.font: typography.authorFont]).width)
        let authorW = min(naturalAuthorW, availableForAuthor)
        let authorH = ceil(typography.authorFont.lineHeight)
        let authorY = layout.headerY + (layout.headerHeight - authorH) * 0.5
        authorLabel.frame = CGRect(x: layout.contentX, y: authorY, width: authorW, height: authorH)
        var headerCursorX = authorLabel.frame.maxX

        if layout.showsUPBadge {
            let upX = headerCursorX + 4
            if upX + 15 <= maxLeftEnd + 1 {
                upBadgeImageView.isHidden = false
                upBadgeImageView.frame = CGRect(
                    x: upX, y: layout.headerY + (layout.headerHeight - 15) * 0.5, width: 15, height: 15)
                headerCursorX = upBadgeImageView.frame.maxX
            } else {
                upBadgeImageView.isHidden = true
            }
        }

        if layout.showsPinnedBadge {
            let pinX = headerCursorX + 6
            let pinW = layout.pinnedBadgeSize.width
            let pinH = layout.pinnedBadgeSize.height
            if pinX + pinW <= maxLeftEnd + 1 {
                pinnedBadgeLabel.isHidden = false
                pinnedBadgeLabel.frame = CGRect(
                    x: pinX, y: layout.headerY + (layout.headerHeight - pinH) * 0.5, width: pinW, height: pinH)
                headerCursorX = pinnedBadgeLabel.frame.maxX
            } else {
                pinnedBadgeLabel.isHidden = true
            }
        }

        if !layout.timeText.isEmpty {
            let timeX = headerCursorX + 6
            let availTimeW = max(maxLeftEnd - timeX, 0)
            if availTimeW >= 16 {
                timeLabel.isHidden = false
                let timeH = layout.timeSize.height
                timeLabel.frame = CGRect(
                    x: timeX, y: layout.headerY + (layout.headerHeight - timeH) * 0.5,
                    width: min(layout.timeSize.width, availTimeW), height: timeH)
            } else {
                timeLabel.isHidden = true
            }
        }

        // Body
        bodyLabel.frame = layout.bodyFrame

        // Translation Button
        if layout.showsTranslationToggle {
            translationControl.frame = layout.translationButtonFrame
            let h = translationControl.bounds.height
            translationIconView.frame = CGRect(x: 0, y: (h - 14) * 0.5, width: 14, height: 14)
            translationSpinner.center = CGPoint(x: 7, y: h * 0.5)
            translationTitleLabel.frame = CGRect(
                x: 18, y: 0, width: max(translationControl.bounds.width - 18, 1), height: h)
        }

        // Rich Metadata
        if let spec = layout.voteOptionSpec, let btn = voteOptionButton, !btn.isHidden {
            btn.frame = spec.frame
            let badgeH = ceil(typography.caption2SemiboldFont.lineHeight) + 3
            voteOptionBadgeLabel?.frame = CGRect(
                x: 0, y: (spec.frame.height - badgeH) * 0.5, width: spec.badgeWidth, height: badgeH)
            voteOptionBadgeLabel?.layer.cornerRadius = badgeH * 0.5
            let descX = spec.badgeWidth + 6
            voteOptionDescLabel?.frame = CGRect(
                x: descX, y: 0, width: max(spec.frame.width - descX, 1), height: spec.frame.height)
        }

        if let spec = layout.voteCardSpec, let btn = voteCardButton, !btn.isHidden {
            btn.frame = spec.frame
            let h = spec.frame.height
            voteCardIconBox?.frame = CGRect(x: 10, y: (h - 28) * 0.5, width: 28, height: 28)
            voteCardIconView?.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
            voteCardChevronView?.frame = CGRect(x: spec.frame.width - 10 - 10, y: (h - 14) * 0.5, width: 10, height: 14)
            let textX: CGFloat = 46
            let textW = max(spec.frame.width - textX - 24, 1)
            let titleH = ceil(typography.captionMediumFont.lineHeight)
            if spec.subtitle != nil {
                let subH = ceil(typography.caption2Font.lineHeight)
                let totalTextH = titleH + 1 + subH
                let startY = (h - totalTextH) * 0.5
                voteCardTitleLabel?.frame = CGRect(x: textX, y: startY, width: textW, height: titleH)
                voteCardSubtitleLabel?.frame = CGRect(x: textX, y: startY + titleH + 1, width: textW, height: subH)
            } else {
                voteCardTitleLabel?.frame = CGRect(x: textX, y: (h - titleH) * 0.5, width: textW, height: titleH)
            }
        }

        if !layout.chipSpecs.isEmpty, let scroll = chipsScrollView, !scroll.isHidden {
            scroll.frame = layout.chipsContainerFrame
            scroll.contentSize = CGSize(width: layout.chipsContentWidth, height: layout.chipsContainerFrame.height)
            for (idx, spec) in layout.chipSpecs.enumerated() where idx < chipControls.count {
                chipControls[idx].frame = spec.frame
            }
        }

        // Pictures Mosaic
        if !layout.pictureTiles.isEmpty, let mosaic = mosaicContainerView, !mosaic.isHidden {
            mosaic.frame = layout.mosaicContainerFrame
            for (idx, spec) in layout.pictureTiles.enumerated() where idx < pictureTilePool.count {
                pictureTilePool[idx].frame = spec.frame
            }
        }

        // Inline Reply Previews
        if layout.showsReplyContainer {
            replyContainerView.frame = layout.replyContainerFrame
            for (idx, spec) in layout.replyPreviews.enumerated() where idx < replyPreviewLabels.count {
                replyPreviewLabels[idx].frame = spec.frame
            }
            if layout.showsReplyCountAction {
                replyCountControl.frame = layout.replyCountButtonFrame
                let rcH = replyCountControl.bounds.height
                let rcW = replyCountControl.bounds.width
                let iconS: CGFloat = 15
                replyCountIconView.frame = CGRect(x: 0, y: (rcH - iconS) * 0.5, width: iconS, height: iconS)
                let labelW = min(
                    ceil(((replyCountLabel.text ?? "") as NSString).size(withAttributes: [.font: typography.replyActionFont]).width),
                    max(rcW - iconS - 4 - 14, 1))
                replyCountLabel.frame = CGRect(x: iconS + 4, y: 0, width: labelW, height: rcH)
                replyCountChevronView.frame = CGRect(
                    x: replyCountLabel.frame.maxX + 4, y: (rcH - 12) * 0.5, width: 10, height: 12)
            }
        }

        // Bottom Divider
        let hairline = 1 / max(traitCollection.displayScale, 2)
        dividerView.frame = CGRect(
            x: layout.contentX,
            y: bounds.height - hairline,
            width: max(bounds.width - layout.horizontalPadding - layout.contentX, 0),
            height: hairline)
    }

    // MARK: - Actions

    private func handleURLTap(_ url: URL) {
        guard let env = currentEnvironment else { return }
        if let jump = BiliCommentTimestampExtractor.parseLinkURL(url),
            let ctx = env.commentTimestampJumpContext
        {
            Haptics.light()
            ctx.onSeek(TimeInterval(jump.seconds), jump.label)
        } else {
            env.openAppURL?(BiliEmoteText.normalizedActionURL(url))
        }
    }

    @objc private func handleFullRowReplyTap() {
        guard let comment = currentDisplayItem?.comment else { return }
        onReplyToComment?(comment)
    }

    @objc private func handleAvatarTap() {
        guard let owner = currentDisplayItem?.display.authorOwner, let env = currentEnvironment else { return }
        guard env.shouldAllowVideoRouteTap?() ?? true else { return }
        env.openVideoOwnerRoute?(owner)
    }

    @objc private func handleShowRepliesTap() {
        onShowReplies?()
    }

    @objc private func handleLikeTap() {
        guard !isMutatingLike,
            let comment = currentDisplayItem?.comment,
            let env = currentEnvironment,
            let target = env.commentLikeTarget,
            let key = likeEntryKey
        else { return }
        let account = env.dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: env.libraryStore.multiAccountEnabled)
        guard account.isLoggedIn else {
            emitFeedback("请先登录互动账号", env: env)
            return
        }
        let store = CommentLikeStateStore.shared
        guard store.beginMutation(for: key) else { return }
        Haptics.light()
        let previousState = likeDisplayState
        let targetState = previousState.toggled()
        isMutatingLike = true
        likeDisplayState = targetState
        refreshLikeAppearance()
        setNeedsLayout()
        store.setOverride(targetState, for: key)

        let expectedRPID = comment.rpid
        Task { @MainActor [weak self] in
            defer {
                store.endMutation(for: key)
                if self?.currentDisplayItem?.comment.rpid == expectedRPID {
                    self?.isMutatingLike = false
                }
            }
            do {
                try await env.dependencies.api.setCommentLike(
                    oid: target.oid, type: target.type, rpid: expectedRPID,
                    liked: targetState.isLiked, referer: target.referer)
                Haptics.success()
            } catch {
                store.setOverride(previousState, for: key)
                if let self, self.currentDisplayItem?.comment.rpid == expectedRPID {
                    self.likeDisplayState = previousState
                    self.refreshLikeAppearance()
                    self.setNeedsLayout()
                }
                self?.emitFeedback("点赞未成功：\(error.localizedDescription)", env: env)
            }
        }
    }

    private func emitFeedback(_ message: String, env: VideoDetailCommentsCellEnvironment) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: message)
        if let coordinator = env.commentActionCoordinator {
            coordinator.showToast(message)
        } else if let moderation = env.commentModerationContext {
            moderation.onToast(message)
        }
    }

    @objc private func handleTranslationTap() {
        guard let comment = currentDisplayItem?.comment, let env = currentEnvironment else { return }
        let expectedRPID = comment.rpid
        Task { @MainActor [weak self] in
            await CommentTranslationStore.shared.toggleTranslation(
                for: comment,
                target: env.commentLikeTarget ?? env.commentModerationContext?.target,
                api: env.commentModerationContext?.api ?? env.dependencies.api,
                onToast: { message in env.commentActionCoordinator?.showToast(message) })
            if self?.currentDisplayItem?.comment.rpid == expectedRPID {
                self?.onTranslationStateChanged?()
            }
        }
    }

    @objc private func handleVoteOptionTap() {
        guard let url = currentLayout?.voteOptionSpec?.url else { return }
        currentEnvironment?.openAppURL?(url)
    }

    @objc private func handleVoteCardTap() {
        guard let url = currentLayout?.voteCardSpec?.url else { return }
        currentEnvironment?.openAppURL?(url)
    }

    @objc private func handleChipTap(_ sender: UIButton) {
        guard let specs = currentLayout?.chipSpecs, sender.tag >= 0, sender.tag < specs.count,
            let url = specs[sender.tag].jumpURL
        else { return }
        currentEnvironment?.openAppURL?(url)
    }

    @objc private func handlePictureTileTap(_ sender: VideoDetailCommentPictureTileControl) {
        guard let layout = currentLayout, sender.tag >= 0, sender.tag < layout.pictureTiles.count else { return }
        let spec = layout.pictureTiles[sender.tag]
        let initialImg = sender.imageView.image
        let canOpen = initialImg != nil || layout.previewItems.contains(where: { $0.displayURL != nil })
        guard canOpen else { return }
        ZoomyNativeViewerPresenter.present(
            initialImage: initialImg,
            url: spec.fallbackURL ?? spec.primaryURL,
            items: layout.previewItems,
            initialItemID: spec.item.id,
            viewerGroup: previewGroup,
            sourceAnchor: sender.sourceAnchor,
            sourceCornerRadius: layout.totalImageCount == 1 ? spec.cornerRadius : layout.mosaicCornerRadius,
            sourceContentMode: .scaleAspectFill,
            from: sender)
    }

    // MARK: - UIContextMenuInteractionDelegate

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let env = currentEnvironment else { return nil }
        let targetComment: Comment
        if let replyIdx = replyPreviewMenuInteractions[ObjectIdentifier(interaction)] {
            guard let layout = currentLayout, replyIdx >= 0, replyIdx < layout.replyPreviews.count else { return nil }
            targetComment = layout.replyPreviews[replyIdx].reply
        } else {
            // Avoid intercepting context menu on reply preview labels (handled by their own interaction)
            if !replyContainerView.isHidden {
                let pointInReplyContainer = contentView.convert(location, to: replyContainerView)
                if replyContainerView.bounds.contains(pointInReplyContainer) {
                    for (idx, lbl) in replyPreviewLabels.enumerated()
                    where !lbl.isHidden && idx < (currentLayout?.replyPreviews.count ?? 0) {
                        if lbl.frame.contains(pointInReplyContainer) {
                            return makeContextMenuConfiguration(
                                for: currentLayout!.replyPreviews[idx].reply, env: env)
                        }
                    }
                }
            }
            guard let mainComment = currentDisplayItem?.comment else { return nil }
            targetComment = mainComment
        }
        return makeContextMenuConfiguration(for: targetComment, env: env)
    }

    private func makeContextMenuConfiguration(
        for comment: Comment, env: VideoDetailCommentsCellEnvironment
    ) -> UIContextMenuConfiguration? {
        let rawCopy = comment.content?.message?.removingHTMLTags().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyText: String? = rawCopy.isEmpty ? nil : rawCopy
        let replyCallback = onReplyToComment
        let moderationContext = env.commentModerationContext
        let coordinator = env.commentActionCoordinator
        let hasAny = copyText != nil || replyCallback != nil || moderationContext != nil || coordinator != nil
        guard hasAny else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            var section1: [UIAction] = []
            if let replyCallback {
                section1.append(
                    UIAction(title: "回复", image: UIImage(systemName: "arrowshape.turn.up.left")) { _ in
                        replyCallback(comment)
                    })
            }
            if let moderationContext {
                let isDisliked = moderationContext.isDisliked(comment)
                section1.append(
                    UIAction(
                        title: isDisliked ? "取消点踩" : "点踩",
                        image: UIImage(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    ) { _ in
                        Task { await moderationContext.toggleDislike(comment) }
                    })
                if moderationContext.canPin(comment) {
                    section1.append(
                        UIAction(
                            title: comment.isPinned ? "取消置顶" : "设为置顶",
                            image: UIImage(systemName: comment.isPinned ? "pin.slash" : "pin")
                        ) { _ in
                            Task { await moderationContext.togglePin(comment) }
                        })
                }
            }

            var section2: [UIAction] = []
            if let copyText {
                section2.append(
                    UIAction(title: "复制评论", image: UIImage(systemName: "doc.on.doc")) { _ in
                        CommentCopyAction.copy(copyText)
                    })
                if let coordinator {
                    section2.append(
                        UIAction(title: "自由选择与过滤", image: UIImage(systemName: "text.viewfinder")) { _ in
                            coordinator.presentFreeCopy(text: copyText)
                        })
                }
            }
            if let coordinator {
                section2.append(
                    UIAction(
                        title: CommentContextMenuPolicy.saveCommentShareCardTitle,
                        image: UIImage(systemName: CommentContextMenuPolicy.saveCommentShareCardSymbol)
                    ) { _ in
                        coordinator.presentShareCard(
                            CommentShareCardPayload(
                                comments: [comment], target: moderationContext?.target,
                                contentOwnerMID: moderationContext?.contentOwnerMID))
                    })
            }

            var section3: [UIAction] = []
            if let moderationContext {
                if moderationContext.canDelete(comment) {
                    section3.append(
                        UIAction(
                            title: "删除评论", image: UIImage(systemName: "trash"), attributes: .destructive
                        ) { _ in
                            if let coordinator {
                                coordinator.requestDelete(comment, context: moderationContext)
                            } else {
                                Task { await moderationContext.deleteComment(comment) }
                            }
                        })
                } else if comment.rpid > 0 {
                    if let coordinator {
                        section3.append(
                            UIAction(title: "举报评论", image: UIImage(systemName: "exclamationmark.bubble")) { _ in
                                coordinator.requestReport(comment, context: moderationContext)
                            })
                    }
                    if moderationContext.canBlockAuthor(comment) {
                        section3.append(
                            UIAction(
                                title: "屏蔽该用户", image: UIImage(systemName: "person.slash"), attributes: .destructive
                            ) { _ in
                                if let coordinator {
                                    coordinator.requestBlock(comment, context: moderationContext)
                                } else {
                                    Task { await moderationContext.blockAuthor(of: comment) }
                                }
                            })
                    }
                }
            }

            var menus: [UIMenuElement] = []
            if !section1.isEmpty { menus.append(UIMenu(title: "", options: .displayInline, children: section1)) }
            if !section2.isEmpty { menus.append(UIMenu(title: "", options: .displayInline, children: section2)) }
            if !section3.isEmpty { menus.append(UIMenu(title: "", options: .displayInline, children: section3)) }
            return UIMenu(title: "", children: menus)
        }
    }
}
