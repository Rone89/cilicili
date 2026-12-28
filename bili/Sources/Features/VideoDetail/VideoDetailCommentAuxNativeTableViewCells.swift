import SwiftUI
import UIKit

// MARK: - Shared Helpers

private enum CommentAuxNativeTypography {
    static func subheadlineFont(for category: UIContentSizeCategory, weight: UIFont.Weight = .regular, monospacedDigits: Bool = false) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let base = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        let weighted = weight == .regular ? base : UIFont.systemFont(ofSize: base.pointSize, weight: weight)
        guard monospacedDigits else { return weighted }
        let descriptor = weighted.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return UIFont(descriptor: descriptor, size: weighted.pointSize)
    }

    static func captionFont(for category: UIContentSizeCategory, weight: UIFont.Weight = .regular) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let base = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        return weight == .regular ? base : UIFont.systemFont(ofSize: base.pointSize, weight: weight)
    }

    static func title2BoldFont(for category: UIContentSizeCategory) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let base = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: traits)
        return UIFont.systemFont(ofSize: base.pointSize, weight: .bold)
    }
}

// MARK: - 1. Header Cell (.header)

@MainActor
private final class CommentComposerNativeTriggerControl: UIControl {
    private let lockIconView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = .tertiaryLabel
        imageView.isHidden = true
        imageView.isAccessibilityElement = false
        return imageView
    }()

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.isAccessibilityElement = false
        return label
    }()

    private static let disabledFillColor = UIColor { traits in
        let base = UIColor.secondarySystemFill.resolvedColor(with: traits)
        return base.withAlphaComponent(base.cgColor.alpha * 0.65)
    }

    private var showsLockIcon = false
    private var isDisabledStyle = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityIdentifier = "comments.header"
        addSubview(lockIconView)
        addSubview(titleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted && isEnabled ? 0.68 : 1.0
        }
    }

    func configure(
        placeholder: String,
        isInteractive: Bool,
        isInputDisabled: Bool,
        contentSizeCategory: UIContentSizeCategory
    ) {
        showsLockIcon = isInputDisabled
        isDisabledStyle = isInputDisabled
        isEnabled = isInteractive && !isInputDisabled

        backgroundColor = isInputDisabled ? Self.disabledFillColor : .secondarySystemFill
        if isInputDisabled {
            let iconFont = CommentAuxNativeTypography.captionFont(for: contentSizeCategory, weight: .semibold)
            let symbolConfig = UIImage.SymbolConfiguration(font: iconFont)
            lockIconView.image = UIImage(systemName: "lock.fill", withConfiguration: symbolConfig)
            lockIconView.isHidden = false
            titleLabel.font = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory)
            titleLabel.textColor = .tertiaryLabel
        } else {
            lockIconView.isHidden = true
            titleLabel.font = CommentAuxNativeTypography.subheadlineFont(
                for: contentSizeCategory, weight: .regular, monospacedDigits: true)
            titleLabel.textColor = .secondaryLabel
        }
        titleLabel.text = placeholder

        accessibilityLabel = placeholder
        accessibilityHint = isInputDisabled ? "评论区已关闭输入" : "轻点打开评论输入弹窗"
        accessibilityTraits = isEnabled ? [.button] : [.button, .notEnabled]
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        let hPad = CommentHeaderMetrics.composerHorizontalPadding
        let contentHeight = bounds.height
        var currentX = hPad
        let maxX = max(hPad, bounds.width - hPad)

        if showsLockIcon, !lockIconView.isHidden {
            let iconSize = lockIconView.sizeThatFits(CGSize(width: 24, height: contentHeight))
            let resolvedWidth = min(ceil(iconSize.width), max(maxX - currentX, 0))
            let resolvedHeight = ceil(iconSize.height)
            lockIconView.frame = CGRect(
                x: currentX,
                y: floor((contentHeight - resolvedHeight) * 0.5),
                width: resolvedWidth,
                height: resolvedHeight)
            currentX = min(currentX + resolvedWidth + 6, maxX)
        }

        let labelWidth = max(maxX - currentX, 0)
        let labelHeight = ceil(titleLabel.font.lineHeight)
        titleLabel.frame = CGRect(
            x: currentX,
            y: floor((contentHeight - labelHeight) * 0.5),
            width: labelWidth,
            height: labelHeight)
    }
}

