import SwiftUI
import UIKit

nonisolated struct HomeFeedPressVisualStyle: Equatable {
    let pressedAlpha: CGFloat
    let pressedScale: CGFloat
    let duration: TimeInterval

    static let videoCard = HomeFeedPressVisualStyle(pressedAlpha: 0.94, pressedScale: 0.985, duration: 0.12)
    static let markerCard = HomeFeedPressVisualStyle(pressedAlpha: 0.88, pressedScale: 0.98, duration: 0.14)
}

@MainActor protocol HomeFeedPressHighlightableCell: UICollectionViewCell {
    var contextMenuPreviewView: UIView { get }
    var previewCornerRadius: CGFloat { get }
    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool)
}

extension UICollectionViewCell {
    @MainActor func applyHomeFeedPressedVisual(
        _ isPressed: Bool,
        to container: UIView,
        reduceMotion: Bool,
        style: HomeFeedPressVisualStyle = .videoCard
    ) {
        let apply = {
            container.alpha = isPressed ? style.pressedAlpha : 1.0
            container.transform =
                (!reduceMotion && isPressed)
                ? CGAffineTransform(scaleX: style.pressedScale, y: style.pressedScale) : .identity
        }
        if reduceMotion {
            apply()
        } else {
            UIView.animate(
                withDuration: style.duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                animations: apply)
        }
    }

    @MainActor func configureHomeFeedInteractiveCardAccessibility() {
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @MainActor func registerForHomeFeedCardSurfaceTraitChanges(_ onChange: @escaping @MainActor (Self) -> Void) {
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (cell: Self, _) in
            onChange(cell)
        }
    }
}

@MainActor class HomeFeedNativeVideoCardCellBase: UICollectionViewCell, HomeFeedPressHighlightableCell {
    let cardContainer = UIView()
    let coverView = HomeFeedNativeCoverView()
    let titleLabel = UILabel()
    let upBadgeView = UIImageView()
    let authorLabel = UILabel()

    var contextMenuPreviewView: UIView { cardContainer }
    var previewCornerRadius: CGFloat { 16 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.addSubview(cardContainer)
        cardContainer.addSubview(coverView)

        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = CommentPalette.bodyTextUI
        cardContainer.addSubview(titleLabel)

        upBadgeView.image = HomeFeedUPBadgeAsset.image
        upBadgeView.tintColor = CommentPalette.secondaryMetaUI
        upBadgeView.contentMode = .scaleAspectFit
        cardContainer.addSubview(upBadgeView)

        authorLabel.textColor = CommentPalette.authorNameUI
        authorLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(authorLabel)

        configureHomeFeedInteractiveCardAccessibility()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        coverView.resetForReuse()
        cardContainer.transform = .identity
        cardContainer.alpha = 1
        accessibilityCustomActions = nil
    }

    func setPressedVisual(_ isPressed: Bool, reduceMotion: Bool) {
        applyHomeFeedPressedVisual(isPressed, to: cardContainer, reduceMotion: reduceMotion, style: .videoCard)
    }

    func applyVideoCardAccessibility(summary: String, actions: [UIAccessibilityCustomAction]) {
        accessibilityLabel = summary
        accessibilityCustomActions = actions.isEmpty ? nil : actions
    }
}

// MARK: - Shared Pure UIKit Cover View

@MainActor final class HomeFeedNativeCoverView: UIView {
    private let imageView = UIImageView()
    private let placeholderIconView = UIImageView()
    private let scrimLayer = CAGradientLayer()
    private let viewCountPill = UIView()
    private let viewCountIconView = UIImageView()
    private let viewCountLabel = UILabel()
    private let durationPill = UIView()
    private let durationLabel = UILabel()

    private var imageLoader = BiliNativeRemoteImageLoader()
    private var metadataInset: CGFloat = 8
    private var showsViewCount = false
    private var showsDuration = false
    private var displayScale: CGFloat = 3
    private var viewCountPillSize: CGSize = .zero
    private var durationPillSize: CGSize = .zero
    private var forcesHighContrast = false
    private var cornerRadiusValue: CGFloat = 15
    private var masksTopCornersOnly = false

