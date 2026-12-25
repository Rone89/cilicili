import Combine
import SwiftUI
import UIKit

// MARK: - Environment & Shared Layout Specs

@MainActor
struct VideoDetailCommentThreadCellEnvironment {
    let dependencies: AppDependencies
    let libraryStore: LibraryStore
    let appTintColor: Color
    let ownerMID: Int?
    let commentLikeTarget: CommentLikeTarget?
    let commentTimestampJumpContext: CommentTimestampJumpContext?
    let commentModerationContext: CommentModerationContext?
    let commentActionCoordinator: CommentActionCoordinator?
    let openAppURL: ((URL) -> Void)?
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let replyToComment: ((Comment) -> Void)?
    let replyChainProvider: ((Comment) -> [Comment])?
    let reduceMotion: Bool
}

struct VideoDetailCommentThreadRowInput: Equatable {
    let comment: Comment
    let display: VideoDetailCommentDisplayModel
    let avatarSize: CGFloat
    let verticalPadding: CGFloat
    let indentWidth: CGFloat
    let visualDepth: Int
    let isTreePlaceholder: Bool
    let placeholderReason: CommentTreePlaceholderReason?
    let hasChildren: Bool
    let isCollapsed: Bool
    let collapsedChildCount: Int
    let canFocusParent: Bool
    let canShowDialog: Bool
    let showsBottomDivider: Bool
    let isHighlighted: Bool
    let highlightTrigger: Int
    let steadyHighlightOpacity: CGFloat
}

struct VideoDetailCommentThreadPictureTileSpec {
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

struct VideoDetailCommentThreadMeasuredLayout {
    let tableWidth: CGFloat
    let horizontalPadding: CGFloat
    let input: VideoDetailCommentThreadRowInput
    let totalHeight: CGFloat
    let contentLeadingOffset: CGFloat
    let avatarFrame: CGRect
    let headerOriginX: CGFloat
    let headerTopY: CGFloat
    let headerHeight: CGFloat
    let headerMaxX: CGFloat
    let showsUPBadge: Bool
    let timeText: String
    let timeSize: CGSize
    let bodyInput: BiliEmoteRenderInput
    let bodyAttributedText: NSAttributedString
    let bodyMissingImageURLs: [URL]
    let bodyFrame: CGRect
    let showsTranslationToggle: Bool
    let isTranslated: Bool
    let isTranslationLoading: Bool
    let translationButtonFrame: CGRect
    let mosaicContainerFrame: CGRect
    let mosaicCornerRadius: CGFloat
    let totalImageCount: Int
    let pictureTiles: [VideoDetailCommentThreadPictureTileSpec]
    let previewItems: [ZoomyImagePreviewItem]
    let dialogButtonFrame: CGRect
    let placeholderBannerFrame: CGRect
    let placeholderText: String
    let showsBranchControls: Bool
    let branchControlsTopY: CGFloat
    let collapseButtonFrame: CGRect
    let focusParentButtonFrame: CGRect
    let dividerFrame: CGRect
}

// MARK: - Deterministic Thread Layout Calculator

@MainActor
enum VideoDetailCommentThreadLayoutCalculator {
    static func measure(
        input: VideoDetailCommentThreadRowInput,
        tableWidth: CGFloat,
        horizontalPadding: CGFloat,
        ownerMID: Int?,
        typography: VideoDetailCommentNativeTypographyCache,
        appTintUIColor: UIColor,
        videoDurationSeconds: Int?,
        displayScale: CGFloat
    ) -> VideoDetailCommentThreadMeasuredLayout {
        let hairline = 1.0 / max(displayScale, 1)
        let indent = input.indentWidth
        let leadingEdge = horizontalPadding + indent
        let contentLeadingOffset = input.avatarSize + CommentRowMetrics.avatarSpacing
        let contentX = leadingEdge + contentLeadingOffset
        let bodyFullWidth = max(tableWidth - contentX - horizontalPadding, 80)

        var cursorY: CGFloat = 0
        var avatarFrame = CGRect.zero
        var headerHeight: CGFloat = 0
        var showsUPBadge = false
        var timeText = ""
        var timeSize = CGSize.zero
        let emptyBodyInput = BiliEmoteRenderInput(
            content: nil, inlineEmotes: [:], plainText: nil, baseFont: typography.bodyFont,
            textColor: CommentPalette.bodyTextUI, accentColor: appTintUIColor, linkColor: appTintUIColor,
            expandTintColor: appTintUIColor, leadingName: nil, leadingNameColor: CommentPalette.previewAuthorNameUI,
            leadingNameFont: nil, showsLeadingUPBadge: false, emoteSize: typography.bodyEmoteSize, lineLimit: nil,
            lineSpacing: CommentTypography.bodyLineSpacing, timestampDurationLimitSeconds: videoDurationSeconds)
        var bodyInput = emptyBodyInput
        var bodyAttributedText = NSAttributedString()
        var bodyMissingImageURLs: [URL] = []
        var bodyFrame = CGRect.zero
        var showsTranslationToggle = false
        var isTranslated = false
        var isTranslationLoading = false
        var translationButtonFrame = CGRect.zero
        var mosaicContainerFrame = CGRect.zero
        var mosaicCornerRadius: CGFloat = 8
        var totalImageCount = 0
        var pictureTiles: [VideoDetailCommentThreadPictureTileSpec] = []
        var previewItems: [ZoomyImagePreviewItem] = []
        var dialogButtonFrame = CGRect.zero
        var placeholderBannerFrame = CGRect.zero
        var placeholderText = ""

        if input.isTreePlaceholder, let reason = input.placeholderReason {
            let authorName = input.comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            placeholderText = authorName.isEmpty ? reason.localizedTitle : "\(authorName)：\(reason.localizedTitle)"
            let maxBannerWidth = max(tableWidth - leadingEdge - horizontalPadding, 80)
            let textSize = (placeholderText as NSString).boundingRect(
                with: CGSize(width: max(maxBannerWidth - 40, 40), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: typography.captionFont],
                context: nil)
            let bannerW = min(maxBannerWidth, ceil(textSize.width) + 38)
            let bannerH = max(ceil(textSize.height) + 12, 28)
            placeholderBannerFrame = CGRect(x: leadingEdge, y: 6, width: bannerW, height: bannerH)
            cursorY = placeholderBannerFrame.maxY + 6
        } else {
            let topY = input.verticalPadding
            avatarFrame = CGRect(x: leadingEdge, y: topY, width: input.avatarSize, height: input.avatarSize)
            headerHeight = max(ceil(typography.authorFont.lineHeight), 22)
            showsUPBadge = input.display.isVideoUploader(ownerMID: ownerMID)
            timeText = input.display.timeText
            if !timeText.isEmpty {
                let sz = (timeText as NSString).size(withAttributes: [.font: typography.metaFont])
                timeSize = CGSize(width: ceil(sz.width), height: ceil(sz.height))
            }

            let comment = input.comment
            let translationEntry =
                comment.canTranslate ? CommentTranslationStore.shared.entry(for: comment.rpid) : nil
            isTranslated = translationEntry?.showsTranslated == true && translationEntry?.translatedContent != nil
            isTranslationLoading = translationEntry?.isLoading == true
            let displayedContent = isTranslated ? translationEntry?.translatedContent : comment.content
            let emoteSize = 20 * typography.bodyFont.pointSize / AppTypography.Role.commentBody.pointSize

            bodyInput = BiliEmoteRenderInput(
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
                emoteSize: emoteSize,
                lineLimit: nil,
                lineSpacing: CommentTypography.bodyLineSpacing,
                timestampDurationLimitSeconds: videoDurationSeconds)
            let bodyRender = BiliLinkedText.cachedRenderResult(for: bodyInput)
            bodyAttributedText = bodyRender.attributedString
            bodyMissingImageURLs = bodyRender.missingImageURLs
            let bodyHeight = VideoDetailCommentNativeLayoutCalculator.measureAttributedTextHeight(
                bodyAttributedText, width: bodyFullWidth, lineLimit: nil,
                lineBreakMode: bodyInput.lineBreakMode, lineBreakStrategy: bodyInput.lineBreakStrategy,
                fallbackLineHeight: typography.bodyFont.lineHeight, cacheKey: bodyRender.key)
            bodyFrame = CGRect(x: contentX, y: topY + headerHeight + 4, width: bodyFullWidth, height: bodyHeight)
            cursorY = bodyFrame.maxY

            showsTranslationToggle = comment.canTranslate
            if showsTranslationToggle {
                let title = isTranslated ? "查看原文" : "翻译"
                let titleW = ceil((title as NSString).size(withAttributes: [.font: typography.captionMediumFont]).width)
                let btnW = min(bodyFullWidth, 16 + 4 + titleW + 10)
                let btnH = max(ceil(typography.captionMediumFont.lineHeight) + 12, 30)
                translationButtonFrame = CGRect(x: contentX, y: cursorY + 4, width: btnW, height: btnH)
                cursorY = translationButtonFrame.maxY
            }

            let visibleImages = input.display.pictures.filter { $0.normalizedURL != nil }
            totalImageCount = visibleImages.count
            if totalImageCount > 0 {
                cursorY += 8
                let allDisplayed = CompactDynamicImageDisplayItems.make(from: visibleImages)
                previewItems = CompactDynamicImageDisplayItems.previewItems(from: allDisplayed)
                let displayed = Array(allDisplayed.prefix(9))
                let scale = max(displayScale, 2)

                if totalImageCount == 1, let first = displayed.first {
                    let singleW: CGFloat = min(132, bodyFullWidth)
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
                    mosaicCornerRadius = min(
                        CompactDynamicImageMosaicMetrics.groupCornerRadius, min(gridWidth, gridHeight) * 0.5)
                    for (idx, item) in displayed.enumerated() where idx < tileFrames.count {
                        pictureTiles.append(
                            makePictureTileSpec(
                                item: item, totalCount: totalImageCount, frame: tileFrames[idx],
                                cornerRadius: 0, scale: scale))
                    }
                }
                cursorY = mosaicContainerFrame.maxY
            }

            if input.canShowDialog {
                let textW = ceil(("查看对话" as NSString).size(withAttributes: [.font: typography.replyActionFont]).width)
                let btnW = min(bodyFullWidth, 16 + 5 + textW + 4 + 10 + 8)
                let btnH = max(ceil(typography.replyActionFont.lineHeight) + 10, 28)
                dialogButtonFrame = CGRect(x: contentX, y: cursorY + 8, width: btnW, height: btnH)
                cursorY = dialogButtonFrame.maxY
            }

            cursorY = max(cursorY, avatarFrame.maxY) + input.verticalPadding
        }

        // Optional Tree Branch Controls
        let showsBranchControls = input.hasChildren || (input.visualDepth > 0 && input.canFocusParent)
        var branchControlsTopY: CGFloat = 0
        var collapseButtonFrame = CGRect.zero
        var focusParentButtonFrame = CGRect.zero
        if showsBranchControls {
            branchControlsTopY = cursorY + 2
            var bx = contentX
            let controlH: CGFloat = 34
            if input.hasChildren {
                if input.isCollapsed {
                    let title = "展开 \(max(input.collapsedChildCount, 1)) 条回复"
                    let textW = ceil((title as NSString).size(withAttributes: [.font: typography.captionMediumFont]).width)
                    let btnW = min(bodyFullWidth, textW + 38)
                    collapseButtonFrame = CGRect(x: bx, y: branchControlsTopY, width: btnW, height: controlH)
                } else {
                    let textW = ceil(("收起" as NSString).size(withAttributes: [.font: typography.caption2MediumFont]).width)
                    let btnW = min(bodyFullWidth, textW + 24)
                    collapseButtonFrame = CGRect(x: bx, y: branchControlsTopY, width: btnW, height: controlH)
                }
                bx = collapseButtonFrame.maxX + 12
            }
            if input.visualDepth > 0, input.canFocusParent {
                let textW = ceil(("父评论" as NSString).size(withAttributes: [.font: typography.caption2MediumFont]).width)
                let btnW = min(max(tableWidth - horizontalPadding - bx, 48), textW + 24)
                focusParentButtonFrame = CGRect(x: bx, y: branchControlsTopY, width: btnW, height: controlH)
            }
            cursorY = branchControlsTopY + controlH + 8
        }

        let totalHeight = max(cursorY + (input.showsBottomDivider ? hairline : 0), 44).rounded(.up)
        let dividerFrame = input.showsBottomDivider
            ? CGRect(
                x: contentX,
                y: totalHeight - hairline,
                width: max(tableWidth - contentX - horizontalPadding, 0),
                height: hairline)
            : .zero

        return VideoDetailCommentThreadMeasuredLayout(
            tableWidth: tableWidth,
            horizontalPadding: horizontalPadding,
            input: input,
            totalHeight: totalHeight,
            contentLeadingOffset: contentLeadingOffset,
            avatarFrame: avatarFrame,
            headerOriginX: contentX,
            headerTopY: input.verticalPadding,
            headerHeight: headerHeight,
            headerMaxX: max(contentX + 80, tableWidth - horizontalPadding),
            showsUPBadge: showsUPBadge,
            timeText: timeText,
            timeSize: timeSize,
            bodyInput: bodyInput,
            bodyAttributedText: bodyAttributedText,
            bodyMissingImageURLs: bodyMissingImageURLs,
            bodyFrame: bodyFrame,
            showsTranslationToggle: showsTranslationToggle,
            isTranslated: isTranslated,
            isTranslationLoading: isTranslationLoading,
            translationButtonFrame: translationButtonFrame,
            mosaicContainerFrame: mosaicContainerFrame,
            mosaicCornerRadius: mosaicCornerRadius,
            totalImageCount: totalImageCount,
            pictureTiles: pictureTiles,
            previewItems: previewItems,
            dialogButtonFrame: dialogButtonFrame,
            placeholderBannerFrame: placeholderBannerFrame,
            placeholderText: placeholderText,
            showsBranchControls: showsBranchControls,
            branchControlsTopY: branchControlsTopY,
            collapseButtonFrame: collapseButtonFrame,
            focusParentButtonFrame: focusParentButtonFrame,
            dividerFrame: dividerFrame)
    }