@MainActor
final class VideoDetailCommentHeaderNativeTableViewCell: UITableViewCell {
    static let listTopPadding: CGFloat = 20
    static let listBottomPadding: CGFloat = 10

    private let composerControl = CommentComposerNativeTriggerControl()
    private let sortButton = UIButton(type: .system)

    private var horizontalPadding: CGFloat = 16
    private var trailingPadding: CGFloat = 16
    private var selectedSort: CommentSort = .hot
    private var onOpenCommentComposer: (() -> Void)?
    private var onSelectSort: ((CommentSort) -> Void)?
    private var lastContentSizeCategory: UIContentSizeCategory = .large

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        composerControl.addTarget(self, action: #selector(handleComposerTap), for: .touchUpInside)

        sortButton.showsMenuAsPrimaryAction = false
        sortButton.accessibilityIdentifier = "comments.sort"
        sortButton.accessibilityLabel = "评论排序"
        sortButton.accessibilityHint = "轻点切换最热或最新评论，长按打开排序菜单"
        sortButton.addTarget(self, action: #selector(handleSortTap), for: .touchUpInside)

        contentView.addSubview(composerControl)
        contentView.addSubview(sortButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func controlHeight(contentSizeCategory: UIContentSizeCategory) -> CGFloat {
        let composerFont = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory)
        let sortFont = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory, weight: .medium)
        let textHeight = ceil(max(composerFont.lineHeight, sortFont.lineHeight))
        return max(CommentHeaderMetrics.controlMinHeight, textHeight + CommentHeaderMetrics.controlVerticalPadding * 2)
            .rounded(.up)
    }

    static func measureHeight(contentSizeCategory: UIContentSizeCategory) -> CGFloat {
        (listTopPadding + controlHeight(contentSizeCategory: contentSizeCategory) + listBottomPadding).rounded(.up)
    }

    func configure(
        selectedSort: CommentSort,
        replyCountText: String?,
        isInputDisabled: Bool,
        disabledPlaceholder: String?,
        horizontalPadding: CGFloat,
        trailingPadding: CGFloat? = nil,
        contentSizeCategory: UIContentSizeCategory,
        onOpenCommentComposer: (() -> Void)?,
        selectSort: @escaping (CommentSort) -> Void
    ) {
        self.selectedSort = selectedSort
        self.horizontalPadding = horizontalPadding
        self.trailingPadding = max(trailingPadding ?? horizontalPadding, horizontalPadding)
        self.onOpenCommentComposer = onOpenCommentComposer
        self.onSelectSort = selectSort
        self.lastContentSizeCategory = contentSizeCategory

        let placeholder = CommentComposerAccessPolicy.resolvedComposerPlaceholder(
            replyCountText: replyCountText, isInputDisabled: isInputDisabled, disabledPlaceholder: disabledPlaceholder)
        composerControl.configure(
            placeholder: placeholder,
            isInteractive: onOpenCommentComposer != nil,
            isInputDisabled: isInputDisabled,
            contentSizeCategory: contentSizeCategory)

        configureSortButton(selectedSort: selectedSort, contentSizeCategory: contentSizeCategory)
        setNeedsLayout()
    }

    private func configureSortButton(selectedSort: CommentSort, contentSizeCategory: UIContentSizeCategory) {
        let font = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory, weight: .medium)
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.background.backgroundColor = .secondarySystemFill
        config.baseForegroundColor = .secondaryLabel
        config.imagePlacement = .leading
        config.imagePadding = 5
        config.contentInsets = NSDirectionalEdgeInsets(
            top: CommentHeaderMetrics.controlVerticalPadding,
            leading: CommentHeaderMetrics.sortHorizontalPadding,
            bottom: CommentHeaderMetrics.controlVerticalPadding,
            trailing: CommentHeaderMetrics.sortHorizontalPadding)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: font, scale: .small)
        config.image = UIImage(systemName: "arrow.up.arrow.down")
        var attributed = AttributedString(selectedSort.shortSortLabel)
        attributed.font = font
        config.attributedTitle = attributed
        sortButton.configuration = config
        sortButton.accessibilityValue = selectedSort.title
        sortButton.menu = makeSortMenu(selectedSort: selectedSort)
    }

    private func makeSortMenu(selectedSort: CommentSort) -> UIMenu {
        let actions = CommentSort.allCases.map { sort in
            UIAction(
                title: sort.menuItemTitle,
                image: UIImage(systemName: sort.symbolName),
                state: sort == selectedSort ? .on : .off
            ) { [weak self] _ in
                guard let self, sort != self.selectedSort else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                self.onSelectSort?(sort)
            }
        }
        return UIMenu(title: "评论排序", options: .singleSelection, children: actions)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let controlH = Self.controlHeight(contentSizeCategory: lastContentSizeCategory)
        let originY = Self.listTopPadding
        let effectiveTrailing = max(trailingPadding, horizontalPadding)
        let availableWidth = max(width - horizontalPadding - effectiveTrailing, 0)

        let measuredSortSize = sortButton.sizeThatFits(CGSize(width: availableWidth, height: controlH))
        let sortWidth = min(ceil(measuredSortSize.width), availableWidth)
        let sortX = max(horizontalPadding, width - effectiveTrailing - sortWidth)
        sortButton.frame = CGRect(x: sortX, y: originY, width: sortWidth, height: controlH)

        let composerWidth = max(sortX - CommentHeaderMetrics.spacing - horizontalPadding, 0)
        composerControl.frame = CGRect(x: horizontalPadding, y: originY, width: composerWidth, height: controlH)
    }

    @objc private func handleComposerTap() {
        onOpenCommentComposer?()
    }

    @objc private func handleSortTap() {
        UISelectionFeedbackGenerator().selectionChanged()
        onSelectSort?(selectedSort.toggled)
    }
}

