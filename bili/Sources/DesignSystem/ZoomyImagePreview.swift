import Combine
import SwiftUI
import UIKit

struct ZoomyImagePreviewItem: Identifiable, Equatable {
    let id: String
    let thumbnailURL, fallbackURL, viewerURL: URL?
    let mediaBadgeText: String?
    let liveVideoURL: URL?
    let aspectRatio: CGFloat?
    let originalPixelSize: CGSize?
    init(
        id: String, thumbnailURL: URL? = nil, fallbackURL: URL? = nil, viewerURL: URL? = nil,
        mediaBadgeText: String? = nil, liveVideoURL: URL? = nil, aspectRatio: CGFloat? = nil,
        originalPixelSize: CGSize? = nil
    ) {
        self.id = id
        self.thumbnailURL = thumbnailURL
        self.fallbackURL = fallbackURL
        self.viewerURL = viewerURL
        self.mediaBadgeText = mediaBadgeText
        self.liveVideoURL = liveVideoURL
        self.aspectRatio = aspectRatio
        self.originalPixelSize = originalPixelSize.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
    }
    private var preferredURL: URL? { viewerURL ?? fallbackURL ?? thumbnailURL }
    var displayURL: URL? {
        guard let preferredURL else { return nil }
        return URL(string: preferredURL.absoluteString.biliImageOriginalURL()) ?? preferredURL
    }
    func loadingURL(targetPixelSize: Int, requestsOriginal: Bool = false) -> URL? {
        guard let originalURL = displayURL else { return nil }
        guard !requestsOriginal, !needsOriginalMedia,
            originalPixelSize.map({ max($0.width, $0.height) > CGFloat(targetPixelSize) }) != false,
            let host = originalURL.host?.lowercased(), host == "hdslb.com" || host.hasSuffix(".hdslb.com")
        else { return originalURL }
        let limit = max(targetPixelSize, 1)
        return URL(string: originalURL.absoluteString + "@\(limit)w_\(limit)h_0e.webp") ?? originalURL
    }
    var resolvedAspectRatio: CGFloat? {
        if let aspectRatio, aspectRatio > 0 { return aspectRatio }
        guard let ratio = preferredURL?.absoluteString.biliImageURLAspectRatio, ratio > 0 else { return nil }
        return CGFloat(ratio)
    }
    var isAnimatedGIF: Bool {
        mediaBadgeText?.caseInsensitiveCompare("GIF") == .orderedSame
            || preferredURL?.absoluteString.lowercased().contains(".gif") == true
    }
    var isLiveImage: Bool { mediaBadgeText?.caseInsensitiveCompare("LIVE") == .orderedSame || liveVideoURL != nil }
    var needsOriginalMedia: Bool { isAnimatedGIF || isLiveImage }
}

enum ZoomyImageContentMode {
    case fit, fill
    fileprivate var uiViewContentMode: UIView.ContentMode { self == .fit ? .scaleAspectFit : .scaleAspectFill }
}

enum ZoomyImageContentAlignment { case center, top }

nonisolated enum ZoomyImagePreviewQuality: Int, Sendable { case thumbnail, viewer }

@MainActor final class ZoomyImagePreviewGroup: ObservableObject {
    @Published var activeItemID: String?
    var isPresented: Bool { activeItemID != nil }
    func isItemHidden(_ itemID: String) -> Bool { activeItemID == itemID }
    private struct AnchorEntry { weak var anchor: ZoomySourceAnchor? }
    private final class ImageEntry {
        weak var weakImage: UIImage?
        let retainedImage: UIImage?
        let quality: ZoomyImagePreviewQuality
        init(image: UIImage, quality: ZoomyImagePreviewQuality) {
            weakImage = image
            retainedImage = quality == .viewer ? image : nil
            self.quality = quality
        }
        var image: UIImage? { retainedImage ?? weakImage }
    }
    private var anchors: [String: AnchorEntry] = [:]
    private var images: [String: ImageEntry] = [:]
    init() {}
    func register(anchor: ZoomySourceAnchor, itemID: String) { anchors[itemID] = AnchorEntry(anchor: anchor) }
    func unregister(anchor: ZoomySourceAnchor, itemID: String) {
        if anchors[itemID]?.anchor === anchor { anchors[itemID] = nil }
    }
    func sourceAnchor(for itemID: String) -> ZoomySourceAnchor? {
        guard let anchor = anchors[itemID]?.anchor else {
            anchors[itemID] = nil
            return nil
        }
        return anchor
    }
    func setImage(_ image: UIImage, for itemID: String, quality: ZoomyImagePreviewQuality = .thumbnail) {
        if let current = images[itemID], let currentImage = current.image {
            if current.quality.rawValue > quality.rawValue { return }
            if current.quality == quality,
                ZoomyViewerImageQuality.shouldKeepCurrent(
                    currentPixelSize: currentImage.zoomyPixelSize, candidatePixelSize: image.zoomyPixelSize)
            {
                return
            }
        }
        images[itemID] = ImageEntry(image: image, quality: quality)
    }
    func image(for itemID: String) -> UIImage? {
        guard let image = images[itemID]?.image else {
            images[itemID] = nil
            return nil
        }
        return image
    }
    func releaseViewerImages(except retainedItemID: String? = nil) {
        releaseViewerImages(except: Set(retainedItemID.map { [$0] } ?? []))
    }
    func releaseViewerImages(except retainedItemIDs: Set<String>) {
        images = images.filter { itemID, entry in entry.quality != .viewer || retainedItemIDs.contains(itemID) }
    }
}