    private static let placeholderIconConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    private static let playRectSymbolImage: UIImage? = {
        let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        return UIImage(systemName: "play.rectangle", withConfiguration: config)
    }()
    private static let videoPlaceholderImage: UIImage? = {
        UIImage(systemName: "play.rectangle.fill", withConfiguration: placeholderIconConfig)
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        clipsToBounds = true
        layer.cornerCurve = .continuous

        placeholderIconView.image = Self.videoPlaceholderImage
        placeholderIconView.tintColor = .tertiaryLabel
        placeholderIconView.contentMode = .center
        addSubview(placeholderIconView)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)

        scrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrimLayer.isHidden = true
        layer.addSublayer(scrimLayer)

        viewCountPill.clipsToBounds = true
        viewCountPill.isHidden = true
        addSubview(viewCountPill)

        viewCountIconView.image = Self.playRectSymbolImage
        viewCountIconView.tintColor = .white
        viewCountIconView.contentMode = .scaleAspectFit
        viewCountPill.addSubview(viewCountIconView)

        viewCountLabel.textColor = .white
        viewCountLabel.numberOfLines = 1
        viewCountLabel.lineBreakMode = .byTruncatingTail
        viewCountPill.addSubview(viewCountLabel)

        durationPill.clipsToBounds = true
        durationPill.isHidden = true
        addSubview(durationPill)

        durationLabel.textColor = .white
        durationLabel.numberOfLines = 1
        durationLabel.lineBreakMode = .byTruncatingTail
        durationLabel.adjustsFontSizeToFitWidth = true
        durationLabel.minimumScaleFactor = 0.85
        durationPill.addSubview(durationLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: HomeFeedNativeCoverView, _) in
            view.refreshBorderColor()
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var displayedImageForTesting: UIImage? { imageView.image }

    func setImageLoaderForTesting(_ loader: BiliNativeRemoteImageLoader) {
        imageLoader.cancel()
        imageLoader = loader
    }

    func resetForReuse() {
        imageLoader.cancel()
        imageView.image = nil
        placeholderIconView.isHidden = false
        updateOverlayVisibility()
    }

    func applyCornerStyle(radius: CGFloat, topCornersOnly: Bool, displayScale: CGFloat) {
        self.cornerRadiusValue = radius
        self.masksTopCornersOnly = topCornersOnly
        self.displayScale = max(displayScale, 1)
        layer.cornerRadius = radius
        layer.maskedCorners =
            topCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        layer.borderWidth = max(0.5, 1 / max(displayScale, 1))
        refreshBorderColor()
    }

    func configure(
        request: HomeFeedNativeCoverRequest,
        viewText: String,
        durationText: String,
        allowsViewCount: Bool,
        allowsDuration: Bool,
        metadataInset: CGFloat,
        style: HomeFeedNativeStyleSnapshot
    ) {
        self.metadataInset = metadataInset
        self.forcesHighContrast = style.forcesHighContrastCoverBadges

        let showView = allowsViewCount && style.showsVideoCoverStats && !viewText.isEmpty && !viewText.hasPrefix("-")
        let showDuration =
            allowsDuration && style.showsVideoCoverDurationBadges && !durationText.isEmpty && durationText != "--:--"
        self.showsViewCount = showView
        self.showsDuration = showDuration

        let backingAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(
            forcesHighContrast: forcesHighContrast)
        let strokeAlpha = VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(
            forcesHighContrast: forcesHighContrast)
        let pillBorderWidth: CGFloat = forcesHighContrast ? 0.75 : 0.5

        if showView || showDuration {
            let scrimOpacity = VideoCoverLegibilityPolicy.resolvedBottomScrimOpacity(
                baseOpacity: showView ? 0.64 : 0.58, forcesHighContrast: forcesHighContrast)
            scrimLayer.colors = [
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(scrimOpacity * 0.45).cgColor,
                UIColor.black.withAlphaComponent(scrimOpacity).cgColor,
            ]
            scrimLayer.locations = [0.0, 0.55, 1.0]
        }

        if showView {
            viewCountPill.backgroundColor = UIColor.black.withAlphaComponent(backingAlpha)
            viewCountPill.layer.borderColor = UIColor.white.withAlphaComponent(strokeAlpha).cgColor
            viewCountPill.layer.borderWidth = pillBorderWidth
            if viewCountLabel.font != style.statBadgeFont { viewCountLabel.font = style.statBadgeFont }
            if viewCountLabel.text != viewText { viewCountLabel.text = viewText }
            let textSize = viewCountLabel.sizeThatFits(CGSize(width: 120, height: 24))
            let iconW: CGFloat = 12
            let h = ceil(max(textSize.height, 12) + 5)
            let w = ceil(6 + iconW + 3 + textSize.width + 6)
            viewCountPillSize = CGSize(width: w, height: h)
        } else {
            viewCountPillSize = .zero
        }

        if showDuration {
            durationPill.backgroundColor = UIColor.black.withAlphaComponent(backingAlpha)
            durationPill.layer.borderColor = UIColor.white.withAlphaComponent(strokeAlpha).cgColor
            durationPill.layer.borderWidth = pillBorderWidth
            if durationLabel.font != style.durationBadgeFont { durationLabel.font = style.durationBadgeFont }
            if durationLabel.text != durationText { durationLabel.text = durationText }
            let maxW = VideoCoverLegibilityPolicy.resolvedDurationMaxWidth(
                baseMaxWidth: 96, isAccessibilitySize: style.isAccessibilitySize) ?? 140
            let textSize = durationLabel.sizeThatFits(CGSize(width: maxW - 12, height: 24))
            let h = ceil(max(textSize.height, 12) + 5)
            let w = min(ceil(textSize.width + 12), maxW)
            durationPillSize = CGSize(width: w, height: h)
        } else {
            durationPillSize = .zero
        }

        loadCoverImage(request: request)

        updateOverlayVisibility()
        setNeedsLayout()
    }