// MARK: - 2. Skeleton Cell (.loading)

@MainActor
final class VideoDetailCommentSkeletonNativeTableViewCell: UITableViewCell {
    static let defaultRowCount = 4

    private struct RowViews {
        let avatar = UIView()
        let name = UIView()
        let meta = UIView()
        let like = UIView()
        let bodyLine1 = UIView()
        let bodyLine2 = UIView()
        let reply = UIView()
        let divider = UIView()
    }

    private var rows: [RowViews] = []
    private var rowCount = VideoDetailCommentSkeletonNativeTableViewCell.defaultRowCount
    private var horizontalPadding: CGFloat = 16
    private var likeButtonTrailingPadding: CGFloat = 0
    private var displayScale: CGFloat = 3

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        isAccessibilityElement = true
        accessibilityLabel = "正在加载评论"
        accessibilityIdentifier = "comments.loading"
        accessibilityElements = []

        ensureRowViews(count: Self.defaultRowCount)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let textHeaderHeight: CGFloat = max(
        VideoDetailSkeletonStyle.commentNameHeight, VideoDetailSkeletonStyle.commentMetaHeight)

    private static let textColumnHeight: CGFloat =
        textHeaderHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentBodyHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentBodyHeight
        + VideoDetailSkeletonStyle.commentLineSpacing
        + VideoDetailSkeletonStyle.commentReplyHeight

    private static let singleRowBodyHeight: CGFloat =
        max(VideoDetailSkeletonStyle.commentAvatarSize, textColumnHeight)
        + VideoDetailSkeletonStyle.commentRowVerticalPadding * 2

    static func measureHeight(rowCount: Int = defaultRowCount, displayScale: CGFloat = 3) -> CGFloat {
        let count = max(rowCount, 1)
        let hairline = 1.0 / max(displayScale, 1)
        return (CGFloat(count) * (singleRowBodyHeight + hairline)).rounded(.up)
    }

    func configure(
        rowCount: Int = defaultRowCount,
        horizontalPadding: CGFloat,
        likeButtonTrailingPadding: CGFloat = 0,
        displayScale: CGFloat = 3
    ) {
        self.rowCount = max(rowCount, 1)
        self.horizontalPadding = horizontalPadding
        self.likeButtonTrailingPadding = max(likeButtonTrailingPadding, 0)
        self.displayScale = max(displayScale, 1)
        ensureRowViews(count: self.rowCount)
        for (index, row) in rows.enumerated() {
            let hidden = index >= self.rowCount
            row.avatar.isHidden = hidden
            row.name.isHidden = hidden
            row.meta.isHidden = hidden
            row.like.isHidden = hidden
            row.bodyLine1.isHidden = hidden
            row.bodyLine2.isHidden = hidden
            row.reply.isHidden = hidden
            row.divider.isHidden = hidden
        }
        setNeedsLayout()
    }

