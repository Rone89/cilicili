import SwiftUI

nonisolated enum CompactDynamicImageMosaicMetrics {
    static let spacing: CGFloat = 6
    static let compactWidth: CGFloat = 270
    /// 评论区多图缩略图最大宽度上限：防止在 Duo 内屏竖屏（~585pt）或 iPad 宽屏上按整栏宽度等比放大至占满半屏，
    /// 同时保证在窄栏/普通竖屏下按可用宽度自适应收缩。
    static let maxMultiImageWidth: CGFloat = 300
    static let groupCornerRadius: CGFloat = 8
}

struct CompactDynamicImageDisplayItem: Identifiable {
    let id: String
    let index: Int
    let image: DynamicImageItem
    let aspectRatio: CGFloat
    var isLongImage: Bool { image.isLongImage || aspectRatio < 0.62 }
}

enum CompactDynamicImageDisplayItems {
    static func make(from images: [DynamicImageItem], limit: Int? = nil) -> [CompactDynamicImageDisplayItem] {
        let source = limit.map { Array(images.prefix($0)) } ?? images
        var seenIDs = [String: Int]()
        return source.enumerated().map { index, image in
            let normalized = image.normalizedURL
            let trimmed = image.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseID = normalized ?? (!trimmed.isEmpty ? trimmed : "compact-image-\(index)")
            let occurrence = seenIDs[baseID, default: 0]
            seenIDs[baseID] = occurrence + 1
            let ratio: CGFloat = {
                if let width = image.width, let height = image.height, width > 0, height > 0 {
                    return max(CGFloat(width) / CGFloat(height), 0.1)
                }
                if let parsed = normalized?.biliImageURLAspectRatio { return max(CGFloat(parsed), 0.1) }
                return 1
            }()
            return CompactDynamicImageDisplayItem(
                id: occurrence == 0 ? baseID : "\(baseID)#\(occurrence)", index: index, image: image, aspectRatio: ratio
            )
        }
    }
    static func previewItems(from displayItems: [CompactDynamicImageDisplayItem]) -> [ZoomyImagePreviewItem] {
        displayItems.compactMap { item in
            guard let normalized = item.image.normalizedURL, let url = URL(string: normalized) else { return nil }
            return ZoomyImagePreviewItem(
                id: item.id, fallbackURL: url,
                viewerURL: item.image.normalizedAnimatedImageURL.flatMap(URL.init(string:)) ?? url,
                mediaBadgeText: item.image.mediaBadgeText,
                liveVideoURL: item.image.normalizedLiveVideoURL.flatMap(URL.init(string:)),
                aspectRatio: item.aspectRatio, originalPixelSize: item.image.originalPixelSize)
        }
    }
}

struct CompactDynamicImageMosaicGrid: View {
    @StateObject private var previewGroup = ZoomyImagePreviewGroup()
    private let imageCount: Int
    private let displayedImages: [CompactDynamicImageDisplayItem]
    private let adaptiveDisplayedImages: [DynamicImageDisplayItem]
    private let previewItems: [ZoomyImagePreviewItem]
    private let accessibilityName: String
    private let placeholderFill: Color
    init(images: [DynamicImageItem], accessibilityName: String, placeholderFill: Color) {
        let visibleImages = images.filter { $0.normalizedURL != nil }
        let allDisplayed = CompactDynamicImageDisplayItems.make(from: visibleImages)
        self.init(
            displayItems: allDisplayed,
            previewItems: CompactDynamicImageDisplayItems.previewItems(from: allDisplayed),
            totalImageCount: visibleImages.count,
            accessibilityName: accessibilityName,
            placeholderFill: placeholderFill)
    }
    init(
        displayItems: [CompactDynamicImageDisplayItem],
        previewItems: [ZoomyImagePreviewItem],
        totalImageCount: Int? = nil,
        accessibilityName: String,
        placeholderFill: Color
    ) {
        let gridItems = Array(displayItems.prefix(9))
        self.imageCount = totalImageCount ?? displayItems.count
        self.displayedImages = gridItems
        self.adaptiveDisplayedImages = gridItems.map {
            DynamicImageDisplayItem(id: $0.id, index: $0.index, image: $0.image, aspectRatio: $0.aspectRatio)
        }
        self.previewItems = previewItems
        self.accessibilityName = accessibilityName
        self.placeholderFill = placeholderFill
    }
    var body: some View {
        if imageCount > 1 {
            CompactCommentMosaicContainer(imageCount: displayedImages.count) {
                GeometryReader { proxy in
                    if proxy.size.width > DynamicImageGridMetrics.spacing * 2 {
                        DynamicAdaptiveImageGrid(
                            imagesCount: imageCount,
                            displayedImages: adaptiveDisplayedImages, previewItems: previewItems,
                            previewGroup: previewGroup, width: proxy.size.width,
                            outerCornerRadius: CompactDynamicImageMosaicMetrics.groupCornerRadius,
                            accessibilityName: accessibilityName)
                    }
                }
            }
        } else if let item = displayedImages.first {
            HStack {
                CompactDynamicImageTile(
                    item: item, imageCount: imageCount, previewItems: previewItems, previewGroup: previewGroup,
                    accessibilityName: accessibilityName, placeholderFill: placeholderFill)
                Spacer(minLength: 0)
            }.frame(maxWidth: CompactDynamicImageMosaicMetrics.compactWidth, alignment: .leading)
        }
    }
}

