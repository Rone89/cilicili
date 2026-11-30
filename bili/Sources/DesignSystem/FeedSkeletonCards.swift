import SwiftUI

struct VideoFeedSkeletonCard: View {
    enum Style {
        case singleColumn
        case borderedSingleColumn(coverSize: CGSize)
        case grid
    }

    let style: Style

    var body: some View {
        switch style {
        case .singleColumn:
            singleColumnBody
        case .borderedSingleColumn(let coverSize):
            borderedSingleColumnBody(coverSize: coverSize)
        case .grid:
            gridBody
        }
    }

    private var singleColumnBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonAspectBlock(cornerRadius: 16)

            VStack(alignment: .leading, spacing: 5) {
                SkeletonBlock(height: 17, shape: .rounded(5))

                HStack(spacing: 6) {
                    SkeletonBlock(width: 13, height: 13, shape: .rounded(3))
                    SkeletonBlock(width: 88, height: 12, shape: .capsule)
                    Spacer(minLength: 8)
                    SkeletonBlock(width: 78, height: 12, shape: .capsule)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.top, 9)
        .padding(.bottom, 14)
        .accessibilityLabel("正在加载视频")
    }

    private var gridBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonAspectBlock(cornerRadius: 15)

            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 14, shape: .rounded(5))
                    SkeletonBlock(width: 104, height: 14, shape: .rounded(5))
                }
                .frame(minHeight: 37, alignment: .topLeading)

                HStack(spacing: 5) {
                    SkeletonBlock(width: 14, height: 14, shape: .rounded(3))
                    SkeletonBlock(width: 82, height: 12, shape: .capsule)
                    Spacer(minLength: 6)
                    SkeletonBlock(width: 40, height: 12, shape: .capsule)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityLabel("正在加载视频")
    }

    private func borderedSingleColumnBody(coverSize: CGSize) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SkeletonBlock(
                width: coverSize.width,
                height: coverSize.height,
                shape: .rounded(10)
            )

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 14, shape: .rounded(5))
                    SkeletonBlock(width: 136, height: 14, shape: .rounded(5))
                }
                .frame(minHeight: 37, alignment: .topLeading)

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        SkeletonBlock(width: 13, height: 13, shape: .rounded(3))
                        SkeletonBlock(width: 96, height: 12, shape: .capsule)
                    }

                    HStack {
                        SkeletonBlock(width: 58, height: 11, shape: .capsule)
                        Spacer(minLength: 6)
                        SkeletonBlock(width: 52, height: 11, shape: .capsule)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(minHeight: max(coverSize.height + 20, 108), alignment: .topLeading)
        .compactVideoResultSurface(cornerRadius: 20)
        .padding(.vertical, 6)
        .accessibilityLabel("正在加载视频")
    }
}

struct DynamicFeedSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SkeletonBlock(width: 36, height: 36, shape: .circle)
                SkeletonBlock(width: 132, height: 14, shape: .capsule)
                Spacer(minLength: 10)
                SkeletonBlock(width: 52, height: 11, shape: .capsule)
            }

            VStack(alignment: .leading, spacing: 7) {
                SkeletonBlock(height: 17, shape: .rounded(5))
                SkeletonBlock(width: 260, height: 17, shape: .rounded(5))
            }

            SkeletonAspectBlock(cornerRadius: 20)

            HStack(spacing: 10) {
                SkeletonBlock(height: 44, shape: .capsule)
                SkeletonBlock(height: 44, shape: .capsule)
                SkeletonBlock(height: 44, shape: .capsule)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.vertical, 16)
        .accessibilityLabel("正在加载动态")
    }
}

struct DynamicUniformGridSkeletonCard: View {
    let cardWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SkeletonBlock(
                height: DynamicUniformGridMetrics.mediaHeight(forCardWidth: cardWidth),
                shape: .rounded(0)
            )

            VStack(alignment: .leading, spacing: 5) {
                SkeletonBlock(height: 14, shape: .rounded(4))
                SkeletonBlock(width: max(cardWidth * 0.62, 60), height: 14, shape: .rounded(4))
            }
            .frame(height: DynamicUniformGridMetrics.headlineLineAreaHeight, alignment: .topLeading)
            .padding(.top, DynamicUniformGridMetrics.headlineTopPadding)
            .padding(.bottom, DynamicUniformGridMetrics.headlineBottomPadding)
            .padding(.horizontal, 10)

            HStack(spacing: 6) {
                SkeletonBlock(width: 18, height: 18, shape: .circle)
                SkeletonBlock(width: 64, height: 11, shape: .capsule)
                Spacer(minLength: 4)
                SkeletonBlock(width: 34, height: 11, shape: .capsule)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(width: cardWidth, alignment: .topLeading)
        .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel("正在加载动态")
    }
}

struct DynamicWaterfallSkeletonCard: View {
    let cardWidth: CGFloat
    let mediaAspectRatio: CGFloat

    private var mediaHeight: CGFloat {
        (max(cardWidth, 1) / max(mediaAspectRatio, 0.5)).rounded()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SkeletonBlock(height: mediaHeight, shape: .rounded(0))

            VStack(alignment: .leading, spacing: 5) {
                SkeletonBlock(height: 14, shape: .rounded(4))
                SkeletonBlock(width: max(cardWidth * 0.66, 60), height: 14, shape: .rounded(4))
            }
            .padding(.top, 9)
            .padding(.bottom, 6)
            .padding(.horizontal, 10)

            HStack(spacing: 6) {
                SkeletonBlock(width: 18, height: 18, shape: .circle)
                SkeletonBlock(width: 64, height: 11, shape: .capsule)
                Spacer(minLength: 4)
                SkeletonBlock(width: 34, height: 11, shape: .capsule)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(width: cardWidth, alignment: .topLeading)
        .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel("正在加载动态")
    }
}

struct LiveRoomSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonAspectBlock(aspectRatio: 16 / 10, cornerRadius: 16)
                .videoCardBorderedCover(cornerRadius: 16)

            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 14, shape: .rounded(5))
                    SkeletonBlock(width: 104, height: 14, shape: .rounded(5))
                }
                .frame(minHeight: 37, alignment: .topLeading)

                HStack(spacing: 6) {
                    SkeletonBlock(width: 14, height: 14, shape: .circle)
                    SkeletonBlock(width: 72, height: 12, shape: .capsule)
                    Spacer(minLength: 6)
                    SkeletonBlock(width: 46, height: 12, shape: .capsule)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
        .accessibilityLabel("正在加载直播间")
    }
}