struct ZoomySourceFrameReader: UIViewRepresentable {
    let onFrameChange: (UIView, CGRect) -> Void
    func makeUIView(context _: Context) -> FrameView {
        let view = FrameView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onFrameChange = onFrameChange
        return view
    }
    func updateUIView(_ view: FrameView, context _: Context) {
        view.onFrameChange = onFrameChange
        view.reportFrame()
    }
    final class FrameView: UIView {
        var onFrameChange: ((UIView, CGRect) -> Void)?
        private var lastReportedFrame = CGRect.null
        override func layoutSubviews() {
            super.layoutSubviews()
            reportFrame()
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportFrame()
        }
        func reportFrame() {
            guard let window, bounds.width > 1, bounds.height > 1 else { return }
            let frame = convert(bounds, to: window).integral
            guard frame != lastReportedFrame else { return }
            lastReportedFrame = frame
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastReportedFrame == frame else { return }
                self.onFrameChange?(self, frame)
            }
        }
    }
}

nonisolated enum ZoomySourceVisibilityPolicy {
    static let minimumVisibleAreaRatio: CGFloat = 0.7
    static func isUsableSource(rect: CGRect, visibleRect: CGRect) -> Bool {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 1, rect.height > 1, !visibleRect.isNull,
            visibleRect.width > 0, visibleRect.height > 0
        else { return false }
        return (visibleRect.width * visibleRect.height) >= (rect.width * rect.height * minimumVisibleAreaRatio)
    }
}

@MainActor final class ZoomySourceAnchor: ObservableObject {
    weak var view: UIView?
    private var windowFrame: CGRect = .zero
    func update(view: UIView, windowFrame: CGRect) {
        self.view = view
        self.windowFrame = windowFrame
    }
    func frame(in container: UIView) -> CGRect? {
        if let view, let viewWindow = view.window, let containerWindow = container.window,
            viewWindow === containerWindow, !view.isHidden, view.bounds.width > 1, view.bounds.height > 1
        {
            let converted = view.convert(view.bounds, to: container).integral
            return isUsableSourceFrame(converted, for: view, in: container, window: containerWindow) ? converted : nil
        }
        guard windowFrame.width > 1, windowFrame.height > 1 else { return nil }
        let converted =
            container.window.map { container.convert(windowFrame, from: $0).integral } ?? windowFrame.integral
        let visible = converted.intersection(container.bounds.inset(by: container.safeAreaInsets))
        return ZoomySourceVisibilityPolicy.isUsableSource(rect: converted, visibleRect: visible) ? converted : nil
    }
    private func isUsableSourceFrame(_ rect: CGRect, for view: UIView, in container: UIView, window: UIWindow) -> Bool {
        var visible = rect.intersection(container.bounds.inset(by: container.safeAreaInsets))
        var ancestor = view.superview
        while let parent = ancestor, parent !== window {
            if parent.isHidden { return false }
            if parent.clipsToBounds { visible = visible.intersection(parent.convert(parent.bounds, to: container)) }
            ancestor = parent.superview
        }
        return ZoomySourceVisibilityPolicy.isUsableSource(rect: rect, visibleRect: visible)
    }
}

struct ZoomyThumbnailImageView: UIViewRepresentable {
    let image: UIImage?
    let cornerRadius: CGFloat
    let contentMode: UIView.ContentMode
    let contentAlignment: ZoomyImageContentAlignment
    func makeUIView(context _: Context) -> ZoomyThumbnailUIImageView {
        let imageView = ZoomyThumbnailUIImageView()
        imageView.backgroundColor = .clear
        imageView.clipsToBounds = true
        imageView.isOpaque = false
        imageView.isUserInteractionEnabled = false
        imageView.displayContentMode = contentMode
        imageView.contentAlignment = contentAlignment
        for axis: NSLayoutConstraint.Axis in [.horizontal, .vertical] {
            imageView.setContentHuggingPriority(.defaultLow, for: axis)
            imageView.setContentCompressionResistancePriority(.defaultLow, for: axis)
        }
        imageView.layer.cornerCurve = .continuous
        imageView.layer.cornerRadius = cornerRadius
        return imageView
    }
    func updateUIView(_ imageView: ZoomyThumbnailUIImageView, context _: Context) {
        imageView.image = image
        imageView.displayContentMode = contentMode
        imageView.contentAlignment = contentAlignment
        imageView.layer.cornerRadius = cornerRadius
    }
}

