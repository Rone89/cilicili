import SwiftUI

nonisolated enum DynamicImageGridMetrics {
    static let spacing: CGFloat = 4
    static func tileSide(for width: CGFloat, columns: Int) -> CGFloat {
        floor((width - spacing * CGFloat(max(columns - 1, 0))) / CGFloat(max(columns, 1)))
    }
}

struct DynamicImageDisplayItem: Identifiable {
    let id: String
    let index: Int
    let image: DynamicImageItem
    let aspectRatio: CGFloat
    var isLongImage: Bool { image.isLongImage || aspectRatio < 0.62 }
}

enum DynamicImageDisplayItems {
    static func make(from images: [DynamicImageItem], limit: Int? = nil) -> [DynamicImageDisplayItem] {
        let source = limit.map { Array(images.prefix($0)) } ?? images
        var seenIDs = [String: Int]()
        return source.enumerated().map { index, image in
            let normalizedURLString = image.normalizedURL
            let baseID =
                normalizedURLString ?? image.url.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? "image-\(index)"
            let occurrence = seenIDs[baseID, default: 0]
            seenIDs[baseID] = occurrence + 1
            return DynamicImageDisplayItem(
                id: occurrence == 0 ? baseID : "\(baseID)#\(occurrence)", index: index, image: image,
                aspectRatio: aspectRatio(for: image, normalizedURLString: normalizedURLString))
        }
    }
    static func previewItems(from displayItems: [DynamicImageDisplayItem]) -> [ZoomyImagePreviewItem] {
        displayItems.compactMap { item in
            guard let normalizedURLString = item.image.normalizedURL, let url = URL(string: normalizedURLString) else {
                return nil
            }
            return ZoomyImagePreviewItem(
                id: item.id, fallbackURL: url,
                viewerURL: item.image.normalizedAnimatedImageURL.flatMap(URL.init(string:)) ?? url,
                mediaBadgeText: item.image.mediaBadgeText,
                liveVideoURL: item.image.normalizedLiveVideoURL.flatMap(URL.init(string:)),
                aspectRatio: item.aspectRatio, originalPixelSize: item.image.originalPixelSize)
        }
    }
    static func aspectRatio(for image: DynamicImageItem, normalizedURLString: String?) -> CGFloat {
        if let width = image.width, let height = image.height, width > 0, height > 0 {
            return max(CGFloat(width) / CGFloat(height), 0.1)
        }
        if let ratio = normalizedURLString?.biliImageURLAspectRatio { return max(CGFloat(ratio), 0.1) }
        return 1
    }
}

struct DynamicImageGridWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let nextValue = nextValue()
        if nextValue > 0 { value = nextValue }
    }
}

// MARK: - Display Mode, Thumbnail Sizing & Badges

nonisolated enum DynamicImageCellDisplayMode {
    case single
    case detailSingle(aspectRatio: CGFloat, cornerRadius: CGFloat, isLongImage: Bool)
    case longImage(cornerRadius: CGFloat)
    case square(cornerRadius: CGFloat)
    case hero(aspectRatio: CGFloat, cornerRadius: CGFloat)
    case adaptiveGrid(aspectRatio: CGFloat)
    case fixedHeight(height: CGFloat, cornerRadius: CGFloat)
    var cornerRadius: CGFloat {
        switch self {
        case .single: 8
        case .detailSingle(_, let r, _), .longImage(let r), .square(let r), .hero(_, let r), .fixedHeight(_, let r): r
        case .adaptiveGrid: 0
        }
    }
    var isLongImage: Bool {
        switch self {
        case .longImage: true
        case .detailSingle(_, _, let isLongImage): isLongImage
        case .single, .square, .hero, .adaptiveGrid, .fixedHeight: false
        }
    }
    var thumbnailContentMode: ZoomyImageContentMode {
        if case .fixedHeight = self { return .fit }
        return .fill
    }
    var thumbnailContentAlignment: ZoomyImageContentAlignment {
        switch self {
        case .longImage: .top
        case .detailSingle(_, _, let isLongImage): isLongImage ? .top : .center
        case .single, .square, .hero, .adaptiveGrid, .fixedHeight: .center
        }
    }
    func displayAspectRatio(imageAspectRatio: CGFloat) -> CGFloat {
        switch self {
        case .single, .fixedHeight: imageAspectRatio
        case .detailSingle(let r, _, _), .hero(let r, _), .adaptiveGrid(let r): r
        case .longImage: 9 / 16
        case .square: 1
        }
    }
    func thumbnailMaxSide(usesCompactImages: Bool) -> Int {
        DynamicImageThumbnailSizing.targetPixelSize(for: self, usesCompactImages: usesCompactImages)
    }
}

