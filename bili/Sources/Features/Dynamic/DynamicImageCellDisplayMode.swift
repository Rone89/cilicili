import SwiftUI

nonisolated enum DynamicImageCellDisplayMode {
    case single
    case detailSingle(aspectRatio: CGFloat, cornerRadius: CGFloat, isLongImage: Bool)
    case longImage(cornerRadius: CGFloat)
    case square(cornerRadius: CGFloat)
    case hero(aspectRatio: CGFloat, cornerRadius: CGFloat)
    case adaptiveGrid(aspectRatio: CGFloat)
    case fixedHeight(height: CGFloat, cornerRadius: CGFloat)
}

nonisolated struct DynamicImagePrefetchRequest: Hashable, Sendable {
    let source: RemoteImageSource
    let targetPixelSize: Int
}

nonisolated enum DynamicImageThumbnailSizing {
    static func targetPixelSize(
        usesExpandedImage: Bool,
        usesCompactImages: Bool
    ) -> Int {
        switch (usesExpandedImage, usesCompactImages) {
        case (true, false):
            return 1280
        case (true, true):
            return 960
        case (false, false):
            return 420
        case (false, true):
            return 360
        }
    }

    static func targetPixelSize(
        for displayMode: DynamicImageCellDisplayMode,
        usesCompactImages: Bool
    ) -> Int {
        let usesExpandedImage: Bool
        switch displayMode {
        case .single, .detailSingle, .longImage, .hero:
            usesExpandedImage = true
        case .square, .adaptiveGrid, .fixedHeight:
            usesExpandedImage = false
        }
        return targetPixelSize(
            usesExpandedImage: usesExpandedImage,
            usesCompactImages: usesCompactImages
        )
    }

    static func prefetchRequest(
        for image: DynamicImageItem,
        imageCount: Int,
        usesCompactImages: Bool
    ) -> DynamicImagePrefetchRequest? {
        guard let sourceURLString = image.normalizedURL,
              let sourceURL = URL(string: sourceURLString)
        else { return nil }

        let targetPixelSize = targetPixelSize(
            usesExpandedImage: imageCount == 1,
            usesCompactImages: usesCompactImages
        )
        let thumbnailURL = URL(
            string: sourceURLString.biliImageThumbnailURL(maxSide: targetPixelSize)
        ) ?? sourceURL
        return DynamicImagePrefetchRequest(
            source: RemoteImageSource(url: thumbnailURL, fallbackURL: sourceURL),
            targetPixelSize: targetPixelSize
        )
    }
}

extension DynamicImageCellDisplayMode {
    var cornerRadius: CGFloat {
        switch self {
        case .single:
            return 8
        case .detailSingle(_, let cornerRadius, _),
             .longImage(let cornerRadius),
             .square(let cornerRadius),
             .hero(_, let cornerRadius),
             .fixedHeight(_, let cornerRadius):
            return cornerRadius
        case .adaptiveGrid:
            return 0
        }
    }

    var isLongImage: Bool {
        switch self {
        case .longImage:
            return true
        case .detailSingle(_, _, let isLongImage):
            return isLongImage
        case .single, .square, .hero, .adaptiveGrid, .fixedHeight:
            return false
        }
    }

    var thumbnailContentMode: ZoomyImageContentMode {
        switch self {
        case .fixedHeight:
            return .fit
        case .single, .detailSingle, .longImage, .square, .hero, .adaptiveGrid:
            return .fill
        }
    }

    var thumbnailContentAlignment: ZoomyImageContentAlignment {
        switch self {
        case .longImage:
            return .top
        case .detailSingle(_, _, let isLongImage):
            return isLongImage ? .top : .center
        case .single, .square, .hero, .adaptiveGrid, .fixedHeight:
            return .center
        }
    }

    func displayAspectRatio(imageAspectRatio: CGFloat) -> CGFloat {
        switch self {
        case .single:
            return imageAspectRatio
        case .detailSingle(let aspectRatio, _, _):
            return aspectRatio
        case .longImage:
            return 9 / 16
        case .square:
            return 1
        case .hero(let aspectRatio, _):
            return aspectRatio
        case .adaptiveGrid(let aspectRatio):
            return aspectRatio
        case .fixedHeight:
            return imageAspectRatio
        }
    }

    func thumbnailMaxSide(usesCompactImages: Bool) -> Int {
        DynamicImageThumbnailSizing.targetPixelSize(
            for: self,
            usesCompactImages: usesCompactImages
        )
    }
}

extension DynamicImageCell {
    typealias DisplayMode = DynamicImageCellDisplayMode
}

struct LongImageBadge: View {
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            DynamicImageLongBadgeContent()
        }
    }
}

struct DynamicImageBadgeRow: View {
    let mediaBadgeText: String?
    let showsLongImage: Bool
    var outerCornerRadius: CGFloat? = nil

    var body: some View {
        if mediaBadgeText != nil || showsLongImage {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let mediaBadgeText {
                        DynamicImageMediaBadge(
                            title: mediaBadgeText,
                            outerCornerRadius: outerCornerRadius
                        )
                    }
                    if showsLongImage {
                        DynamicImageLongBadgeContent(outerCornerRadius: outerCornerRadius)
                    }
                }
            }
        }
    }
}

struct DynamicImageMediaBadge: View {
    let title: String
    var outerCornerRadius: CGFloat? = nil

    var body: some View {
        let content = Text(title)
            .font(.caption2.weight(.semibold))
            .videoCoverBadgeForeground(opacity: 0)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        if let outerCornerRadius, outerCornerRadius >= 14 {
            content
                .videoCoverBadgeBackground(
                    style: .clear,
                    in: RoundedRectangle(cornerRadius: max(outerCornerRadius - 8, 6), style: .continuous)
                )
                .accessibilityLabel(title)
        } else {
            content
                .videoCoverBadgeBackground(style: .clear, in: Capsule())
                .accessibilityLabel(title)
        }
    }
}

private struct DynamicImageLongBadgeContent: View {
    var outerCornerRadius: CGFloat? = nil

    var body: some View {
        let content = Label("长图", systemImage: "scroll")
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .videoCoverBadgeForeground(opacity: 0)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        if let outerCornerRadius, outerCornerRadius >= 14 {
            content
                .videoCoverBadgeBackground(
                    style: .clear,
                    in: RoundedRectangle(cornerRadius: max(outerCornerRadius - 8, 6), style: .continuous)
                )
                .accessibilityLabel("长图")
        } else {
            content
                .videoCoverBadgeBackground(style: .clear, in: Capsule())
                .accessibilityLabel("长图")
        }
    }
}
