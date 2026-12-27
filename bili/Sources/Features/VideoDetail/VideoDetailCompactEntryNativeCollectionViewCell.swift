import SwiftUI
import UIKit

@MainActor struct VideoDetailNativeSelectionSheetPayload: Identifiable {
    let id = UUID()
    let sectionTitle: String
    let sheetTitle: String
    let items: [VideoDetailCompactSelectionItem]
    let sections: [VideoDetailSelectionSection]
    let selectItem: (VideoDetailCompactSelectionItem) -> Void
}

@MainActor struct VideoDetailNativeCompactEntrySpec {
    let sectionTitle: String
    let sheetTitle: String
    let countUnit: String
    let collectionTitle: String?
    let items: [VideoDetailCompactSelectionItem]
    let sections: [VideoDetailSelectionSection]
    let sheetItemsProvider: (() -> [VideoDetailCompactSelectionItem])?
    let accessibilityIdentifier: String
    let pageSelectorStore: VideoDetailPageSelectorRenderStore?
    let selectItem: (VideoDetailCompactSelectionItem) -> Void

    init(
        sectionTitle: String,
        sheetTitle: String,
        countUnit: String,
        collectionTitle: String? = nil,
        items: [VideoDetailCompactSelectionItem],
        sections: [VideoDetailSelectionSection] = [],
        sheetItemsProvider: (() -> [VideoDetailCompactSelectionItem])? = nil,
        accessibilityIdentifier: String,
        pageSelectorStore: VideoDetailPageSelectorRenderStore? = nil,
        selectItem: @escaping (VideoDetailCompactSelectionItem) -> Void
    ) {
        self.sectionTitle = sectionTitle
        self.sheetTitle = sheetTitle
        self.countUnit = countUnit
        self.collectionTitle = collectionTitle
        self.items = items
        self.sections = sections
        self.sheetItemsProvider = sheetItemsProvider
        self.accessibilityIdentifier = accessibilityIdentifier
        self.pageSelectorStore = pageSelectorStore
        self.selectItem = selectItem
    }

    func resolvedItems() -> [VideoDetailCompactSelectionItem] {
        guard let pageSelectorStore else { return items }
        guard pageSelectorStore.shouldShowPageSelector else { return [] }
        return VideoDetailSelectionDataCache.pageItems(
            pages: pageSelectorStore.pages,
            selectedCID: pageSelectorStore.selectedCID,
            fallbackCoverURL: pageSelectorStore.coverDisplay?.sourceCoverURL?.absoluteString)
    }

    func makeSheetPayload() -> VideoDetailNativeSelectionSheetPayload {
        let resolved = sheetItemsProvider?() ?? resolvedItems()
        return VideoDetailNativeSelectionSheetPayload(
            sectionTitle: sectionTitle,
            sheetTitle: sheetTitle,
            items: resolved,
            sections: sections,
            selectItem: selectItem)
    }
}

struct VideoDetailNativeCompactEntryLayout {
    let totalHeight: CGFloat
    let inset: CGFloat
    let cardWidth: CGFloat
    let row1Height: CGFloat
    let row2Height: CGFloat
    let sectionTitleText: String
    let collectionTitleText: String?
    let progressBadgeText: String
    let currentValueText: String
    let accessibilityText: String
    let accessibilityHint: String
    let accessibilityIdentifier: String
    let countUnit: String
    let previousItem: VideoDetailCompactSelectionItem?
    let nextItem: VideoDetailCompactSelectionItem?
    let sectionFont: UIFont
    let collectionFont: UIFont
    let progressFont: UIFont
    let valueFont: UIFont
    let chevronPointSize: CGFloat
}

@MainActor enum VideoDetailNativeCompactEntryLayoutCalculator {
    static let cardCornerRadius: CGFloat = 14
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 10
    static let rowSpacing: CGFloat = 6
    static let stepButtonTouchSide: CGFloat = 44
    static let stepButtonCircleSide: CGFloat = 34
    static let stepButtonSpacing: CGFloat = 6
    static let progressPillHorizontalPadding: CGFloat = 8
    static let progressPillVerticalPadding: CGFloat = 2