final class ZoomyThumbnailUIImageView: UIView {
    var image: UIImage? { didSet { if image !== oldValue { setNeedsDisplay() } } }
    var displayContentMode: UIView.ContentMode = .scaleAspectFill {
        didSet { if displayContentMode != oldValue { setNeedsDisplay() } }
    }
    var contentAlignment: ZoomyImageContentAlignment = .center { didSet { setNeedsDisplay() } }
    override var intrinsicContentSize: CGSize { .zero }
    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let image, image.size.width > 0, image.size.height > 0, bounds.width > 0, bounds.height > 0 else {
            return
        }
        UIGraphicsGetCurrentContext()?.interpolationQuality = .high
        let widthScale = bounds.width / image.size.width
        let heightScale = bounds.height / image.size.height
        let scale: CGFloat
        switch displayContentMode {
        case .scaleAspectFit: scale = min(widthScale, heightScale)
        case .scaleAspectFill: scale = max(widthScale, heightScale)
        default:
            image.draw(in: bounds)
            return
        }
        let scaledSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let originY = contentAlignment == .center ? bounds.midY - scaledSize.height / 2 : bounds.minY
        image.draw(in: CGRect(origin: CGPoint(x: bounds.midX - scaledSize.width / 2, y: originY), size: scaledSize))
    }
}

nonisolated enum ZoomyPreviewAccessibilityPolicy {
    static func accessibilityLabel(
        currentIndex: Int?,
        totalCount: Int,
        isAnimatedGIF: Bool,
        isLiveImage: Bool,
        isFailed: Bool
    ) -> String {
        if isFailed { return "图片加载失败" }
        let kindTitle: String =
            if isAnimatedGIF {
                "GIF 动图"
            } else if isLiveImage {
                "实况图片"
            } else {
                "图片"
            }
        if totalCount > 1, let currentIndex, currentIndex >= 0, currentIndex < totalCount {
            return "\(kindTitle)，第 \(currentIndex + 1) 张（共 \(totalCount) 张）"
        }
        return kindTitle
    }

    static func accessibilityHint(canOpenViewer: Bool) -> String {
        canOpenViewer ? "轻点全屏查看" : ""
    }
}

