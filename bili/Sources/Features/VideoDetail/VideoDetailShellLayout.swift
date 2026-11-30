import CoreGraphics
import Foundation
import SwiftUI

/// 详情页播放器和内容区共享的几何模型。
///
/// 该类型不持有 View，也不触发状态写回。SwiftUI 内容区只消费
/// `contentTopInset`，UIKit surface 只消费 `playerFrame`，从而避免滚动时
/// 通过重建内容树反馈播放器高度。
@MainActor
struct VideoDetailShellLayout: Equatable {
    static let collapsedToolbarHeight: CGFloat = 54
    /// 暂停态播放器向上滑出屏幕后顶部系统导航栏收起态的默认高度（与 iOS 26/27 紧凑竖屏 `UINavigationBar` 一致，运行时优先采用实际导航栏高度）。
    static let pausedCollapsedBarHeight: CGFloat = 54

    let adaptiveMode: VideoDetailAdaptiveMode
    let playerStageFrame: CGRect
    let playerFrame: CGRect
    /// Scheduling canvas stays expanded while only the visible player window collapses.
    let danmakuCanvasSize: CGSize
    let contentFrame: CGRect
    let contentTopInset: CGFloat?
    let usesFullscreenLayout: Bool
    let usesDuoFoldedHorizontalBounds: Bool

    static func standardPlayerHeight(forWidth width: CGFloat) -> CGFloat {
        (max(width, 0) * 9 / 16).rounded()
    }

    static func supportsInteractiveCollapse(
        videoAspectRatio: CGFloat,
        isPlaybackActive: Bool = false
    ) -> Bool {
        videoAspectRatio > 0 && isPlaybackActive && (videoAspectRatio < 0.9
            || usesFullWidthAspectRatioVideo(videoAspectRatio: videoAspectRatio))
    }

    static func usesFullWidthAspectRatioVideo(videoAspectRatio: CGFloat) -> Bool {
        videoAspectRatio.isFinite && videoAspectRatio >= 1 && videoAspectRatio < 16.0 / 9
    }

    static func scrollContentMinimumHeight(
        viewportHeight: CGFloat,
        expandedPlayerHeight: CGFloat,
        minimumPlayerHeight: CGFloat
    ) -> CGFloat {
        max(viewportHeight, 0)
            + max(expandedPlayerHeight - minimumPlayerHeight, 0)
    }

    static func interactiveScrollMetrics(
        scrollOffset: CGFloat,
        expandedPlayerHeight: CGFloat,
        minimumPlayerHeight: CGFloat
    ) -> VideoDetailInteractiveScrollMetrics {
        VideoDetailInteractiveScrollMetrics(
            scrollOffset: scrollOffset,
            expandedPlayerHeight: expandedPlayerHeight,
            minimumPlayerHeight: minimumPlayerHeight
        )
    }

    static func expandedPlayerHeight(
        bounds: CGSize,
        videoAspectRatio: CGFloat
    ) -> CGFloat {
        let standard = standardPlayerHeight(forWidth: bounds.width)
        if usesFullWidthAspectRatioVideo(videoAspectRatio: videoAspectRatio) {
            return max(bounds.width, 0) / videoAspectRatio
        }
        guard videoAspectRatio < 0.9 else { return standard }
        let proposed = max(bounds.height * 0.65, bounds.width)
        let maximum = max(standard, bounds.height * 0.72)
        return max(standard, min(proposed, maximum))
    }

    static func minimumPlayerHeight(
        forWidth width: CGFloat,
        isPlaybackActive _: Bool,
        videoAspectRatio _: CGFloat = 16.0 / 9
    ) -> CGFloat {
        standardPlayerHeight(forWidth: width)
    }

    static func resolvedPlayerHeight(
        bounds: CGSize,
        videoAspectRatio: CGFloat,
        currentPlayerHeight: CGFloat?,
        isPlaybackActive: Bool
    ) -> CGFloat {
        let expanded = expandedPlayerHeight(
            bounds: bounds,
            videoAspectRatio: videoAspectRatio
        )
        let minimum = minimumPlayerHeight(
            forWidth: bounds.width,
            isPlaybackActive: isPlaybackActive,
            videoAspectRatio: videoAspectRatio
        )
        return max(minimum, min(currentPlayerHeight ?? expanded, expanded))
    }

