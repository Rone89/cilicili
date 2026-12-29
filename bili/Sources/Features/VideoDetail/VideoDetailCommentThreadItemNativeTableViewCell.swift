import Combine
import SwiftUI
import UIKit

// MARK: - Unified Pure UIKit Thread Comment / Reply Cell

@MainActor
final class VideoDetailCommentThreadItemNativeTableViewCell: UITableViewCell, UIContextMenuInteractionDelegate {
    private static let guideSeparatorColor = UIColor { traits in
        UIColor.separator.biliMultipliedAlpha(0.65, traits: traits)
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

    private let avatarControl = VideoDetailCommentNativeExpandedHitControl()
    private let avatarImageView = UIImageView()
    private let avatarPlaceholderView = UIImageView()

    private let authorLabel = UILabel()
    private let upBadgeImageView = UIImageView()
    private let timeLabel = UILabel()

    private let likeControl = VideoDetailCommentNativeExpandedHitControl()
    private let likeIconView = UIImageView()
    private let likeCountLabel = UILabel()

    private let bodyLabel = BiliInteractiveAttributedLabel()

    private let translationControl = UIControl()
    private let translationIconView = UIImageView()
    private let translationSpinner = UIActivityIndicatorView(style: .medium)
    private let translationTitleLabel = UILabel()

    private var mosaicContainerView: UIView?
    private var pictureTilePool: [VideoDetailCommentNativePictureTileControl] = []
    private let previewGroup = ZoomyImagePreviewGroup()
    private var previewActiveCancellable: AnyCancellable?

    private let dialogButton = UIButton(type: .system)
    private let collapseButton = UIButton(type: .system)
    private let focusParentButton = UIButton(type: .system)
    private let dividerView = UIView()

    private var currentLayout: VideoDetailCommentThreadMeasuredLayout?
    private var currentTypography: VideoDetailCommentNativeTypographyCache?
    private var currentEnvironment: VideoDetailCommentThreadCellEnvironment?
    private let avatarImageLoader = BiliNativeRemoteImageLoader()
    private var bodyEmoteTask: Task<Void, Never>?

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
    private var onEmotesLoaded: (() -> Void)?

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
        avatarImageLoader.cancel()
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
        bodyEmoteTask?.cancel()
        bodyEmoteTask = nil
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
        onTranslationStateChanged: @escaping () -> Void,
        onEmotesLoaded: (() -> Void)? = nil
    ) {
        currentLayout = layout
        currentTypography = typography
        currentEnvironment = cellEnvironment
        self.onShowDialog = onShowDialog
        self.onToggleCollapse = onToggleCollapse
        self.onFocusParent = onFocusParent
        self.onTranslationStateChanged = onTranslationStateChanged
        self.onEmotesLoaded = onEmotesLoaded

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
            avatarImageLoader.cancel()
            avatarImageView.image = nil
            avatarPlaceholderView.isHidden = false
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

            configurePictures(layout: layout, typography: typography, displayScale: max(displayScale, 2))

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

        let loaderRequest = BiliNativeRemoteImageRequest(
            cacheKey: key,
            primaryURL: primaryURL,
            fallbackURL: fallbackURL,
            scale: scale,
            targetPixelSize: targetPx,
            priority: .visible)
        avatarImageLoader.load(
            loaderRequest,
            hasDisplayedImage: avatarImageView.image != nil,
            onClear: {
                avatarImageView.image = nil
                avatarPlaceholderView.isHidden = false
            },
            onImage: { [weak self] img in
                guard let self else { return }
                self.avatarImageView.image = img
                self.avatarPlaceholderView.isHidden = true
            })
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

    private func configurePictures(
        layout: VideoDetailCommentThreadMeasuredLayout,
        typography: VideoDetailCommentNativeTypographyCache,
        displayScale: CGFloat
    ) {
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
            let tile = VideoDetailCommentNativePictureTileControl()
            tile.tag = pictureTilePool.count
            tile.addTarget(self, action: #selector(handlePictureTileTap(_:)), for: .touchUpInside)
            container.addSubview(tile)
            pictureTilePool.append(tile)
        }
        for (idx, tile) in pictureTilePool.enumerated() {
            if idx < layout.pictureTiles.count {
                tile.configure(
                    spec: layout.pictureTiles[idx], displayScale: displayScale,
                    plusBadgeFont: typography.plusBadgeFont, previewGroup: previewGroup)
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
        let uniqueURLs = Array(Set(urls))
        let baseCacheKey = input.cacheKey
        bodyEmoteTask = Task { @MainActor [weak self] in
            let anyLoaded = await withTaskGroup(of: Bool.self) { group in
                for url in uniqueURLs {
                    group.addTask {
                        await BiliEmoteImageStore.shared.image(for: url) != nil
                    }
                }
                var loadedAny = false
                for await loaded in group where loaded {
                    loadedAny = true
                }
                return loadedAny
            }
            guard let self, !Task.isCancelled, self.currentLayout?.input.comment.id == commentID else { return }
            self.bodyEmoteTask = nil
            guard anyLoaded else { return }
            let rendered = input.render(baseCacheKey: baseCacheKey)
            BiliLinkedText.cacheRenderResultIfComplete(rendered, for: baseCacheKey)
            self.bodyLabel.attributedText = rendered.attributedString
            self.bodyLabel.setNeedsDisplay()
            self.onEmotesLoaded?()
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

    @objc private func handlePictureTileTap(_ sender: VideoDetailCommentNativePictureTileControl) {
        guard let layout = currentLayout else { return }
        VideoDetailCommentNativeActionHelpers.presentZoomyPreview(
            sender: sender,
            pictureTiles: layout.pictureTiles,
            previewItems: layout.previewItems,
            totalImageCount: layout.totalImageCount,
            mosaicCornerRadius: layout.mosaicCornerRadius,
            previewGroup: previewGroup)
    }

    private func handleURLTap(_ url: URL) {
        guard let env = currentEnvironment else { return }
        VideoDetailCommentNativeActionHelpers.handleURLTap(
            url,
            timestampJumpContext: env.commentTimestampJumpContext,
            openAppURL: env.openAppURL,
            fallbackToSystemOpen: true)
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
        return VideoDetailCommentNativeContextMenuBuilder.makeConfiguration(
            for: layout.input.comment,
            replyToComment: env.replyToComment,
            moderationContext: env.commentModerationContext,
            coordinator: env.commentActionCoordinator,
            explicitLikeTarget: env.commentLikeTarget,
            explicitOwnerMID: env.ownerMID,
            replyChainProvider: env.replyChainProvider)
    }
}
