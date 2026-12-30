import Foundation
import SwiftUI
import UIKit

nonisolated enum LoadingState: Equatable, Hashable {
    case idle, loading, loaded
    case failed(String)
    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

nonisolated enum LoadingPresentationPolicy {
    static let minimumIndicatorDelay: Duration = .milliseconds(300)
    static func shouldPresentIndicator(after elapsed: Duration) -> Bool { elapsed >= minimumIndicatorDelay }
}

nonisolated enum ContentStateCanvasStyle: Equatable, Hashable, Sendable {
    case grouped
    case standard
}

extension EnvironmentValues {
    @Entry var contentStateCanvasStyle: ContentStateCanvasStyle = .grouped
}

extension View {
    func contentStateCanvasStyle(_ style: ContentStateCanvasStyle) -> some View {
        environment(\.contentStateCanvasStyle, style)
    }
}

nonisolated enum ContentStateSurfacePolicy {
    static let minimumRetryButtonHeight: CGFloat = 44

    static func surfaceOpacity(highContrast: Bool, reduceTransparency: Bool) -> Double {
        (highContrast || reduceTransparency) ? 1.0 : 0.78
    }

    static func surfaceUIColor(for canvasStyle: ContentStateCanvasStyle) -> UIColor {
        switch canvasStyle {
        case .grouped: .secondarySystemGroupedBackground
        case .standard: .secondarySystemBackground
        }
    }
}

struct BiliContentStateSurface<Actions: View>: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.contentStateCanvasStyle) private var canvasStyle
    let title, message, systemImage: String
    let tint: Color
    var horizontalMargin: CGFloat = 0
    var maxWidth: CGFloat? = AdaptiveLayoutPolicy.singleColumnFeedMaxWidth
    let actions: Actions
    init(
        title: String, message: String, systemImage: String, tint: Color,
        horizontalMargin: CGFloat = 0,
        maxWidth: CGFloat? = AdaptiveLayoutPolicy.singleColumnFeedMaxWidth,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.tint = tint
        self.horizontalMargin = horizontalMargin
        self.maxWidth = maxWidth
        self.actions = actions()
    }
    var body: some View {
        let highContrast = colorSchemeContrast == .increased
        let opacity = ContentStateSurfacePolicy.surfaceOpacity(
            highContrast: highContrast, reduceTransparency: reduceTransparency)
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                Image(systemName: systemImage).font(.system(size: 28, weight: .semibold)).foregroundStyle(tint).frame(
                    width: 46, height: 46
                ).background(Color(.tertiarySystemFill), in: Circle()).accessibilityHidden(true)
                VStack(spacing: 5) {
                    Text(title).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.center)
                    Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(
                        horizontal: false, vertical: true)
                }
            }.accessibilityElement(children: .combine)
            actions
        }.frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 24).background(
            Color(ContentStateSurfacePolicy.surfaceUIColor(for: canvasStyle)).opacity(opacity)
        ).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(
                Color(.separator).opacity(highContrast ? 0.36 : 0.12), lineWidth: highContrast ? 1.0 : 0.6)
        }
        .frame(maxWidth: maxWidth ?? .infinity)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, horizontalMargin)
    }
}

struct DelayedLoadingContent<Content: View>: View {
    @State private var isVisible = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        ZStack {
            Color.clear.frame(height: 1).accessibilityHidden(true)
            if isVisible { content() }
        }.task {
            isVisible = false
            do { try await Task.sleep(for: LoadingPresentationPolicy.minimumIndicatorDelay) } catch { return }
            guard !Task.isCancelled else { return }
            isVisible = true
        }
    }
}

struct ErrorStateView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let title: String
    let message: String
    var horizontalMargin: CGFloat = 0
    var retry: (() -> Void)?
    var body: some View {
        BiliContentStateSurface(
            title: title, message: message, systemImage: "exclamationmark.triangle", tint: .orange,
            horizontalMargin: horizontalMargin
        ) {
            if let retry {
                Button {
                    Haptics.light()
                    retry()
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 14)
                        .frame(minHeight: ContentStateSurfacePolicy.minimumRetryButtonHeight)
                }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .tint(appTintColor)
            }
        }
    }
}