    /// - Parameter fullscreenContentFrameSize: 全屏布局（横屏/竖屏全屏）时内容区
    ///   沿用的上一次嵌入布局尺寸。内容区在全屏下不可见（移到屏幕下方、透明），
    ///   尺寸冻结可以避免其中的 UIKit 评论表在旋转时经历宽度变化——宽度一变，
    ///   表格就会清空全部行高缓存并 `reloadData`，回到竖屏后只剩 96pt 估算几何，
    ///   偏移映射失真、出现大段空洞。`nil` 退回随转场缩放的旧行为。
    static func resolve(
        bounds: CGRect,
        safeAreaTop: CGFloat,
        safeAreaBottom: CGFloat = 0,
        safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0,
        videoAspectRatio: CGFloat,
        currentPlayerHeight: CGFloat?,
        isPlaybackActive: Bool,
        isLandscape: Bool,
        isPortraitFullscreen: Bool,
        fullscreenContentFrameSize: CGSize? = nil,
        horizontalSizeClass: UserInterfaceSizeClass? = nil
    ) -> Self {
        let usesFullscreenLayout = isLandscape || isPortraitFullscreen
        let adaptiveMode = AdaptiveLayoutPolicy.videoDetailMode(
            containerSize: bounds.size,
            horizontalSizeClass: horizontalSizeClass,
            isFullscreenActive: usesFullscreenLayout,
            adaptiveEnabled: true
        )

        if usesFullscreenLayout {
            let frozenContentSize = fullscreenContentFrameSize ?? bounds.size
            return Self(
                adaptiveMode: .fullscreen,
                playerStageFrame: bounds,
                playerFrame: bounds,
                danmakuCanvasSize: bounds.size,
                contentFrame: CGRect(
                    x: bounds.minX,
                    y: bounds.maxY,
                    width: frozenContentSize.width,
                    height: max(frozenContentSize.height, 1)
                ),
                contentTopInset: nil,
                usesFullscreenLayout: true,
                usesDuoFoldedHorizontalBounds: false
            )
        }

        if adaptiveMode == .twoColumnSplit {
            let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: bounds.width)
            let availableStageHeight = max(bounds.height, 220)
            let clampedAspect = (videoAspectRatio.isFinite && videoAspectRatio > 0)
                ? min(max(videoAspectRatio, 0.72), 2.35)
                : (16.0 / 9.0)
            let idealPlayerHeight = (split.playerColumnWidth / clampedAspect).rounded()
            let playerHeight = min(availableStageHeight, max(idealPlayerHeight, 220))
            let playerY = bounds.minY + max((availableStageHeight - playerHeight) / 2, 0).rounded()
            let playerFrame = CGRect(
                x: bounds.minX,
                y: playerY,
                width: split.playerColumnWidth,
                height: playerHeight
            )
            let playerStageFrame = CGRect(
                x: bounds.minX,
                y: bounds.minY,
                width: split.playerColumnWidth,
                height: bounds.height
            )
            let contentFrame = CGRect(
                x: bounds.minX + split.playerColumnWidth,
                y: bounds.minY,
                width: split.contentColumnWidth,
                height: max(bounds.height, 0)
            )
            return Self(
                adaptiveMode: .twoColumnSplit,
                playerStageFrame: playerStageFrame,
                playerFrame: playerFrame,
                danmakuCanvasSize: playerFrame.size,
                contentFrame: contentFrame,
                contentTopInset: 0,
                usesFullscreenLayout: false,
                usesDuoFoldedHorizontalBounds: false
            )
        }

        let duoFoldedBounds = AdaptiveLayoutPolicy.duoFoldedContentHorizontalBounds(
            containerBounds: bounds,
            safeAreaInsets: EdgeInsets(
                top: safeAreaTop,
                leading: safeAreaLeading,
                bottom: safeAreaBottom,
                trailing: safeAreaTrailing
            )
        )
        let stageMinX = duoFoldedBounds?.minX ?? bounds.minX
        let stageWidth = duoFoldedBounds?.width ?? bounds.width
        let stageBoundsSize = CGSize(width: stageWidth, height: bounds.height)

        let expandedHeight = expandedPlayerHeight(
            bounds: stageBoundsSize,
            videoAspectRatio: videoAspectRatio
        )
        let playerHeight = resolvedPlayerHeight(
            bounds: stageBoundsSize,
            videoAspectRatio: videoAspectRatio,
            currentPlayerHeight: currentPlayerHeight,
            isPlaybackActive: isPlaybackActive
        )
        let playerFrame = CGRect(
            x: stageMinX,
            y: bounds.minY + max(0, safeAreaTop),
            width: stageWidth,
            height: max(playerHeight, 0)
        )
        return Self(
            adaptiveMode: .compactStacked,
            playerStageFrame: playerFrame,
            playerFrame: playerFrame,
            danmakuCanvasSize: CGSize(
                width: stageWidth,
                height: expandedHeight
            ),
            contentFrame: CGRect(
                x: stageMinX,
                y: bounds.minY + max(0, safeAreaTop),
                width: stageWidth,
                height: max(bounds.height - max(0, safeAreaTop), 0)
            ),
            contentTopInset: expandedHeight,
            usesFullscreenLayout: false,
            usesDuoFoldedHorizontalBounds: duoFoldedBounds != nil
        )
    }
}

