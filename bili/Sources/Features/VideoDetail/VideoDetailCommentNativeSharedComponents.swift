import SwiftUI
import UIKit

// MARK: - Shared Pure UIKit Comment Picture Tile Spec & Factory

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

struct CommentPictureLayout {
    let size: CGSize
    let frames: [CGRect]

    static func make(
        items: [CompactDynamicImageDisplayItem], bodyWidth: CGFloat, singleWidth: CGFloat
    ) -> Self {
        let count = min(items.count, 9)
        guard let first = items.first else { return Self(size: .zero, frames: []) }
        if count == 1 {
            let ratio = min(max(first.aspectRatio, 0.55), 1.85)
            let size = CGSize(width: singleWidth, height: ceil(min(max(singleWidth / ratio, 78), 176)))
            return Self(size: size, frames: [CGRect(origin: .zero, size: size)])
        }
        let width = min(bodyWidth, CompactDynamicImageMosaicMetrics.maxMultiImageWidth)
        let gap = DynamicImageGridMetrics.spacing
        let height: CGFloat
        var frames: [CGRect] = []
        frames.reserveCapacity(count)
        if count <= 4 {
            height = ceil(width * 9 / 16)
            let w = (width - gap) * 0.5
            let h = (height - gap) * 0.5
            frames.append(CGRect(x: 0, y: 0, width: w, height: count == 4 ? h : height))
            frames.append(CGRect(x: w + gap, y: 0, width: w, height: count == 2 ? height : h))
            if count == 4 { frames.append(CGRect(x: 0, y: h + gap, width: w, height: h)) }
            if count >= 3 { frames.append(CGRect(x: w + gap, y: h + gap, width: w, height: h)) }
        } else {
            let rows = (count + 2) / 3
            let side = floor((width - gap * 2) / 3)
            height = CGFloat(rows) * side + CGFloat(rows - 1) * gap
            for row in 0..<rows {
                let columns = min(3, count - row * 3)
                let w = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
                for column in 0..<columns {
                    frames.append(CGRect(x: CGFloat(column) * (w + gap), y: CGFloat(row) * (side + gap),
                                         width: w, height: side))
                }
            }
        }
        return Self(size: CGSize(width: width, height: height), frames: frames)
    }

    var cornerRadius: CGFloat {
        frames.count == 1 ? 8 : min(CompactDynamicImageMosaicMetrics.groupCornerRadius, min(size.width, size.height) * 0.5)
    }

    func tiles(items: [CompactDynamicImageDisplayItem], scale: CGFloat) -> [VideoDetailCommentNativePictureTileSpec] {
        zip(items, frames).map { item, frame in
            VideoDetailCommentNativePictureTileFactory.makeSpec(
                item: item, totalCount: items.count, frame: frame, cornerRadius: items.count == 1 ? 8 : 0,
                scale: max(scale, 2))
        }
    }
}

enum VideoDetailCommentNativePictureTileFactory {
    static func makeSpec(
        item: CompactDynamicImageDisplayItem,
        totalCount: Int,
        frame: CGRect,
        cornerRadius: CGFloat,
        scale: CGFloat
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
}

// MARK: - Shared Expanded Hit Control

@MainActor final class VideoDetailCommentNativeExpandedHitControl: UIControl {
    var hitTestOutsets = UIEdgeInsets(top: 11, left: 6, bottom: 11, right: 6)

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = bounds.inset(
            by: UIEdgeInsets(
                top: -hitTestOutsets.top, left: -hitTestOutsets.left,
                bottom: -hitTestOutsets.bottom, right: -hitTestOutsets.right))
        return expanded.contains(point)
    }
}

// MARK: - Shared Comment Mosaic Picture Tile Control

@MainActor final class VideoDetailCommentNativePictureTileControl: UIControl {
    static let defaultPlusBadgeFont = UIFont.systemFont(ofSize: 18, weight: .bold)

    let imageView = ZoomyThumbnailUIImageView()
    let placeholderIconView = UIImageView()
    let badgePill = UILabel()
    let overflowLabel = UILabel()
    let sourceAnchor = ZoomySourceAnchor()
    var currentItemID: String = ""
    private var imageLoader = BiliNativeRemoteImageLoader()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(VideoDetailTheme.secondarySurface)
        clipsToBounds = true
        layer.cornerCurve = .continuous

        let iconConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        placeholderIconView.image = UIImage(systemName: "photo", withConfiguration: iconConfig)
        placeholderIconView.tintColor = .tertiaryLabel
        placeholderIconView.contentMode = .scaleAspectFit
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

        overflowLabel.font = Self.defaultPlusBadgeFont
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

    func setImageLoaderForTesting(_ loader: BiliNativeRemoteImageLoader) {
        imageLoader.cancel()
        imageLoader = loader
    }

    func reset() {
        imageLoader.cancel()
        currentItemID = ""
        imageView.image = nil
        placeholderIconView.isHidden = false
        badgePill.isHidden = true
        overflowLabel.isHidden = true
        alpha = 1
        isHidden = true
    }

    func configure(
        spec: VideoDetailCommentNativePictureTileSpec,
        displayScale: CGFloat,
        plusBadgeFont: UIFont = VideoDetailCommentNativePictureTileControl.defaultPlusBadgeFont,
        previewGroup: ZoomyImagePreviewGroup
    ) {
        isHidden = false
        frame = spec.frame
        layer.cornerRadius = spec.cornerRadius
        imageView.layer.cornerRadius = spec.cornerRadius
        imageView.contentAlignment = spec.item.isLongImage ? .top : .center
        currentItemID = spec.item.id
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
            overflowLabel.font = plusBadgeFont
            overflowLabel.text = overflow
            overflowLabel.isHidden = false
        } else {
            overflowLabel.isHidden = true
        }