    private func updateOverlayVisibility() {
        let hasImage = imageView.image != nil
        scrimLayer.isHidden = !hasImage || (!showsViewCount && !showsDuration)
        viewCountPill.isHidden = !hasImage || !showsViewCount
        durationPill.isHidden = !hasImage || !showsDuration
    }

    private func loadCoverImage(request: HomeFeedNativeCoverRequest) {
        let loaderRequest = BiliNativeRemoteImageRequest(
            cacheKey: request.cacheKey,
            primaryURL: request.primaryURL,
            fallbackURL: request.fallbackURL,
            scale: request.displayScale,
            targetPixelSize: request.targetPixelSize,
            priority: .visible)
        imageLoader.load(
            loaderRequest,
            hasDisplayedImage: imageView.image != nil,
            onClear: {
                imageView.image = nil
                placeholderIconView.isHidden = false
                updateOverlayVisibility()
            },
            onImage: { [weak self] image in
                guard let self else { return }
                self.imageView.image = image
                self.placeholderIconView.isHidden = true
                self.updateOverlayVisibility()
            })
    }

    private func refreshBorderColor() {
        layer.borderColor = UIColor.separator.biliMultipliedAlpha(0.72, traits: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        imageView.frame = b
        placeholderIconView.frame = CGRect(x: (b.width - 28) * 0.5, y: (b.height - 28) * 0.5, width: 28, height: 28)

        if !scrimLayer.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let scrimHeight = b.height * 0.40
            scrimLayer.frame = CGRect(x: 0, y: b.height - scrimHeight, width: b.width, height: scrimHeight)
            CATransaction.commit()
        }

        let bottomPad = max(metadataInset - 2, 0)
        if showsDuration {
            let w = min(durationPillSize.width, max(b.width - metadataInset * 2, 1))
            let h = durationPillSize.height
            durationPill.frame = CGRect(
                x: b.width - metadataInset - w, y: b.height - bottomPad - h, width: w, height: h)
            durationPill.layer.cornerRadius = h * 0.5
            durationLabel.frame = CGRect(x: 6, y: 0, width: max(w - 12, 1), height: h)
        }
        if showsViewCount {
            let maxAvail =
                showsDuration
                ? max(durationPill.frame.minX - 5 - metadataInset, 1)
                : max(b.width - metadataInset * 2, 1)
            let w = min(viewCountPillSize.width, maxAvail)
            let h = viewCountPillSize.height
            viewCountPill.frame = CGRect(x: metadataInset, y: b.height - bottomPad - h, width: w, height: h)
            viewCountPill.layer.cornerRadius = h * 0.5
            viewCountIconView.frame = CGRect(x: 6, y: (h - 11) * 0.5, width: 12, height: 11)
            viewCountLabel.frame = CGRect(x: 21, y: 0, width: max(w - 27, 1), height: h)
        }
    }
}

// MARK: - Shared UP Badge Image Cache

@MainActor enum HomeFeedUPBadgeAsset {
    static let image: UIImage? = UIImage(named: "BilibiliUPBadge")?.withRenderingMode(.alwaysTemplate)
}

// MARK: - Double Column / Bordered Double Column Video Card Cell