    private func ensureRowViews(count: Int) {
        guard rows.count < count else { return }
        let surfaceColor = UIColor(VideoDetailTheme.secondarySurface)
        let barRadius = VideoDetailSkeletonStyle.commentLineCornerRadius
        let avatarRadius = VideoDetailSkeletonStyle.commentAvatarSize * 0.5
        while rows.count < count {
            let row = RowViews()
            row.avatar.backgroundColor = surfaceColor
            row.avatar.layer.cornerRadius = avatarRadius
            row.avatar.layer.masksToBounds = true
            row.avatar.isAccessibilityElement = false

            for bar in [row.name, row.meta, row.like, row.bodyLine1, row.bodyLine2, row.reply] {
                bar.backgroundColor = surfaceColor
                bar.layer.cornerRadius = barRadius
                bar.layer.cornerCurve = .continuous
                bar.isAccessibilityElement = false
            }

            row.divider.backgroundColor = .separator
            row.divider.isAccessibilityElement = false

            contentView.addSubview(row.avatar)
            contentView.addSubview(row.name)
            contentView.addSubview(row.meta)
            contentView.addSubview(row.like)
            contentView.addSubview(row.bodyLine1)
            contentView.addSubview(row.bodyLine2)
            contentView.addSubview(row.reply)
            contentView.addSubview(row.divider)
            rows.append(row)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let hPad = horizontalPadding
        let avatarSize = VideoDetailSkeletonStyle.commentAvatarSize
        let rowSpacing = VideoDetailSkeletonStyle.commentRowSpacing
        let vPad = VideoDetailSkeletonStyle.commentRowVerticalPadding
        let lineSpacing = VideoDetailSkeletonStyle.commentLineSpacing
        let hairline = 1.0 / max(displayScale, 1)

        let textMinX = hPad + avatarSize + rowSpacing
        let textMaxX = max(textMinX, width - hPad)
        let textWidth = textMaxX - textMinX
        let metrics = CommentSkeletonColumnMetrics(
            availableWidth: textWidth, likeButtonTrailingPadding: likeButtonTrailingPadding)

        var currentY: CGFloat = 0
        for index in 0..<min(rowCount, rows.count) {
            let row = rows[index]
            let contentTop = currentY + vPad

            row.avatar.frame = CGRect(x: hPad, y: contentTop, width: avatarSize, height: avatarSize)

            let headerMidY = contentTop + Self.textHeaderHeight * 0.5
            let nameH = VideoDetailSkeletonStyle.commentNameHeight
            let metaH = VideoDetailSkeletonStyle.commentMetaHeight

            row.name.frame = CGRect(
                x: textMinX,
                y: headerMidY - nameH * 0.5,
                width: metrics.nameWidth,
                height: nameH)

            let metaX = min(textMinX + metrics.nameWidth + lineSpacing, textMaxX)
            row.meta.frame = CGRect(
                x: metaX,
                y: headerMidY - metaH * 0.5,
                width: metrics.metaWidth,
                height: metaH)

            let likeRightEdge = max(textMinX, textMaxX - likeButtonTrailingPadding)
            row.like.frame = CGRect(
                x: max(textMinX, likeRightEdge - metrics.likeWidth),
                y: headerMidY - metaH * 0.5,
                width: metrics.likeWidth,
                height: metaH)

            let body1Y = contentTop + Self.textHeaderHeight + lineSpacing
            let bodyH = VideoDetailSkeletonStyle.commentBodyHeight
            row.bodyLine1.frame = CGRect(x: textMinX, y: body1Y, width: metrics.bodyFullWidth, height: bodyH)

            let body2Y = body1Y + bodyH + lineSpacing
            row.bodyLine2.frame = CGRect(x: textMinX, y: body2Y, width: metrics.bodyShortWidth, height: bodyH)

            let replyY = body2Y + bodyH + lineSpacing
            row.reply.frame = CGRect(
                x: textMinX, y: replyY, width: metrics.replyWidth, height: VideoDetailSkeletonStyle.commentReplyHeight)

            let dividerY = currentY + Self.singleRowBodyHeight
            row.divider.frame = CGRect(
                x: textMinX,
                y: dividerY,
                width: max(width - textMinX - hPad, 0),
                height: hairline)

            currentY = dividerY + hairline
        }
    }
}

// MARK: - 3. Unavailable State Cell (.empty / .reloadPrompt / .error)

@MainActor
final class VideoDetailCommentUnavailableNativeTableViewCell: UITableViewCell {
    enum Kind {
        case empty(openCommentComposer: (() -> Void)?)
        case reloadPrompt(retry: () -> Void)
        case failed(message: String, retry: () -> Void)