@MainActor
struct VideoDetailInteractiveScrollMetrics: Equatable {
    let scrollOffset: CGFloat
    let collapseOffset: CGFloat
    let contentOffset: CGFloat
    let collapseDistance: CGFloat

    init(
        scrollOffset: CGFloat,
        expandedPlayerHeight: CGFloat,
        minimumPlayerHeight: CGFloat
    ) {
        let normalizedScrollOffset = max(scrollOffset, 0)
        let expandedHeight = max(expandedPlayerHeight, 0)
        let minimumHeight = min(max(minimumPlayerHeight, 0), expandedHeight)
        let distance = max(expandedHeight - minimumHeight, 0)
        self.scrollOffset = normalizedScrollOffset
        collapseOffset = min(normalizedScrollOffset, distance)
        contentOffset = max(normalizedScrollOffset - distance, 0)
        collapseDistance = distance
    }

    var isPlayerCollapsed: Bool {
        collapseOffset >= collapseDistance - 0.5
    }
}

/// 借鉴 PiliPlus 播放页的「单一外层联动 + 播放器原比例上滑推出 + 顶部 44pt 继续播放收起栏」纯几何与吸附规则。
///
/// 与播放态高视频折叠共用同一套内容区本地坐标系（`y = 0` 对齐顶部安全区下沿 `safeAreaTop`）：
/// - `restingTopY`：播放器自然展开时的底部位置（等于当前播放器高度）；
/// - `minimumTopY`：最远可上移到的底部位置（暂停态为 `pausedCollapsedBarHeight` 即 `44pt`，播放态高视频折叠为 `standardPlayerHeight`）；
/// - `standardPlayerHeight`：标准 16:9 播放器高度，用于计算 `collapsedHeaderRatio`（竖屏高视频暂停时先缩至 16:9 再开始渐显顶栏，与 PiliPlus 一致）；
/// - `outerOffset`：外层滚动量，范围 `[0, maxTravel]`；
/// - 暂停态上滑期间播放器始终保持原始高度不缩放变形，仅在裁剪窗内向上滑出屏幕顶部，
///   同时顶部状态栏背景按 `collapsedHeaderRatio` 从纯黑平滑过渡到页面背景色，并在 `>= 0.5` 时自动反色。
@MainActor
struct VideoDetailContentSheetConfiguration: Equatable {
    var restingTopY: CGFloat = 0
    var minimumTopY: CGFloat = 0
    var standardPlayerHeight: CGFloat = 0
    /// 顶部状态栏安全区高度（仅 `isCompactStacked` 下有效）：用于让暂停态内容区延展至屏幕顶部 `y = 0`
    /// 并同步施加 `contentInset.top = topSafeArea + minimumTopY`，驱动系统原生 `.hard` `topEdgeEffect`。
    var topSafeArea: CGFloat = 0
    var isPausedCoverMode: Bool = false
    var isCompactStacked: Bool = false

    var maxTravel: CGFloat {
        max(restingTopY - minimumTopY, 0)
    }

    /// 暂停态下为系统 `.hard` 顶部边缘效果（状态栏 + 系统导航栏）预留的内层滚动视图顶部内边距。
    var pausedTopBarContentInset: CGFloat {
        guard isCompactStacked, isPausedCoverMode, minimumTopY > 0.5 else { return 0 }
        return max(topSafeArea, 0) + minimumTopY
    }

    func sheetTopY(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        let clamped = min(max(outerOffset, 0), maxTravel)
        return max(minimumTopY, restingTopY - clamped)
    }

    func coverOffset(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        guard isPausedCoverMode else { return 0 }
        return min(max(outerOffset, 0), maxTravel)
    }