struct EmptyStateView: View {
    let title, systemImage, message: String
    var horizontalMargin: CGFloat = 0
    var body: some View {
        BiliContentStateSurface(
            title: title, message: message, systemImage: systemImage, tint: .secondary,
            horizontalMargin: horizontalMargin)
    }
}

struct InlineLoadingStateView: View {
    var title: String
    var systemImage = "arrow.triangle.2.circlepath"
    var body: some View {
        DelayedLoadingContent {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Label(title, systemImage: systemImage).labelStyle(.titleOnly).font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 12).accessibilityLabel(title)
        }
    }
}

struct InitialContentLoadingView: View {
    let title: String
    var topPadding: CGFloat = 96
    var body: some View {
        InlineLoadingStateView(title: title).frame(maxWidth: .infinity).padding(.top, topPadding).allowsHitTesting(
            false)
    }
}

struct BiliMediaPlaceholder: View {
    enum Style: Equatable {
        case video, image
        var systemImage: String { self == .video ? "play.rectangle.fill" : "photo.fill" }
    }
    var style: Style = .video
    var phase: RemoteImageLoadingPhase = .loading
    var showsSpinner = false
    var iconSize: CGFloat = 20
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(.tertiarySystemFill).opacity(0.74), Color(.secondarySystemFill).opacity(0.52)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                Circle().fill(Color(.systemBackground).opacity(0.46)).frame(
                    width: iconSize * 2.05, height: iconSize * 2.05)
                Image(systemName: phase == .failed ? "exclamationmark.triangle.fill" : style.systemImage).font(
                    .system(size: iconSize, weight: .semibold)
                ).foregroundStyle(phase == .failed ? Color.orange : Color.secondary.opacity(0.72))
            }
            if phase == .failed {
                Text("加载失败").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8)
                    .padding(.vertical, 3).background(Color(.systemBackground).opacity(0.54), in: Capsule()).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom
                    ).padding(.bottom, 9)
            }
            if showsSpinner, phase != .failed {
                DelayedLoadingContent {
                    ProgressView().controlSize(.small).tint(.secondary).frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing
                    ).padding(10)
                }
            }
        }.accessibilityLabel(
            phase == .failed ? (style == .video ? "视频封面加载失败" : "图片加载失败") : (style == .video ? "正在加载视频封面" : "正在加载图片"))
    }
}

nonisolated enum SkeletonShimmerPolicy {
    static let minOpacity: Double = 0.55
    static let maxOpacity: Double = 0.92
    static let cycleDuration: TimeInterval = 1.15
    static func shouldAnimate(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
    static func restingOpacity(reduceMotion: Bool) -> Double {
        reduceMotion ? 1.0 : maxOpacity
    }
}

struct SkeletonLoadingContainer<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathingDim = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .opacity(
                SkeletonShimmerPolicy.shouldAnimate(reduceMotion: reduceMotion)
                    ? (isBreathingDim ? SkeletonShimmerPolicy.minOpacity : SkeletonShimmerPolicy.maxOpacity)
                    : SkeletonShimmerPolicy.restingOpacity(reduceMotion: true)
            )
            .task(id: reduceMotion) {
                guard SkeletonShimmerPolicy.shouldAnimate(reduceMotion: reduceMotion) else {
                    isBreathingDim = false
                    return
                }
                isBreathingDim = false
                withAnimation(
                    .easeInOut(duration: SkeletonShimmerPolicy.cycleDuration).repeatForever(autoreverses: true)
                ) {
                    isBreathingDim = true
                }
            }
            .onDisappear { isBreathingDim = false }
    }
}

struct SkeletonBlock: View {
    enum Shape {
        case rounded(CGFloat)
        case capsule
        case circle
    }
    var width: CGFloat?
    var height: CGFloat
    var shape: Shape = .rounded(8)
    var body: some View { block.frame(width: width, height: height).accessibilityHidden(true) }
    @ViewBuilder private var block: some View {
        let fill = Color(.tertiarySystemFill).opacity(0.64)
        switch shape {
        case .rounded(let radius): RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
        case .capsule: Capsule().fill(fill)
        case .circle: Circle().fill(fill)
        }
    }
}