nonisolated struct DynamicImagePrefetchRequest: Hashable, Sendable {
    let source: RemoteImageSource
    let targetPixelSize: Int
}

nonisolated enum DynamicImageThumbnailSizing {
    static func targetPixelSize(usesExpandedImage: Bool, usesCompactImages: Bool) -> Int {
        switch (usesExpandedImage, usesCompactImages) {
        case (true, false): 1280
        case (true, true): 960
        case (false, false): 420
        case (false, true): 360
        }
    }
    static func targetPixelSize(for displayMode: DynamicImageCellDisplayMode, usesCompactImages: Bool) -> Int {
        let expanded: Bool =
            switch displayMode {
            case .single, .detailSingle, .longImage, .hero: true
            case .square, .adaptiveGrid, .fixedHeight: false
            }
        return targetPixelSize(usesExpandedImage: expanded, usesCompactImages: usesCompactImages)
    }
    static func prefetchRequest(for image: DynamicImageItem, imageCount: Int, usesCompactImages: Bool)
        -> DynamicImagePrefetchRequest?
    {
        guard let sourceURLString = image.normalizedURL, let sourceURL = URL(string: sourceURLString) else {
            return nil
        }
        let targetPixelSize = targetPixelSize(usesExpandedImage: imageCount == 1, usesCompactImages: usesCompactImages)
        let thumbnailURL = URL(string: sourceURLString.biliImageThumbnailURL(maxSide: targetPixelSize)) ?? sourceURL
        return DynamicImagePrefetchRequest(
            source: RemoteImageSource(url: thumbnailURL, fallbackURL: sourceURL), targetPixelSize: targetPixelSize)
    }
}

nonisolated enum DynamicContentLayerBadgePolicy {
    static let usesLiquidGlassOnContentImages = false

    static func backingOpacity(forcesHighContrast: Bool) -> Double {
        VideoCoverLegibilityPolicy.resolvedCapsuleBackingOpacity(forcesHighContrast: forcesHighContrast)
    }

    static func strokeOpacity(forcesHighContrast: Bool) -> Double {
        VideoCoverLegibilityPolicy.resolvedCapsuleStrokeOpacity(forcesHighContrast: forcesHighContrast)
    }
}

struct DynamicImageBadgeRow: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let mediaBadgeText: String?
    let showsLongImage: Bool
    var outerCornerRadius: CGFloat?
    private var forcesHighContrast: Bool { colorSchemeContrast == .increased || reduceTransparency }
    var body: some View {
        if mediaBadgeText != nil || showsLongImage {
            HStack(spacing: 6) {
                if let mediaBadgeText { badgeChip(accessibility: mediaBadgeText) { Text(mediaBadgeText) } }
                if showsLongImage {
                    badgeChip(accessibility: "长图") { Label("长图", systemImage: "scroll").labelStyle(.titleAndIcon) }
                }
            }
        }
    }
    @ViewBuilder private func badgeChip<Content: View>(accessibility: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        let backingOpacity = DynamicContentLayerBadgePolicy.backingOpacity(forcesHighContrast: forcesHighContrast)
        let strokeOpacity = DynamicContentLayerBadgePolicy.strokeOpacity(forcesHighContrast: forcesHighContrast)
        let base = content().font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(
            .horizontal, 8
        ).padding(.vertical, 4)
        if let outerCornerRadius, outerCornerRadius >= 14 {
            let chipShape = RoundedRectangle(cornerRadius: max(outerCornerRadius - 8, 6), style: .continuous)
            base.background(chipShape.fill(Color.black.opacity(backingOpacity))).overlay {
                chipShape.strokeBorder(Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrast ? 0.8 : 0.5)
            }.accessibilityLabel(accessibility)
        } else {
            base.background(Capsule().fill(Color.black.opacity(backingOpacity))).overlay {
                Capsule().strokeBorder(Color.white.opacity(strokeOpacity), lineWidth: forcesHighContrast ? 0.8 : 0.5)
            }.accessibilityLabel(accessibility)
        }
    }
}