        fileprivate struct Spec {
            let title: String
            let iconName: String
            let message: String
            let actionTitle: String?
            let actionIconName: String
            let isProminent: Bool
            let isEmptyState: Bool
            let action: (() -> Void)?
        }

        fileprivate var spec: Spec {
            switch self {
            case .empty(let openCommentComposer):
                Spec(
                    title: "还没有评论",
                    iconName: "bubble.left.and.bubble.right",
                    message: "还没有人留下看法，来发表第一条评论吧。",
                    actionTitle: openCommentComposer != nil ? "写评论" : nil,
                    actionIconName: "square.and.pencil",
                    isProminent: true,
                    isEmptyState: true,
                    action: openCommentComposer)
            case .reloadPrompt(let retry):
                Spec(
                    title: "暂无可显示的评论",
                    iconName: "text.bubble",
                    message: "评论可能被 UP 主隐藏、筛选，或暂未返回内容。",
                    actionTitle: "重新加载",
                    actionIconName: "arrow.clockwise",
                    isProminent: false,
                    isEmptyState: false,
                    action: retry)
            case .failed(let message, let retry):
                Spec(
                    title: "评论加载失败",
                    iconName: "exclamationmark.triangle",
                    message: message,
                    actionTitle: "重试",
                    actionIconName: "arrow.clockwise",
                    isProminent: false,
                    isEmptyState: false,
                    action: retry)
            }
        }
    }

    private static let outerVerticalPadding: CGFloat = 24
    private static let innerHorizontalExtraPadding: CGFloat = 16
    private static let iconPointSize: CGFloat = 44
    private static let iconToTitleSpacing: CGFloat = 12
    private static let titleToMessageSpacing: CGFloat = 6
    private static let messageToButtonSpacing: CGFloat = 16
    private static let minButtonHeight: CGFloat = 44

    private let iconImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = .secondaryLabel
        imageView.isAccessibilityElement = false
        return imageView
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

    private let actionButton = UIButton(type: .system)

    private var horizontalPadding: CGFloat = 16
    private var actionHandler: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)