struct SkeletonAspectBlock: View {
    var aspectRatio: CGFloat = 16 / 9
    var cornerRadius: CGFloat = 12
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color(.tertiarySystemFill).opacity(0.64))
            .aspectRatio(aspectRatio, contentMode: .fit).frame(maxWidth: .infinity).accessibilityHidden(true)
    }
}

struct VideoFeedSkeletonCard: View {
    enum Style {
        case singleColumn
        case borderedSingleColumn(coverSize: CGSize, includesVerticalPadding: Bool = true)
        case grid
        case borderedGrid
    }
    let style: Style
    var coverAspectRatio: CGFloat = VideoCoverAspectRatio.defaultValue.ratio
    var body: some View {
        switch style {
        case .singleColumn:
            VStack(alignment: .leading, spacing: 8) {
                SkeletonAspectBlock(aspectRatio: coverAspectRatio, cornerRadius: 16)
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 17, shape: .rounded(5))
                    HStack(spacing: 6) {
                        SkeletonBlock(width: 13, height: 13, shape: .rounded(3))
                        SkeletonBlock(width: 88, height: 12, shape: .capsule)
                        Spacer(minLength: 8)
                        SkeletonBlock(width: 78, height: 12, shape: .capsule)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.top, 9).padding(.bottom, 14)
                .accessibilityLabel("正在加载视频")
        case .grid:
            VStack(alignment: .leading, spacing: 8) {
                SkeletonAspectBlock(aspectRatio: coverAspectRatio, cornerRadius: 15)
                VStack(alignment: .leading, spacing: 5) {
                    twoLineTitleSkeleton(trailingWidth: 104)
                    HStack(spacing: 5) {
                        SkeletonBlock(width: 14, height: 14, shape: .rounded(3))
                        SkeletonBlock(width: 82, height: 12, shape: .capsule)
                        Spacer(minLength: 6)
                        SkeletonBlock(width: 40, height: 12, shape: .capsule)
                    }
                }.padding(.horizontal, 2)
            }.frame(maxWidth: .infinity, alignment: .topLeading).accessibilityLabel("正在加载视频")
        case .borderedGrid:
            VStack(alignment: .leading, spacing: 8) {
                SkeletonAspectBlock(aspectRatio: coverAspectRatio, cornerRadius: 16).videoCardBorderedCover(
                    cornerRadius: 16)
                VStack(alignment: .leading, spacing: 5) {
                    twoLineTitleSkeleton(trailingWidth: 104)
                    HStack(spacing: 5) {
                        SkeletonBlock(width: 14, height: 14, shape: .rounded(3))
                        SkeletonBlock(width: 82, height: 12, shape: .capsule)
                        Spacer(minLength: 6)
                        SkeletonBlock(width: 40, height: 12, shape: .capsule)
                    }
                }.padding(.horizontal, 10).padding(.bottom, 10)
            }.frame(maxWidth: .infinity, alignment: .topLeading).videoCardBorderedSurface(
                cornerRadius: 16, showsShadow: false, usesGroupedSurface: true
            ).accessibilityLabel("正在加载视频")
        case .borderedSingleColumn(let coverSize, let includesVerticalPadding):
            HStack(alignment: .top, spacing: 12) {
                SkeletonBlock(width: coverSize.width, height: coverSize.height, shape: .rounded(10))
                VStack(alignment: .leading, spacing: 8) {
                    twoLineTitleSkeleton(trailingWidth: 136)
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
                }.frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
            }.padding(10).frame(maxWidth: .infinity, alignment: .topLeading).frame(
                minHeight: max(coverSize.height + 20, 108), alignment: .topLeading
            ).compactVideoResultSurface(cornerRadius: 20).padding(.vertical, includesVerticalPadding ? 6 : 0)
                .accessibilityLabel("正在加载视频")
        }
    }
    private func twoLineTitleSkeleton(trailingWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SkeletonBlock(height: 14, shape: .rounded(5))
            SkeletonBlock(width: trailingWidth, height: 14, shape: .rounded(5))
        }.frame(minHeight: 37, alignment: .topLeading)
    }
}