struct CompactCommentMosaicContainer: Layout {
    let imageCount: Int
    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let proposed = proposal.width ?? CompactDynamicImageMosaicMetrics.compactWidth
        let rawWidth = proposed.isFinite ? max(0, proposed) : CompactDynamicImageMosaicMetrics.compactWidth
        let width = min(rawWidth, CompactDynamicImageMosaicMetrics.maxMultiImageWidth)
        let height: CGFloat
        if imageCount <= 4 {
            height = width * 9 / 16
        } else {
            let spacing = DynamicImageGridMetrics.spacing
            let rows = CGFloat((imageCount + 2) / 3)
            let side = max(0, (width - spacing * 2) / 3)
            height = rows * side + max(0, rows - 1) * spacing
        }
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let cappedWidth = min(bounds.width, CompactDynamicImageMosaicMetrics.maxMultiImageWidth)
        let targetSize = CGSize(width: cappedWidth, height: bounds.height)
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(targetSize))
        }
    }
}

private struct CompactDynamicImageTile: View {
    let item: CompactDynamicImageDisplayItem
    let imageCount: Int
    let previewItems: [ZoomyImagePreviewItem]
    let previewGroup: ZoomyImagePreviewGroup
    let accessibilityName: String
    let placeholderFill: Color
    @State private var thumbnailShadowOpacityScale = 1.0
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let normalized = item.image.normalizedURL
        let size = Self.thumbnailSize(imageCount: imageCount, aspectRatio: item.aspectRatio)
        let targetPixelSize = String.biliThumbnailMaxPixelSide(fitting: size, scale: displayScale)
        ZoomyRemoteImage(
            url: normalized.flatMap { URL(string: $0.biliCoverThumbnailURL(fitting: size, scale: displayScale)) },
            fallbackURL: normalized.flatMap(URL.init(string:)), viewerURL: normalized.flatMap(URL.init(string:)),
            viewerItems: previewItems, viewerItemID: item.id, viewerGroup: previewGroup,
            targetPixelSize: targetPixelSize, cornerRadius: 8,
            onViewerPresentationChange: { isPresented in
                if isPresented {
                    thumbnailShadowOpacityScale = 0
                } else if reduceMotion {
                    thumbnailShadowOpacityScale = 1
                } else {
                    withAnimation(.easeOut(duration: 0.18)) { thumbnailShadowOpacityScale = 1 }
                }
            }
        ) { phase in BiliMediaPlaceholder(style: .image, phase: phase, iconSize: 15).background(placeholderFill) }
        .frame(width: size.width, height: size.height).videoCoverSurface(
            cornerRadius: 8, shadowLevel: nil, shadowOpacityScale: thumbnailShadowOpacityScale,
            borderOpacityScale: thumbnailShadowOpacityScale, appliesUnifiedBorder: false
        ).contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).overlay {
            if item.index == 8, imageCount > 9 {
                ZStack {
                    Color.clear
                    Text("+\(imageCount - 9)").font(.headline.weight(.semibold)).foregroundStyle(.primary).padding(
                        .horizontal, 12
                    ).padding(.vertical, 7).videoCoverBadgeBackground(style: .regular, in: Capsule())
                }.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }.overlay(alignment: .bottomTrailing) {
            DynamicImageBadgeRow(mediaBadgeText: item.image.mediaBadgeText, showsLongImage: item.isLongImage).padding(6)
        }.accessibilityLabel(
            imageCount > 1 ? "第 \(item.index + 1) 张\(accessibilityName)，共 \(imageCount) 张" : accessibilityName)
    }
    private static func thumbnailSize(imageCount: Int, aspectRatio: CGFloat) -> CGSize {
        guard imageCount == 1 else { return CGSize(width: 86, height: 86) }
        let width: CGFloat = 132
        let ratio = min(max(aspectRatio, 0.55), 1.85)
        return CGSize(width: width, height: min(max(width / ratio, 78), 176))
    }
}
