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
    let pictureTiles: [VideoDetailCommentNativePictureTileSpec]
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
        var pictureTiles: [VideoDetailCommentNativePictureTileSpec] = []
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
                        VideoDetailCommentNativePictureTileFactory.makeSpec(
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
                            VideoDetailCommentNativePictureTileFactory.makeSpec(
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

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: VideoDetailCommentThreadErrorNativeCell, _) in
            cell.cardView.layer.borderColor =
                UIColor.separator.biliMultipliedAlpha(0.08, traits: cell.traitCollection).cgColor
        }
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

        cardView.layer.borderColor = UIColor.separator.biliMultipliedAlpha(0.08, traits: traitCollection).cgColor
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let cardW = max(width - horizontalPadding * 2, 0)
        let cardH = max(contentView.bounds.height - verticalInset * 2, 0)
        cardView.frame = CGRect(x: horizontalPadding, y: verticalInset, width: cardW, height: cardH)
        cardView.layer.borderColor = UIColor.separator.biliMultipliedAlpha(0.08, traits: traitCollection).cgColor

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

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: VideoDetailCommentThreadEmptyNativeCell, _) in
            cell.cardView.layer.borderColor =
                UIColor.separator.biliMultipliedAlpha(0.12, traits: cell.traitCollection).cgColor
        }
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
        cardView.layer.borderColor = UIColor.separator.biliMultipliedAlpha(0.12, traits: traitCollection).cgColor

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