    private static func makePictureTileSpec(
        item: CompactDynamicImageDisplayItem,
        totalCount: Int,
        frame: CGRect,
        cornerRadius: CGFloat,
        scale: CGFloat
    ) -> VideoDetailCommentThreadPictureTileSpec {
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
        return VideoDetailCommentThreadPictureTileSpec(
            item: item, frame: frame, cornerRadius: cornerRadius, primaryURL: primaryURL,
            fallbackURL: fallbackURL, targetPixelSize: targetPixelSize, requestKey: requestKey,
            badgeText: badgeText, overflowCountText: overflowText, accessibilityLabel: a11y)
    }
}

// MARK: - Auxiliary Native Thread Cells

@MainActor
final class VideoDetailCommentThreadBandNativeCell: UITableViewCell {
    static let fixedHeight: CGFloat = 6

    private static let bandFillColor = UIColor { traits in
        let base = UIColor.secondarySystemFill.resolvedColor(with: traits)
        return base.withAlphaComponent(base.cgColor.alpha * 0.6)
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = Self.bandFillColor
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
final class VideoDetailCommentThreadHeaderNativeCell: UITableViewCell {
    enum Mode: Equatable {
        case replies(
            totalCount: Int, selectedSort: CommentSort, isInteractive: Bool, isTreeMode: Bool,
            isLoadingAllForTree: Bool, treeProgress: Double)
        case dialog(count: Int)
    }

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.textColor = CommentPalette.authorNameUI
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        return label
    }()

    private let spinner: UIActivityIndicatorView = {
        let view = UIActivityIndicatorView(style: .medium)
        view.transform = CGAffineTransform(scaleX: 0.75, y: 0.75)
        view.hidesWhenStopped = true
        return view
    }()

    private let sortButton = UIButton(type: .system)
    private let progressView: UIProgressView = {
        let view = UIProgressView(progressViewStyle: .default)
        view.progressTintColor = .secondaryLabel
        view.isHidden = true
        return view
    }()
    private let dividerView: UIView = {
        let view = UIView()
        view.backgroundColor = .separator
        view.isHidden = true
        return view
    }()

    private var mode: Mode = .dialog(count: 0)
    private var horizontalPadding: CGFloat = 16
    private var selectedSort: CommentSort = .hot
    private var onSelectSort: ((CommentSort) -> Void)?
    private var displayScale: CGFloat = 3

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        sortButton.showsMenuAsPrimaryAction = false
        sortButton.accessibilityIdentifier = "comments.sort"
        sortButton.accessibilityLabel = "评论排序"
        sortButton.accessibilityHint = "轻点切换最热或最新评论，长按打开排序菜单"
        sortButton.addTarget(self, action: #selector(handleSortTap), for: .touchUpInside)

        contentView.addSubview(titleLabel)
        contentView.addSubview(spinner)
        contentView.addSubview(sortButton)
        contentView.addSubview(progressView)
        contentView.addSubview(dividerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func measureHeight(mode: Mode, contentSizeCategory: UIContentSizeCategory, displayScale: CGFloat) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let titleFont = UIFont.systemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).pointSize, weight: .semibold)
        let hairline = 1.0 / max(displayScale, 1)
        switch mode {
        case .replies(_, _, _, let isTreeMode, let isLoadingAllForTree, _):
            let showsSort = CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode)
            let rowHeight = max(ceil(titleFont.lineHeight), showsSort ? 28 : 22)
            let progressExtra: CGFloat = isLoadingAllForTree ? (6 + 4) : 0
            return (10 + rowHeight + progressExtra + 10).rounded(.up)
        case .dialog:
            return (10 + ceil(titleFont.lineHeight) + 10 + hairline).rounded(.up)
        }
    }

    func configure(
        mode: Mode,
        horizontalPadding: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        displayScale: CGFloat,
        selectSort: ((CommentSort) -> Void)?
    ) {
        self.mode = mode
        self.horizontalPadding = horizontalPadding
        self.displayScale = max(displayScale, 1)
        self.onSelectSort = selectSort

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let footnoteSize = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).pointSize
        let baseTitle = UIFont.systemFont(ofSize: footnoteSize, weight: .semibold)
        let monoDesc = baseTitle.fontDescriptor.addingAttributes([
            .featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]]
        ])
        titleLabel.font = UIFont(descriptor: monoDesc, size: baseTitle.pointSize)

        switch mode {
        case .replies(let totalCount, let sort, let isInteractive, let isTreeMode, let isLoadingAllForTree, let progress):
            self.selectedSort = sort
            titleLabel.text = "全部回复 · \(BiliFormatters.compactCount(max(totalCount, 0)))"
            accessibilityIdentifier = "comments.replies.header"
            dividerView.isHidden = true

            let showsSort = CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode)
            sortButton.isHidden = !showsSort
            sortButton.isEnabled = isInteractive
            if showsSort {
                let captionSize = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).pointSize
                let sortFont = UIFont.systemFont(ofSize: captionSize, weight: .medium)
                var config = UIButton.Configuration.plain()
                config.cornerStyle = .capsule
                config.background.backgroundColor = .secondarySystemFill
                config.baseForegroundColor = .secondaryLabel
                config.imagePlacement = .leading
                config.imagePadding = 4
                config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: sortFont, scale: .small)
                config.image = UIImage(systemName: "arrow.up.arrow.down")
                var attributed = AttributedString(sort.shortSortLabel)
                attributed.font = sortFont
                config.attributedTitle = attributed
                sortButton.configuration = config
                sortButton.accessibilityValue = sort.title
                sortButton.menu = UIMenu(
                    title: "评论排序", options: .singleSelection,
                    children: CommentSort.allCases.map { item in
                        UIAction(
                            title: item.menuItemTitle, image: UIImage(systemName: item.symbolName),
                            state: item == sort ? .on : .off
                        ) { [weak self] _ in
                            guard let self, item != self.selectedSort else { return }
                            UISelectionFeedbackGenerator().selectionChanged()
                            self.onSelectSort?(item)
                        }
                    })
            }

            if isLoadingAllForTree {
                spinner.startAnimating()
                progressView.isHidden = false
                progressView.progress = Float(min(max(progress, 0.05), 1))
            } else {
                spinner.stopAnimating()
                progressView.isHidden = true
            }

        case .dialog(let count):
            titleLabel.text = "对话上下文 · \(BiliFormatters.compactCount(count))"
            accessibilityIdentifier = nil
            sortButton.isHidden = true
            spinner.stopAnimating()
            progressView.isHidden = true
            dividerView.isHidden = false
        }
        setNeedsLayout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        spinner.stopAnimating()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let height = contentView.bounds.height
        let topY: CGFloat = 10
        let hairline = 1.0 / max(displayScale, 1)

        var rightCursor = width - horizontalPadding
        let rowHeight: CGFloat = sortButton.isHidden ? ceil(titleLabel.font.lineHeight) : max(ceil(titleLabel.font.lineHeight), 28)

        if !sortButton.isHidden {
            let sz = sortButton.sizeThatFits(CGSize(width: 120, height: rowHeight))
            let btnW = ceil(sz.width)
            let btnH = max(ceil(sz.height), 28)
            sortButton.frame = CGRect(
                x: max(horizontalPadding, rightCursor - btnW),
                y: topY + floor((rowHeight - btnH) * 0.5),
                width: btnW,
                height: btnH)
            rightCursor = sortButton.frame.minX - 6
        }

        if spinner.isAnimating {
            let sz = spinner.intrinsicContentSize
            spinner.frame = CGRect(
                x: max(horizontalPadding, rightCursor - sz.width),
                y: topY + floor((rowHeight - sz.height) * 0.5),
                width: sz.width,
                height: sz.height)
            rightCursor = spinner.frame.minX - 6
        }

        let titleH = ceil(titleLabel.font.lineHeight)
        titleLabel.frame = CGRect(
            x: horizontalPadding,
            y: topY + floor((rowHeight - titleH) * 0.5),
            width: max(rightCursor - horizontalPadding, 40),
            height: titleH)

        if !progressView.isHidden {
            progressView.frame = CGRect(
                x: horizontalPadding,
                y: topY + rowHeight + 6,
                width: max(width - horizontalPadding * 2, 0),
                height: 4)
        }

        if !dividerView.isHidden {
            dividerView.frame = CGRect(x: 0, y: height - hairline, width: width, height: hairline)
        }
    }

    @objc private func handleSortTap() {
        UISelectionFeedbackGenerator().selectionChanged()
        onSelectSort?(selectedSort.toggled)
    }
}

@MainActor
final class VideoDetailCommentThreadHintNativeCell: UITableViewCell {
    private let label: UILabel = {
        let label = UILabel()
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }()

    private var horizontalPadding: CGFloat = 16

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()
        contentView.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func measureHeight(
        text: String, width: CGFloat, horizontalPadding: CGFloat, contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        let maxW = max(width - horizontalPadding * 2, 80)
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: maxW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        return (ceil(rect.height) + 12).rounded(.up)
    }

    func configure(text: String, horizontalPadding: CGFloat, contentSizeCategory: UIContentSizeCategory) {
        self.horizontalPadding = horizontalPadding
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        label.font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        label.text = text
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(
            x: horizontalPadding, y: 6,
            width: max(contentView.bounds.width - horizontalPadding * 2, 0),
            height: max(contentView.bounds.height - 12, 0))
    }
}

@MainActor
final class VideoDetailCommentThreadErrorNativeCell: UITableViewCell {
    private let cardView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        view.layer.cornerRadius = 14
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 0.6
        return view
    }()

    private let iconView: UIImageView = {
        let view = UIImageView(image: UIImage(systemName: "exclamationmark.circle"))
        view.tintColor = .systemOrange
        view.contentMode = .scaleAspectFit
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.text = "评论加载失败"
        label.textColor = .label
        label.numberOfLines = 1
        return label
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail
        return label
    }()

    private let retryButton = UIButton(type: .system)

    private var horizontalPadding: CGFloat = 16
    private var verticalInset: CGFloat = 16
    private var onRetry: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        retryButton.addTarget(self, action: #selector(handleRetryTap), for: .touchUpInside)

        contentView.addSubview(cardView)
        cardView.addSubview(iconView)
        cardView.addSubview(titleLabel)
        cardView.addSubview(messageLabel)
        cardView.addSubview(retryButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func measureHeight(
        message: String, width: CGFloat, horizontalPadding: CGFloat, verticalInset: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let titleFont = UIFont.systemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize, weight: .semibold)
        let msgFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let innerW = max(width - horizontalPadding * 2 - 26, 80)
        let msgRect = (message as NSString).boundingRect(
            with: CGSize(width: innerW, height: ceil(msgFont.lineHeight) * 2 + 4),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: msgFont],
            context: nil)
        let msgH = min(ceil(msgRect.height), ceil(msgFont.lineHeight * 2) + 2)
        let cardH = 13 + max(ceil(titleFont.lineHeight), 20) + 10 + msgH + 10 + 34 + 13
        return (cardH + verticalInset * 2).rounded(.up)
    }

    func configure(
        message: String,
        horizontalPadding: CGFloat,
        verticalInset: CGFloat,
        appTintUIColor: UIColor,
        contentSizeCategory: UIContentSizeCategory,
        retry: @escaping () -> Void
    ) {
        self.horizontalPadding = horizontalPadding
        self.verticalInset = verticalInset
        self.onRetry = retry

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let subSize = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
        titleLabel.font = UIFont.systemFont(ofSize: subSize, weight: .semibold)
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        messageLabel.font = captionFont
        messageLabel.text = message

        let btnFont = UIFont.systemFont(ofSize: captionFont.pointSize, weight: .semibold)
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = appTintUIColor
        config.baseForegroundColor = appTintUIColor
        config.imagePlacement = .leading
        config.imagePadding = 5
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: btnFont, scale: .small)
        config.image = UIImage(systemName: "arrow.clockwise")
        var attributed = AttributedString("重试")
        attributed.font = btnFont
        config.attributedTitle = attributed
        retryButton.configuration = config
        retryButton.accessibilityLabel = "重试"

        cardView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).withAlphaComponent(0.08).cgColor
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let cardW = max(width - horizontalPadding * 2, 0)
        let cardH = max(contentView.bounds.height - verticalInset * 2, 0)
        cardView.frame = CGRect(x: horizontalPadding, y: verticalInset, width: cardW, height: cardH)
        cardView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).withAlphaComponent(0.08).cgColor

        let innerW = max(cardW - 26, 0)
        let headerH = max(ceil(titleLabel.font.lineHeight), 20)
        iconView.frame = CGRect(x: 13, y: 13 + floor((headerH - 18) * 0.5), width: 18, height: 18)
        titleLabel.frame = CGRect(x: 13 + 18 + 8, y: 13, width: max(innerW - 26, 0), height: headerH)

        let msgSize = messageLabel.sizeThatFits(CGSize(width: innerW, height: ceil(messageLabel.font.lineHeight) * 2 + 4))
        let msgH = min(ceil(msgSize.height), ceil(messageLabel.font.lineHeight * 2) + 2)
        messageLabel.frame = CGRect(x: 13, y: 13 + headerH + 10, width: innerW, height: msgH)

        let btnSize = retryButton.sizeThatFits(CGSize(width: innerW, height: 44))
        retryButton.frame = CGRect(
            x: 13, y: messageLabel.frame.maxY + 10, width: min(ceil(btnSize.width), innerW), height: max(ceil(btnSize.height), 34))
    }

    @objc private func handleRetryTap() {
        onRetry?()
    }
}