    static func measure(
        spec: VideoDetailNativeCompactEntrySpec,
        layoutWidth: CGFloat,
        standardHorizontalInset: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> VideoDetailNativeCompactEntryLayout {
        let inset = PlaybackDetailContentMetrics.horizontalPadding(for: standardHorizontalInset)
        let cardWidth = max(PlaybackDetailContentMetrics.contentWidth(for: layoutWidth, horizontalInset: inset), 1)
        let traits = UITraitCollection(preferredContentSizeCategory: contentSizeCategory)
        let captionBase = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let sectionFont = UIFont.systemFont(ofSize: captionBase.pointSize, weight: .medium)
        let collectionFont = UIFont.systemFont(ofSize: captionBase.pointSize, weight: .semibold)
        let progressFont = monospacedDigitFont(
            from: AppTypography.Role.commentMeta.uiFont(contentSizeCategory: contentSizeCategory))
        let valueFont = AppTypography.Role.videoDetailEntryValue.uiFont(contentSizeCategory: contentSizeCategory)

        let items = spec.resolvedItems()
        let selectedIndex = items.firstIndex { $0.isSelected }
        let currentItem = selectedIndex.map { items[$0] } ?? items.first
        let progressBadgeText = VideoDetailSelectionPresentationPolicy.compactProgressBadgeText(
            selectedIndex: selectedIndex, totalCount: items.count, countUnit: spec.countUnit)
        let prevItem = VideoDetailSelectionPresentationPolicy.adjacentSelectableItem(in: items, offset: -1)
        let nextItem = VideoDetailSelectionPresentationPolicy.adjacentSelectableItem(in: items, offset: 1)

        let currentValueText: String = {
            guard let current = currentItem else { return "" }
            guard let numberLabel = current.numberLabel, current.displayTitle != numberLabel else {
                return current.displayTitle
            }
            return "\(numberLabel) · \(current.displayTitle)"
        }()

        let trimmedCollection = spec.collectionTitle?.trimmedNil
        let accessibilityText: String = {
            guard let current = currentItem else { return spec.sectionTitle }
            let numberPart = current.numberLabel.map { "\($0) " } ?? ""
            let collectionPart = trimmedCollection.map { "\($0)，" } ?? ""
            return "\(spec.sectionTitle)，\(collectionPart)当前 \(numberPart)\(current.displayTitle)，进度 \(progressBadgeText)"
        }()

        let row1Height = max(
            ceil(sectionFont.lineHeight),
            ceil(progressFont.lineHeight) + progressPillVerticalPadding * 2)
        let row2Height = max(ceil(valueFont.lineHeight), stepButtonTouchSide)
        let totalHeight = ceil(verticalPadding + row1Height + rowSpacing + row2Height + verticalPadding)

        return VideoDetailNativeCompactEntryLayout(
            totalHeight: totalHeight,
            inset: inset,
            cardWidth: cardWidth,
            row1Height: row1Height,
            row2Height: row2Height,
            sectionTitleText: spec.sectionTitle,
            collectionTitleText: trimmedCollection,
            progressBadgeText: progressBadgeText,
            currentValueText: currentValueText,
            accessibilityText: accessibilityText,
            accessibilityHint: "点按查看全部\(spec.sectionTitle)",
            accessibilityIdentifier: spec.accessibilityIdentifier,
            countUnit: spec.countUnit,
            previousItem: prevItem,
            nextItem: nextItem,
            sectionFont: sectionFont,
            collectionFont: collectionFont,
            progressFont: progressFont,
            valueFont: valueFont,
            chevronPointSize: captionBase.pointSize)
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

private final class VideoDetailCompactStepCircleButton: UIControl {
    private let circleView = UIView()
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        circleView.backgroundColor = .tertiarySystemFill
        circleView.isUserInteractionEnabled = false
        circleView.layer.cornerCurve = .continuous
        addSubview(circleView)

        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            circleView.alpha = isHighlighted ? 0.62 : 1
            iconView.alpha = isHighlighted ? 0.62 : 1
        }
    }

    override var isEnabled: Bool {
        didSet {
            iconView.tintColor = isEnabled ? .label : .tertiaryLabel
            accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
        }
    }

    func configure(systemName: String, pointSize: CGFloat, enabled: Bool, accessibilityLabel: String) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        iconView.image = UIImage(systemName: systemName, withConfiguration: config)
        isEnabled = enabled
        self.accessibilityLabel = accessibilityLabel
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = VideoDetailNativeCompactEntryLayoutCalculator.stepButtonCircleSide
        let origin = CGPoint(x: (bounds.width - side) * 0.5, y: (bounds.height - side) * 0.5)
        circleView.frame = CGRect(origin: origin, size: CGSize(width: side, height: side))
        circleView.layer.cornerRadius = side * 0.5
        iconView.frame = circleView.frame
    }
}

@MainActor final class VideoDetailCompactEntryNativeCollectionViewCell: UICollectionViewCell {
    private let cardView = UIView()
    private let cardTapControl = UIControl()
    private let sectionTitleLabel = UILabel()
    private let collectionTitleLabel = UILabel()
    private let progressPillView = UIView()
    private let progressLabel = UILabel()
    private let chevronImageView = UIImageView()
    private let valueLabel = UILabel()
    private let prevButton = VideoDetailCompactStepCircleButton()
    private let nextButton = VideoDetailCompactStepCircleButton()