        contentView.addSubview(iconImageView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(messageLabel)
        contentView.addSubview(actionButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func measureHeight(
        kind: Kind,
        width: CGFloat,
        horizontalPadding: CGFloat,
        minimumHeight: CGFloat,
        contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat {
        let spec = kind.spec
        let textMaxWidth = max(width - (horizontalPadding + innerHorizontalExtraPadding) * 2, 80)
        let titleFont = CommentAuxNativeTypography.title2BoldFont(for: contentSizeCategory)
        let messageFont = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory)

        let titleHeight = ceil(
            (spec.title as NSString).boundingRect(
                with: CGSize(width: textMaxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: titleFont],
                context: nil
            ).height)
        let messageHeight = ceil(
            (spec.message as NSString).boundingRect(
                with: CGSize(width: textMaxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: messageFont],
                context: nil
            ).height)

        var contentHeight = outerVerticalPadding * 2 + iconPointSize + iconToTitleSpacing + titleHeight
            + titleToMessageSpacing + messageHeight
        if spec.actionTitle != nil, spec.action != nil {
            contentHeight += messageToButtonSpacing + minButtonHeight
        }
        return max(contentHeight, minimumHeight).rounded(.up)
    }

    func configure(
        kind: Kind,
        horizontalPadding: CGFloat,
        appTintUIColor: UIColor,
        contentSizeCategory: UIContentSizeCategory
    ) {
        let spec = kind.spec
        self.horizontalPadding = horizontalPadding
        self.actionHandler = spec.action

        let iconConfig = UIImage.SymbolConfiguration(pointSize: Self.iconPointSize, weight: .regular)
        iconImageView.image = UIImage(systemName: spec.iconName, withConfiguration: iconConfig)

        titleLabel.font = CommentAuxNativeTypography.title2BoldFont(for: contentSizeCategory)
        titleLabel.text = spec.title

        messageLabel.font = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory)
        messageLabel.text = spec.message

        if let actionTitle = spec.actionTitle, spec.action != nil {
            let buttonFont = CommentAuxNativeTypography.subheadlineFont(for: contentSizeCategory, weight: .semibold)
            var config = spec.isProminent ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            config.cornerStyle = .capsule
            config.baseBackgroundColor = appTintUIColor
            config.baseForegroundColor = spec.isProminent ? .white : appTintUIColor
            config.imagePlacement = .leading
            config.imagePadding = 6
            config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: buttonFont, scale: .small)
            config.image = UIImage(systemName: spec.actionIconName)
            var attributed = AttributedString(actionTitle)
            attributed.font = buttonFont
            config.attributedTitle = attributed
            actionButton.configuration = config
            actionButton.isHidden = false
            actionButton.accessibilityLabel = actionTitle
        } else {
            actionButton.isHidden = true
            actionButton.configuration = nil
        }

        accessibilityIdentifier = spec.isEmptyState ? "comments.empty" : nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let height = contentView.bounds.height
        let sideInset = horizontalPadding + Self.innerHorizontalExtraPadding
        let textWidth = max(width - sideInset * 2, 80)

        let iconSize = iconImageView.sizeThatFits(CGSize(width: 80, height: 80))
        let iconW = max(ceil(iconSize.width), Self.iconPointSize)
        let iconH = max(ceil(iconSize.height), Self.iconPointSize)

        let titleSize = titleLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let titleH = ceil(titleSize.height)

        let messageSize = messageLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
        let messageH = ceil(messageSize.height)

        let showsButton = !actionButton.isHidden
        let buttonSize = showsButton
            ? actionButton.sizeThatFits(CGSize(width: textWidth, height: Self.minButtonHeight * 2))
            : .zero
        let buttonW = showsButton ? min(max(ceil(buttonSize.width), 96), textWidth) : 0
        let buttonH = showsButton ? max(ceil(buttonSize.height), Self.minButtonHeight) : 0

        var stackHeight = iconH + Self.iconToTitleSpacing + titleH + Self.titleToMessageSpacing + messageH
        if showsButton {
            stackHeight += Self.messageToButtonSpacing + buttonH
        }

        var currentY = max(Self.outerVerticalPadding, floor((height - stackHeight) * 0.5))
        iconImageView.frame = CGRect(x: floor((width - iconW) * 0.5), y: currentY, width: iconW, height: iconH)
        currentY += iconH + Self.iconToTitleSpacing

        titleLabel.frame = CGRect(x: sideInset, y: currentY, width: textWidth, height: titleH)
        currentY += titleH + Self.titleToMessageSpacing

        messageLabel.frame = CGRect(x: sideInset, y: currentY, width: textWidth, height: messageH)
        if showsButton {
            currentY += messageH + Self.messageToButtonSpacing
            actionButton.frame = CGRect(x: floor((width - buttonW) * 0.5), y: currentY, width: buttonW, height: buttonH)
        }
    }

    @objc private func handleActionTap() {
        actionHandler?()
    }
}

// MARK: - 4. Footer Cell (.footer)

@MainActor
final class VideoDetailCommentFooterNativeTableViewCell: UITableViewCell {
    private static let topPadding: CGFloat = 8
    private static let loadingSpacing: CGFloat = 9
    private static let loadingVerticalPadding: CGFloat = 12
    private static let loadingFoldedExtraVerticalPadding: CGFloat = 10
    private static let failedMoreVerticalPadding: CGFloat = 6
    private static let loadMoreVerticalPadding: CGFloat = 12
    private static let expandFoldedVerticalPadding: CGFloat = 6
    private static let noMoreVerticalPadding: CGFloat = 14
    private static let minButtonHeight: CGFloat = 44