@MainActor
final class VideoDetailCommentThreadEmptyNativeCell: UITableViewCell {
    private let cardView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(VideoDetailTheme.surface)
        view.layer.cornerRadius = 18
        view.layer.cornerCurve = .continuous
        view.layer.borderWidth = 0.6
        return view
    }()

    private let iconView: UIImageView = {
        let view = UIImageView()
        view.tintColor = .secondaryLabel
        view.contentMode = .scaleAspectFit
        return view
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.textColor = .label
        label.numberOfLines = 0
        return label
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }()

    private var horizontalPadding: CGFloat = 16

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        contentView.addSubview(cardView)
        cardView.addSubview(iconView)
        cardView.addSubview(titleLabel)
        cardView.addSubview(messageLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func measureHeight(
        title: String, message: String, width: CGFloat, horizontalPadding: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let titleFont = UIFont.systemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits).pointSize, weight: .semibold)
        let msgFont = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let textW = max(width - horizontalPadding * 2 - 40, 80)
        let titleH = ceil(
            (title as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: titleFont], context: nil
            ).height)
        let msgH = ceil(
            (message as NSString).boundingRect(
                with: CGSize(width: textW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: msgFont], context: nil
            ).height)
        return (16 + 24 + 34 + 10 + titleH + 6 + msgH + 24 + 16).rounded(.up)
    }

    func configure(
        title: String, iconName: String, message: String, horizontalPadding: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) {
        self.horizontalPadding = horizontalPadding
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let headlineSize = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits).pointSize
        titleLabel.font = UIFont.systemFont(ofSize: headlineSize, weight: .semibold)
        titleLabel.text = title
        messageLabel.font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        messageLabel.text = message
        iconView.image = UIImage(
            systemName: iconName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .regular))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let cardW = max(width - horizontalPadding * 2, 0)
        let cardH = max(contentView.bounds.height - 32, 0)
        cardView.frame = CGRect(x: horizontalPadding, y: 16, width: cardW, height: cardH)
        cardView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).withAlphaComponent(0.12).cgColor

        let textW = max(cardW - 40, 0)
        var y: CGFloat = 24
        iconView.frame = CGRect(x: floor((cardW - 34) * 0.5), y: y, width: 34, height: 34)
        y += 34 + 10
        let titleH = ceil(titleLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height)
        titleLabel.frame = CGRect(x: 20, y: y, width: textW, height: titleH)
        y += titleH + 6
        let msgH = ceil(messageLabel.sizeThatFits(CGSize(width: textW, height: .greatestFiniteMagnitude)).height)
        messageLabel.frame = CGRect(x: 20, y: y, width: textW, height: msgH)
    }
}

@MainActor
final class VideoDetailCommentThreadFooterNativeCell: UITableViewCell {
    enum DisplayState: Equatable {
        case loading(String)
        case expand(title: String, isFolded: Bool)
    }

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        return indicator
    }()

    private let loadingLabel: UILabel = {
        let label = UILabel()
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        return label
    }()

    private let expandButton = UIButton(type: .system)

    private var state: DisplayState = .loading("")
    private var horizontalPadding: CGFloat = 16
    private var onTapExpand: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        expandButton.contentHorizontalAlignment = .leading
        expandButton.addTarget(self, action: #selector(handleExpandTap), for: .touchUpInside)

        contentView.addSubview(activityIndicator)
        contentView.addSubview(loadingLabel)
        contentView.addSubview(expandButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        activityIndicator.stopAnimating()
        onTapExpand = nil
    }

    static func measureHeight(state: DisplayState, contentSizeCategory: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionSize = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).pointSize
        let font = UIFont.systemFont(ofSize: captionSize, weight: .semibold)
        switch state {
        case .loading:
            return (12 + 12 + max(20, ceil(font.lineHeight)) + 12 + 12).rounded(.up)
        case .expand:
            return (12 + max(44, ceil(font.lineHeight) + 12) + 12).rounded(.up)
        }
    }

    func configure(
        state: DisplayState,
        horizontalPadding: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        onTapExpand: (() -> Void)?
    ) {
        self.state = state
        self.horizontalPadding = horizontalPadding
        self.onTapExpand = onTapExpand

        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionSize = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).pointSize
        let font = UIFont.systemFont(ofSize: captionSize, weight: .semibold)

        switch state {
        case .loading(let title):
            expandButton.isHidden = true
            loadingLabel.isHidden = false
            loadingLabel.font = font
            loadingLabel.text = title
            activityIndicator.startAnimating()
            accessibilityLabel = title

        case .expand(let title, let isFolded):
            activityIndicator.stopAnimating()
            loadingLabel.isHidden = true
            expandButton.isHidden = false
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = CommentPalette.replyActionUI
            config.imagePlacement = .leading
            config.imagePadding = 5
            config.contentInsets = .zero
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: font, scale: .small)
            config.image = UIImage(systemName: "chevron.down")
            var attributed = AttributedString(title)
            attributed.font = font
            config.attributedTitle = attributed
            expandButton.configuration = config
            expandButton.accessibilityIdentifier = isFolded ? "comments.replies.expandFolded" : "comments.replies.loadMore"
            expandButton.accessibilityLabel = title
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let height = contentView.bounds.height
        let contentW = max(width - horizontalPadding * 2, 0)
        switch state {
        case .loading:
            let indSize = activityIndicator.intrinsicContentSize
            let lblSize = loadingLabel.sizeThatFits(CGSize(width: contentW, height: height))
            let totalW = indSize.width + 9 + ceil(lblSize.width)
            let startX = max(horizontalPadding, floor((width - totalW) * 0.5))
            let midY = height * 0.5
            activityIndicator.frame = CGRect(
                x: startX, y: floor(midY - indSize.height * 0.5), width: indSize.width, height: indSize.height)
            loadingLabel.frame = CGRect(
                x: startX + indSize.width + 9, y: floor(midY - ceil(lblSize.height) * 0.5),
                width: min(ceil(lblSize.width), max(width - horizontalPadding - (startX + indSize.width + 9), 0)),
                height: ceil(lblSize.height))
        case .expand:
            let btnH = max(height - 24, 44)
            expandButton.frame = CGRect(
                x: horizontalPadding, y: floor((height - btnH) * 0.5), width: contentW, height: btnH)
        }
    }

    @objc private func handleExpandTap() {
        onTapExpand?()
    }
}

// MARK: - Unified Pure UIKit Thread Comment / Reply Cell

@MainActor
private final class ThreadExpandedHitControl: UIControl {
    var hitTestOutsets = UIEdgeInsets(top: 10, left: 6, bottom: 10, right: 6)
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = bounds.inset(
            by: UIEdgeInsets(
                top: -hitTestOutsets.top, left: -hitTestOutsets.left,
                bottom: -hitTestOutsets.bottom, right: -hitTestOutsets.right))
        return expanded.contains(point)
    }
}

@MainActor
private final class ThreadPictureTileControl: UIControl {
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
        clipsToBounds = true
        backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        placeholderIconView.image = UIImage(systemName: "photo.fill")
        placeholderIconView.tintColor = UIColor.secondaryLabel.withAlphaComponent(0.5)
        placeholderIconView.contentMode = .scaleAspectFit
        placeholderIconView.isUserInteractionEnabled = false
        addSubview(placeholderIconView)

        badgePill.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        badgePill.textColor = .white
        badgePill.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        badgePill.textAlignment = .center
        badgePill.layer.masksToBounds = true
        badgePill.isHidden = true
        badgePill.isUserInteractionEnabled = false
        addSubview(badgePill)

        overflowLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        overflowLabel.textColor = .white
        overflowLabel.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        overflowLabel.textAlignment = .center
        overflowLabel.layer.masksToBounds = true
        overflowLabel.isHidden = true
        overflowLabel.isUserInteractionEnabled = false
        addSubview(overflowLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reset() {
        imageTask?.cancel()
        imageTask = nil
        currentRequestKey = nil
        currentItemID = ""
        imageView.image = nil
        placeholderIconView.isHidden = false
        badgePill.isHidden = true
        overflowLabel.isHidden = true
        alpha = 1
        isHidden = true
    }

    func configure(
        spec: VideoDetailCommentThreadPictureTileSpec, displayScale: CGFloat, previewGroup: ZoomyImagePreviewGroup
    ) {
        isHidden = false
        currentItemID = spec.item.id
        layer.cornerRadius = spec.cornerRadius
        imageView.layer.cornerRadius = spec.cornerRadius
        imageView.contentAlignment = spec.item.isLongImage ? .top : .center
        accessibilityLabel = spec.accessibilityLabel
        previewGroup.register(anchor: sourceAnchor, itemID: spec.item.id)
        alpha = previewGroup.isItemHidden(spec.item.id) ? 0 : 1

        if let badge = spec.badgeText, !badge.isEmpty, spec.overflowCountText == nil {
            badgePill.text = badge
            badgePill.isHidden = false
        } else {
            badgePill.isHidden = true
        }
        if let overflow = spec.overflowCountText, !overflow.isEmpty {
            overflowLabel.text = overflow
            overflowLabel.isHidden = false
        } else {
            overflowLabel.isHidden = true
        }

        if currentRequestKey != spec.requestKey || imageView.image == nil {
            imageTask?.cancel()
            imageTask = nil
            currentRequestKey = spec.requestKey

            let primary = spec.primaryURL
            let fallback = spec.fallbackURL
            let targetPx = spec.targetPixelSize
            let cached =
                primary.flatMap {
                    RemoteImageDecodedMemoryStore.shared.image(
                        for: $0, scale: displayScale, targetPixelSize: targetPx)
                }
                ?? fallback.flatMap {
                    RemoteImageDecodedMemoryStore.shared.image(
                        for: $0, scale: displayScale, targetPixelSize: targetPx)
                }
            if let cached {
                imageView.image = cached
                placeholderIconView.isHidden = true
                previewGroup.setImage(cached, for: spec.item.id, quality: .thumbnail)
            } else {
                imageView.image = nil
                placeholderIconView.isHidden = false
                if let url = primary ?? fallback {
                    let expectedKey = spec.requestKey
                    let itemID = spec.item.id
                    imageTask = Task { [weak self, weak previewGroup] in
                        var loaded = await RemoteImageCache.shared.load(
                            url: url, scale: displayScale, targetPixelSize: targetPx, priority: .visible)
                        if loaded == nil, let fallback, fallback != url, !Task.isCancelled {
                            loaded = await RemoteImageCache.shared.load(
                                url: fallback, scale: displayScale, targetPixelSize: targetPx, priority: .visible)
                        }
                        guard let self, !Task.isCancelled, self.currentRequestKey == expectedKey else { return }
                        if let loaded {
                            self.imageView.image = loaded
                            self.placeholderIconView.isHidden = true
                            previewGroup?.setImage(loaded, for: itemID, quality: .thumbnail)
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
        if let window {
            sourceAnchor.update(view: self, windowFrame: convert(bounds, to: window).integral)
        }
        let iconSide = min(max(min(bounds.width, bounds.height) * 0.28, 16), 28)
        placeholderIconView.frame = CGRect(
            x: (bounds.width - iconSide) * 0.5, y: (bounds.height - iconSide) * 0.5, width: iconSide, height: iconSide)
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

@MainActor
final class VideoDetailCommentThreadItemNativeTableViewCell: UITableViewCell, UIContextMenuInteractionDelegate {
    private static let guideSeparatorColor = UIColor { traits in
        let base = UIColor.separator.resolvedColor(with: traits)
        return base.withAlphaComponent(base.cgColor.alpha * 0.65)
    }

    private struct ConfigureSignature: Equatable {
        let input: VideoDetailCommentThreadRowInput
        let totalHeight: CGFloat
        let tableWidth: CGFloat
        let horizontalPadding: CGFloat
        let ownerMID: Int?
        let contentSizeCategory: UIContentSizeCategory
        let appTintColor: Color
        let isTranslated: Bool
        let isTranslationLoading: Bool
        let longPressActionsEnabled: Bool
        let canFullRowTapReply: Bool
        let likeEntryKey: CommentLikeEntryKey?
        let likeDisplayState: CommentLikeDisplayState
    }

    private let highlightOverlayView = UIView()
    private let fullRowTapButton = UIControl()
    private let guideTapControl = UIControl()
    private let guideLineView = UIView()

    private let placeholderBannerView = UIView()
    private let placeholderIconView = UIImageView()
    private let placeholderLabel = UILabel()

    private let avatarControl = ThreadExpandedHitControl()
    private let avatarImageView = UIImageView()
    private let avatarPlaceholderView = UIImageView()

    private let authorLabel = UILabel()
    private let upBadgeImageView = UIImageView()
    private let timeLabel = UILabel()

    private let likeControl = ThreadExpandedHitControl()
    private let likeIconView = UIImageView()
    private let likeCountLabel = UILabel()

    private let bodyLabel = BiliInteractiveAttributedLabel()

    private let translationControl = UIControl()
    private let translationIconView = UIImageView()
    private let translationSpinner = UIActivityIndicatorView(style: .medium)
    private let translationTitleLabel = UILabel()

    private var mosaicContainerView: UIView?
    private var pictureTilePool: [ThreadPictureTileControl] = []
    private let previewGroup = ZoomyImagePreviewGroup()
    private var previewActiveCancellable: AnyCancellable?

    private let dialogButton = UIButton(type: .system)
    private let collapseButton = UIButton(type: .system)
    private let focusParentButton = UIButton(type: .system)
    private let dividerView = UIView()

    private var currentLayout: VideoDetailCommentThreadMeasuredLayout?
    private var currentTypography: VideoDetailCommentNativeTypographyCache?
    private var currentEnvironment: VideoDetailCommentThreadCellEnvironment?
    private var currentAvatarKey: String?
    private var avatarLoadTask: Task<Void, Never>?
    private var bodyEmoteTasks: [URL: Task<Void, Never>] = [:]

    private var likeEntryKey: CommentLikeEntryKey?
    private var likeDisplayState = CommentLikeDisplayState(isLiked: false, likeCount: 0)
    private var isMutatingLike = false
    private var lastHighlightTrigger: Int = -1
    private var lastHighlightedCommentID: Int?
    private var lastConfigureSignature: ConfigureSignature?

    private var onShowDialog: (() -> Void)?
    private var onToggleCollapse: (() -> Void)?
    private var onFocusParent: (() -> Void)?
    private var onTranslationStateChanged: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        highlightOverlayView.isUserInteractionEnabled = false
        highlightOverlayView.alpha = 0
        contentView.addSubview(highlightOverlayView)

        fullRowTapButton.backgroundColor = .clear
        fullRowTapButton.addTarget(self, action: #selector(handleFullRowReplyTap), for: .touchUpInside)
        contentView.addSubview(fullRowTapButton)

        guideTapControl.backgroundColor = .clear
        guideTapControl.isHidden = true
        guideTapControl.addTarget(self, action: #selector(handleGuideTap), for: .touchUpInside)
        contentView.addSubview(guideTapControl)

        guideLineView.layer.cornerRadius = 1
        guideLineView.isUserInteractionEnabled = false
        guideTapControl.addSubview(guideLineView)

        placeholderBannerView.backgroundColor = .secondarySystemFill
        placeholderBannerView.layer.cornerRadius = 8
        placeholderBannerView.layer.cornerCurve = .continuous
        placeholderBannerView.isHidden = true
        contentView.addSubview(placeholderBannerView)

        placeholderIconView.tintColor = .secondaryLabel
        placeholderIconView.contentMode = .scaleAspectFit
        placeholderBannerView.addSubview(placeholderIconView)

        placeholderLabel.textColor = .secondaryLabel
        placeholderLabel.numberOfLines = 0
        placeholderBannerView.addSubview(placeholderLabel)

        avatarControl.hitTestOutsets = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        avatarControl.addTarget(self, action: #selector(handleAvatarTap), for: .touchUpInside)
        contentView.addSubview(avatarControl)

        avatarPlaceholderView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarPlaceholderView.tintColor = .tertiaryLabel
        avatarPlaceholderView.contentMode = .scaleAspectFit
        avatarPlaceholderView.isUserInteractionEnabled = false
        avatarControl.addSubview(avatarPlaceholderView)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.isUserInteractionEnabled = false
        avatarControl.addSubview(avatarImageView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(authorLabel)

        upBadgeImageView.image = UIImage(named: "UPBadge")
        upBadgeImageView.contentMode = .scaleAspectFit
        upBadgeImageView.isHidden = true
        contentView.addSubview(upBadgeImageView)

        timeLabel.textColor = CommentPalette.secondaryMetaUI
        timeLabel.numberOfLines = 1
        contentView.addSubview(timeLabel)

        likeControl.hitTestOutsets = UIEdgeInsets(top: 11, left: 8, bottom: 11, right: 8)
        likeControl.addTarget(self, action: #selector(handleLikeTap), for: .touchUpInside)
        contentView.addSubview(likeControl)

        likeIconView.contentMode = .scaleAspectFit
        likeIconView.isUserInteractionEnabled = false
        likeControl.addSubview(likeIconView)

        likeCountLabel.numberOfLines = 1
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

        dialogButton.contentHorizontalAlignment = .leading
        dialogButton.isHidden = true
        dialogButton.addTarget(self, action: #selector(handleDialogTap), for: .touchUpInside)
        contentView.addSubview(dialogButton)

        collapseButton.contentHorizontalAlignment = .leading
        collapseButton.isHidden = true
        collapseButton.addTarget(self, action: #selector(handleCollapseTap), for: .touchUpInside)
        contentView.addSubview(collapseButton)

        focusParentButton.contentHorizontalAlignment = .leading
        focusParentButton.isHidden = true
        focusParentButton.addTarget(self, action: #selector(handleFocusParentTap), for: .touchUpInside)
        contentView.addSubview(focusParentButton)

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

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
        highlightOverlayView.layer.removeAllAnimations()
        highlightOverlayView.alpha = 0
    }

    private func cancelEmoteTasks() {
        for task in bodyEmoteTasks.values { task.cancel() }
        bodyEmoteTasks.removeAll()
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

    func triggerHighlightFlash(tintUIColor: UIColor, steadyOpacity: CGFloat, reduceMotion: Bool) {
        highlightOverlayView.layer.removeAllAnimations()
        highlightOverlayView.backgroundColor = tintUIColor
        if reduceMotion {
            highlightOverlayView.alpha = max(0.10, steadyOpacity)
            return
        }
        highlightOverlayView.alpha = max(0.18, steadyOpacity)
        UIView.animate(
            withDuration: 0.95, delay: 0.15, options: [.curveEaseOut, .allowUserInteraction],
            animations: { [weak self] in
                self?.highlightOverlayView.alpha = steadyOpacity
            })
    }

    func configure(
        layout: VideoDetailCommentThreadMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        cellEnvironment: VideoDetailCommentThreadCellEnvironment,
        displayScale: CGFloat,
        longPressActionsEnabled: Bool,
        interactionAccountScope: String,
        onShowDialog: (() -> Void)?,
        onToggleCollapse: (() -> Void)?,
        onFocusParent: (() -> Void)?,
        onTranslationStateChanged: @escaping () -> Void
    ) {
        currentLayout = layout
        currentTypography = typography
        currentEnvironment = cellEnvironment
        self.onShowDialog = onShowDialog
        self.onToggleCollapse = onToggleCollapse
        self.onFocusParent = onFocusParent
        self.onTranslationStateChanged = onTranslationStateChanged

        let input = layout.input
        let comment = input.comment
        let display = input.display
        let canFullRowTapReply = !input.isTreePlaceholder && !longPressActionsEnabled && cellEnvironment.replyToComment != nil
        let resolvedLikeKey: CommentLikeEntryKey? =
            if !input.isTreePlaceholder, let target = cellEnvironment.commentLikeTarget, comment.rpid > 0 {
                CommentLikeEntryKey(
                    accountScope: interactionAccountScope, oid: target.oid, type: target.type, rpid: comment.rpid)
            } else {
                nil
            }
        let resolvedLikeState = CommentLikeStateStore.shared.resolvedState(for: comment, key: resolvedLikeKey)
        let signature = ConfigureSignature(
            input: input,
            totalHeight: layout.totalHeight,
            tableWidth: layout.tableWidth,
            horizontalPadding: layout.horizontalPadding,
            ownerMID: cellEnvironment.ownerMID,
            contentSizeCategory: typography.contentSizeCategory,
            appTintColor: cellEnvironment.appTintColor,
            isTranslated: layout.isTranslated,
            isTranslationLoading: layout.isTranslationLoading,
            longPressActionsEnabled: longPressActionsEnabled,
            canFullRowTapReply: canFullRowTapReply,
            likeEntryKey: resolvedLikeKey,
            likeDisplayState: resolvedLikeState)

        let appTintUIColor = UIColor(cellEnvironment.appTintColor)

        // Update highlight flash state even if signature matches when trigger changes
        if input.isHighlighted {
            let shouldFlash = lastHighlightedCommentID != comment.id || lastHighlightTrigger != input.highlightTrigger
            lastHighlightedCommentID = comment.id
            lastHighlightTrigger = input.highlightTrigger
            if shouldFlash {
                triggerHighlightFlash(
                    tintUIColor: appTintUIColor,
                    steadyOpacity: input.steadyHighlightOpacity,
                    reduceMotion: cellEnvironment.reduceMotion)
            }
        } else {
            highlightOverlayView.layer.removeAllAnimations()
            highlightOverlayView.alpha = 0
            if lastHighlightedCommentID == comment.id {
                lastHighlightedCommentID = nil
                lastHighlightTrigger = -1
            }
        }

        let hasPendingVisualAssets =
            !input.isTreePlaceholder
            && (!layout.bodyMissingImageURLs.isEmpty
                || (display.avatarURLString != nil && avatarImageView.image == nil))
        if !hasPendingVisualAssets, lastConfigureSignature == signature {
            return
        }
        lastConfigureSignature = signature

        // Tree guide line
        let showsGuide = input.visualDepth > 0
        guideTapControl.isHidden = !showsGuide
        if showsGuide {
            guideLineView.backgroundColor =
                input.isHighlighted ? appTintUIColor.withAlphaComponent(0.85) : Self.guideSeparatorColor
        }

        // Placeholder vs Normal reply
        let isPlaceholder = input.isTreePlaceholder
        placeholderBannerView.isHidden = !isPlaceholder
        avatarControl.isHidden = isPlaceholder
        authorLabel.isHidden = isPlaceholder
        upBadgeImageView.isHidden = isPlaceholder || !layout.showsUPBadge
        timeLabel.isHidden = isPlaceholder || layout.timeText.isEmpty
        likeControl.isHidden = isPlaceholder
        bodyLabel.isHidden = isPlaceholder
        translationControl.isHidden = isPlaceholder || !layout.showsTranslationToggle
        dialogButton.isHidden = isPlaceholder || !input.canShowDialog
        fullRowTapButton.isUserInteractionEnabled = canFullRowTapReply
        fullRowTapButton.isAccessibilityElement = canFullRowTapReply
        dividerView.isHidden = !input.showsBottomDivider

        if isPlaceholder {
            cancelEmoteTasks()
            avatarLoadTask?.cancel()
            avatarLoadTask = nil
            for tile in pictureTilePool { tile.reset() }
            mosaicContainerView?.isHidden = true

            if let reason = input.placeholderReason {
                let cfg = UIImage.SymbolConfiguration(font: typography.caption2Font)
                placeholderIconView.image = UIImage(
                    systemName: reason == .deleted ? "trash" : "eye.slash", withConfiguration: cfg)
                placeholderLabel.font = typography.captionFont
                placeholderLabel.text = layout.placeholderText
            }
        } else {
            fullRowTapButton.accessibilityTraits = .button
            fullRowTapButton.accessibilityLabel = "回复 \(display.authorName) 的评论"
            fullRowTapButton.accessibilityHint = "轻点以回复"
            fullRowTapButton.accessibilityIdentifier = "dynamic.comment.reply.fullRow"

            configureAvatar(display: display, avatarSize: input.avatarSize, scale: max(displayScale, 2))

            if authorLabel.font != typography.authorFont { authorLabel.font = typography.authorFont }
            if authorLabel.text != display.authorName { authorLabel.text = display.authorName }
            if layout.showsUPBadge { upBadgeImageView.tintColor = appTintUIColor }

            if !layout.timeText.isEmpty {
                if timeLabel.font != typography.metaFont { timeLabel.font = typography.metaFont }
                if timeLabel.text != layout.timeText { timeLabel.text = layout.timeText }
            }

            likeEntryKey = resolvedLikeKey
            likeControl.isUserInteractionEnabled = resolvedLikeKey != nil
            likeControl.isAccessibilityElement = resolvedLikeKey != nil
            likeDisplayState = resolvedLikeState
            refreshLikeAppearance()

            bodyLabel.numberOfLines = 0
            bodyLabel.lineBreakMode = layout.bodyInput.lineBreakMode
            bodyLabel.lineBreakStrategy = layout.bodyInput.lineBreakStrategy
            bodyLabel.preferredMaxLayoutWidth = layout.bodyFrame.width
            bodyLabel.attributedText = layout.bodyAttributedText
            bodyLabel.onLinkTap = { [weak self] url in self?.handleURLTap(url) }
            bodyLabel.onEmoteTap = { [weak self] preview in
                self?.currentEnvironment?.commentActionCoordinator?.presentEmotePreview(preview)
            }
            bodyLabel.onNonLinkTap = canFullRowTapReply ? { [weak self] in
                guard let self, let current = self.currentLayout?.input.comment else { return }
                self.currentEnvironment?.replyToComment?(current)
            } : nil

            cancelEmoteTasks()
            loadMissingEmotes(layout.bodyMissingImageURLs, for: layout.bodyInput, commentID: comment.id)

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

            configurePictures(layout: layout, displayScale: max(displayScale, 2))

            if input.canShowDialog {
                var config = UIButton.Configuration.plain()
                config.baseForegroundColor = CommentPalette.replyActionUI
                config.imagePlacement = .leading
                config.imagePadding = 5
                config.contentInsets = .zero
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                    font: typography.replyActionFont, scale: .small)
                config.image = UIImage(systemName: "text.bubble")
                var attributed = AttributedString("查看对话 ›")
                attributed.font = typography.replyActionFont
                config.attributedTitle = attributed
                dialogButton.configuration = config
                dialogButton.accessibilityLabel = "查看对话"
                dialogButton.accessibilityIdentifier = "dynamic.comment.reply.showDialog.\(comment.id)"
            }
        }

        // Branch controls
        configureBranchControls(layout: layout, typography: typography)
        setNeedsLayout()
    }

    private func configureAvatar(display: VideoDetailCommentDisplayModel, avatarSize: CGFloat, scale: CGFloat) {
        let hasOwner = (display.authorOwner?.mid ?? 0) > 0 && currentEnvironment?.openVideoOwnerRoute != nil
        avatarControl.isUserInteractionEnabled = hasOwner
        avatarControl.isAccessibilityElement = hasOwner
        avatarControl.accessibilityTraits = .button
        avatarControl.accessibilityLabel = display.authorOwner.map { "查看 \($0.name) 的个人主页" }

        let request = VideoDetailCommentTablePrefetchPolicy.avatarRequest(for: display.avatarURLString)
        let targetPx = request.targetPixelSize
        let primaryURL = request.primaryURL
        let fallbackURL = request.fallbackURL
        let key = "\(primaryURL?.absoluteString ?? fallbackURL?.absoluteString ?? "")|\(targetPx)"

        guard primaryURL != nil || fallbackURL != nil else {
            avatarLoadTask?.cancel()
            avatarLoadTask = nil
            currentAvatarKey = nil
            avatarImageView.image = nil
            avatarPlaceholderView.isHidden = false
            return
        }

        if currentAvatarKey != key || avatarImageView.image == nil {
            avatarLoadTask?.cancel()
            avatarLoadTask = nil
            currentAvatarKey = key
            let cached =
                primaryURL.flatMap {
                    RemoteImageDecodedMemoryStore.shared.image(for: $0, scale: scale, targetPixelSize: targetPx)
                }
                ?? fallbackURL.flatMap {
                    RemoteImageDecodedMemoryStore.shared.image(for: $0, scale: scale, targetPixelSize: targetPx)
                }
            if let cached {
                avatarImageView.image = cached
                avatarPlaceholderView.isHidden = true
            } else {
                avatarImageView.image = nil
                avatarPlaceholderView.isHidden = false
                if let url = primaryURL ?? fallbackURL {
                    let expectedKey = key
                    avatarLoadTask = Task { [weak self] in
                        var img = await RemoteImageCache.shared.load(
                            url: url, scale: scale, targetPixelSize: targetPx, priority: .visible)
                        if img == nil, let fallbackURL, fallbackURL != url, !Task.isCancelled {
                            img = await RemoteImageCache.shared.load(
                                url: fallbackURL, scale: scale, targetPixelSize: targetPx, priority: .visible)
                        }
                        guard let self, !Task.isCancelled, self.currentAvatarKey == expectedKey else { return }
                        if let img {
                            self.avatarImageView.image = img
                            self.avatarPlaceholderView.isHidden = true
                        } else {
                            self.currentAvatarKey = nil
                        }
                    }
                }
            }
        }
    }

    private func refreshLikeAppearance() {
        guard let typography = currentTypography else { return }
        let tint: UIColor = likeDisplayState.isLiked
            ? UIColor(currentEnvironment?.appTintColor ?? .pink)
            : CommentPalette.secondaryMetaUI
        let iconName = likeDisplayState.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup"
        let cfg = UIImage.SymbolConfiguration(pointSize: typography.likeSymbolPointSize, weight: .medium)
        likeIconView.image = UIImage(systemName: iconName, withConfiguration: cfg)
        likeIconView.tintColor = tint

        likeCountLabel.font = typography.likeFont
        likeCountLabel.textColor = tint
        if likeDisplayState.likeCount > 0 {
            likeCountLabel.text = BiliFormatters.compactCount(likeDisplayState.likeCount)
            likeCountLabel.isHidden = false
        } else {
            likeCountLabel.text = nil
            likeCountLabel.isHidden = true
        }
        likeControl.accessibilityLabel = likeDisplayState.isLiked ? "取消点赞" : "点赞"
        likeControl.accessibilityValue =
            likeDisplayState.likeCount > 0 ? "\(BiliFormatters.compactCount(likeDisplayState.likeCount))赞" : nil
    }

    private func configurePictures(layout: VideoDetailCommentThreadMeasuredLayout, displayScale: CGFloat) {
        guard !layout.pictureTiles.isEmpty else {
            mosaicContainerView?.isHidden = true
            for tile in pictureTilePool { tile.reset() }
            return
        }
        if mosaicContainerView == nil {
            let container = UIView()
            container.clipsToBounds = true
            container.layer.cornerCurve = .continuous
            contentView.addSubview(container)
            mosaicContainerView = container
        }
        guard let container = mosaicContainerView else { return }
        container.isHidden = false
        container.layer.cornerRadius = layout.mosaicCornerRadius

        while pictureTilePool.count < layout.pictureTiles.count {
            let tile = ThreadPictureTileControl()
            tile.tag = pictureTilePool.count
            tile.addTarget(self, action: #selector(handlePictureTileTap(_:)), for: .touchUpInside)
            container.addSubview(tile)
            pictureTilePool.append(tile)
        }
        for (idx, tile) in pictureTilePool.enumerated() {
            if idx < layout.pictureTiles.count {
                tile.configure(spec: layout.pictureTiles[idx], displayScale: displayScale, previewGroup: previewGroup)
            } else {
                tile.reset()
            }
        }
    }

    private func configureBranchControls(
        layout: VideoDetailCommentThreadMeasuredLayout, typography: VideoDetailCommentNativeTypographyCache
    ) {
        let input = layout.input
        collapseButton.isHidden = !input.hasChildren
        if input.hasChildren {
            var config = UIButton.Configuration.plain()
            config.imagePlacement = .leading
            config.imagePadding = 4
            if input.isCollapsed {
                config.cornerStyle = .capsule
                config.background.backgroundColor = .secondarySystemFill
                config.baseForegroundColor = .label
                config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                    font: typography.captionMediumFont, scale: .small)
                config.image = UIImage(systemName: "chevron.right")
                var attributed = AttributedString("展开 \(max(input.collapsedChildCount, 1)) 条回复")
                attributed.font = typography.captionMediumFont
                config.attributedTitle = attributed
            } else {
                config.baseForegroundColor = CommentPalette.secondaryMetaUI
                config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 6)
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                    font: typography.caption2MediumFont, scale: .small)
                config.image = UIImage(systemName: "chevron.up")
                var attributed = AttributedString("收起")
                attributed.font = typography.caption2MediumFont
                config.attributedTitle = attributed
            }
            collapseButton.configuration = config
        }

        let showsFocusParent = input.visualDepth > 0 && input.canFocusParent
        focusParentButton.isHidden = !showsFocusParent
        if showsFocusParent {
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = CommentPalette.secondaryMetaUI
            config.imagePlacement = .leading
            config.imagePadding = 4
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                font: typography.caption2MediumFont, scale: .small)
            config.image = UIImage(systemName: "arrow.turn.left.up")
            var attributed = AttributedString("父评论")
            attributed.font = typography.caption2MediumFont
            config.attributedTitle = attributed
            focusParentButton.configuration = config
        }
    }

    private func loadMissingEmotes(_ urls: [URL], for input: BiliEmoteRenderInput, commentID: Int) {
        guard !urls.isEmpty else { return }
        let baseCacheKey = input.cacheKey
        for url in urls {
            guard bodyEmoteTasks[url] == nil else { continue }
            let task = Task { [weak self] in
                let loaded = await BiliEmoteImageStore.shared.image(for: url)
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled, self.currentLayout?.input.comment.id == commentID else { return }
                    self.bodyEmoteTasks[url] = nil
                    guard loaded != nil else { return }
                    let rendered = input.render(baseCacheKey: baseCacheKey)
                    BiliLinkedText.cacheRenderResultIfComplete(rendered, for: baseCacheKey)
                    self.bodyLabel.attributedText = rendered.attributedString
                    self.bodyLabel.setNeedsDisplay()
                }
            }
            bodyEmoteTasks[url] = task
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightOverlayView.frame = contentView.bounds
        fullRowTapButton.frame = contentView.bounds
        guard let layout = currentLayout else { return }
        let input = layout.input

        if !guideTapControl.isHidden {
            let guideX = layout.horizontalPadding + max(input.indentWidth - 8, 2)
            guideTapControl.frame = CGRect(x: max(guideX - 6, 0), y: 0, width: 16, height: contentView.bounds.height)
            guideLineView.frame = CGRect(
                x: guideX - guideTapControl.frame.minX,
                y: 8,
                width: 2,
                height: max(contentView.bounds.height - 16, 0))
        }

        if input.isTreePlaceholder {
            placeholderBannerView.frame = layout.placeholderBannerFrame
            let bw = placeholderBannerView.bounds.width
            let bh = placeholderBannerView.bounds.height
            placeholderIconView.frame = CGRect(x: 10, y: floor((bh - 14) * 0.5), width: 14, height: 14)
            placeholderLabel.frame = CGRect(x: 30, y: 6, width: max(bw - 40, 0), height: max(bh - 12, 0))
        } else {
            avatarControl.frame = layout.avatarFrame
            avatarImageView.frame = avatarControl.bounds
            avatarImageView.layer.cornerRadius = layout.avatarFrame.width * 0.5
            avatarPlaceholderView.frame = avatarControl.bounds

            // Header row: Author + UP + Time ... Like
            let headerMidY = layout.headerTopY + layout.headerHeight * 0.5
            let likeIconSide = max(ceil(currentTypography?.likeSymbolPointSize ?? 12) + 2, 14)
            let countWidth: CGFloat = {
                guard !likeCountLabel.isHidden, let text = likeCountLabel.text, let font = likeCountLabel.font else {
                    return 0
                }
                return ceil((text as NSString).size(withAttributes: [.font: font]).width)
            }()
            let likeTotalW = likeIconSide + (countWidth > 0 ? 4 + countWidth : 0)
            let likeH = max(layout.headerHeight, 22)
            let likeX = max(layout.headerOriginX + 60, layout.headerMaxX - likeTotalW)
            likeControl.frame = CGRect(x: likeX, y: layout.headerTopY, width: likeTotalW, height: likeH)
            likeIconView.frame = CGRect(
                x: 0, y: floor((likeH - likeIconSide) * 0.5), width: likeIconSide, height: likeIconSide)
            if countWidth > 0 {
                let countH = ceil(likeCountLabel.font.lineHeight)
                likeCountLabel.frame = CGRect(
                    x: likeIconSide + 4, y: floor((likeH - countH) * 0.5), width: countWidth, height: countH)
            }

            let leftMaxX = max(layout.headerOriginX, likeX - 8)
            var fixedExtrasWidth: CGFloat = 0
            let upW: CGFloat = 17
            let upH: CGFloat = 13
            if layout.showsUPBadge { fixedExtrasWidth += 4 + upW }
            if !layout.timeText.isEmpty { fixedExtrasWidth += 6 + layout.timeSize.width }

            let desiredAuthorW = ceil(
                ((authorLabel.text ?? "") as NSString).size(withAttributes: [.font: authorLabel.font as Any]).width)
            let maxAuthorW = max(leftMaxX - layout.headerOriginX - fixedExtrasWidth, 24)
            let authorW = min(desiredAuthorW, maxAuthorW)
            let authorH = ceil(authorLabel.font.lineHeight)
            authorLabel.frame = CGRect(
                x: layout.headerOriginX, y: floor(headerMidY - authorH * 0.5), width: authorW, height: authorH)
            var cx = authorLabel.frame.maxX

            if layout.showsUPBadge {
                cx += 4
                upBadgeImageView.frame = CGRect(x: cx, y: floor(headerMidY - upH * 0.5), width: upW, height: upH)
                cx = upBadgeImageView.frame.maxX
            }
            if !layout.timeText.isEmpty {
                cx += 6
                let remW = max(leftMaxX - cx, 0)
                timeLabel.frame = CGRect(
                    x: cx, y: floor(headerMidY - layout.timeSize.height * 0.5),
                    width: min(layout.timeSize.width, remW), height: layout.timeSize.height)
            }

            bodyLabel.frame = layout.bodyFrame

            if !translationControl.isHidden {
                translationControl.frame = layout.translationButtonFrame
                let th = translationControl.bounds.height
                translationIconView.frame = CGRect(x: 0, y: floor((th - 14) * 0.5), width: 14, height: 14)
                translationSpinner.center = CGPoint(x: 7, y: th * 0.5)
                let titleH = ceil(translationTitleLabel.font.lineHeight)
                translationTitleLabel.frame = CGRect(
                    x: 18, y: floor((th - titleH) * 0.5),
                    width: max(translationControl.bounds.width - 18, 0), height: titleH)
            }

            if let container = mosaicContainerView, !container.isHidden {
                container.frame = layout.mosaicContainerFrame
                for (idx, tile) in pictureTilePool.enumerated() where idx < layout.pictureTiles.count {
                    tile.frame = layout.pictureTiles[idx].frame
                }
            }

            if !dialogButton.isHidden {
                dialogButton.frame = layout.dialogButtonFrame
            }
        }

        if !collapseButton.isHidden { collapseButton.frame = layout.collapseButtonFrame }
        if !focusParentButton.isHidden { focusParentButton.frame = layout.focusParentButtonFrame }
        if !dividerView.isHidden { dividerView.frame = layout.dividerFrame }
    }

    // MARK: - Actions

    @objc private func handleFullRowReplyTap() {
        guard let comment = currentLayout?.input.comment else { return }
        currentEnvironment?.replyToComment?(comment)
    }

    @objc private func handleGuideTap() {
        if let onToggleCollapse {
            onToggleCollapse()
        } else {
            onFocusParent?()
        }
    }

    @objc private func handleAvatarTap() {
        guard let owner = currentLayout?.input.display.authorOwner, owner.mid > 0 else { return }
        currentEnvironment?.openVideoOwnerRoute?(owner)
    }

    @objc private func handleDialogTap() {
        onShowDialog?()
    }

    @objc private func handleCollapseTap() {
        onToggleCollapse?()
    }

    @objc private func handleFocusParentTap() {
        onFocusParent?()
    }

    @objc private func handleTranslationTap() {
        guard let comment = currentLayout?.input.comment, let env = currentEnvironment else { return }
        let expectedRPID = comment.rpid
        Task { @MainActor [weak self] in
            await CommentTranslationStore.shared.toggleTranslation(
                for: comment,
                target: env.commentLikeTarget ?? env.commentModerationContext?.target,
                api: env.commentModerationContext?.api ?? env.dependencies.api,
                onToast: { message in env.commentActionCoordinator?.showToast(message) })
            if self?.currentLayout?.input.comment.rpid == expectedRPID {
                self?.onTranslationStateChanged?()
            }
        }
    }

    @objc private func handleLikeTap() {
        guard !isMutatingLike,
            let comment = currentLayout?.input.comment,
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
        lastConfigureSignature = nil
        refreshLikeAppearance()
        setNeedsLayout()
        store.setOverride(targetState, for: key)

        let expectedRPID = comment.rpid
        Task { @MainActor [weak self] in
            defer {
                store.endMutation(for: key)
                if self?.currentLayout?.input.comment.rpid == expectedRPID {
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
                if let self, self.currentLayout?.input.comment.rpid == expectedRPID {
                    self.likeDisplayState = previousState
                    self.lastConfigureSignature = nil
                    self.refreshLikeAppearance()
                    self.setNeedsLayout()
                }
                self?.emitFeedback("点赞未成功：\(error.localizedDescription)", env: env)
            }
        }
    }

    @objc private func handlePictureTileTap(_ sender: ThreadPictureTileControl) {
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

    private func handleURLTap(_ url: URL) {
        guard let env = currentEnvironment else { return }
        if let jump = BiliCommentTimestampExtractor.parseLinkURL(url), let ctx = env.commentTimestampJumpContext {
            Haptics.light()
            ctx.onSeek(TimeInterval(jump.seconds), jump.label)
            return
        }
        let targetURL = BiliEmoteText.normalizedActionURL(url)
        if let openAppURL = env.openAppURL {
            openAppURL(targetURL)
        } else {
            UIApplication.shared.open(targetURL)
        }
    }

    private func emitFeedback(_ message: String, env: VideoDetailCommentThreadCellEnvironment) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: message)
        if let coordinator = env.commentActionCoordinator {
            coordinator.showToast(message)
        } else if let moderation = env.commentModerationContext {
            moderation.onToast(message)
        }
    }

    // MARK: - UIContextMenuInteractionDelegate

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let layout = currentLayout, !layout.input.isTreePlaceholder, let env = currentEnvironment else { return nil }
        let comment = layout.input.comment
        let rawCopy = comment.content?.message?.removingHTMLTags().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyText: String? = rawCopy.isEmpty ? nil : rawCopy
        let replyCallback = env.replyToComment
        let moderationContext = env.commentModerationContext
        let coordinator = env.commentActionCoordinator
        guard copyText != nil || replyCallback != nil || moderationContext != nil || coordinator != nil else { return nil }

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
                        UIAction(title: "自由选择文字", image: UIImage(systemName: "text.cursor")) { _ in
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
                        let chain = env.replyChainProvider?(comment) ?? [comment]
                        coordinator.presentShareCard(
                            CommentShareCardPayload(
                                comments: chain.isEmpty ? [comment] : chain,
                                target: env.commentLikeTarget ?? moderationContext?.target,
                                contentOwnerMID: env.ownerMID ?? moderationContext?.contentOwnerMID))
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
            if !section1.isEmpty { menus.append(UIMenu(options: .displayInline, children: section1)) }
            if !section2.isEmpty { menus.append(UIMenu(options: .displayInline, children: section2)) }
            if !section3.isEmpty { menus.append(UIMenu(options: .displayInline, children: section3)) }
            return UIMenu(children: menus)
        }
    }
}

// MARK: - Unified Pure UIKit Table View Host for Replies Sheet & Dialog Page

@MainActor
final class VideoDetailCommentThreadTableView: UITableView {
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 10, abs(bounds.width - lastWidth) > 0.5 {
            lastWidth = bounds.width
            onWidthChange?(bounds.width)
        }
    }
}

@MainActor
struct VideoDetailCommentThreadTableViewHost: UIViewRepresentable {
    enum ContentMode {
        case replies(
            rootComment: Comment,
            snapshot: VideoDetailCommentThreadRepliesSnapshot,
            totalReplyCount: Int,
            selectedSort: CommentSort,
            isTreeMode: Bool,
            isLoadingAllForTree: Bool,
            treeProgress: Double,
            treeNodes: [CommentReplyTreeNode],
            collapsedNodeIDs: Set<Int>,
            highlightedReplyID: Int?,
            anchorHighlightTrigger: Int,
            focusedNodeID: Int?,
            focusScrollRevision: Int,
            scrollTargetID: Int?,
            scrollRequestToken: Int,
            scrollAnimated: Bool,
            selectSort: (CommentSort) -> Void,
            showDialog: (Comment) -> Void,
            onToggleCollapse: (Int) -> Void,
            onFocusParent: (CommentReplyTreeNode) -> Void,
            reload: () -> Void,
            loadMore: () -> Void,
            loadFolded: () -> Void)
        case dialog(
            rootComment: Comment,
            focusReply: Comment,
            snapshot: VideoDetailCommentThreadDialogSnapshot,
            scrollTargetID: Int?,
            scrollRequestToken: Int,
            scrollAnimated: Bool,
            reload: () -> Void,
            loadMore: () -> Void)
    }

    let mode: ContentMode
    let horizontalPadding: CGFloat
    let cellEnvironment: VideoDetailCommentThreadCellEnvironment
    var accessibilityIdentifier: String? = nil

    func makeCoordinator() -> Coordinator { Coordinator(props: self) }

    func makeUIView(context: Context) -> VideoDetailCommentThreadTableView {
        let tableView = VideoDetailCommentThreadTableView(frame: .zero, style: .plain)
        tableView.accessibilityIdentifier = accessibilityIdentifier
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 96
        tableView.sectionHeaderHeight = 0
        tableView.sectionFooterHeight = 0
        tableView.contentInsetAdjustmentBehavior = .automatic
        tableView.alwaysBounceVertical = true
        tableView.showsVerticalScrollIndicator = true
        tableView.showsHorizontalScrollIndicator = false
        tableView.keyboardDismissMode = .onDrag
        tableView.topEdgeEffect.style = .soft
        tableView.topEdgeEffect.isHidden = false
        tableView.delegate = context.coordinator
        tableView.prefetchDataSource = context.coordinator
        context.coordinator.attach(to: tableView)
        return tableView
    }

    func updateUIView(_ tableView: VideoDetailCommentThreadTableView, context: Context) {
        context.coordinator.update(props: self)
    }

    static func dismantleUIView(_ tableView: VideoDetailCommentThreadTableView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UITableViewDelegate, UITableViewDataSourcePrefetching {
        nonisolated enum Item: Hashable {
            case rootComment
            case sectionBand
            case repliesHeader
            case dialogHeader
            case treeFlatHint
            case loading
            case empty
            case error(String)
            case reply(Int)
            case treeNode(Int)
            case dialogReply(Int)
            case footerLoading
            case footerError(String)
            case footerExpand(isFolded: Bool)
        }

        private enum ReuseID {
            static let comment = "thread.comment.cell"
            static let band = "thread.band.cell"
            static let header = "thread.header.cell"
            static let hint = "thread.hint.cell"
            static let skeleton = "thread.skeleton.cell"
            static let empty = "thread.empty.cell"
            static let error = "thread.error.cell"
            static let footer = "thread.footer.cell"
        }

        private var props: VideoDetailCommentThreadTableViewHost
        private weak var tableView: VideoDetailCommentThreadTableView?
        private var dataSource: UITableViewDiffableDataSource<Int, Item>?
        private var likeCancellable, translationCancellable: AnyCancellable?
        private var prefetchTask: Task<Void, Never>?
        private var lastPrefetchBatchIDs: [Int] = []
        private var suppressionScopeID = UUID()
        private var lastScrollPhase: ScrollPhase = .idle

        private var rowInputsByItem: [Item: VideoDetailCommentThreadRowInput] = [:]
        private var treeNodesByID: [Int: CommentReplyTreeNode] = [:]
        private var measuredLayouts: [Item: VideoDetailCommentThreadMeasuredLayout] = [:]
        private var measuredHeights: [Item: CGFloat] = [:]
        private var typographyCache: VideoDetailCommentNativeTypographyCache?
        private var lastWidth: CGFloat = 0
        private var cachedLongPressActionsEnabled = false
        private var cachedInteractionAccountScope = "guest"
        private var lastHeaderSignature: VideoDetailCommentThreadHeaderNativeCell.Mode?
        private var lastFooterSignature: String?
        private var lastAppliedScrollToken: Int = -1
        private var pendingScrollTarget: (item: Item, animated: Bool)?
        private var lastAutoLoadMoreReplyCount: Int?

        init(props: VideoDetailCommentThreadTableViewHost) {
            self.props = props
            super.init()
        }

        func attach(to tableView: VideoDetailCommentThreadTableView) {
            self.tableView = tableView
            tableView.register(VideoDetailCommentThreadItemNativeTableViewCell.self, forCellReuseIdentifier: ReuseID.comment)
            tableView.register(VideoDetailCommentThreadBandNativeCell.self, forCellReuseIdentifier: ReuseID.band)
            tableView.register(VideoDetailCommentThreadHeaderNativeCell.self, forCellReuseIdentifier: ReuseID.header)
            tableView.register(VideoDetailCommentThreadHintNativeCell.self, forCellReuseIdentifier: ReuseID.hint)
            tableView.register(VideoDetailCommentSkeletonNativeTableViewCell.self, forCellReuseIdentifier: ReuseID.skeleton)
            tableView.register(VideoDetailCommentThreadEmptyNativeCell.self, forCellReuseIdentifier: ReuseID.empty)
            tableView.register(VideoDetailCommentThreadErrorNativeCell.self, forCellReuseIdentifier: ReuseID.error)
            tableView.register(VideoDetailCommentThreadFooterNativeCell.self, forCellReuseIdentifier: ReuseID.footer)

            tableView.onWidthChange = { [weak self] width in
                self?.handleWidthChange(width)
            }

            let ds = UITableViewDiffableDataSource<Int, Item>(tableView: tableView) {
                [weak self] tableView, indexPath, item in
                guard let self else { return nil }
                return self.dequeueAndConfigureCell(in: tableView, at: indexPath, for: item)
            }
            self.dataSource = ds

            likeCancellable = CommentLikeStateStore.shared.didChange.sink { [weak self] change in
                self?.handleExternalLikeStateChange(key: change.key, state: change.state)
            }
            translationCancellable = CommentTranslationStore.shared.translationToggledPublisher
                .merge(with: CommentTranslationStore.shared.entryChangedPublisher)
                .sink { [weak self] rpid in
                    self?.invalidateAndReloadTranslation(rpid: rpid)
                }

            refreshInteractionContextCache()
            applySnapshot(reloadData: true)
        }

        func update(props: VideoDetailCommentThreadTableViewHost) {
            let paddingChanged = abs(self.props.horizontalPadding - props.horizontalPadding) > 0.5
            let tintChanged = self.props.cellEnvironment.appTintColor != props.cellEnvironment.appTintColor
            let ownerChanged = self.props.cellEnvironment.ownerMID != props.cellEnvironment.ownerMID
            self.props = props
            refreshInteractionContextCache()
            if paddingChanged || tintChanged || ownerChanged {
                measuredLayouts.removeAll()
                measuredHeights.removeAll()
                applySnapshot(reloadData: true)
            } else {
                applySnapshot(reloadData: false)
            }
        }

        func detach() {
            likeCancellable?.cancel()
            likeCancellable = nil
            translationCancellable?.cancel()
            translationCancellable = nil
            prefetchTask?.cancel()
            prefetchTask = nil
            tableView?.onWidthChange = nil
            tableView?.delegate = nil
            tableView?.prefetchDataSource = nil
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(false, for: scope) }
        }

        private func refreshInteractionContextCache() {
            cachedLongPressActionsEnabled = UserDefaults.standard.bool(
                forKey: CommentInteractionSettings.longPressActionsEnabledKey)
            let snap = props.cellEnvironment.dependencies.sessionStore.credentialSnapshot(
                for: .interaction, multiAccountEnabled: props.cellEnvironment.libraryStore.multiAccountEnabled)
            cachedInteractionAccountScope = snap.accountMID.map(String.init) ?? "guest"
        }

        private func handleWidthChange(_ width: CGFloat) {
            lastWidth = width
            measuredLayouts.removeAll()
            measuredHeights.removeAll()
            tableView?.reloadData()
            performPendingScrollIfPossible()
        }

        private func currentContentSizeCategory() -> UIContentSizeCategory {
            tableView?.traitCollection.preferredContentSizeCategory
                ?? UIApplication.shared.preferredContentSizeCategory
        }

        private func currentDisplayScale() -> CGFloat {
            let scale = tableView?.traitCollection.displayScale ?? 0
            return scale > 0 ? scale : 3
        }

        private func currentTypographyCache() -> VideoDetailCommentNativeTypographyCache {
            let category = currentContentSizeCategory()
            if let existing = typographyCache, existing.contentSizeCategory == category { return existing }
            let created = VideoDetailCommentNativeTypographyCache(contentSizeCategory: category)
            typographyCache = created
            return created
        }

        private func handleExternalLikeStateChange(key: CommentLikeEntryKey, state: CommentLikeDisplayState) {
            guard let dataSource, let tableView else { return }
            let candidates: [Item] = [.rootComment, .reply(key.rpid), .treeNode(key.rpid), .dialogReply(key.rpid)]
            for item in candidates {
                guard let indexPath = dataSource.indexPath(for: item),
                    let cell = tableView.cellForRow(at: indexPath) as? VideoDetailCommentThreadItemNativeTableViewCell
                else { continue }
                cell.applyExternalLikeStateChange(key: key, state: state)
            }
        }

        private func invalidateAndReloadTranslation(rpid: Int) {
            guard let dataSource, let tableView else { return }
            let candidates: [Item] = [.rootComment, .reply(rpid), .treeNode(rpid), .dialogReply(rpid)]
            var targets: [Item] = []
            for item in candidates {
                guard let input = rowInputsByItem[item], input.comment.rpid == rpid,
                    dataSource.indexPath(for: item) != nil
                else { continue }
                measuredLayouts.removeValue(forKey: item)
                measuredHeights.removeValue(forKey: item)
                targets.append(item)
            }
            guard !targets.isEmpty else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reloadItems(targets)
            dataSource.apply(snapshot, animatingDifferences: false)
            UIView.performWithoutAnimation {
                tableView.beginUpdates()
                tableView.endUpdates()
            }
        }

        private func buildItemsAndInputs() -> (
            items: [Item],
            rowInputs: [Item: VideoDetailCommentThreadRowInput],
            treeNodes: [Int: CommentReplyTreeNode],
            headerMode: VideoDetailCommentThreadHeaderNativeCell.Mode?,
            footerSignature: String?,
            scrollRequest: (targetID: Int, token: Int, animated: Bool)?
        ) {
            var items: [Item] = []
            var inputs: [Item: VideoDetailCommentThreadRowInput] = [:]
            var treeMap: [Int: CommentReplyTreeNode] = [:]
            var headerMode: VideoDetailCommentThreadHeaderNativeCell.Mode?
            var footerSig: String?
            var scrollReq: (Int, Int, Bool)?

            switch props.mode {
            case .replies(
                let rootComment, let snapshot, let totalReplyCount, let selectedSort, let isTreeMode,
                let isLoadingAllForTree, let treeProgress, let treeNodes, let collapsedNodeIDs,
                let highlightedReplyID, let anchorHighlightTrigger, let focusedNodeID, let focusScrollRevision,
                let scrollTargetID, let scrollRequestToken, let scrollAnimated, _, _, _, _, _, _, _):
                let rootDisplay = VideoDetailCommentDisplayModel(comment: rootComment)
                items.append(.rootComment)
                inputs[.rootComment] = VideoDetailCommentThreadRowInput(
                    comment: rootComment, display: rootDisplay,
                    avatarSize: CommentRowMetrics.replyRootAvatarSize, verticalPadding: 12,
                    indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                    hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                    canShowDialog: false, showsBottomDivider: false, isHighlighted: false, highlightTrigger: 0,
                    steadyHighlightOpacity: 0)

                items.append(.sectionBand)
                items.append(.repliesHeader)
                headerMode = .replies(
                    totalCount: totalReplyCount, selectedSort: selectedSort,
                    isInteractive: !snapshot.state.isLoading, isTreeMode: isTreeMode,
                    isLoadingAllForTree: isLoadingAllForTree, treeProgress: treeProgress)

                if snapshot.replies.isEmpty && snapshot.state.isLoading {
                    items.append(.loading)
                } else if snapshot.replies.isEmpty, case .failed(let message) = snapshot.state {
                    items.append(.error(message))
                } else if snapshot.replies.isEmpty {
                    items.append(.empty)
                } else {
                    if isTreeMode {
                        let displaysByID = Dictionary(uniqueKeysWithValues: snapshot.replyDisplays.map { ($0.id, $0) })
                        if !treeNodes.isEmpty && treeNodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                            items.append(.treeFlatHint)
                        }
                        var seen = Set<Int>()
                        for node in treeNodes where seen.insert(node.id).inserted {
                            treeMap[node.id] = node
                            let display =
                                displaysByID[node.id]?.display ?? VideoDetailCommentDisplayModel(comment: node.comment)
                            let isHighlighted = node.id == highlightedReplyID || node.id == focusedNodeID
                            let trigger = node.id == highlightedReplyID ? anchorHighlightTrigger : focusScrollRevision
                            let item = Item.treeNode(node.id)
                            items.append(item)
                            inputs[item] = VideoDetailCommentThreadRowInput(
                                comment: node.comment, display: display,
                                avatarSize: node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyAvatarSize : CommentRowMetrics.subReplyAvatarSize,
                                verticalPadding: 10,
                                indentWidth: CommentThreadedLayout.indentWidth(for: node.depth),
                                visualDepth: CommentThreadedLayout.visualDepth(for: node.depth),
                                isTreePlaceholder: node.placeholderReason != nil,
                                placeholderReason: node.placeholderReason,
                                hasChildren: node.hasChildren,
                                isCollapsed: collapsedNodeIDs.contains(node.id),
                                collapsedChildCount: node.collapsedChildCount,
                                canFocusParent: node.parentID != nil,
                                canShowDialog: false,
                                showsBottomDivider: true,
                                isHighlighted: isHighlighted,
                                highlightTrigger: trigger,
                                steadyHighlightOpacity: 0)
                        }
                    } else {
                        var seen = Set<Int>()
                        for replyDisplay in snapshot.replyDisplays where seen.insert(replyDisplay.id).inserted {
                            let isHighlighted = replyDisplay.id == highlightedReplyID
                            let item = Item.reply(replyDisplay.id)
                            items.append(item)
                            inputs[item] = VideoDetailCommentThreadRowInput(
                                comment: replyDisplay.reply, display: replyDisplay.display,
                                avatarSize: CommentRowMetrics.subReplyAvatarSize, verticalPadding: 10,
                                indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                                hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                                canShowDialog: replyDisplay.canShowDialog,
                                showsBottomDivider: true,
                                isHighlighted: isHighlighted,
                                highlightTrigger: isHighlighted ? anchorHighlightTrigger : 0,
                                steadyHighlightOpacity: 0)
                        }
                    }

                    if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                        items.append(.footerLoading)
                        footerSig = "loading-more"
                    } else if case .failed(let message) = snapshot.state {
                        items.append(.footerError(message))
                        footerSig = "failed:\(message)"
                    } else if snapshot.hasMoreReplies {
                        items.append(.footerExpand(isFolded: false))
                        footerSig = "expand-more"
                    } else if let foldCard = snapshot.foldCard {
                        if snapshot.isLoadingFoldedReplies {
                            items.append(.footerLoading)
                            footerSig = "loading-folded"
                        } else {
                            items.append(.footerExpand(isFolded: true))
                            footerSig = "expand-folded:\(foldCard.bottomText)"
                        }
                    }
                }

                if let scrollTargetID {
                    scrollReq = (scrollTargetID, scrollRequestToken, scrollAnimated)
                }

            case .dialog(
                let rootComment, let focusReply, let snapshot, let scrollTargetID, let scrollRequestToken,
                let scrollAnimated, _, _):
                let rootDisplay = VideoDetailCommentDisplayModel(comment: rootComment)
                items.append(.rootComment)
                inputs[.rootComment] = VideoDetailCommentThreadRowInput(
                    comment: rootComment, display: rootDisplay,
                    avatarSize: CommentRowMetrics.replyRootAvatarSize, verticalPadding: 10,
                    indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                    hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                    canShowDialog: false, showsBottomDivider: false, isHighlighted: false, highlightTrigger: 0,
                    steadyHighlightOpacity: 0)

                items.append(.sectionBand)
                if !snapshot.items.isEmpty {
                    items.append(.dialogHeader)
                    headerMode = .dialog(count: snapshot.items.count)
                }

                if snapshot.items.isEmpty && snapshot.state.isLoading {
                    items.append(.loading)
                } else if snapshot.items.isEmpty, case .failed(let message) = snapshot.state {
                    items.append(.error(message))
                } else if snapshot.items.isEmpty {
                    items.append(.empty)
                } else {
                    var seen = Set<Int>()
                    for item in snapshot.items where seen.insert(item.id).inserted {
                        let isFocused = item.id == focusReply.id
                        let rowItem = Item.dialogReply(item.id)
                        items.append(rowItem)
                        inputs[rowItem] = VideoDetailCommentThreadRowInput(
                            comment: item.reply, display: item.display,
                            avatarSize: CommentRowMetrics.subReplyAvatarSize, verticalPadding: 10,
                            indentWidth: 0, visualDepth: 0, isTreePlaceholder: false, placeholderReason: nil,
                            hasChildren: false, isCollapsed: false, collapsedChildCount: 0, canFocusParent: false,
                            canShowDialog: false,
                            showsBottomDivider: true,
                            isHighlighted: isFocused,
                            highlightTrigger: isFocused ? 1 : 0,
                            steadyHighlightOpacity: isFocused ? 0.06 : 0)
                    }

                    if case .failed(let message) = snapshot.state {
                        items.append(.footerError(message))
                        footerSig = "failed:\(message)"
                    } else if snapshot.state.isLoading {
                        items.append(.footerLoading)
                        footerSig = "loading-dialog"
                    } else if snapshot.hasMore {
                        items.append(.footerExpand(isFolded: false))
                        footerSig = "expand-dialog"
                    }
                }

                if let scrollTargetID {
                    scrollReq = (scrollTargetID, scrollRequestToken, scrollAnimated)
                }
            }

            return (items, inputs, treeMap, headerMode, footerSig, scrollReq)
        }

        private func applySnapshot(reloadData: Bool) {
            guard let dataSource else { return }
            let built = buildItemsAndInputs()
            let previousInputs = rowInputsByItem
            rowInputsByItem = built.rowInputs
            treeNodesByID = built.treeNodes

            let previousSnapshotIDs = Set(dataSource.snapshot().itemIdentifiers)
            var reconfiguredTargets: [Item] = []
            var needsHeightInvalidation = false

            if reloadData {
                measuredLayouts.removeAll()
                measuredHeights.removeAll()
            } else {
                for item in built.items where previousSnapshotIDs.contains(item) {
                    if let current = built.rowInputs[item], let previous = previousInputs[item], current != previous {
                        reconfiguredTargets.append(item)
                        let oldH = measuredHeights[item]
                        measuredLayouts.removeValue(forKey: item)
                        measuredHeights.removeValue(forKey: item)
                        if let width = tableView?.bounds.width, width > 10 {
                            let newH = measureHeight(for: item, width: width)
                            if oldH == nil || abs((oldH ?? 0) - newH) > 0.5 {
                                needsHeightInvalidation = true
                            }
                        } else {
                            needsHeightInvalidation = true
                        }
                    }
                }
                if let headerMode = built.headerMode, lastHeaderSignature != headerMode {
                    let headerItem: Item = {
                        if case .dialog = headerMode { return .dialogHeader }
                        return .repliesHeader
                    }()
                    if previousSnapshotIDs.contains(headerItem), built.items.contains(headerItem) {
                        reconfiguredTargets.append(headerItem)
                        measuredHeights.removeValue(forKey: headerItem)
                        needsHeightInvalidation = true
                    }
                }
                if lastFooterSignature != built.footerSignature {
                    for footerItem in [Item.footerLoading, Item.footerExpand(isFolded: false), Item.footerExpand(isFolded: true)]
                    where previousSnapshotIDs.contains(footerItem) && built.items.contains(footerItem) {
                        reconfiguredTargets.append(footerItem)
                        measuredHeights.removeValue(forKey: footerItem)
                        needsHeightInvalidation = true
                    }
                }
            }

            if reloadData || lastHeaderSignature != built.headerMode {
                lastAutoLoadMoreReplyCount = nil
            }
            lastHeaderSignature = built.headerMode
            lastFooterSignature = built.footerSignature

            var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
            snapshot.appendSections([0])
            snapshot.appendItems(built.items)

            if reloadData {
                dataSource.applySnapshotUsingReloadData(snapshot)
            } else {
                if !reconfiguredTargets.isEmpty {
                    snapshot.reconfigureItems(reconfiguredTargets)
                }
                dataSource.apply(snapshot, animatingDifferences: false)
                if needsHeightInvalidation, let tableView {
                    UIView.performWithoutAnimation {
                        tableView.beginUpdates()
                        tableView.endUpdates()
                    }
                }
            }

            preheatViewportMedia(items: built.items)

            if let scrollReq = built.scrollRequest, scrollReq.token != lastAppliedScrollToken {
                let candidateItem: Item? = {
                    switch props.mode {
                    case .replies(_, _, _, _, let isTreeMode, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                        let target: Item = isTreeMode ? .treeNode(scrollReq.targetID) : .reply(scrollReq.targetID)
                        return built.items.contains(target) ? target : nil
                    case .dialog:
                        let target = Item.dialogReply(scrollReq.targetID)
                        return built.items.contains(target) ? target : nil
                    }
                }()
                if let candidateItem {
                    lastAppliedScrollToken = scrollReq.token
                    pendingScrollTarget = (candidateItem, scrollReq.animated)
                    performPendingScrollIfPossible()
                }
            }
        }

        private func performPendingScrollIfPossible() {
            guard let pending = pendingScrollTarget,
                let tableView, tableView.bounds.width > 10, tableView.bounds.height > 10,
                let dataSource, let indexPath = dataSource.indexPath(for: pending.item)
            else { return }
            pendingScrollTarget = nil
            let animated = pending.animated && !props.cellEnvironment.reduceMotion
            DispatchQueue.main.async { [weak self, weak tableView] in
                guard let self, let tableView,
                    let resolvedIndexPath = self.dataSource?.indexPath(for: pending.item)
                else { return }
                tableView.scrollToRow(at: resolvedIndexPath, at: .middle, animated: animated)
                if let cell = tableView.cellForRow(at: resolvedIndexPath) as? VideoDetailCommentThreadItemNativeTableViewCell,
                    let input = self.rowInputsByItem[pending.item]
                {
                    cell.triggerHighlightFlash(
                        tintUIColor: UIColor(self.props.cellEnvironment.appTintColor),
                        steadyOpacity: input.steadyHighlightOpacity,
                        reduceMotion: self.props.cellEnvironment.reduceMotion)
                }
            }
            _ = indexPath
        }

        private func measureLayoutIfNeeded(for item: Item, width: CGFloat) -> VideoDetailCommentThreadMeasuredLayout? {
            if let cached = measuredLayouts[item], abs(cached.tableWidth - width) <= 0.5 {
                return cached
            }
            guard let input = rowInputsByItem[item] else { return nil }
            let layout = VideoDetailCommentThreadLayoutCalculator.measure(
                input: input,
                tableWidth: width,
                horizontalPadding: props.horizontalPadding,
                ownerMID: props.cellEnvironment.ownerMID,
                typography: currentTypographyCache(),
                appTintUIColor: UIColor(props.cellEnvironment.appTintColor),
                videoDurationSeconds: props.cellEnvironment.commentTimestampJumpContext?.videoDurationSeconds,
                displayScale: currentDisplayScale())
            measuredLayouts[item] = layout
            measuredHeights[item] = layout.totalHeight
            return layout
        }

        private func measureHeight(for item: Item, width: CGFloat) -> CGFloat {
            if let cached = measuredHeights[item] { return cached }
            let category = currentContentSizeCategory()
            let scale = currentDisplayScale()
            let height: CGFloat
            switch item {
            case .rootComment, .reply, .treeNode, .dialogReply:
                height = measureLayoutIfNeeded(for: item, width: width)?.totalHeight ?? 64
            case .sectionBand:
                height = VideoDetailCommentThreadBandNativeCell.fixedHeight
            case .repliesHeader:
                if case .replies(
                    _, let snapshot, let totalCount, let sort, let isTree, let isLoadingAll, let progress, _, _, _, _,
                    _, _, _, _, _, _, _, _, _, _, _, _) = props.mode
                {
                    height = VideoDetailCommentThreadHeaderNativeCell.measureHeight(
                        mode: .replies(
                            totalCount: totalCount, selectedSort: sort, isInteractive: !snapshot.state.isLoading,
                            isTreeMode: isTree, isLoadingAllForTree: isLoadingAll, treeProgress: progress),
                        contentSizeCategory: category, displayScale: scale)
                } else {
                    height = 48
                }
            case .dialogHeader:
                if case .dialog(_, _, let snapshot, _, _, _, _, _) = props.mode {
                    height = VideoDetailCommentThreadHeaderNativeCell.measureHeight(
                        mode: .dialog(count: snapshot.items.count), contentSizeCategory: category, displayScale: scale)
                } else {
                    height = 40
                }
            case .treeFlatHint:
                height = VideoDetailCommentThreadHintNativeCell.measureHeight(
                    text: "树状视图（目前均为直接回复主评论）", width: width, horizontalPadding: props.horizontalPadding,
                    contentSizeCategory: category)
            case .loading:
                height = VideoDetailCommentSkeletonNativeTableViewCell.measureHeight(displayScale: scale)
            case .empty:
                let (title, message): (String, String) = {
                    if case .dialog = props.mode { return ("暂无对话", "暂时没有找到这条回复的上下文。") }
                    return ("暂无回复", "还没有回复，来写第一条吧。")
                }()
                height = VideoDetailCommentThreadEmptyNativeCell.measureHeight(
                    title: title, message: message, width: width, horizontalPadding: props.horizontalPadding,
                    contentSizeCategory: category)
            case .error(let message):
                height = VideoDetailCommentThreadErrorNativeCell.measureHeight(
                    message: message, width: width, horizontalPadding: props.horizontalPadding, verticalInset: 16,
                    contentSizeCategory: category)
            case .footerError(let message):
                height = VideoDetailCommentThreadErrorNativeCell.measureHeight(
                    message: message, width: width, horizontalPadding: props.horizontalPadding, verticalInset: 12,
                    contentSizeCategory: category)
            case .footerLoading:
                height = VideoDetailCommentThreadFooterNativeCell.measureHeight(
                    state: .loading(currentFooterLoadingTitle()), contentSizeCategory: category)
            case .footerExpand(let isFolded):
                height = VideoDetailCommentThreadFooterNativeCell.measureHeight(
                    state: .expand(title: currentFooterExpandTitle(isFolded: isFolded), isFolded: isFolded),
                    contentSizeCategory: category)
            }
            measuredHeights[item] = max(height, 1)
            return max(height, 1)
        }

        private func currentFooterLoadingTitle() -> String {
            switch props.mode {
            case .replies(_, let snapshot, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                return snapshot.isLoadingFoldedReplies ? "正在展开折叠回复" : "加载更多回复"
            case .dialog:
                return "正在加载更多对话"
            }
        }

        private func currentFooterExpandTitle(isFolded: Bool) -> String {
            switch props.mode {
            case .replies(_, let snapshot, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
                if isFolded, let text = snapshot.foldCard?.bottomText, !text.isEmpty { return text }
                return "查看更多回复"
            case .dialog:
                return "查看更多对话"
            }
        }

        private func dequeueAndConfigureCell(
            in tableView: UITableView, at indexPath: IndexPath, for item: Item
        ) -> UITableViewCell {
            let category = currentContentSizeCategory()
            let scale = currentDisplayScale()
            let resolvedWidth = max(tableView.bounds.width > 10 ? tableView.bounds.width : lastWidth, 320)

            switch item {
            case .rootComment, .reply, .treeNode, .dialogReply:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.comment, for: indexPath)
                if let commentCell = cell as? VideoDetailCommentThreadItemNativeTableViewCell,
                    let layout = measureLayoutIfNeeded(for: item, width: resolvedWidth)
                {
                    let onShowDialog: (() -> Void)? = {
                        guard layout.input.canShowDialog,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let showDialog, _, _, _, _, _) = props.mode
                        else { return nil }
                        let target = layout.input.comment
                        return { showDialog(target) }
                    }()
                    let onToggleCollapse: (() -> Void)? = {
                        guard case .treeNode(let id) = item, layout.input.hasChildren,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let toggle, _, _, _, _) = props.mode
                        else { return nil }
                        return { toggle(id) }
                    }()
                    let onFocusParent: (() -> Void)? = {
                        guard case .treeNode(let id) = item, let node = treeNodesByID[id], node.parentID != nil,
                            case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let focus, _, _, _) = props.mode
                        else { return nil }
                        return { focus(node) }
                    }()
                    let targetRPID = layout.input.comment.rpid
                    commentCell.configure(
                        layout: layout,
                        typography: currentTypographyCache(),
                        cellEnvironment: props.cellEnvironment,
                        displayScale: scale,
                        longPressActionsEnabled: cachedLongPressActionsEnabled,
                        interactionAccountScope: cachedInteractionAccountScope,
                        onShowDialog: onShowDialog,
                        onToggleCollapse: onToggleCollapse,
                        onFocusParent: onFocusParent,
                        onTranslationStateChanged: { [weak self] in
                            self?.invalidateAndReloadTranslation(rpid: targetRPID)
                        })
                }
                return cell

            case .sectionBand:
                return tableView.dequeueReusableCell(withIdentifier: ReuseID.band, for: indexPath)

            case .repliesHeader:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.header, for: indexPath)
                if let headerCell = cell as? VideoDetailCommentThreadHeaderNativeCell,
                    case .replies(
                        _, let snapshot, let totalCount, let sort, let isTree, let isLoadingAll, let progress, _, _, _,
                        _, _, _, _, _, _, let selectSort, _, _, _, _, _, _) = props.mode
                {
                    headerCell.configure(
                        mode: .replies(
                            totalCount: totalCount, selectedSort: sort, isInteractive: !snapshot.state.isLoading,
                            isTreeMode: isTree, isLoadingAllForTree: isLoadingAll, treeProgress: progress),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        displayScale: scale,
                        selectSort: selectSort)
                }
                return cell

            case .dialogHeader:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.header, for: indexPath)
                if let headerCell = cell as? VideoDetailCommentThreadHeaderNativeCell,
                    case .dialog(_, _, let snapshot, _, _, _, _, _) = props.mode
                {
                    headerCell.configure(
                        mode: .dialog(count: snapshot.items.count),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        displayScale: scale,
                        selectSort: nil)
                }
                return cell

            case .treeFlatHint:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.hint, for: indexPath)
                if let hintCell = cell as? VideoDetailCommentThreadHintNativeCell {
                    hintCell.configure(
                        text: "树状视图（目前均为直接回复主评论）",
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category)
                }
                return cell

            case .loading:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.skeleton, for: indexPath)
                if let skeletonCell = cell as? VideoDetailCommentSkeletonNativeTableViewCell {
                    skeletonCell.configure(horizontalPadding: props.horizontalPadding, displayScale: scale)
                }
                return cell

            case .empty:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.empty, for: indexPath)
                if let emptyCell = cell as? VideoDetailCommentThreadEmptyNativeCell {
                    if case .dialog = props.mode {
                        emptyCell.configure(
                            title: "暂无对话", iconName: "text.bubble", message: "暂时没有找到这条回复的上下文。",
                            horizontalPadding: props.horizontalPadding, contentSizeCategory: category)
                    } else {
                        emptyCell.configure(
                            title: "暂无回复", iconName: "bubble.left.and.bubble.right", message: "还没有回复，来写第一条吧。",
                            horizontalPadding: props.horizontalPadding, contentSizeCategory: category)
                    }
                }
                return cell

            case .error(let message):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.error, for: indexPath)
                if let errorCell = cell as? VideoDetailCommentThreadErrorNativeCell {
                    let retryAction: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let reload, _, _):
                            reload()
                        case .dialog(_, _, _, _, _, _, let reload, _):
                            reload()
                        }
                    }
                    errorCell.configure(
                        message: message, horizontalPadding: props.horizontalPadding, verticalInset: 16,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor), contentSizeCategory: category,
                        retry: retryAction)
                }
                return cell

