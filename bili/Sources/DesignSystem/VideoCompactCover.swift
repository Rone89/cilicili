import SwiftUI

struct VideoCompactCover: View, Equatable {
    let display: VideoCardDisplayModel
    let size: CGSize
    let maximumPixelLength: Int
    let cornerRadius: CGFloat
    let showsBorder: Bool
    var borderOpacityScale: Double = 1
    var showsShadow = true
    var showsViewCount = true
    var showsDurationBadge = true

    static func == (lhs: VideoCompactCover, rhs: VideoCompactCover) -> Bool {
        lhs.display == rhs.display
            && lhs.size == rhs.size
            && lhs.maximumPixelLength == rhs.maximumPixelLength
            && lhs.cornerRadius == rhs.cornerRadius
            && lhs.showsBorder == rhs.showsBorder
            && lhs.borderOpacityScale == rhs.borderOpacityScale
            && lhs.showsShadow == rhs.showsShadow
            && lhs.showsViewCount == rhs.showsViewCount
            && lhs.showsDurationBadge == rhs.showsDurationBadge
    }

    var body: some View {
        AdaptiveVideoCoverImage(
            display: display,
            style: .exactCrop,
            fixedSize: size,
            maximumPixelLength: maximumPixelLength,
            showsViewCount: showsViewCount,
            showsDurationBadge: showsDurationBadge,
            metadataInset: 7
        )
        .frame(width: size.width, height: size.height)
        .clipped()
        .videoCoverSurface(
            cornerRadius: cornerRadius,
            shadowLevel: showsShadow ? .subtle : nil,
            emphasizesBorder: showsBorder,
            borderOpacityScale: borderOpacityScale
        )
    }
}