struct ZoomyRemoteImage<Placeholder: View>: View {
    let url, fallbackURL, viewerURL: URL?
    let viewerItems: [ZoomyImagePreviewItem]
    let viewerItemID: String?
    let viewerGroup: ZoomyImagePreviewGroup?
    let targetPixelSize: Int?
    let viewerTargetPixelSize: Int
    let cornerRadius: CGFloat
    let contentMode: ZoomyImageContentMode
    let contentAlignment: ZoomyImageContentAlignment
    let onImageLoaded: ((UIImage) -> Void)?
    let onViewerPresentationChange: ((Bool) -> Void)?
    @ViewBuilder let placeholder: (RemoteImageLoadingPhase) -> Placeholder
    @StateObject private var loader = CachedRemoteImageLoader()
    @StateObject private var sourceAnchor = ZoomySourceAnchor()
    @State private var isViewerPresented = false
    @State private var isSourceContentHidden = false
    @State private var reportedImageIdentifier: ObjectIdentifier?
    @State private var viewerLoadTask: Task<Void, Never>?
    init(
        url: URL?, fallbackURL: URL? = nil, viewerURL: URL? = nil, viewerItems: [ZoomyImagePreviewItem] = [],
        viewerItemID: String? = nil, viewerGroup: ZoomyImagePreviewGroup? = nil, targetPixelSize: Int? = nil,
        viewerTargetPixelSize: Int = ZoomyViewerImageSizing.defaultPreviewPixelSize, cornerRadius: CGFloat,
        contentMode: ZoomyImageContentMode = .fill, contentAlignment: ZoomyImageContentAlignment = .center,
        onImageLoaded: ((UIImage) -> Void)? = nil, onViewerPresentationChange: ((Bool) -> Void)? = nil,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.init(
            url: url, fallbackURL: fallbackURL, viewerURL: viewerURL, viewerItems: viewerItems,
            viewerItemID: viewerItemID, viewerGroup: viewerGroup, targetPixelSize: targetPixelSize,
            viewerTargetPixelSize: viewerTargetPixelSize, cornerRadius: cornerRadius, contentMode: contentMode,
            contentAlignment: contentAlignment, onImageLoaded: onImageLoaded,
            onViewerPresentationChange: onViewerPresentationChange, phasePlaceholder: { _ in placeholder() })
    }
    init(
        url: URL?, fallbackURL: URL? = nil, viewerURL: URL? = nil, viewerItems: [ZoomyImagePreviewItem] = [],
        viewerItemID: String? = nil, viewerGroup: ZoomyImagePreviewGroup? = nil, targetPixelSize: Int? = nil,
        viewerTargetPixelSize: Int = ZoomyViewerImageSizing.defaultPreviewPixelSize, cornerRadius: CGFloat,
        contentMode: ZoomyImageContentMode = .fill, contentAlignment: ZoomyImageContentAlignment = .center,
        onImageLoaded: ((UIImage) -> Void)? = nil, onViewerPresentationChange: ((Bool) -> Void)? = nil,
        @ViewBuilder phasePlaceholder: @escaping (RemoteImageLoadingPhase) -> Placeholder
    ) {
        self.url = url
        self.fallbackURL = fallbackURL
        self.viewerURL = viewerURL
        self.viewerItems = viewerItems
        self.viewerItemID = viewerItemID
        self.viewerGroup = viewerGroup
        self.targetPixelSize = targetPixelSize
        self.viewerTargetPixelSize = viewerTargetPixelSize
        self.cornerRadius = cornerRadius
        self.contentMode = contentMode
        self.contentAlignment = contentAlignment
        self.onImageLoaded = onImageLoaded
        self.onViewerPresentationChange = onViewerPresentationChange
        self.placeholder = phasePlaceholder
    }
    var body: some View {
        let cacheIdentity =
            [url, fallbackURL].compactMap { $0?.absoluteString }.joined(separator: "|") + "|\(targetPixelSize ?? 0)"
        let shouldHide = viewerGroup?.isItemHidden(resolvedViewerItemID) ?? isSourceContentHidden
        let items = resolvedViewerItems
        let currentIndex = items.firstIndex(where: { $0.id == resolvedViewerItemID })
        let currentItem = currentIndex.map { items[$0] } ?? items.first
        let isFailedLoad: Bool = {
            if case .failed = loader.phase, loader.image == nil { return true }
            return false
        }()
        let canOpenViewer = loader.image != nil || items.contains(where: { $0.displayURL != nil })
        Button(action: presentViewer) {
            ZStack {
                ZoomyThumbnailImageView(
                    image: loader.image, cornerRadius: cornerRadius, contentMode: contentMode.uiViewContentMode,
                    contentAlignment: contentAlignment
                ).frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                if loader.image == nil {
                    placeholder(loader.phase).frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).opacity(shouldHide ? 0 : 1).animation(
                nil, value: shouldHide
            ).contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)).background(
                ZoomySourceFrameReader { view, frame in sourceAnchor.update(view: view, windowFrame: frame) })
        }.buttonStyle(.plain).task(id: cacheIdentity) {
            registerWithViewerGroup()
            await loader.load(
                url: url, fallbackURL: fallbackURL, scale: 1, targetPixelSize: targetPixelSize,
                displayCachePolicy: .transient)
            reportLoadedImageIfNeeded()
        }.onAppear { registerWithViewerGroup() }.onChange(of: loader.image) { _, _ in reportLoadedImageIfNeeded() }
            .onDisappear {
                loader.cancel()
                viewerLoadTask?.cancel()
                viewerLoadTask = nil
                viewerGroup?.unregister(anchor: sourceAnchor, itemID: resolvedViewerItemID)
                isSourceContentHidden = false
                if isViewerPresented { viewerGroup?.activeItemID = nil }
                onViewerPresentationChange?(false)
                if loader.image == nil { loader.reset() }
            }.background(
                ZoomyImageViewerPresenter(
                    isPresented: $isViewerPresented, initialImage: loader.image, url: viewerURL ?? url,
                    items: resolvedViewerItems, initialItemID: resolvedViewerItemID, viewerGroup: viewerGroup,
                    targetPixelSize: viewerTargetPixelSize, sourceAnchor: sourceAnchor,
                    sourceCornerRadius: cornerRadius, sourceContentMode: contentMode.uiViewContentMode,
                    onDismissed: {
                        isSourceContentHidden = false
                        if viewerGroup?.activeItemID != nil { viewerGroup?.activeItemID = nil }
                        onViewerPresentationChange?(false)
                    }
                ).frame(width: 0, height: 0)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(
                ZoomyPreviewAccessibilityPolicy.accessibilityLabel(
                    currentIndex: currentIndex,
                    totalCount: items.count,
                    isAnimatedGIF: currentItem?.isAnimatedGIF == true,
                    isLiveImage: currentItem?.isLiveImage == true,
                    isFailed: isFailedLoad)
            )
            .accessibilityHint(ZoomyPreviewAccessibilityPolicy.accessibilityHint(canOpenViewer: canOpenViewer))
            .accessibilityAddTraits(.isImage)
    }
    private var resolvedViewerItemID: String {
        viewerItemID ?? (viewerURL ?? fallbackURL ?? url)?.absoluteString ?? "single-image"
    }
    private var resolvedViewerItems: [ZoomyImagePreviewItem] {
        viewerItems.isEmpty
            ? [
                ZoomyImagePreviewItem(
                    id: resolvedViewerItemID, thumbnailURL: url, fallbackURL: fallbackURL,
                    viewerURL: viewerURL ?? fallbackURL ?? url)
            ] : viewerItems
    }
    private func presentViewer() {
        guard loader.image != nil || resolvedViewerItems.contains(where: { $0.displayURL != nil }) else { return }
        let viewerItem = resolvedViewerItems.first(where: { $0.id == resolvedViewerItemID }) ?? resolvedViewerItems[0]
        if let loadingURL = viewerItem.loadingURL(targetPixelSize: viewerTargetPixelSize),
            !viewerItem.needsOriginalMedia
        {
            let px = viewerTargetPixelSize
            viewerLoadTask?.cancel()
            viewerLoadTask = Task(priority: .userInitiated) {
                _ = await RemoteImageCache.shared.load(
                    url: loadingURL, scale: 1, targetPixelSize: px, priority: .visible, decodePolicy: .highQualityViewer
                )
            }
        }
        onViewerPresentationChange?(true)
        viewerGroup?.activeItemID = resolvedViewerItemID
        isSourceContentHidden = true
        isViewerPresented = true
    }
    private func registerWithViewerGroup() {
        guard let viewerGroup else { return }
        viewerGroup.register(anchor: sourceAnchor, itemID: resolvedViewerItemID)
        if let image = loader.image { viewerGroup.setImage(image, for: resolvedViewerItemID) }
    }
    private func reportLoadedImageIfNeeded() {
        guard let image = loader.image else { return }
        let identifier = ObjectIdentifier(image)
        guard reportedImageIdentifier != identifier else { return }
        reportedImageIdentifier = identifier
        viewerGroup?.setImage(image, for: resolvedViewerItemID)
        onImageLoaded?(image)
    }
}