    private let activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.hidesWhenStopped = true
        indicator.isAccessibilityElement = false
        return indicator
    }()

    private let loadingLabel: UILabel = {
        let label = UILabel()
        label.textColor = .secondaryLabel
        label.numberOfLines = 1
        label.isAccessibilityElement = false
        return label
    }()

    private let actionButton = UIButton(type: .system)

    private let noMoreLabel: UILabel = {
        let label = UILabel()
        label.textAlignment = .center
        label.textColor = CommentPalette.tertiaryMetaUI
        label.numberOfLines = 1
        label.text = "没有更多评论了"
        return label
    }()

    private var displayState: CommentListFooterDisplayState = .noMore
    private var horizontalPadding: CGFloat = 16
    private var onAction: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()

        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)

        contentView.addSubview(activityIndicator)
        contentView.addSubview(loadingLabel)
        contentView.addSubview(actionButton)
        contentView.addSubview(noMoreLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        activityIndicator.stopAnimating()
        onAction = nil
    }

    static func measureHeight(
        displayState: CommentListFooterDisplayState,
        contentSizeCategory: UIContentSizeCategory
    ) -> CGFloat {
        let captionFont = CommentAuxNativeTypography.captionFont(for: contentSizeCategory)
        let captionSemibold = CommentAuxNativeTypography.captionFont(for: contentSizeCategory, weight: .semibold)
        let bodyHeight: CGFloat
        switch displayState {
        case .loadingMore:
            bodyHeight = max(20, ceil(captionSemibold.lineHeight)) + loadingVerticalPadding * 2
        case .failedMore:
            bodyHeight = max(minButtonHeight, ceil(captionSemibold.lineHeight) + 12) + failedMoreVerticalPadding * 2
        case .loadMore:
            bodyHeight = max(minButtonHeight, ceil(captionFont.lineHeight) + 12) + loadMoreVerticalPadding * 2
        case .loadingFolded:
            bodyHeight =
                max(20, ceil(captionSemibold.lineHeight))
                + (loadingVerticalPadding + loadingFoldedExtraVerticalPadding) * 2
        case .expandFolded:
            bodyHeight = max(minButtonHeight, ceil(captionSemibold.lineHeight) + 12) + expandFoldedVerticalPadding * 2
        case .noMore:
            bodyHeight = ceil(captionFont.lineHeight) + noMoreVerticalPadding * 2
        }
        return (topPadding + bodyHeight).rounded(.up)
    }

    func configure(
        displayState: CommentListFooterDisplayState,
        horizontalPadding: CGFloat,
        contentSizeCategory: UIContentSizeCategory,
        loadMore: @escaping () -> Void,
        loadFoldedComments: @escaping () -> Void
    ) {
        self.displayState = displayState
        self.horizontalPadding = horizontalPadding

        let captionFont = CommentAuxNativeTypography.captionFont(for: contentSizeCategory)
        let captionSemibold = CommentAuxNativeTypography.captionFont(for: contentSizeCategory, weight: .semibold)

        activityIndicator.stopAnimating()
        loadingLabel.isHidden = true
        actionButton.isHidden = true
        noMoreLabel.isHidden = true
        onAction = nil
        isAccessibilityElement = false
        accessibilityLabel = nil
        actionButton.accessibilityIdentifier = nil
        actionButton.accessibilityHint = nil

        switch displayState {
        case .loadingMore:
            loadingLabel.font = captionSemibold
            loadingLabel.text = "正在加载评论"
            loadingLabel.isHidden = false
            activityIndicator.startAnimating()
            isAccessibilityElement = true
            accessibilityLabel = "正在加载评论"

        case .failedMore(let message):
            onAction = loadMore
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = .secondaryLabel
            config.imagePlacement = .leading
            config.imagePadding = 5
            config.contentInsets = .zero
            config.titleLineBreakMode = .byTruncatingTail
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: captionSemibold, scale: .small)
            config.image = UIImage(systemName: "arrow.clockwise")
            var attributed = AttributedString("评论加载失败，轻点重试")
            attributed.font = captionSemibold
            config.attributedTitle = attributed
            actionButton.configuration = config
            actionButton.titleLabel?.adjustsFontSizeToFitWidth = true
            actionButton.titleLabel?.minimumScaleFactor = 0.82
            actionButton.accessibilityLabel = "评论加载失败，轻点重试"
            actionButton.accessibilityHint = message
            actionButton.isHidden = false

        case .loadMore:
            onAction = loadMore
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = CommentPalette.tertiaryMetaUI
            config.contentInsets = .zero
            var attributed = AttributedString("继续下滑或轻点加载更多评论")
            attributed.font = captionFont
            config.attributedTitle = attributed
            actionButton.configuration = config
            actionButton.accessibilityIdentifier = "comments.loadMore"
            actionButton.accessibilityLabel = "继续下滑或轻点加载更多评论"
            actionButton.isHidden = false

        case .loadingFolded:
            loadingLabel.font = captionSemibold
            loadingLabel.text = "正在展开折叠评论"
            loadingLabel.isHidden = false
            activityIndicator.startAnimating()
            isAccessibilityElement = true
            accessibilityLabel = "正在展开折叠评论"

        case .expandFolded(let title):
            onAction = loadFoldedComments
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = CommentPalette.replyActionUI
            config.imagePlacement = .leading
            config.imagePadding = 5
            config.contentInsets = .zero
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: captionSemibold, scale: .small)
            config.image = UIImage(systemName: "chevron.down")
            var attributed = AttributedString(title)
            attributed.font = captionSemibold
            config.attributedTitle = attributed
            actionButton.configuration = config
            actionButton.accessibilityIdentifier = "comments.expandFolded"
            actionButton.accessibilityLabel = title
            actionButton.isHidden = false

        case .noMore:
            noMoreLabel.font = captionFont
            noMoreLabel.isHidden = false
        }

        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let height = contentView.bounds.height
        let contentX = horizontalPadding
        let contentWidth = max(width - horizontalPadding * 2, 0)
        let contentTop = Self.topPadding
        let contentHeight = max(height - contentTop, 0)

        switch displayState {
        case .loadingMore, .loadingFolded:
            let indicatorSize = activityIndicator.intrinsicContentSize
            let labelSize = loadingLabel.sizeThatFits(CGSize(width: contentWidth, height: contentHeight))
            let totalWidth = indicatorSize.width + Self.loadingSpacing + ceil(labelSize.width)
            let startX = max(contentX, floor((width - totalWidth) * 0.5))
            let centerY = contentTop + contentHeight * 0.5
            activityIndicator.frame = CGRect(
                x: startX,
                y: floor(centerY - indicatorSize.height * 0.5),
                width: indicatorSize.width,
                height: indicatorSize.height)
            loadingLabel.frame = CGRect(
                x: startX + indicatorSize.width + Self.loadingSpacing,
                y: floor(centerY - ceil(labelSize.height) * 0.5),
                width: min(ceil(labelSize.width), max(width - horizontalPadding - (startX + indicatorSize.width + Self.loadingSpacing), 0)),
                height: ceil(labelSize.height))

        case .failedMore:
            let pad = Self.failedMoreVerticalPadding
            let buttonH = max(contentHeight - pad * 2, Self.minButtonHeight)
            actionButton.frame = CGRect(
                x: contentX,
                y: contentTop + floor(max(contentHeight - buttonH, 0) * 0.5),
                width: contentWidth,
                height: buttonH)

        case .loadMore:
            let pad = Self.loadMoreVerticalPadding
            let buttonH = max(contentHeight - pad * 2, Self.minButtonHeight)
            actionButton.frame = CGRect(
                x: contentX,
                y: contentTop + floor(max(contentHeight - buttonH, 0) * 0.5),
                width: contentWidth,
                height: buttonH)

        case .expandFolded:
            let pad = Self.expandFoldedVerticalPadding
            let buttonH = max(contentHeight - pad * 2, Self.minButtonHeight)
            actionButton.frame = CGRect(
                x: contentX,
                y: contentTop + floor(max(contentHeight - buttonH, 0) * 0.5),
                width: contentWidth,
                height: buttonH)

        case .noMore:
            let labelH = ceil(noMoreLabel.font.lineHeight)
            noMoreLabel.frame = CGRect(
                x: contentX,
                y: contentTop + floor(max(contentHeight - labelH, 0) * 0.5),
                width: contentWidth,
                height: labelH)
        }
    }

    @objc private func handleActionTap() {
        onAction?()
    }
}

// MARK: - 5. Spacer Cell (.spacer)

@MainActor
final class VideoDetailCommentSpacerNativeTableViewCell: UITableViewCell {
    static let fixedHeight: CGFloat = 1

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        clipsToBounds = true
        contentView.backgroundColor = .clear
        contentView.clipsToBounds = true
        backgroundConfiguration = .clear()
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