    private var currentLayout: VideoDetailNativeCompactEntryLayout?
    private var onOpenSheet: (() -> Void)?
    private var onStepItem: ((VideoDetailCompactSelectionItem) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let bg = UIColor(VideoDetailTheme.background)
        backgroundColor = bg
        contentView.backgroundColor = bg
        clipsToBounds = false
        contentView.clipsToBounds = false

        let surface = UIColor(VideoDetailTheme.surface)
        cardView.backgroundColor = surface
        cardView.layer.cornerRadius = VideoDetailNativeCompactEntryLayoutCalculator.cardCornerRadius
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.6
        contentView.addSubview(cardView)

        cardTapControl.backgroundColor = .clear
        cardTapControl.addTarget(self, action: #selector(handleOpenSheetTap), for: .touchUpInside)
        cardTapControl.addTarget(self, action: #selector(handleCardTouchDown), for: [.touchDown, .touchDragEnter])
        cardTapControl.addTarget(
            self, action: #selector(handleCardTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        cardView.addSubview(cardTapControl)

        sectionTitleLabel.textColor = UIColor(CommentPalette.tertiaryMeta)
        sectionTitleLabel.backgroundColor = surface
        sectionTitleLabel.isOpaque = true
        sectionTitleLabel.numberOfLines = 1
        sectionTitleLabel.isUserInteractionEnabled = false
        cardTapControl.addSubview(sectionTitleLabel)

        collectionTitleLabel.textColor = .secondaryLabel
        collectionTitleLabel.backgroundColor = surface
        collectionTitleLabel.isOpaque = true
        collectionTitleLabel.numberOfLines = 1
        collectionTitleLabel.lineBreakMode = .byTruncatingTail
        collectionTitleLabel.isUserInteractionEnabled = false
        cardTapControl.addSubview(collectionTitleLabel)

        progressPillView.backgroundColor = .tertiarySystemFill
        progressPillView.layer.cornerCurve = .continuous
        progressPillView.isUserInteractionEnabled = false
        cardTapControl.addSubview(progressPillView)

        progressLabel.textColor = UIColor(CommentPalette.secondaryMeta)
        progressLabel.backgroundColor = .clear
        progressLabel.isOpaque = false
        progressLabel.numberOfLines = 1
        progressLabel.textAlignment = .center
        progressLabel.isUserInteractionEnabled = false
        progressPillView.addSubview(progressLabel)

        chevronImageView.isHidden = true
        chevronImageView.isUserInteractionEnabled = false
        chevronImageView.isAccessibilityElement = false
        cardTapControl.addSubview(chevronImageView)

        valueLabel.textColor = .label
        valueLabel.backgroundColor = surface
        valueLabel.isOpaque = true
        valueLabel.numberOfLines = 1
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.isUserInteractionEnabled = false
        cardTapControl.addSubview(valueLabel)

        prevButton.addTarget(self, action: #selector(handlePrevTap), for: .touchUpInside)
        cardView.addSubview(prevButton)

        nextButton.addTarget(self, action: #selector(handleNextTap), for: .touchUpInside)
        cardView.addSubview(nextButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (self: VideoDetailCompactEntryNativeCollectionViewCell, _) in
            self.applyDynamicBorderColor()
        }
        applyDynamicBorderColor()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyDynamicBorderColor() {
        let border = UIColor(Color(uiColor: .separator).opacity(0.15))
        cardView.layer.borderColor = border.resolvedColor(with: traitCollection).cgColor
    }

    @objc private func handleCardTouchDown() {
        valueLabel.alpha = 0.72
    }

    @objc private func handleCardTouchUp() {
        valueLabel.alpha = 1
    }

    @objc private func handleOpenSheetTap() {
        Haptics.light()
        onOpenSheet?()
    }

    @objc private func handlePrevTap() {
        guard let item = currentLayout?.previousItem else { return }
        Haptics.light()
        onStepItem?(item)
    }

    @objc private func handleNextTap() {
        guard let item = currentLayout?.nextItem else { return }
        Haptics.light()
        onStepItem?(item)
    }

    func configure(
        layout: VideoDetailNativeCompactEntryLayout,
        onOpenSheet: @escaping () -> Void,
        onStepItem: @escaping (VideoDetailCompactSelectionItem) -> Void
    ) {
        currentLayout = layout
        self.onOpenSheet = onOpenSheet
        self.onStepItem = onStepItem

        if let collection = layout.collectionTitleText, !collection.isEmpty {
            sectionTitleLabel.isHidden = true
            collectionTitleLabel.isHidden = false
            if collectionTitleLabel.font != layout.collectionFont { collectionTitleLabel.font = layout.collectionFont }
            if collectionTitleLabel.text != collection { collectionTitleLabel.text = collection }
        } else {
            sectionTitleLabel.isHidden = false
            if sectionTitleLabel.font != layout.sectionFont { sectionTitleLabel.font = layout.sectionFont }
            if sectionTitleLabel.text != layout.sectionTitleText { sectionTitleLabel.text = layout.sectionTitleText }
            collectionTitleLabel.isHidden = true
        }

        if progressLabel.font != layout.progressFont { progressLabel.font = layout.progressFont }
        if progressLabel.text != layout.progressBadgeText { progressLabel.text = layout.progressBadgeText }
        chevronImageView.isHidden = true

        if valueLabel.font != layout.valueFont { valueLabel.font = layout.valueFont }
        if valueLabel.text != layout.currentValueText { valueLabel.text = layout.currentValueText }

        prevButton.configure(
            systemName: "chevron.left", pointSize: layout.chevronPointSize,
            enabled: layout.previousItem != nil, accessibilityLabel: "上一\(layout.countUnit)")
        nextButton.configure(
            systemName: "chevron.right", pointSize: layout.chevronPointSize,
            enabled: layout.nextItem != nil, accessibilityLabel: "下一\(layout.countUnit)")

        cardTapControl.isAccessibilityElement = true
        cardTapControl.accessibilityTraits = .button
        cardTapControl.accessibilityLabel = layout.accessibilityText
        cardTapControl.accessibilityHint = layout.accessibilityHint
        cardTapControl.accessibilityIdentifier = layout.accessibilityIdentifier
        accessibilityElements = [cardTapControl, prevButton, nextButton]

        applyDynamicBorderColor()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout = currentLayout else { return }
        applyDynamicBorderColor()

        let hPad = VideoDetailNativeCompactEntryLayoutCalculator.horizontalPadding
        let vPad = VideoDetailNativeCompactEntryLayoutCalculator.verticalPadding
        let rowSpacing = VideoDetailNativeCompactEntryLayoutCalculator.rowSpacing
        let stepSide = VideoDetailNativeCompactEntryLayoutCalculator.stepButtonTouchSide
        let stepGap = VideoDetailNativeCompactEntryLayoutCalculator.stepButtonSpacing

        cardView.frame = CGRect(x: layout.inset, y: 0, width: layout.cardWidth, height: layout.totalHeight)
        cardTapControl.frame = cardView.bounds

        let innerWidth = max(layout.cardWidth - hPad * 2, 1)
        let row1Y = vPad
        let row1H = layout.row1Height

        let pillHPad = VideoDetailNativeCompactEntryLayoutCalculator.progressPillHorizontalPadding
        let pillVPad = VideoDetailNativeCompactEntryLayoutCalculator.progressPillVerticalPadding
        let progressTextSize = progressLabel.sizeThatFits(CGSize(width: innerWidth * 0.5, height: row1H))
        let pillW = ceil(progressTextSize.width) + pillHPad * 2
        let pillH = min(ceil(progressTextSize.height) + pillVPad * 2, row1H)
        let progressX = hPad + innerWidth - pillW
        progressPillView.frame = CGRect(x: progressX, y: row1Y + (row1H - pillH) * 0.5, width: pillW, height: pillH)
        progressPillView.layer.cornerRadius = pillH * 0.5
        progressLabel.frame = progressPillView.bounds

        let headerMaxW = max(progressX - 8 - hPad, 0)
        if !collectionTitleLabel.isHidden {
            collectionTitleLabel.frame = CGRect(x: hPad, y: row1Y, width: headerMaxW, height: row1H)
        } else {
            sectionTitleLabel.frame = CGRect(x: hPad, y: row1Y, width: headerMaxW, height: row1H)
        }

        let row2Y = row1Y + row1H + rowSpacing
        let row2H = layout.row2Height
        let stepY = row2Y + (row2H - stepSide) * 0.5
        let nextX = hPad + innerWidth - stepSide
        let prevX = nextX - stepGap - stepSide
        prevButton.frame = CGRect(x: prevX, y: stepY, width: stepSide, height: stepSide)
        nextButton.frame = CGRect(x: nextX, y: stepY, width: stepSide, height: stepSide)

        let valueH = ceil(layout.valueFont.lineHeight)
        let valueY = row2Y + (row2H - valueH) * 0.5
        let valueW = max(prevX - 8 - hPad, 1)
        valueLabel.frame = CGRect(x: hPad, y: valueY, width: valueW, height: valueH)
    }
}