            case .footerError(let message):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.error, for: indexPath)
                if let errorCell = cell as? VideoDetailCommentThreadErrorNativeCell {
                    let retryAction: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let loadMore, _):
                            loadMore()
                        case .dialog(_, _, _, _, _, _, let reload, _):
                            reload()
                        }
                    }
                    errorCell.configure(
                        message: message, horizontalPadding: props.horizontalPadding, verticalInset: 12,
                        appTintUIColor: UIColor(props.cellEnvironment.appTintColor), contentSizeCategory: category,
                        retry: retryAction)
                }
                return cell

            case .footerLoading:
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.footer, for: indexPath)
                if let footerCell = cell as? VideoDetailCommentThreadFooterNativeCell {
                    footerCell.configure(
                        state: .loading(currentFooterLoadingTitle()),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        onTapExpand: nil)
                }
                return cell

            case .footerExpand(let isFolded):
                let cell = tableView.dequeueReusableCell(withIdentifier: ReuseID.footer, for: indexPath)
                if let footerCell = cell as? VideoDetailCommentThreadFooterNativeCell {
                    let action: () -> Void = {
                        switch self.props.mode {
                        case .replies(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, let loadMore, let loadFolded):
                            if isFolded { loadFolded() } else { loadMore() }
                        case .dialog(_, _, _, _, _, _, _, let loadMore):
                            loadMore()
                        }
                    }
                    footerCell.configure(
                        state: .expand(title: currentFooterExpandTitle(isFolded: isFolded), isFolded: isFolded),
                        horizontalPadding: props.horizontalPadding,
                        contentSizeCategory: category,
                        onTapExpand: action)
                }
                return cell
            }
        }

        // MARK: - UITableViewDelegate

        func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return UITableView.automaticDimension }
            let width = tableView.bounds.width > 10 ? tableView.bounds.width : lastWidth
            guard width > 10 else { return UITableView.automaticDimension }
            return measureHeight(for: item, width: width)
        }

        func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { return 96 }
            return measuredHeights[item] ?? 96
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            let totalRows = tableView.numberOfRows(inSection: indexPath.section)
            switch props.mode {
            case .replies(
                _, let snapshot, _, _, _, let isLoadingAllForTree, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _,
                let loadMore, _):
                let isFailed: Bool = {
                    if case .failed = snapshot.state { return true }
                    return false
                }()
                let replyCount = snapshot.replies.count
                if !snapshot.state.isLoading && lastAutoLoadMoreReplyCount != replyCount {
                    if VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                        rowIndex: indexPath.row, totalRowCount: totalRows, replyCount: replyCount,
                        hasMore: snapshot.hasMoreReplies, isLoading: snapshot.state.isLoading, isFailed: isFailed,
                        isTreeLoadingAll: isLoadingAllForTree)
                    {
                        lastAutoLoadMoreReplyCount = replyCount
                        loadMore()
                    }
                }
            case .dialog(_, _, let snapshot, _, _, _, _, let loadMore):
                let isFailed: Bool = {
                    if case .failed = snapshot.state { return true }
                    return false
                }()
                let itemCount = snapshot.items.count
                if !snapshot.state.isLoading && lastAutoLoadMoreReplyCount != itemCount {
                    if VideoDetailCommentPaginationTriggerPolicy.shouldTriggerThreadAutoLoadMore(
                        rowIndex: indexPath.row, totalRowCount: totalRows, replyCount: itemCount,
                        hasMore: snapshot.hasMore, isLoading: snapshot.state.isLoading, isFailed: isFailed,
                        isTreeLoadingAll: false)
                    {
                        lastAutoLoadMoreReplyCount = itemCount
                        loadMore()
                    }
                }
            }
        }

        // MARK: - Media Prefetching

        private func preheatViewportMedia(items: [Item]) {
            guard !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastScrollPhase), !items.isEmpty
            else { return }
            let startIndex = max(0, tableView?.indexPathsForVisibleRows?.map(\.row).min() ?? 0)
            guard startIndex < items.count else { return }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            for item in items[startIndex...] {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard let input = rowInputsByItem[item], !input.isTreePlaceholder else { continue }
                commentIDs.append(input.comment.id)
                comments.append(input.comment)
            }
            scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments)
        }

        private func scheduleMediaPrefetch(commentIDs: [Int], comments: [Comment]) {
            guard !commentIDs.isEmpty, commentIDs != lastPrefetchBatchIDs else { return }
            let batch = VideoDetailCommentTablePrefetchPolicy.extractMedia(from: comments)
            guard !batch.isEmpty else { return }
            let displayScale = max(currentDisplayScale(), 2)
            let tableWidth = tableView?.bounds.width ?? lastWidth
            let bodyWidth = max(
                tableWidth - props.horizontalPadding * 2 - CommentRowMetrics.subReplyContentLeadingOffset, 120)
            let alignedPictures: [VideoDetailCommentTablePrefetchPolicy.PictureRequest] =
                tableWidth > 10
                ? VideoDetailCommentTablePrefetchPolicy.extractAlignedPictureRequests(
                    from: comments, bodyWidth: bodyWidth, displayScale: displayScale)
                : batch.pictureSources.map {
                    VideoDetailCommentTablePrefetchPolicy.PictureRequest(source: $0, targetPixelSize: 360)
                }
            lastPrefetchBatchIDs = commentIDs
            prefetchTask?.cancel()
            prefetchTask = Task(priority: .utility) {
                async let avatarsTask: Void = {
                    guard !batch.avatarSources.isEmpty else { return }
                    await RemoteImageCache.shared.prefetch(
                        batch.avatarSources, scale: displayScale,
                        targetPixelSize: VideoDetailCommentTablePrefetchPolicy.avatarTargetPixelSize,
                        maximumConcurrentLoads: 3)
                }()
                async let emotesTask: Void = {
                    guard !batch.emoteURLs.isEmpty else { return }
                    await BiliEmoteImageStore.shared.prefetch(batch.emoteURLs, maximumConcurrentLoads: 3)
                }()
                async let picturesTask: Void = {
                    guard !alignedPictures.isEmpty else { return }
                    var grouped: [Int: [RemoteImageSource]] = [:]
                    for request in alignedPictures {
                        grouped[request.targetPixelSize, default: []].append(request.source)
                    }
                    for (pixelSize, sources) in grouped {
                        guard !Task.isCancelled else { return }
                        await RemoteImageCache.shared.prefetch(
                            sources, scale: displayScale, targetPixelSize: pixelSize, maximumConcurrentLoads: 2)
                    }
                }()
                _ = await (avatarsTask, emotesTask, picturesTask)
            }
        }

        func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
            guard !FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: lastScrollPhase), let dataSource
            else { return }
            var commentIDs: [Int] = []
            var comments: [Comment] = []
            for indexPath in indexPaths {
                guard comments.count < VideoDetailCommentTablePrefetchPolicy.maxRowsPerBatch else { break }
                guard let item = dataSource.itemIdentifier(for: indexPath),
                    let input = rowInputsByItem[item], !input.isTreePlaceholder
                else { continue }
                commentIDs.append(input.comment.id)
                comments.append(input.comment)
            }
            scheduleMediaPrefetch(commentIDs: commentIDs, comments: comments)
        }

        // MARK: - Scroll Suppression

        private func updateScrollPhase(_ phase: ScrollPhase) {
            guard phase != lastScrollPhase else { return }
            lastScrollPhase = phase
            let suppressed = FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase: phase)
            let scope = suppressionScopeID
            Task { await RemoteImageLoadSuppressionGate.shared.setSuppressed(suppressed, for: scope) }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { updateScrollPhase(.tracking) }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            updateScrollPhase(decelerate ? .decelerating : .idle)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { updateScrollPhase(.idle) }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { updateScrollPhase(.idle) }
    }
}