// MARK: - Image Cell, Button, Adaptive Grid & Thumbnail Strip

struct DynamicImageCellRemoteContent: View {
    let normalizedURLString, mediaBadgeText: String?
    let showsLongImage: Bool
    let previewItems: [ZoomyImagePreviewItem]
    let previewItemID: String?
    let previewGroup: ZoomyImagePreviewGroup?
    let targetPixelSize: Int
    let cornerRadius: CGFloat
    let contentMode: ZoomyImageContentMode
    let contentAlignment: ZoomyImageContentAlignment
    let onViewerPresentationChange: (Bool) -> Void
    var body: some View {
        ZStack {
            BiliMediaPlaceholder(style: .image, iconSize: 19)
            ZoomyRemoteImage(
                url: normalizedURLString.map { $0.biliImageThumbnailURL(maxSide: targetPixelSize) }.flatMap(
                    URL.init(string:)), fallbackURL: normalizedURLString.flatMap(URL.init(string:)),
                viewerURL: normalizedURLString.flatMap(URL.init(string:)), viewerItems: previewItems,
                viewerItemID: previewItemID, viewerGroup: previewGroup, targetPixelSize: targetPixelSize,
                cornerRadius: cornerRadius, contentMode: contentMode, contentAlignment: contentAlignment,
                onViewerPresentationChange: onViewerPresentationChange
            ) { phase in BiliMediaPlaceholder(style: .image, phase: phase, iconSize: 19) }
            if showsLongImage || mediaBadgeText != nil {
                LinearGradient(colors: [.clear, .black.opacity(0.36)], startPoint: .top, endPoint: .bottom).frame(
                    height: 44
                ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
            }
            DynamicImageBadgeRow(
                mediaBadgeText: mediaBadgeText, showsLongImage: showsLongImage, outerCornerRadius: cornerRadius
            ).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
    }
}

struct DynamicImageCell: View {
    typealias DisplayMode = DynamicImageCellDisplayMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let image: DynamicImageItem
    let previewItems: [ZoomyImagePreviewItem]
    let previewItemID: String?
    let previewGroup: ZoomyImagePreviewGroup?
    let displayMode: DisplayMode
    @State private var thumbnailShadowOpacityScale = 1.0
    private let normalizedURLString: String?
    private let imageAspectRatio: CGFloat
    init(
        image: DynamicImageItem, previewItems: [ZoomyImagePreviewItem] = [], previewItemID: String? = nil,
        previewGroup: ZoomyImagePreviewGroup? = nil, displayMode: DisplayMode
    ) {
        self.image = image
        self.previewItems = previewItems
        self.previewItemID = previewItemID
        self.previewGroup = previewGroup
        self.displayMode = displayMode
        let normalizedURLString = image.normalizedURL
        self.normalizedURLString = normalizedURLString
        self.imageAspectRatio = DynamicImageDisplayItems.aspectRatio(
            for: image, normalizedURLString: normalizedURLString)
    }
    @ViewBuilder var body: some View {
        switch displayMode {
        case .single:
            unstyledSurface(
                imageContent.aspectRatio(
                    displayMode.displayAspectRatio(imageAspectRatio: imageAspectRatio), contentMode: .fit
                ).frame(maxWidth: .infinity), cornerRadius: 8)
        case .detailSingle(let aspectRatio, let cornerRadius, _):
            unstyledSurface(
                imageContent.aspectRatio(aspectRatio, contentMode: .fill).frame(maxWidth: .infinity),
                cornerRadius: cornerRadius)
        case .longImage(let cornerRadius):
            unstyledSurface(
                imageContent.aspectRatio(9 / 16, contentMode: .fill).frame(maxWidth: .infinity),
                cornerRadius: cornerRadius)
        case .square(let cornerRadius):
            unstyledSurface(imageContent.aspectRatio(1, contentMode: .fill), cornerRadius: cornerRadius)
        case .hero(let aspectRatio, let cornerRadius):
            unstyledSurface(
                imageContent.aspectRatio(aspectRatio, contentMode: .fit).frame(maxWidth: .infinity),
                cornerRadius: cornerRadius)
        case .adaptiveGrid(let aspectRatio):
            imageContent.aspectRatio(aspectRatio, contentMode: .fit).frame(maxWidth: .infinity).clipped()
                .videoCoverSurface(
                    cornerRadius: displayMode.cornerRadius, borderOpacityScale: thumbnailShadowOpacityScale,
                    appliesUnifiedBorder: false)
        case .fixedHeight(let height, let cornerRadius):
            unstyledSurface(
                imageContent.frame(maxWidth: .infinity, minHeight: height, maxHeight: height).frame(height: height),
                cornerRadius: cornerRadius)
        }
    }
    private func unstyledSurface<Content: View>(_ content: Content, cornerRadius: CGFloat) -> some View {
        content.clipped().videoCoverSurface(
            cornerRadius: cornerRadius, shadowLevel: nil, shadowOpacityScale: thumbnailShadowOpacityScale,
            borderOpacityScale: thumbnailShadowOpacityScale, appliesUnifiedBorder: false)
    }
    private var imageContent: some View {
        let effectiveID = previewItemID ?? normalizedURLString
        let effectiveItems: [ZoomyImagePreviewItem] =
            if previewItems.isEmpty, let normalizedURLString, let url = URL(string: normalizedURLString) {
                [
                    ZoomyImagePreviewItem(
                        id: effectiveID ?? url.absoluteString, fallbackURL: url,
                        viewerURL: image.normalizedAnimatedImageURL.flatMap(URL.init(string:)) ?? url,
                        mediaBadgeText: image.mediaBadgeText,
                        liveVideoURL: image.normalizedLiveVideoURL.flatMap(URL.init(string:)),
                        aspectRatio: imageAspectRatio, originalPixelSize: image.originalPixelSize)
                ]
            } else { previewItems }
        return DynamicImageCellRemoteContent(
            normalizedURLString: normalizedURLString, mediaBadgeText: image.mediaBadgeText,
            showsLongImage: displayMode.isLongImage, previewItems: effectiveItems, previewItemID: effectiveID,
            previewGroup: previewGroup,
            targetPixelSize: displayMode.thumbnailMaxSide(
                usesCompactImages: PlaybackEnvironment.current.shouldPreferConservativePlayback),
            cornerRadius: displayMode.cornerRadius, contentMode: displayMode.thumbnailContentMode,
            contentAlignment: displayMode.thumbnailContentAlignment,
            onViewerPresentationChange: { isPresented in
                if isPresented || reduceMotion {
                    thumbnailShadowOpacityScale = isPresented ? 0 : 1
                } else {
                    withAnimation(.easeOut(duration: 0.18)) { thumbnailShadowOpacityScale = 1 }
                }
            })
    }
}

struct DynamicImageButton<Overlay: View>: View {
    let image: DynamicImageItem
    let previewItems: [ZoomyImagePreviewItem]
    let previewItemID: String?
    let previewGroup: ZoomyImagePreviewGroup?
    let displayMode: DynamicImageCell.DisplayMode
    @ViewBuilder let overlay: () -> Overlay
    init(
        image: DynamicImageItem, previewItems: [ZoomyImagePreviewItem] = [], previewItemID: String? = nil,
        previewGroup: ZoomyImagePreviewGroup? = nil, displayMode: DynamicImageCell.DisplayMode,
        @ViewBuilder overlay: @escaping () -> Overlay
    ) {
        self.image = image
        self.previewItems = previewItems
        self.previewItemID = previewItemID
        self.previewGroup = previewGroup
        self.displayMode = displayMode
        self.overlay = overlay
    }
    var body: some View {
        DynamicImageCell(
            image: image, previewItems: previewItems, previewItemID: previewItemID, previewGroup: previewGroup,
            displayMode: displayMode
        ).overlay(overlay()).contentShape(RoundedRectangle(cornerRadius: displayMode.cornerRadius, style: .continuous))
    }
}

extension DynamicImageButton where Overlay == EmptyView {
    init(
        image: DynamicImageItem, previewItems: [ZoomyImagePreviewItem] = [], previewItemID: String? = nil,
        previewGroup: ZoomyImagePreviewGroup? = nil, displayMode: DynamicImageCell.DisplayMode
    ) {
        self.init(
            image: image, previewItems: previewItems, previewItemID: previewItemID, previewGroup: previewGroup,
            displayMode: displayMode
        ) { EmptyView() }
    }
}

struct DynamicImageGridTile: View {
    let item: DynamicImageDisplayItem
    let imagesCount: Int
    let previewItems: [ZoomyImagePreviewItem]
    let previewGroup: ZoomyImagePreviewGroup
    let displayMode: DynamicImageCell.DisplayMode
    var body: some View {
        DynamicImageButton(
            image: item.image, previewItems: previewItems, previewItemID: item.id, previewGroup: previewGroup,
            displayMode: displayMode
        ) {
            if item.index == 8, imagesCount > 9 {
                ZStack {
                    Color.clear
                    Text("+\(imagesCount - 9)").font(.title3.weight(.bold)).foregroundStyle(.white).padding(
                        .horizontal, 14
                    ).padding(.vertical, 7).background(Color.black.opacity(0.68), in: Capsule())
                }
            }
        }.accessibilityLabel(imagesCount > 1 ? "查看第 \(item.index + 1) 张图片，共 \(imagesCount) 张" : "查看图片")
    }
}

struct DynamicAdaptiveImageGrid: View {
    let imagesCount: Int
    let displayedImages: [DynamicImageDisplayItem]
    let previewItems: [ZoomyImagePreviewItem]
    let previewGroup: ZoomyImagePreviewGroup
    let width, outerCornerRadius: CGFloat
    let accessibilityName: String?
    private let spacing: CGFloat = DynamicImageGridMetrics.spacing
    private var canvasHeight: CGFloat { width / (16.0 / 9.0) }
    private var contentHeight: CGFloat {
        switch displayedImages.count {
        case 2, 3, 4: return canvasHeight
        default:
            let rows = CGFloat((displayedImages.count + 2) / 3)
            let squareSide = (width - spacing * 2) / 3
            return rows * squareSide + max(rows - 1, 0) * spacing
        }
    }
    var body: some View {
        Group {
            switch displayedImages.count {
            case 2:
                let tileWidth = (width - spacing) / 2
                HStack(spacing: spacing) {
                    tile(displayedImages[0], width: tileWidth, height: canvasHeight)
                    tile(displayedImages[1], width: tileWidth, height: canvasHeight)
                }.frame(width: width, height: canvasHeight, alignment: .leading)
            case 3:
                let tileWidth = (width - spacing) / 2
                let tileHeight = (canvasHeight - spacing) / 2
                HStack(spacing: spacing) {
                    tile(displayedImages[0], width: tileWidth, height: canvasHeight)
                    VStack(spacing: spacing) {
                        tile(displayedImages[1], width: tileWidth, height: tileHeight)
                        tile(displayedImages[2], width: tileWidth, height: tileHeight)
                    }
                }.frame(width: width, height: canvasHeight, alignment: .leading)
            case 4:
                let tileWidth = (width - spacing) / 2
                let tileHeight = (canvasHeight - spacing) / 2
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) {
                        tile(displayedImages[0], width: tileWidth, height: tileHeight)
                        tile(displayedImages[1], width: tileWidth, height: tileHeight)
                    }
                    HStack(spacing: spacing) {
                        tile(displayedImages[2], width: tileWidth, height: tileHeight)
                        tile(displayedImages[3], width: tileWidth, height: tileHeight)
                    }
                }.frame(width: width, height: canvasHeight, alignment: .topLeading)
            default:
                let rowCount = (displayedImages.count + 2) / 3
                let squareSide = (width - spacing * 2) / 3
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(0..<rowCount, id: \.self) { rowIndex in
                        let start = rowIndex * 3
                        let items = Array(displayedImages[start..<min(start + 3, displayedImages.count)])
                        let tileWidth = (width - spacing * CGFloat(items.count - 1)) / CGFloat(items.count)
                        HStack(spacing: spacing) {
                            ForEach(items) { item in tile(item, width: tileWidth, height: squareSide) }
                        }.frame(width: width, alignment: .leading)
                    }
                }.frame(width: width, alignment: .topLeading)
            }
        }.frame(width: width, alignment: .topLeading).clipShape(
            RoundedRectangle(
                cornerRadius: min(max(outerCornerRadius, 0), min(width, contentHeight) / 2), style: .continuous))
    }
    private func tile(_ item: DynamicImageDisplayItem, width tileWidth: CGFloat, height tileHeight: CGFloat)
        -> some View
    {
        let gridTile = DynamicImageGridTile(
            item: item, imagesCount: imagesCount, previewItems: previewItems, previewGroup: previewGroup,
            displayMode: .adaptiveGrid(aspectRatio: tileWidth / max(tileHeight, 1)))
        return Group {
            if let accessibilityName {
                gridTile.accessibilityLabel("查看第 \(item.index + 1) 张\(accessibilityName)，共 \(imagesCount) 张")
            } else {
                gridTile
            }
        }.frame(width: tileWidth, height: tileHeight)
    }
}