        let itemID = spec.item.id
        let request = BiliNativeRemoteImageRequest(
            cacheKey: spec.requestKey,
            primaryURL: spec.primaryURL,
            fallbackURL: spec.fallbackURL,
            scale: displayScale,
            targetPixelSize: spec.targetPixelSize,
            priority: .visible)
        imageLoader.load(
            request,
            hasDisplayedImage: imageView.image != nil,
            onClear: {
                imageView.image = nil
                placeholderIconView.isHidden = false
            },
            onImage: { [weak self, weak previewGroup] image in
                guard let self else { return }
                self.imageView.image = image
                self.placeholderIconView.isHidden = true
                previewGroup?.setImage(image, for: itemID, quality: .thumbnail)
            })
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        let iconSide = min(max(min(bounds.width, bounds.height) * 0.28, 16), 28)
        placeholderIconView.frame = CGRect(
            x: (bounds.width - iconSide) * 0.5, y: (bounds.height - iconSide) * 0.5, width: iconSide, height: iconSide)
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

// MARK: - Shared Comment Action Helpers (Zoomy & URL Dispatch)

@MainActor enum VideoDetailCommentNativeActionHelpers {
    static func handleURLTap(
        _ url: URL,
        timestampJumpContext: CommentTimestampJumpContext?,
        openAppURL: ((URL) -> Void)?,
        fallbackToSystemOpen: Bool = false
    ) {
        if let jump = BiliCommentTimestampExtractor.parseLinkURL(url), let ctx = timestampJumpContext {
            Haptics.light()
            ctx.onSeek(TimeInterval(jump.seconds), jump.label)
            return
        }
        let targetURL = BiliEmoteText.normalizedActionURL(url)
        if let openAppURL {
            openAppURL(targetURL)
        } else if fallbackToSystemOpen {
            UIApplication.shared.open(targetURL)
        }
    }

    static func presentZoomyPreview(
        sender: VideoDetailCommentNativePictureTileControl,
        pictureTiles: [VideoDetailCommentNativePictureTileSpec],
        previewItems: [ZoomyImagePreviewItem],
        totalImageCount: Int,
        mosaicCornerRadius: CGFloat,
        previewGroup: ZoomyImagePreviewGroup
    ) {
        guard sender.tag >= 0, sender.tag < pictureTiles.count else { return }
        let spec = pictureTiles[sender.tag]
        let initialImg = sender.imageView.image
        let canOpen = initialImg != nil || previewItems.contains(where: { $0.displayURL != nil })
        guard canOpen else { return }
        ZoomyNativeViewerPresenter.present(
            initialImage: initialImg,
            url: spec.fallbackURL ?? spec.primaryURL,
            items: previewItems,
            initialItemID: spec.item.id,
            viewerGroup: previewGroup,
            sourceAnchor: sender.sourceAnchor,
            sourceCornerRadius: totalImageCount == 1 ? spec.cornerRadius : mosaicCornerRadius,
            sourceContentMode: .scaleAspectFill,
            from: sender)
    }
}

// MARK: - Shared Comment Context Menu Builder

@MainActor enum VideoDetailCommentNativeContextMenuBuilder {
    static let freeCopyTitle = "自由选择与过滤"
    static let freeCopySymbol = "text.viewfinder"

    static func makeConfiguration(
        for comment: Comment,
        replyToComment: ((Comment) -> Void)?,
        moderationContext: CommentModerationContext?,
        coordinator: CommentActionCoordinator?,
        explicitLikeTarget: CommentLikeTarget? = nil,
        explicitOwnerMID: Int? = nil,
        replyChainProvider: ((Comment) -> [Comment])? = nil
    ) -> UIContextMenuConfiguration? {
        let rawCopy = comment.content?.message?.removingHTMLTags().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyText: String? = rawCopy.isEmpty ? nil : rawCopy
        let hasAny = copyText != nil || replyToComment != nil || moderationContext != nil || coordinator != nil
        guard hasAny else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            makeMenu(
                for: comment,
                copyText: copyText,
                replyToComment: replyToComment,
                moderationContext: moderationContext,
                coordinator: coordinator,
                explicitLikeTarget: explicitLikeTarget,
                explicitOwnerMID: explicitOwnerMID,
                replyChainProvider: replyChainProvider)
        }
    }

    static func makeMenu(
        for comment: Comment,
        copyText: String?,
        replyToComment: ((Comment) -> Void)?,
        moderationContext: CommentModerationContext?,
        coordinator: CommentActionCoordinator?,
        explicitLikeTarget: CommentLikeTarget? = nil,
        explicitOwnerMID: Int? = nil,
        replyChainProvider: ((Comment) -> [Comment])? = nil
    ) -> UIMenu {
        var section1: [UIAction] = []
        if let replyToComment {
            section1.append(
                UIAction(title: "回复", image: UIImage(systemName: "arrowshape.turn.up.left")) { _ in
                    replyToComment(comment)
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
                    UIAction(title: freeCopyTitle, image: UIImage(systemName: freeCopySymbol)) { _ in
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
                    let chain = replyChainProvider?(comment) ?? [comment]
                    coordinator.presentShareCard(
                        CommentShareCardPayload(
                            comments: chain.isEmpty ? [comment] : chain,
                            target: explicitLikeTarget ?? moderationContext?.target,
                            contentOwnerMID: explicitOwnerMID ?? moderationContext?.contentOwnerMID))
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