@MainActor enum ZoomyNativeViewerPresenter {
    private final class NativeViewerHostingController: UIHostingController<ZoomyFullScreenImageViewer> {
        var retainedTransitionDelegate: ZoomyImageViewerTransitioningDelegate?
        var didDismiss = false
    }

    static func present(
        initialImage: UIImage?,
        url: URL?,
        items: [ZoomyImagePreviewItem],
        initialItemID: String,
        viewerGroup: ZoomyImagePreviewGroup?,
        targetPixelSize: Int = ZoomyViewerImageSizing.defaultPreviewPixelSize,
        sourceAnchor: ZoomySourceAnchor,
        sourceCornerRadius: CGFloat,
        sourceContentMode: UIView.ContentMode = .scaleAspectFill,
        from sourceView: UIView,
        onDismissed: (() -> Void)? = nil
    ) {
        guard let window = sourceView.window, var presenter = window.rootViewController else { return }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        if let winFrame = sourceView.window.map({ sourceView.convert(sourceView.bounds, to: $0).integral }) {
            sourceAnchor.update(view: sourceView, windowFrame: winFrame)
        }
        let resolvedItems =
            items.isEmpty
            ? [ZoomyImagePreviewItem(id: initialItemID, thumbnailURL: url, fallbackURL: url, viewerURL: url)]
            : items
        let resolvedInitialID =
            resolvedItems.contains(where: { $0.id == initialItemID })
            ? initialItemID : (resolvedItems.first?.id ?? initialItemID)
        let delegate = ZoomyImageViewerTransitioningDelegate(
            sourceAnchor: sourceAnchor, sourceAnchorProvider: { viewerGroup?.sourceAnchor(for: $0) },
            currentItemID: resolvedInitialID, sourceCornerRadius: sourceCornerRadius,
            sourceContentMode: sourceContentMode, image: initialImage,
            imageAspectRatio: resolvedItems.first(where: { $0.id == resolvedInitialID })?.resolvedAspectRatio)

        weak var weakHosting: NativeViewerHostingController?
        let binding = Binding<Bool>(
            get: { weakHosting?.didDismiss != true },
            set: { newValue in
                guard !newValue, let hosting = weakHosting, !hosting.didDismiss else { return }
                hosting.didDismiss = true
                hosting.dismiss(animated: !UIAccessibility.isReduceMotionEnabled) {
                    viewerGroup?.activeItemID = nil
                    viewerGroup?.releaseViewerImages()
                    hosting.retainedTransitionDelegate = nil
                    onDismissed?()
                }
            })
        viewerGroup?.activeItemID = resolvedInitialID
        let viewer = ZoomyFullScreenImageViewer(
            initialImage: initialImage, url: url, items: resolvedItems, initialItemID: resolvedInitialID,
            viewerGroup: viewerGroup, targetPixelSize: targetPixelSize, isPresented: binding,
            onSelectedItemChanged: { [weak delegate, weak viewerGroup] item, image in
                viewerGroup?.activeItemID = item.id
                delegate?.currentItemID = item.id
                delegate?.currentImage = image
                delegate?.currentImageAspectRatio = item.resolvedAspectRatio
            },
            onDismissDragChanged: { [weak delegate] offset, scale, bgOpacity in
                delegate?.dismissDragOffset = offset
                delegate?.dismissDragScale = scale
                delegate?.dismissBackgroundOpacity = CGFloat(bgOpacity)
            },
            onImageUpdated: { [weak delegate] image in delegate?.currentImage = image })
        let hosting = NativeViewerHostingController(rootView: viewer)
        weakHosting = hosting
        hosting.retainedTransitionDelegate = delegate
        hosting.safeAreaRegions = []
        hosting.view.backgroundColor = .clear
        hosting.modalPresentationStyle = .custom
        hosting.transitioningDelegate = delegate
        hosting.isModalInPresentation = false
        presenter.present(hosting, animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

private struct ZoomyImageViewerPresenter: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let initialImage: UIImage?
    let url: URL?
    let items: [ZoomyImagePreviewItem]
    let initialItemID: String
    let viewerGroup: ZoomyImagePreviewGroup?
    let targetPixelSize: Int
    let sourceAnchor: ZoomySourceAnchor
    let sourceCornerRadius: CGFloat
    let sourceContentMode: UIView.ContentMode
    let onDismissed: () -> Void
    func makeUIViewController(context: Context) -> PresenterViewController {
        let controller = PresenterViewController()
        controller.view.backgroundColor = .clear
        return controller
    }
    func updateUIViewController(_ controller: PresenterViewController, context: Context) {
        context.coordinator.update(
            isPresented: isPresented, initialImage: initialImage, url: url, items: items, initialItemID: initialItemID,
            viewerGroup: viewerGroup, targetPixelSize: targetPixelSize, sourceAnchor: sourceAnchor,
            sourceCornerRadius: sourceCornerRadius, sourceContentMode: sourceContentMode, onDismissed: onDismissed,
            from: controller, binding: $isPresented)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class PresenterViewController: UIViewController {}
    final class Coordinator {
        private weak var presentedController: UIViewController?
        private var transitionDelegate: ZoomyImageViewerTransitioningDelegate?
        @MainActor func update(
            isPresented: Bool, initialImage: UIImage?, url: URL?, items: [ZoomyImagePreviewItem], initialItemID: String,
            viewerGroup: ZoomyImagePreviewGroup?, targetPixelSize: Int, sourceAnchor: ZoomySourceAnchor,
            sourceCornerRadius: CGFloat, sourceContentMode: UIView.ContentMode, onDismissed: @escaping () -> Void,
            from presenter: UIViewController, binding: Binding<Bool>
        ) {
            if isPresented {
                if presentedController != nil {
                    transitionDelegate?.sourceAnchor = sourceAnchor
                    transitionDelegate?.sourceCornerRadius = sourceCornerRadius
                    transitionDelegate?.sourceContentMode = sourceContentMode
                    return
                }
                let resolvedItems =
                    items.isEmpty
                    ? [ZoomyImagePreviewItem(id: initialItemID, thumbnailURL: url, fallbackURL: url, viewerURL: url)]
                    : items
                let resolvedInitialID =
                    resolvedItems.contains(where: { $0.id == initialItemID })
                    ? initialItemID : (resolvedItems.first?.id ?? initialItemID)
                let delegate = ZoomyImageViewerTransitioningDelegate(
                    sourceAnchor: sourceAnchor, sourceAnchorProvider: { viewerGroup?.sourceAnchor(for: $0) },
                    currentItemID: resolvedInitialID, sourceCornerRadius: sourceCornerRadius,
                    sourceContentMode: sourceContentMode, image: initialImage,
                    imageAspectRatio: resolvedItems.first(where: { $0.id == resolvedInitialID })?.resolvedAspectRatio)
                let viewer = ZoomyFullScreenImageViewer(
                    initialImage: initialImage, url: url, items: resolvedItems, initialItemID: resolvedInitialID,
                    viewerGroup: viewerGroup, targetPixelSize: targetPixelSize, isPresented: binding,
                    onSelectedItemChanged: { [weak delegate, weak viewerGroup] item, image in
                        viewerGroup?.activeItemID = item.id
                        delegate?.currentItemID = item.id
                        delegate?.currentImage = image
                        delegate?.currentImageAspectRatio = item.resolvedAspectRatio
                    },
                    onDismissDragChanged: { [weak delegate] offset, scale, bgOpacity in
                        delegate?.dismissDragOffset = offset
                        delegate?.dismissDragScale = scale
                        delegate?.dismissBackgroundOpacity = CGFloat(bgOpacity)
                    }, onImageUpdated: { [weak delegate] image in delegate?.currentImage = image })
                let hosting = UIHostingController(rootView: viewer)
                hosting.safeAreaRegions = []
                hosting.view.backgroundColor = .clear
                hosting.modalPresentationStyle = .custom
                hosting.transitioningDelegate = delegate
                hosting.isModalInPresentation = false
                presentedController = hosting
                transitionDelegate = delegate
                presenter.present(hosting, animated: !UIAccessibility.isReduceMotionEnabled)
            } else if let presentedController {
                self.presentedController = nil
                presentedController.dismiss(animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in
                    viewerGroup?.releaseViewerImages()
                    self?.transitionDelegate = nil
                    onDismissed()
                }
            }
        }
    }
}

private final class ZoomyImageViewerTransitioningDelegate: NSObject, UIViewControllerTransitioningDelegate {
    var sourceAnchor: ZoomySourceAnchor
    var sourceAnchorProvider: (String) -> ZoomySourceAnchor?
    var currentItemID: String
    var sourceCornerRadius: CGFloat
    var sourceContentMode: UIView.ContentMode
    var currentImage: UIImage?
    var currentImageAspectRatio: CGFloat?
    var dismissDragOffset: CGSize = .zero
    var dismissDragScale: CGFloat = 1
    var dismissBackgroundOpacity: CGFloat = 1
    init(
        sourceAnchor: ZoomySourceAnchor, sourceAnchorProvider: @escaping (String) -> ZoomySourceAnchor?,
        currentItemID: String, sourceCornerRadius: CGFloat, sourceContentMode: UIView.ContentMode, image: UIImage?,
        imageAspectRatio: CGFloat?
    ) {
        self.sourceAnchor = sourceAnchor
        self.sourceAnchorProvider = sourceAnchorProvider
        self.currentItemID = currentItemID
        self.sourceCornerRadius = sourceCornerRadius
        self.sourceContentMode = sourceContentMode
        self.currentImage = image
        self.currentImageAspectRatio = imageAspectRatio
    }
    func animationController(
        forPresented _: UIViewController, presenting _: UIViewController, source _: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        ZoomyImageViewerAnimator(
            mode: .presenting, sourceAnchor: sourceAnchorProvider(currentItemID) ?? sourceAnchor,
            sourceCornerRadius: sourceCornerRadius, image: currentImage, imageAspectRatio: currentImageAspectRatio)
    }
    func animationController(forDismissed _: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        ZoomyImageViewerAnimator(
            mode: .dismissing, sourceAnchor: sourceAnchorProvider(currentItemID) ?? sourceAnchor,
            sourceCornerRadius: sourceCornerRadius, image: currentImage, imageAspectRatio: currentImageAspectRatio,
            initialDismissTranslation: dismissDragOffset, initialDismissScale: dismissDragScale,
            initialDismissBackgroundOpacity: dismissBackgroundOpacity)
    }
    func presentationController(
        forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController
    ) -> UIPresentationController? {
        ZoomyOverlayPresentationController(presentedViewController: presented, presenting: presenting ?? source)
    }
}

private final class ZoomyOverlayPresentationController: UIPresentationController {
    override var shouldRemovePresentersView: Bool { false }
    override var frameOfPresentedViewInContainerView: CGRect { containerView?.bounds ?? .zero }
    override func containerViewDidLayoutSubviews() {
        super.containerViewDidLayoutSubviews()
        presentedView?.frame = frameOfPresentedViewInContainerView
    }
}

private final class ZoomyImageViewerAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    enum Mode { case presenting, dismissing }
    private let mode: Mode
    private let sourceAnchor: ZoomySourceAnchor
    private let sourceCornerRadius: CGFloat
    private let image: UIImage?
    private let imageAspectRatio: CGFloat?
    private let initialDismissTranslation: CGSize
    private let initialDismissScale, initialDismissBackgroundOpacity: CGFloat
    init(
        mode: Mode, sourceAnchor: ZoomySourceAnchor, sourceCornerRadius: CGFloat, image: UIImage?,
        imageAspectRatio: CGFloat?, initialDismissTranslation: CGSize = .zero, initialDismissScale: CGFloat = 1,
        initialDismissBackgroundOpacity: CGFloat = 1
    ) {
        self.mode = mode
        self.sourceAnchor = sourceAnchor
        self.sourceCornerRadius = sourceCornerRadius
        self.image = image
        self.imageAspectRatio = imageAspectRatio
        self.initialDismissTranslation = initialDismissTranslation
        self.initialDismissScale = initialDismissScale
        self.initialDismissBackgroundOpacity = initialDismissBackgroundOpacity
    }
    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        mode == .presenting ? 0.34 : 0.28
    }
    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        guard let image else {
            animateFadeTransition(using: transitionContext)
            return
        }
        switch mode {
        case .presenting:
            guard sourceAnchor.frame(in: container) != nil else {
                animateFadeTransition(using: transitionContext)
                return
            }
            animatePresenting(using: transitionContext, image: image)
        case .dismissing: animateDismissing(using: transitionContext, image: image)
        }
    }
    private func animatePresenting(using transitionContext: UIViewControllerContextTransitioning, image: UIImage) {
        guard let toView = transitionContext.view(forKey: .to),
            let toViewController = transitionContext.viewController(forKey: .to)
        else {
            transitionContext.completeTransition(false)
            return
        }
        let container = transitionContext.containerView
        toView.frame = transitionContext.finalFrame(for: toViewController)
        toView.alpha = 0
        container.addSubview(toView)
        toView.layoutIfNeeded()
        let backgroundView = makeBackgroundView(in: container, alpha: 0)
        let imageView = transitionImageView(image: image)
        imageView.frame =
            sourceAnchor.frame(in: container)
            ?? CGRect(x: container.bounds.midX - 1, y: container.bounds.midY - 1, width: 2, height: 2)
        imageView.layer.cornerRadius = sourceCornerRadius
        container.addSubview(backgroundView)
        container.addSubview(imageView)
        let endFrame = viewerFrame(for: image, in: container.bounds)
        let animator = UIViewPropertyAnimator(
            duration: transitionDuration(using: transitionContext), dampingRatio: 0.86
        ) {
            backgroundView.alpha = 1
            imageView.frame = endFrame
            imageView.layer.cornerRadius = 0
        }
        animator.addCompletion { position in
            let completed = position == .end && !transitionContext.transitionWasCancelled
            toView.alpha = completed ? 1 : 0
            backgroundView.removeFromSuperview()
            imageView.removeFromSuperview()
            transitionContext.completeTransition(completed)
        }
        animator.startAnimation()
    }
    private func animateDismissing(using transitionContext: UIViewControllerContextTransitioning, image: UIImage) {
        guard let fromView = transitionContext.view(forKey: .from) else {
            transitionContext.completeTransition(false)
            return
        }
        let container = transitionContext.containerView
        let backgroundView = makeBackgroundView(in: container, alpha: min(max(initialDismissBackgroundOpacity, 0), 1))
        let imageView = transitionImageView(image: image)
        let startFrame = scaledFrame(viewerFrame(for: image, in: container.bounds), scale: initialDismissScale)
            .offsetBy(dx: initialDismissTranslation.width, dy: initialDismissTranslation.height)
        imageView.frame = startFrame
        container.addSubview(backgroundView)
        container.addSubview(imageView)
        fromView.alpha = 0
        let resolvedEndFrame = sourceAnchor.frame(in: container)
        let endFrame = resolvedEndFrame ?? startFrame.insetBy(dx: startFrame.width * 0.07, dy: startFrame.height * 0.07)
        let animator = UIViewPropertyAnimator(
            duration: transitionDuration(using: transitionContext), dampingRatio: 0.90
        ) {
            backgroundView.alpha = 0
            imageView.frame = endFrame
            if resolvedEndFrame != nil {
                imageView.layer.cornerRadius = self.sourceCornerRadius
            } else {
                imageView.alpha = 0
            }
        }
        animator.addCompletion { position in
            let completed = position == .end && !transitionContext.transitionWasCancelled
            if completed { fromView.removeFromSuperview() } else { fromView.alpha = 1 }
            backgroundView.removeFromSuperview()
            imageView.removeFromSuperview()
            transitionContext.completeTransition(completed)
        }
        animator.startAnimation()
    }
    private func animateFadeTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        let isPresenting = mode == .presenting
        guard let targetView = transitionContext.view(forKey: isPresenting ? .to : .from) else {
            transitionContext.completeTransition(false)
            return
        }
        if isPresenting {
            targetView.frame = container.bounds
            targetView.alpha = 0
            container.addSubview(targetView)
        }
        UIView.animate(withDuration: transitionDuration(using: transitionContext)) {
            targetView.alpha = isPresenting ? 1 : 0
        } completion: { finished in
            if !isPresenting { targetView.removeFromSuperview() }
            transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
        }
    }
    private func makeBackgroundView(in container: UIView, alpha: CGFloat) -> UIView {
        let view = UIView(frame: container.bounds)
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        view.alpha = alpha
        return view
    }
    private func transitionImageView(image: UIImage) -> UIImageView {
        let imageView = UIImageView(image: image)
        imageView.backgroundColor = .clear
        imageView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.layer.cornerCurve = .continuous
        return imageView
    }
    private func viewerFrame(for image: UIImage, in bounds: CGRect) -> CGRect {
        let ratio: CGFloat? = {
            if let imageAspectRatio, imageAspectRatio > 0 { return imageAspectRatio }
            return (image.size.width > 0 && image.size.height > 0) ? image.size.width / image.size.height : nil
        }()
        if let ratio, ZoomyViewerImageSizing.usesLongImageScrolling(widthToHeightAspectRatio: ratio) {
            return CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.width / ratio).integral
        }
        guard image.size.width > 0, image.size.height > 0 else { return bounds }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height
        ).integral
    }
    private func scaledFrame(_ frame: CGRect, scale: CGFloat) -> CGRect {
        let clamped = min(max(scale, 0.1), 1)
        let size = CGSize(width: frame.width * clamped, height: frame.height * clamped)
        return CGRect(
            x: frame.midX - size.width * 0.5, y: frame.midY - size.height * 0.5, width: size.width, height: size.height)
    }
}