struct DynamicImageThumbnailStrip: View {
    @StateObject private var previewGroup = ZoomyImagePreviewGroup()
    @State private var availableWidth: CGFloat = 330
    var horizontalBleed: CGFloat = 0
    let knownAvailableWidth: CGFloat?
    let usesDetailSingleImageLayout: Bool
    private let totalImageCount: Int
    private let displayedImages: [DynamicImageDisplayItem]
    private let gridDisplayedImages: [DynamicImageDisplayItem]
    private let previewItems: [ZoomyImagePreviewItem]
    init(
        images: [DynamicImageItem], horizontalBleed: CGFloat = 0, availableWidth: CGFloat? = nil,
        usesDetailSingleImageLayout: Bool = false
    ) {
        let allDisplayed = DynamicImageDisplayItems.make(from: images)
        let previewItems = DynamicImageDisplayItems.previewItems(from: allDisplayed)
        self.init(
            displayItems: allDisplayed, previewItems: previewItems, totalImageCount: images.count,
            horizontalBleed: horizontalBleed, availableWidth: availableWidth,
            usesDetailSingleImageLayout: usesDetailSingleImageLayout)
    }
    init(
        displayItems: [DynamicImageDisplayItem], previewItems: [ZoomyImagePreviewItem],
        totalImageCount: Int? = nil, horizontalBleed: CGFloat = 0, availableWidth: CGFloat? = nil,
        usesDetailSingleImageLayout: Bool = false
    ) {
        self.horizontalBleed = horizontalBleed
        self.knownAvailableWidth = availableWidth.map { floor($0) }.flatMap { $0 > 1 ? $0 : nil }
        self.usesDetailSingleImageLayout = usesDetailSingleImageLayout
        self.totalImageCount = totalImageCount ?? displayItems.count
        self.displayedImages = displayItems
        self.gridDisplayedImages = Array(displayItems.prefix(9))
        self.previewItems = previewItems
    }
    private var resolvedWidth: CGFloat {
        if let knownAvailableWidth { return knownAvailableWidth }
        return availableWidth > 1 ? floor(availableWidth) : 330
    }
    var body: some View {
        switch displayedImages.count {
        case 0: EmptyView()
        case 1: measuredContent(knownWidth: knownAvailableWidth) { singleImageContent(width: resolvedWidth) }
        default:
            let gridKnownWidth = knownAvailableWidth.map { floor(max($0 + horizontalBleed * 2, 1)) }
            measuredContent(knownWidth: gridKnownWidth) {
                DynamicAdaptiveImageGrid(
                    imagesCount: totalImageCount, displayedImages: gridDisplayedImages,
                    previewItems: previewItems, previewGroup: previewGroup, width: gridKnownWidth ?? resolvedWidth,
                    outerCornerRadius: DynamicFeedMediaMetrics.coverCornerRadius, accessibilityName: nil)
            }.padding(.horizontal, -horizontalBleed)
        }
    }
    @ViewBuilder private func measuredContent<Content: View>(
        knownWidth: CGFloat?, @ViewBuilder _ content: () -> Content
    ) -> some View {
        if knownWidth != nil {
            content().frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content().frame(maxWidth: .infinity, alignment: .leading).background(
                GeometryReader {
                    Color.clear.preference(key: DynamicImageGridWidthPreferenceKey.self, value: $0.size.width)
                }
            ).onPreferenceChange(DynamicImageGridWidthPreferenceKey.self) { width in
                let rounded = floor(width)
                if rounded > 1, abs(availableWidth - rounded) > 0.5 { availableWidth = rounded }
            }
        }
    }
    @ViewBuilder private func singleImageContent(width: CGFloat) -> some View {
        if let item = displayedImages.first {
            let fullWidth = max(width + horizontalBleed * 2, 1)
            let aspectRatio = max(item.aspectRatio, 0.1)
            let label = totalImageCount > 1 ? "查看第 \(item.index + 1) 张图片，共 \(totalImageCount) 张" : "查看图片"
            if usesDetailSingleImageLayout {
                let maxDetailHeight = ceil(fullWidth * 5 / 4)
                let naturalHeight = ceil(fullWidth / aspectRatio)
                let imageHeight =
                    (item.isLongImage || naturalHeight > maxDetailHeight) ? maxDetailHeight : max(naturalHeight, 150)
                DynamicImageButton(
                    image: item.image, previewItems: previewItems, previewItemID: item.id, previewGroup: previewGroup,
                    displayMode: .detailSingle(
                        aspectRatio: fullWidth / imageHeight, cornerRadius: 16, isLongImage: item.isLongImage)
                ).frame(width: fullWidth, height: imageHeight).accessibilityLabel(label).padding(
                    .horizontal, horizontalBleed
                ).frame(width: fullWidth, height: imageHeight, alignment: .leading).padding(
                    .horizontal, -horizontalBleed)
            } else {
                let imageWidth = floor(max(fullWidth * 0.60, 96))
                let imageHeight = item.isLongImage ? ceil(imageWidth * 16 / 9) : ceil(imageWidth / aspectRatio)
                HStack {
                    DynamicImageButton(
                        image: item.image, previewItems: previewItems, previewItemID: item.id,
                        previewGroup: previewGroup,
                        displayMode: item.isLongImage ? .longImage(cornerRadius: 8) : .single
                    ).frame(width: imageWidth, height: imageHeight).accessibilityLabel(label)
                    Spacer(minLength: 0)
                }.padding(.horizontal, horizontalBleed).frame(
                    width: fullWidth, height: imageHeight, alignment: .leading
                ).padding(.horizontal, -horizontalBleed)
            }
        }
    }
}