struct DynamicFeedSkeletonCard: View {
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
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
            SkeletonAspectBlock(aspectRatio: videoCoverAspectRatio.ratio, cornerRadius: 20)
            HStack(spacing: 10) {
                SkeletonBlock(height: 44, shape: .capsule)
                SkeletonBlock(height: 44, shape: .capsule)
                SkeletonBlock(height: 44, shape: .capsule)
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.vertical, 16).accessibilityLabel("正在加载动态")
    }
}

struct DynamicGridSkeletonCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let cardWidth, mediaHeight: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SkeletonBlock(height: mediaHeight, shape: .rounded(0))
            VStack(alignment: .leading, spacing: DynamicGridCardMetrics.titleToMetadataSpacing) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 14, shape: .rounded(4))
                    SkeletonBlock(width: max(cardWidth * 0.64, 60), height: 14, shape: .rounded(4))
                }.frame(
                    height: DynamicGridCardMetrics.headlineLineAreaHeight(for: dynamicTypeSize), alignment: .topLeading)
                HStack(spacing: DynamicGridCardMetrics.metadataItemSpacing) {
                    SkeletonBlock(width: DynamicGridCardMetrics.authorBadgeSize, height: 8, shape: .rounded(2))
                    SkeletonBlock(width: 64, height: 11, shape: .capsule)
                    Spacer(minLength: 4)
                    SkeletonBlock(width: 34, height: 11, shape: .capsule)
                }.frame(minHeight: DynamicGridCardMetrics.metadataRowHeight(for: dynamicTypeSize))
            }.padding(.top, DynamicGridCardMetrics.coverToTitleSpacing).padding(
                .horizontal, DynamicGridCardMetrics.contentInset
            ).padding(.bottom, DynamicGridCardMetrics.contentInset)
        }.frame(width: cardWidth, alignment: .topLeading).videoCardBorderedSurface(
            cornerRadius: 16, showsShadow: false, usesGroupedSurface: true
        ).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).accessibilityLabel("正在加载动态")
    }
}

struct LiveRoomSkeletonCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SkeletonAspectBlock(aspectRatio: 16 / 9, cornerRadius: 16).videoCardBorderedCover(cornerRadius: 16)
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 5) {
                    SkeletonBlock(height: 14, shape: .rounded(5))
                    SkeletonBlock(width: 104, height: 14, shape: .rounded(5))
                }.frame(minHeight: 37, alignment: .topLeading)
                SkeletonBlock(width: 86, height: 12, shape: .capsule)
            }.padding(.horizontal, 10).padding(.bottom, 10)
        }.frame(maxWidth: .infinity, alignment: .topLeading).videoCardBorderedSurface(
            cornerRadius: 16, showsShadow: false, usesGroupedSurface: true
        ).accessibilityLabel("正在加载直播间")
    }
}

struct CommentLoadingSkeletonList: View {
    var count = 4
    var body: some View {
        SkeletonLoadingContainer {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    CommentLoadingSkeletonRow().padding(.vertical, 12)
                    if index != count - 1 { Divider().padding(.leading, 50) }
                }
            }
        }.accessibilityLabel("正在加载评论")
    }
}

struct CommentLoadingSkeletonRow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SkeletonBlock(width: 40, height: 40, shape: .circle)
            VStack(alignment: .leading, spacing: 7) {
                SkeletonBlock(height: 13, shape: .capsule).frame(maxWidth: 104, alignment: .leading)
                SkeletonBlock(height: 14, shape: .rounded(5))
                SkeletonBlock(height: 14, shape: .rounded(5))
                    .frame(maxWidth: 230, alignment: .leading)
                    .padding(.trailing, 36)
                HStack(spacing: 12) {
                    SkeletonBlock(width: 52, height: 10, shape: .capsule)
                    SkeletonBlock(width: 38, height: 10, shape: .capsule)
                }.padding(.top, 2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