    /// 顶部系统导航栏收起态与状态栏过渡比例（`0.0 ... 1.0`）。
    /// 对标 PiliPlus `scrollRatio`：横屏视频从 `restingTopY -> minimumTopY` 全程线性过渡；
    /// 竖屏高视频暂停后先滑出超过 16:9 高度的部分（`ratio == 0`），进入最后 `16:9 -> minimumTopY` 区间再线性过渡。
    func collapsedHeaderRatio(forOuterOffset outerOffset: CGFloat) -> CGFloat {
        guard isCompactStacked, isPausedCoverMode, maxTravel > 0.5 else {
            return 0
        }
        let visibleHeight = sheetTopY(forOuterOffset: outerOffset)
        let referenceHeight = standardPlayerHeight > minimumTopY + 1 ? standardPlayerHeight : restingTopY
        let fadeStartHeight = max(min(restingTopY, referenceHeight), minimumTopY + 1)
        let span = max(fadeStartHeight - minimumTopY, 1)
        return min(max((fadeStartHeight - visibleHeight) / span, 0), 1)
    }

    /// 当顶部抵顶（进入 `>= 0.98`、退出 `< 0.85` 带滞回）时统一切换自适应状态栏文字色与系统导航栏，
    /// 保证 120Hz 上滑运动全程零 SwiftUI / `RootTabView` / `UINavigationBar` 同步重建。
    func usesAdaptiveStatusBarStyle(
        forOuterOffset outerOffset: CGFloat,
        currentlyActive: Bool = false
    ) -> Bool {
        usesCollapsedToolbar(forOuterOffset: outerOffset, currentlyVisible: currentlyActive)
    }

    /// 当顶部抵顶收起（进入 `>= 0.98`、下拉退出 `< 0.85`）时展示系统导航栏 `.toolbar` 按钮并放开导航栏触摸命中，
    /// 避免上滑途中在高速减速阶段同步挂载液态玻璃按钮与 `.hard` 管线造成掉帧。
    func usesCollapsedToolbar(
        forOuterOffset outerOffset: CGFloat,
        currentlyVisible: Bool = false
    ) -> Bool {
        let ratio = collapsedHeaderRatio(forOuterOffset: outerOffset)
        return currentlyVisible ? ratio >= 0.85 : ratio >= 0.98
    }
}

@MainActor
enum VideoDetailContentSheetPolicy {
    /// 计算松手时的吸附目标 `outerOffset`：
    /// - 快滑（`|velocityY| > 0.25`）一滑到底收起为 44pt 顶栏，或一拉全露完整播放器；
    /// - 轻放松手停在原地并在 12pt 边缘磁吸贴齐。
    static func snapTargetOffset(
        currentOffset: CGFloat,
        velocityY: CGFloat,
        maxTravel: CGFloat,
        isPausedCoverMode: Bool
    ) -> CGFloat {
        guard maxTravel > 0.5 else { return 0 }
        let clamped = min(max(currentOffset, 0), maxTravel)
        guard isPausedCoverMode else {
            return clamped
        }
        if velocityY > 0.25 { return maxTravel }
        if velocityY < -0.25 { return 0 }
        if clamped < 12 { return 0 }
        if maxTravel - clamped < 12 { return maxTravel }
        return clamped
    }

    /// 纵向内容滚动容器（外层嵌套 `UIScrollView`、简介 `UIScrollView`、评论 `UITableView`）的手势方向判定：
    /// 水平分量大于垂直分量时立即让出，保证全局右滑返回与横向切 Tab 零竞争，同时无需让纵向滚动等待系统全屏返回手势超时失败。
    static func shouldBeginVerticalPan(velocity: CGPoint, translation: CGPoint) -> Bool {
        if abs(velocity.x) > abs(velocity.y), abs(velocity.x) > 1 {
            return false
        }
        if abs(translation.x) > abs(translation.y), abs(translation.x) > 1 {
            return false
        }
        return true
    }
}

/// 暂停态下简介/评论页手动覆盖视频的轻量状态记录（供模型层查询与单测验证）。
@MainActor
struct VideoDetailPausedContentCoverState: Equatable {
    private(set) var coverOffset: CGFloat = 0

    mutating func reset() {
        coverOffset = 0
    }

    mutating func handlePlaybackPaused() {
        coverOffset = 0
    }

    @discardableResult
    mutating func handlePlaybackResumed() -> CGFloat {
        let previous = coverOffset
        coverOffset = 0
        return previous
    }

    @discardableResult
    mutating func updateCoverOffset(_ nextOffset: CGFloat, maxCoverDistance: CGFloat) -> Bool {
        let clamped = min(max(nextOffset, 0), max(maxCoverDistance, 0))
        let changed = abs(clamped - coverOffset) > 0.01
        coverOffset = clamped
        return changed
    }
}
