import Combine
import SwiftUI
import UIKit

nonisolated enum AppSheetPresentationKind: Equatable, Sendable {
    case shortContent
    case mediumOrLarge
    case detailContent
}

nonisolated enum AppSheetWideMode: Equatable, Sendable {
    case sheet
    case popover
    case inspector
}

nonisolated enum AppNonVideoWideSizing: Equatable, Sendable {
    case form
    case page
}

nonisolated struct AppVideoSheetContext: Equatable, Sendable {
    let adaptiveMode: VideoDetailAdaptiveMode
    let horizontalSizeClassIsRegular: Bool
    let usesDuoFoldedHorizontalBounds: Bool
    let usesFullscreenLayout: Bool
    let containerWidth: CGFloat
    let containerHeight: CGFloat
    let playerBottomY: CGFloat
    let playerCenterX: CGFloat
    let videoAspectRatio: CGFloat
    var splitCommentsWidth: CGFloat = 0
    var splitPlayerColumnWidth: CGFloat = 0
    var bottomSafeAreaInset: CGFloat = 0
    var isDuoDisplay: Bool = false
    var isPortraitFeedPresentationActive: Bool = false

    static let defaultCompact = AppVideoSheetContext(
        adaptiveMode: .compactStacked,
        horizontalSizeClassIsRegular: false,
        usesDuoFoldedHorizontalBounds: false,
        usesFullscreenLayout: false,
        containerWidth: 393,
        containerHeight: 852,
        playerBottomY: 0,
        playerCenterX: 196.5,
        videoAspectRatio: 16.0 / 9.0
    )

    var isPortraitVideo: Bool {
        videoAspectRatio > 0 && videoAspectRatio < AppSheetSizingPolicy.portraitVideoAspectThreshold
    }

    var requiresDualDetentForBelowVideoEdgeAttachment: Bool {
        horizontalSizeClassIsRegular || usesDuoFoldedHorizontalBounds || isDuoDisplay
    }

    var belowVideoDetentHeight: CGFloat? {
        guard !usesFullscreenLayout, adaptiveMode == .compactStacked else {
            return nil
        }
        return AppSheetSizingPolicy.belowVideoDetentHeight(
            containerHeight: containerHeight,
            playerBottomY: playerBottomY,
            videoAspectRatio: videoAspectRatio,
            usesRegularFloatingSheet: horizontalSizeClassIsRegular,
            usesDuoOuterFloatingSheet: !horizontalSizeClassIsRegular && requiresDualDetentForBelowVideoEdgeAttachment
        )
    }

    /// 竖屏视频（以及竖屏「视频流」模式下的横/竖屏视频）以 bottom sheet 展示时的单一固定高度占比（屏幕高度的 65%）。
    /// 当竖屏视频已缩小至顶部区域、下方空间足够贴合视频下缘时（`belowVideoDetentHeight != nil`），
    /// 优先按视频下缘精准定位以避免顶部留白；横屏全屏（`containerWidth >= containerHeight`）与横屏双栏 `.inspector` 模式不受此限制。
    var portraitVideoSheetMaxFraction: CGFloat? {
        guard wideMode == .sheet, belowVideoDetentHeight == nil else {
            return nil
        }
        if isPortraitVideo {
            return AppSheetSizingPolicy.portraitVideoSheetMaxFraction
        }
        if isPortraitFeedPresentationActive, containerHeight > containerWidth {
            return AppSheetSizingPolicy.portraitVideoSheetMaxFraction
        }
        return nil
    }

    var wideMode: AppSheetWideMode {
        AppSheetSizingPolicy.resolveVideoSheetPresentation(
            adaptiveMode: adaptiveMode,
            horizontalSizeClassIsRegular: horizontalSizeClassIsRegular,
            usesDuoFoldedHorizontalBounds: usesDuoFoldedHorizontalBounds,
            usesFullscreenLayout: usesFullscreenLayout,
            videoAspectRatio: videoAspectRatio
        )
    }

    var popoverWidth: CGFloat {
        AppSheetSizingPolicy.widePopoverWidth(containerWidth: containerWidth)
    }

    var inspectorWidth: CGFloat {
        AppSheetSizingPolicy.inspectorWidth(containerWidth: containerWidth)
    }

    var resolvedSplitCommentsWidth: CGFloat {
        if splitCommentsWidth.isFinite, splitCommentsWidth >= 300 {
            return splitCommentsWidth
        }
        return AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(
            totalWidth: max(containerWidth, AdaptiveLayoutPolicy.videoDetailSplitMinWidth)
        ).contentColumnWidth
    }

    var resolvedSplitPlayerColumnWidth: CGFloat {
        if splitPlayerColumnWidth.isFinite, splitPlayerColumnWidth >= 360 {
            return splitPlayerColumnWidth
        }
        if containerWidth.isFinite,
           containerWidth > 0,
           splitCommentsWidth.isFinite,
           splitCommentsWidth >= 300,
           containerWidth - splitCommentsWidth >= 360
        {
            return containerWidth - splitCommentsWidth
        }
        return AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(
            totalWidth: max(containerWidth, AdaptiveLayoutPolicy.videoDetailSplitMinWidth)
        ).playerColumnWidth
    }
}

private struct AppVideoSheetContextEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppVideoSheetContext = .defaultCompact
}

extension EnvironmentValues {
    var appVideoSheetContext: AppVideoSheetContext {
        get { self[AppVideoSheetContextEnvironmentKey.self] }
        set { self[AppVideoSheetContextEnvironmentKey.self] = newValue }
    }

    @Entry var appAdaptiveVideoSheetManagedDetents = false
    @Entry var usesSplitCommentsTopBarChrome = false
    @Entry var isSplitPlayerSelectionSheet = false
    @Entry var isSplitPlayerTwoColumnGridEnabled = false
    @Entry var appManagedStackedBelowVideoSheetSpec: AppStackedBelowVideoSheetSpec? = nil
    @Entry var appManagedStackedBelowVideoSelectionBox: AppManagedSheetDetentSelectionBox? = nil
}

@MainActor final class AppManagedSheetDetentSelectionBox: ObservableObject {
    @Published var selectedDetent: PresentationDetent?
    init(selectedDetent: PresentationDetent? = nil) {
        self.selectedDetent = selectedDetent
    }
}

private struct AppManagedStackedBelowVideoDetentsChildModifier: ViewModifier {
    @Environment(\.appManagedStackedBelowVideoSheetSpec) private var spec
    @Environment(\.appManagedStackedBelowVideoSelectionBox) private var selectionBox

    func body(content: Content) -> some View {
        if let spec {
            let selectionBinding = Binding<PresentationDetent>(
                get: {
                    if let current = selectionBox?.selectedDetent, spec.detents.contains(current) {
                        return current
                    }
                    return spec.initialDetent
                },
                set: { nextValue in
                    selectionBox?.selectedDetent = nextValue
                }
            )
            content
                .presentationDetents(spec.detents, selection: selectionBinding)
                .presentationContentInteraction(.scrolls)
        } else {
            content
        }
    }
}

extension View {
    func applyManagedStackedBelowVideoDetents() -> some View {
        modifier(AppManagedStackedBelowVideoDetentsChildModifier())
    }
}

nonisolated struct AppSplitPlayerSelectionSheetSpec: Equatable, Sendable {
    let usesTwoColumnGrid: Bool
    let targetWidth: CGFloat
    let restingHeight: CGFloat
    let expandedHeight: CGFloat

    var restingDetent: PresentationDetent { .height(restingHeight) }

    var expandedDetent: PresentationDetent { .height(expandedHeight) }

    var detents: Set<PresentationDetent> {
        if abs(expandedHeight - restingHeight) >= 1 {
            return [.height(restingHeight), .height(expandedHeight)]
        }
        return [.height(restingHeight)]
    }
}

nonisolated struct AppStackedBelowVideoSheetSpec: Equatable, Sendable {
    let lowerHeight: CGFloat
    let maxHeight: CGFloat
    let initialHeight: CGFloat

    var lowerDetent: PresentationDetent { .height(lowerHeight) }

    var maxDetent: PresentationDetent { .height(maxHeight) }

    var initialDetent: PresentationDetent { .height(initialHeight) }

    var detents: Set<PresentationDetent> {
        if abs(maxHeight - lowerHeight) >= 1 {
            return [.height(lowerHeight), .height(maxHeight)]
        }
        return [.height(maxHeight)]
    }
}

nonisolated enum AppSheetSizingPolicy {
    static let portraitVideoAspectThreshold: CGFloat = 0.9
    static let portraitVideoSheetMaxFraction: CGFloat = 0.65
    /// 竖屏视频缩小至顶部（如 16:9 最小窗口）时，只要视频下方可用高度不少于容器高度的 52%，
    /// 即启用精准 `belowVideoDetentHeight` 让弹窗顶缘贴紧视频下缘；未缩小时仍回退 `portraitVideoSheetMaxFraction`。
    static let portraitBelowVideoMinimumFraction: CGFloat = 0.52
    static let minimumBelowVideoSheetHeight: CGFloat = 180
    static let minimumRemainingHeightAboveSheet: CGFloat = 200
    static let belowVideoGap: CGFloat = 26
    /// iOS 27 在 Duo 折叠外屏（466×678）下同样以 `prefersPageSizing = false` 浮空卡片渲染，
    /// 系统会在 detent 高度基础上叠加约 `26pt` 顶部/抓手留白及 `8pt` 底边距（合计 `34pt`）；
    /// 使用 `44pt` 预留可使分P/评论/播放设置弹窗顶缘稳定落在 `playerBottomY + 10pt`，彻底消除轻微遮挡视频底边的问题。
    static let duoOuterFloatingBelowVideoGap: CGFloat = 44
    /// iOS 27 在 `regular` 宽度（Duo 内屏竖屏 / iPad 竖屏）下，浮空贴底 Sheet 实际高度会在 `detentHeight`
    /// 基础上叠加 `34pt` 系统底部/抓手留白并距屏幕底缘 `8pt`（合计 `42pt`）；
    /// 因此使用 `50pt` 预留即可让顶缘精确落在 `playerBottomY + 8pt`（与普通 iPhone 一致且绝不遮挡视频），
    /// 同时不再受底层页面 `.bottomBar` 抬高的 `rootSafeAreaInsets.bottom` 干扰。
    static let regularFloatingBelowVideoGap: CGFloat = 50
    static let stackedBelowVideoSecondDetentMinDelta: CGFloat = 44
    static let stackedBelowVideoCompactMinHeight: CGFloat = 136

    /// 计算不遮挡视频画面的最大弹窗高度。
    /// - Note: 当 `videoAspectRatio < 0.9`（竖屏视频）且视频尚未缩小（下方可用高度不足 `portraitBelowVideoMinimumFraction`）时
    ///   返回 `nil`，改由 `portraitVideoSheetMaxFraction` 限制最高不超过屏幕高度的 65%；
    ///   当竖屏视频已缩小至顶部 16:9 等较矮区域、下方空间充足时，直接返回贴合视频下缘的精确高度以消除顶部留白。
    ///   - 普通紧凑竖屏手机：`belowVideoGap (26pt)`；
    ///   - Duo 折叠外屏浮空贴底卡片：`duoOuterFloatingBelowVideoGap (44pt)`；
    ///   - `regular` 宽度（Duo 内屏竖屏 / iPad 竖屏）浮空贴底卡片：`regularFloatingBelowVideoGap (50pt)`。
    static func belowVideoDetentHeight(
        containerHeight: CGFloat,
        playerBottomY: CGFloat,
        videoAspectRatio: CGFloat? = nil,
        usesRegularFloatingSheet: Bool = false,
        usesDuoOuterFloatingSheet: Bool = false
    ) -> CGFloat? {
        guard containerHeight.isFinite,
              playerBottomY.isFinite,
              containerHeight > 0,
              playerBottomY > 0
        else {
            return nil
        }
        let effectiveGap: CGFloat =
            if usesRegularFloatingSheet {
                regularFloatingBelowVideoGap
            } else if usesDuoOuterFloatingSheet {
                duoOuterFloatingBelowVideoGap
            } else {
                belowVideoGap
            }
        let availableHeight = containerHeight - playerBottomY - effectiveGap
        let isPortraitVideo =
            videoAspectRatio.map { $0 > 0 && $0 < portraitVideoAspectThreshold } ?? false
        let minimumRequiredHeight = isPortraitVideo
            ? max(minimumBelowVideoSheetHeight, (containerHeight * portraitBelowVideoMinimumFraction).rounded(.down))
            : minimumBelowVideoSheetHeight
        guard availableHeight >= minimumRequiredHeight else {
            return nil
        }
        let maxAllowedHeight = max(containerHeight - minimumRemainingHeightAboveSheet, minimumBelowVideoSheetHeight)
        return min(availableHeight, maxAllowedHeight).rounded(.down)
    }

    /// 竖屏 / Duo 外屏 / Duo 内屏竖屏 / iPad 竖屏（`.compactStacked`）在 16:9 等非竖屏视频下方的贴底弹窗规格。
    /// - Important:
    ///   - 普通紧凑竖屏 iPhone（`requiresDualDetentForEdgeAttachment == false`）下系统原生底部 Sheet 天然贴底，
    ///     分P/合集与评论/评论回复均直接锁定为单一固定高度 `[.height(belowVideoHeight)]`（不会出现 68% 的中间停靠档位）。
    ///   - iOS 27 在 `regular` 宽度 / Duo 形态（`requiresDualDetentForEdgeAttachment == true`）下，若 `prefersPageSizing = false`
    ///     且仅提供单个 `.height(...)` 档位，`UISheetPresentationController` 会将卡片按 `formSheet` 在窗口垂直居中浮空导致遮挡顶部 16:9 视频；
    ///     因此仅对 Duo 外屏、Duo 内屏竖屏与 iPad 竖屏提供两个均不超过 `belowVideoHeight` 的贴底高度档位。
    static func stackedBelowVideoSheetSpec(
        kind: AppSheetPresentationKind,
        belowVideoHeight: CGFloat,
        selectionItemCount: Int? = nil,
        requiresDualDetentForEdgeAttachment: Bool = true
    ) -> AppStackedBelowVideoSheetSpec {
        let ceiling = max(belowVideoHeight.rounded(.down), stackedBelowVideoCompactMinHeight)
        if !requiresDualDetentForEdgeAttachment {
            if kind == .shortContent && selectionItemCount == nil {
                let shortHeight = min(
                    max((ceiling * 0.72).rounded(.down), stackedBelowVideoCompactMinHeight),
                    ceiling
                )
                return AppStackedBelowVideoSheetSpec(
                    lowerHeight: shortHeight,
                    maxHeight: shortHeight,
                    initialHeight: shortHeight
                )
            }
            return AppStackedBelowVideoSheetSpec(
                lowerHeight: ceiling,
                maxHeight: ceiling,
                initialHeight: ceiling
            )
        }

        let defaultCompact = min(
            max((ceiling * 0.68).rounded(.down), stackedBelowVideoCompactMinHeight),
            max(ceiling - stackedBelowVideoSecondDetentMinDelta, stackedBelowVideoCompactMinHeight)
        )

        if let selectionItemCount {
            let safeCount = max(selectionItemCount, 1)
            let estimatedHeight = (78 + CGFloat(safeCount) * 78).rounded(.up)
            let minSelectionHeight = min(splitSelectionMinSheetHeight, ceiling)
            if ceiling - max(estimatedHeight, minSelectionHeight) >= stackedBelowVideoSecondDetentMinDelta {
                let fittedLower = max(minSelectionHeight, estimatedHeight).rounded(.down)
                return AppStackedBelowVideoSheetSpec(
                    lowerHeight: fittedLower,
                    maxHeight: ceiling,
                    initialHeight: fittedLower
                )
            }
            return AppStackedBelowVideoSheetSpec(
                lowerHeight: defaultCompact,
                maxHeight: ceiling,
                initialHeight: ceiling
            )
        }

        switch kind {
        case .shortContent:
            let shortLower = min(
                max((ceiling * 0.72).rounded(.down), stackedBelowVideoCompactMinHeight),
                max(ceiling - stackedBelowVideoSecondDetentMinDelta, stackedBelowVideoCompactMinHeight)
            )
            return AppStackedBelowVideoSheetSpec(
                lowerHeight: shortLower,
                maxHeight: ceiling,
                initialHeight: shortLower
            )
        case .mediumOrLarge, .detailContent:
            return AppStackedBelowVideoSheetSpec(
                lowerHeight: defaultCompact,
                maxHeight: ceiling,
                initialHeight: ceiling
            )
        }
    }

    static func resolveVideoSheetPresentation(
        adaptiveMode: VideoDetailAdaptiveMode,
        horizontalSizeClassIsRegular: Bool,
        usesDuoFoldedHorizontalBounds: Bool,
        usesFullscreenLayout: Bool,
        videoAspectRatio: CGFloat
    ) -> AppSheetWideMode {
        if adaptiveMode == .twoColumnSplit && !usesFullscreenLayout {
            return .inspector
        }
        let isPortraitVideo = videoAspectRatio > 0 && videoAspectRatio < portraitVideoAspectThreshold
        if !isPortraitVideo,
           !usesFullscreenLayout,
           adaptiveMode == .compactStacked,
           (horizontalSizeClassIsRegular || usesDuoFoldedHorizontalBounds)
        {
            return .popover
        }
        return .sheet
    }

    static func widePopoverWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else {
            return 420
        }
        let proposed = (containerWidth * 0.56).rounded(.down)
        return min(max(proposed, 380), 480)
    }

    static func widePopoverMaxHeight(containerHeight: CGFloat, playerBottomY: CGFloat) -> CGFloat {
        guard containerHeight.isFinite, containerHeight > 0 else {
            return 520
        }
        let below = max(containerHeight - max(playerBottomY, 0) - 24, 280)
        return min(below, 640)
    }

    /// 为 `.popover` 内的滚动型页面（`NavigationStack { List / ScrollView }`）提供确定高度。
    /// SwiftUI 中仅设 `.frame(maxHeight:)` 时，滚动列表在 Popover 里的理想高度会塌缩为 `0pt`，
    /// 导致整个「播放设置 / 收藏夹 / 弹幕设置」被压扁成仅约 `64pt` 的标题条。
    static func widePopoverHeight(
        kind: AppSheetPresentationKind,
        containerHeight: CGFloat,
        playerBottomY: CGFloat,
        bottomSafeAreaInset: CGFloat = 0
    ) -> CGFloat {
        let maxAllowed = widePopoverMaxHeight(
            containerHeight: containerHeight,
            playerBottomY: playerBottomY
        )
        let availableBelowPlayer: CGFloat = {
            guard containerHeight.isFinite, containerHeight > 0 else { return maxAllowed }
            let chromeAllowance: CGFloat = 64 + max(bottomSafeAreaInset, 0)
            let raw = containerHeight - max(playerBottomY, 0) - chromeAllowance
            return max(min(raw, maxAllowed), 260)
        }()
        switch kind {
        case .shortContent:
            return min(availableBelowPlayer, 360).rounded(.down)
        case .mediumOrLarge, .detailContent:
            return min(availableBelowPlayer, 560).rounded(.down)
        }
    }

    static func inspectorWidth(containerWidth: CGFloat) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else {
            return 380
        }
        return min(max((containerWidth * 0.34).rounded(.down), 340), 440)
    }

    static let splitSelectionMinSheetHeight: CGFloat = 176
    static let splitSelectionBelowPlayerClearance: CGFloat = 16
    static let splitSelectionExpandedMaxFraction: CGFloat = 0.82
    static let splitSelectionSecondDetentMinDelta: CGFloat = 48

    static func splitPlayerSelectionSpec(
        context: AppVideoSheetContext,
        itemCount: Int,
        isAccessibilityDynamicType: Bool = false
    ) -> AppSplitPlayerSelectionSheetSpec {
        let playerColumnWidth = context.resolvedSplitPlayerColumnWidth
        let targetWidth = max((playerColumnWidth - 16).rounded(.down), 340)
        let safeCount = max(itemCount, 1)
        let usesTwoColumnGrid = !isAccessibilityDynamicType && targetWidth >= 500 && safeCount >= 2
        let rowCount = usesTwoColumnGrid ? Int(ceil(Double(safeCount) / 2.0)) : safeCount
        let rowHeight: CGFloat = usesTwoColumnGrid ? 66 : 76
        let rowSpacing: CGFloat = usesTwoColumnGrid ? 8 : 2
        let chromeHeight: CGFloat = 78
        let estimatedContentHeight = (
            chromeHeight
                + CGFloat(rowCount) * rowHeight
                + CGFloat(max(rowCount - 1, 0)) * rowSpacing
        ).rounded(.up)

        let containerHeight = context.containerHeight.isFinite && context.containerHeight > 0
            ? context.containerHeight : 669
        let belowPlayerCap: CGFloat = {
            if context.playerBottomY.isFinite,
               context.playerBottomY > 0,
               containerHeight > context.playerBottomY
            {
                let rawBelow = (containerHeight - context.playerBottomY - splitSelectionBelowPlayerClearance)
                    .rounded(.down)
                if rawBelow >= splitSelectionMinSheetHeight {
                    return rawBelow
                }
            }
            return max((containerHeight * 0.46).rounded(.down), 220)
        }()

        let restingHeight = min(
            max(estimatedContentHeight, splitSelectionMinSheetHeight),
            max(belowPlayerCap, splitSelectionMinSheetHeight)
        ).rounded(.down)
        let maxExpandedCap = max(
            (containerHeight * splitSelectionExpandedMaxFraction).rounded(.down),
            restingHeight + splitSelectionSecondDetentMinDelta
        )
        // iOS 27 regular×regular 下单档自定义高度 Sheet 会按 formSheet 垂直居中浮空；
        // 保持至少两档高度可确保系统始终将弹窗底边贴合左栏底部，同时短列表第二档优先收敛在视频下方高度内。
        let naturalExpanded = min(estimatedContentHeight, maxExpandedCap).rounded(.down)
        let expandedHeight: CGFloat = {
            if naturalExpanded - restingHeight >= splitSelectionSecondDetentMinDelta {
                return naturalExpanded
            }
            if belowPlayerCap - restingHeight >= splitSelectionSecondDetentMinDelta {
                return belowPlayerCap
            }
            return min(restingHeight + 96, maxExpandedCap).rounded(.down)
        }()

        return AppSplitPlayerSelectionSheetSpec(
            usesTwoColumnGrid: usesTwoColumnGrid,
            targetWidth: targetWidth,
            restingHeight: restingHeight,
            expandedHeight: expandedHeight
        )
    }

    /// 计算双栏模式下锚定在左侧视频下方简介区（`.leading`）的通用弹窗规格：
    /// - 有 `selectionItemCount`（分P/合集）时沿用 `splitPlayerSelectionSpec`；
    /// - 无 `selectionItemCount`（播放设置、弹幕设置、画质/字幕、诊断、收藏夹、投币等）时，
    ///   宽度贴合左栏简介宽度，默认停靠在视频正下方不遮挡播放画面，且支持上拉展开至 82% 高度。
    static func splitPlayerSheetSpec(
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind,
        selectionItemCount: Int? = nil,
        isAccessibilityDynamicType: Bool = false
    ) -> AppSplitPlayerSelectionSheetSpec {
        if let selectionItemCount {
            return splitPlayerSelectionSpec(
                context: context,
                itemCount: selectionItemCount,
                isAccessibilityDynamicType: isAccessibilityDynamicType
            )
        }
        let playerColumnWidth = context.resolvedSplitPlayerColumnWidth
        let targetWidth = max((playerColumnWidth - 16).rounded(.down), 340)
        let containerHeight = context.containerHeight.isFinite && context.containerHeight > 0
            ? context.containerHeight : 669
        let belowPlayerCap: CGFloat = {
            if context.playerBottomY.isFinite,
               context.playerBottomY > 0,
               containerHeight > context.playerBottomY
            {
                let rawBelow = (containerHeight - context.playerBottomY - splitSelectionBelowPlayerClearance)
                    .rounded(.down)
                if rawBelow >= splitSelectionMinSheetHeight {
                    return rawBelow
                }
            }
            return max((containerHeight * 0.46).rounded(.down), 220)
        }()
        let restingHeight: CGFloat = {
            switch kind {
            case .shortContent:
                return max(min(belowPlayerCap, 260), splitSelectionMinSheetHeight).rounded(.down)
            case .mediumOrLarge, .detailContent:
                return max(belowPlayerCap, splitSelectionMinSheetHeight).rounded(.down)
            }
        }()
        let maxExpandedCap = max(
            (containerHeight * splitSelectionExpandedMaxFraction).rounded(.down),
            restingHeight + splitSelectionSecondDetentMinDelta
        )
        return AppSplitPlayerSelectionSheetSpec(
            usesTwoColumnGrid: false,
            targetWidth: targetWidth,
            restingHeight: restingHeight,
            expandedHeight: maxExpandedCap
        )
    }

    /// 计算双栏模式下贴左栏（选集/分P）或贴右栏（评论回复/查看对话）弹窗在 `sheet.containerView` 中的目标水平中心点 `midX`。
    /// iPadOS 26/27 的 `UISheetPresentationController` 在 `.pad` 形态下会对 `.trailing` / `.leading` 悬浮卡片默认施加约 `25pt` 屏幕外侧留白，
    /// 若直接使用系统默认 `x` 会导致右栏评论弹窗整体左偏约 `19pt`（左边缘侵入视频区 `13pt`、右侧漏出底层评论文字 `25pt`）。
    /// 将卡片水平中心对齐至所属分栏中心（并保留至少 `minEdgeMargin` 屏幕安全边），可使 iPad 与 Duo 均严格对称落在本栏内部。
    static func splitColumnSheetCenterX(
        containerBounds: CGRect,
        columnWidth: CGFloat,
        presentedWidth: CGFloat,
        isLeading: Bool,
        anchorFrameInContainer: CGRect? = nil,
        minEdgeMargin: CGFloat = 6
    ) -> CGFloat? {
        guard containerBounds.width.isFinite,
              containerBounds.width > 0,
              presentedWidth.isFinite,
              presentedWidth > 0,
              presentedWidth < containerBounds.width - 20
        else {
            return nil
        }

        let columnRect: CGRect
        if !isLeading,
           let anchorFrameInContainer,
           anchorFrameInContainer.width.isFinite,
           anchorFrameInContainer.width >= 260
        {
            columnRect = anchorFrameInContainer
        } else {
            let resolvedColumnWidth = max(columnWidth, presentedWidth + minEdgeMargin * 2)
            if isLeading {
                columnRect = CGRect(
                    x: containerBounds.minX,
                    y: containerBounds.minY,
                    width: resolvedColumnWidth,
                    height: containerBounds.height
                )
            } else {
                columnRect = CGRect(
                    x: containerBounds.maxX - resolvedColumnWidth,
                    y: containerBounds.minY,
                    width: resolvedColumnWidth,
                    height: containerBounds.height
                )
            }
        }

        let halfWidth = presentedWidth / 2
        let minCenterX = containerBounds.minX + minEdgeMargin + halfWidth
        let maxCenterX = containerBounds.maxX - minEdgeMargin - halfWidth
        guard minCenterX <= maxCenterX else {
            return columnRect.midX
        }
        return min(max(columnRect.midX, minCenterX), maxCenterX)
    }

    static func resolveDetents(
        kind: AppSheetPresentationKind,
        belowVideoHeight: CGFloat?,
        shortContentFraction: CGFloat = 0.42,
        maxFraction: CGFloat? = nil
    ) -> Set<PresentationDetent> {
        if let belowVideoHeight {
            switch kind {
            case .shortContent:
                let shortHeight = max(
                    min(belowVideoHeight, (belowVideoHeight * 0.72).rounded(.down)),
                    minimumBelowVideoSheetHeight
                )
                if belowVideoHeight - shortHeight >= 60 {
                    return [.height(shortHeight), .height(belowVideoHeight)]
                }
                return [.height(belowVideoHeight)]
            case .mediumOrLarge, .detailContent:
                return [.height(belowVideoHeight)]
            }
        }

        if let maxFraction, maxFraction.isFinite, maxFraction > 0, maxFraction < 1 {
            switch kind {
            case .shortContent:
                let clampedShort = min(shortContentFraction, maxFraction)
                if maxFraction >= 0.50 {
                    if clampedShort < 0.50 {
                        return [.fraction(clampedShort), .medium]
                    }
                    return [.fraction(clampedShort)]
                }
                if maxFraction - clampedShort >= 0.08 {
                    return [.fraction(clampedShort), .fraction(maxFraction)]
                }
                return [.fraction(maxFraction)]
            case .mediumOrLarge, .detailContent:
                return [.fraction(maxFraction)]
            }
        }

        switch kind {
        case .shortContent:
            return [.fraction(shortContentFraction), .medium]
        case .mediumOrLarge:
            return [.medium, .large]
        case .detailContent:
            return [.large]
        }
    }
}

struct AppSheetCloseButton: View {
    let action: () -> Void
    var accessibilityLabel: String = "关闭"
    var accessibilityIdentifier: String = ""

    var body: some View {
        Button(action: action) {
            Label(accessibilityLabel, systemImage: "xmark")
        }
        .tint(.primary)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct AppSheetBackButton: View {
    let action: () -> Void
    var accessibilityLabel: String = "返回"
    var accessibilityIdentifier: String = ""

    var body: some View {
        Button(action: action) {
            Label(accessibilityLabel, systemImage: "chevron.backward")
        }
        .tint(.primary)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct AppNativeSheetRootChromeModifier<TrailingContent: View>: ViewModifier {
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void
    let trailingContent: TrailingContent

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    trailingContent
                        .tint(.primary)
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
}

private struct AppNativeSheetRootCloseOnlyChromeModifier: ViewModifier {
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    let title: String
    let closeAccessibilityIdentifier: String
    let onClose: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetCloseButton(
                        action: onClose,
                        accessibilityIdentifier: closeAccessibilityIdentifier
                    )
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
}

private struct AppNativeSheetSubpageChromeModifier<TrailingContent: View>: ViewModifier {
    let title: String
    let backAccessibilityIdentifier: String
    let onBack: () -> Void
    let trailingContent: TrailingContent

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
                ToolbarItem(placement: .topBarTrailing) {
                    trailingContent
                        .tint(.primary)
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppNativeSheetSubpageBackOnlyChromeModifier: ViewModifier {
    let title: String
    let backAccessibilityIdentifier: String
    let onBack: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .softTopScrollEdgeContainer()
            .nativeBottomScrollEdgeBlur(isEnabled: false)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppSheetBackButton(
                        action: onBack,
                        accessibilityIdentifier: backAccessibilityIdentifier
                    )
                }
            }
            .toolbarVisibility(.hidden, for: .bottomBar)
            .applyManagedStackedBelowVideoDetents()
            .background {
                AppDuoSheetNeutralizerTrigger()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

nonisolated enum AppSheetAppearancePolicy {
    static func resolvedColorScheme(
        appContentColorScheme: ColorScheme?,
        inheritedColorScheme: ColorScheme
    ) -> ColorScheme {
        appContentColorScheme ?? inheritedColorScheme
    }

    static func resolvedColorScheme(
        appearanceMode: AppAppearanceMode,
        appContentColorScheme: ColorScheme?,
        inheritedColorScheme: ColorScheme
    ) -> ColorScheme {
        appearanceMode.preferredColorScheme ?? appContentColorScheme ?? inheritedColorScheme
    }

    static func userInterfaceStyle(for colorScheme: ColorScheme) -> UIUserInterfaceStyle {
        colorScheme == .dark ? .dark : .light
    }
}

private struct AppSheetAppearanceBridge: UIViewRepresentable {
    let colorScheme: ColorScheme

    func makeUIView(context _: Context) -> BridgeView {
        BridgeView(colorScheme: colorScheme)
    }

    func updateUIView(_ uiView: BridgeView, context _: Context) {
        uiView.colorScheme = colorScheme
        uiView.applyAppearanceIfNeeded()
    }

    final class BridgeView: UIView {
        var colorScheme: ColorScheme

        init(colorScheme: ColorScheme) {
            self.colorScheme = colorScheme
            super.init(frame: .zero)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            applyAppearanceIfNeeded()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyAppearanceIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.applyAppearanceIfNeeded()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyAppearanceIfNeeded()
        }

        func applyAppearanceIfNeeded() {
            guard let presentedVC = enclosingPresentedController() else { return }
            let targetStyle = AppSheetAppearancePolicy.userInterfaceStyle(for: colorScheme)
            if presentedVC.overrideUserInterfaceStyle != targetStyle {
                presentedVC.overrideUserInterfaceStyle = targetStyle
            }
            if let presentedRootView = presentedVC.viewIfLoaded,
               presentedRootView.overrideUserInterfaceStyle != targetStyle
            {
                presentedRootView.overrideUserInterfaceStyle = targetStyle
            }
            if let presentationController = presentedVC.presentationController {
                if let containerView = presentationController.containerView,
                   containerView.overrideUserInterfaceStyle != targetStyle
                {
                    containerView.overrideUserInterfaceStyle = targetStyle
                }
                if let presentedView = presentationController.presentedView,
                   presentedView.overrideUserInterfaceStyle != targetStyle
                {
                    presentedView.overrideUserInterfaceStyle = targetStyle
                }
            }
        }

        private func enclosingPresentedController() -> UIViewController? {
            var responder: UIResponder? = self
            while let current = responder {
                if let vc = current as? UIViewController {
                    var cursor: UIViewController? = vc
                    while let ancestor = cursor {
                        if ancestor.presentingViewController != nil {
                            return ancestor
                        }
                        cursor = ancestor.parent
                    }
                    return nil
                }
                responder = current.next
            }
            return nil
        }
    }
}

private struct AppSynchronizedSheetAppearanceModifier: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    let explicitColorScheme: ColorScheme?

    func body(content: Content) -> some View {
        let resolvedScheme = explicitColorScheme
            ?? AppSheetAppearancePolicy.resolvedColorScheme(
                appContentColorScheme: appContentColorScheme,
                inheritedColorScheme: inheritedColorScheme
            )
        content
            .environment(\.colorScheme, resolvedScheme)
            .environment(\.appContentColorScheme, resolvedScheme)
            .preferredColorScheme(resolvedScheme)
            .background {
                AppSheetAppearanceBridge(colorScheme: resolvedScheme)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppNativeNonVideoSheetSizingModifier: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    let kind: AppSheetPresentationKind
    let wideSizing: AppNonVideoWideSizing
    let shortContentFraction: CGFloat

    func body(content: Content) -> some View {
        let resolvedScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let activeContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let detents = AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: nil,
            shortContentFraction: shortContentFraction,
            maxFraction: activeContext.portraitVideoSheetMaxFraction
        )
        let styled = content
            .softTopScrollEdgeContainer()
            .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
        switch wideSizing {
        case .form:
            styled.presentationSizing(.form)
        case .page:
            styled.presentationSizing(.page)
        }
    }
}

private struct AppAdaptiveVideoSheetPresentedModifier<SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.portraitVideoSheetMaxFraction
        let detents = customDetents ?? AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: belowHeight,
            shortContentFraction: shortContentFraction,
            maxFraction: portraitMaxFraction
        )
        let interactionDetent: PresentationDetent? =
            belowHeight.map { .height($0) }
            ?? portraitMaxFraction.flatMap { fraction in
                let maxDetent = PresentationDetent.fraction(fraction)
                return detents.contains(maxDetent) ? maxDetent : .medium
            }

        let sheetIsPresented = Binding<Bool>(
            get: { context.wideMode == .sheet && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )
        let popoverIsPresented = Binding<Bool>(
            get: { context.wideMode == .popover && isPresented },
            set: { newValue in if !newValue { isPresented = false } }
        )
        let anchorX = max(context.playerCenterX, 1)
        let anchorY = max(context.playerBottomY, 1)
        let popoverHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: kind,
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY,
            bottomSafeAreaInset: context.bottomSafeAreaInset
        )

        let base = content
            .sheet(isPresented: sheetIsPresented) {
                let sheetBody = sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
                if context.horizontalSizeClassIsRegular {
                    sheetBody.presentationSizing(.form)
                } else {
                    sheetBody
                }
            }
            .popover(
                isPresented: popoverIsPresented,
                attachmentAnchor: .rect(.rect(CGRect(x: anchorX, y: anchorY, width: 1, height: 1))),
                arrowEdge: .top
            ) {
                sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.usesSplitCommentsTopBarChrome, true)
                    .frame(width: context.popoverWidth, height: popoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let isInspectorOverlayPresented = context.wideMode == .inspector && isPresented
            let panelWidth = min(max(context.inspectorWidth, 340), 440)
            base.overlay {
                if isInspectorOverlayPresented {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                isPresented = false
                            }
                            .accessibilityLabel("关闭面板")
                            .accessibilityAddTraits(.isButton)
                        sheetContent()
                            .softTopScrollEdgeContainer()
                            .environment(\.colorScheme, resolvedSheetColorScheme)
                            .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                            .environment(\.usesSplitCommentsTopBarChrome, true)
                            .environment(\.videoDetailSplitSheetDismiss) {
                                isPresented = false
                            }
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity)
                            .background(Color(.systemGroupedBackground))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 20,
                                    bottomLeadingRadius: 20,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: 0,
                                    style: .continuous
                                )
                            )
                            .shadow(color: .black.opacity(0.24), radius: 16, x: -4, y: 0)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .animation(.snappy(duration: 0.26, extraBounce: 0), value: isInspectorOverlayPresented)
                }
            }
        } else {
            base
        }
    }
}

private struct AppAdaptiveVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let handlesInspector: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction = context.portraitVideoSheetMaxFraction
        let detents = customDetents ?? AppSheetSizingPolicy.resolveDetents(
            kind: kind,
            belowVideoHeight: belowHeight,
            shortContentFraction: shortContentFraction,
            maxFraction: portraitMaxFraction
        )
        let interactionDetent: PresentationDetent? =
            belowHeight.map { .height($0) }
            ?? portraitMaxFraction.flatMap { fraction in
                let maxDetent = PresentationDetent.fraction(fraction)
                return detents.contains(maxDetent) ? maxDetent : .medium
            }

        let sheetItem = Binding<Item?>(
            get: { context.wideMode == .sheet ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let popoverItem = Binding<Item?>(
            get: { context.wideMode == .popover ? item : nil },
            set: { newValue in if newValue == nil { item = nil } }
        )
        let anchorX = max(context.playerCenterX, 1)
        let anchorY = max(context.playerBottomY, 1)
        let popoverHeight = AppSheetSizingPolicy.widePopoverHeight(
            kind: kind,
            containerHeight: context.containerHeight,
            playerBottomY: context.playerBottomY,
            bottomSafeAreaInset: context.bottomSafeAreaInset
        )

        let base = content
            .sheet(item: sheetItem) { current in
                let sheetBody = sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .modifier(
                        AppSheetBackgroundInteractionModifier(
                            enabled: allowBackgroundInteraction,
                            availableDetents: detents,
                            upThroughDetent: interactionDetent
                        )
                    )
                if context.horizontalSizeClassIsRegular {
                    sheetBody.presentationSizing(.form)
                } else {
                    sheetBody
                }
            }
            .popover(
                item: popoverItem,
                attachmentAnchor: .rect(.rect(CGRect(x: anchorX, y: anchorY, width: 1, height: 1))),
                arrowEdge: .top
            ) { current in
                sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.usesSplitCommentsTopBarChrome, true)
                    .frame(width: context.popoverWidth, height: popoverHeight)
                    .presentationCompactAdaptation(.none)
            }

        if handlesInspector {
            let isInspectorOverlayPresented = context.wideMode == .inspector && item != nil
            let panelWidth = min(max(context.inspectorWidth, 340), 440)
            base.overlay {
                if isInspectorOverlayPresented, let current = item {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.28)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {
                                item = nil
                            }
                            .accessibilityLabel("关闭面板")
                            .accessibilityAddTraits(.isButton)
                        sheetContent(current)
                            .softTopScrollEdgeContainer()
                            .environment(\.colorScheme, resolvedSheetColorScheme)
                            .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                            .environment(\.usesSplitCommentsTopBarChrome, true)
                            .environment(\.videoDetailSplitSheetDismiss) {
                                item = nil
                            }
                            .frame(width: panelWidth)
                            .frame(maxHeight: .infinity)
                            .background(Color(.systemGroupedBackground))
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 20,
                                    bottomLeadingRadius: 20,
                                    bottomTrailingRadius: 0,
                                    topTrailingRadius: 0,
                                    style: .continuous
                                )
                            )
                            .shadow(color: .black.opacity(0.24), radius: 16, x: -4, y: 0)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .animation(.snappy(duration: 0.26, extraBounce: 0), value: isInspectorOverlayPresented)
                }
            }
        } else {
            base
        }
    }
}

struct AppFullWidthSheetPresentationSizing: PresentationSizing, Sendable {
    let fallbackWidth: CGFloat?

    init(fallbackWidth: CGFloat? = nil) {
        self.fallbackWidth = fallbackWidth
    }

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        let resolvedWidth: CGFloat? = {
            if let fallbackWidth, fallbackWidth.isFinite, fallbackWidth > 0 {
                return fallbackWidth
            }
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.width
                }
            }
            return nil
        }()
        return ProposedViewSize(width: resolvedWidth, height: nil)
    }
}

private struct AppFullWidthSheetConfigurator: UIViewControllerRepresentable {
    var maxAllowedHeight: CGFloat? = nil

    func makeUIViewController(context _: Context) -> Controller {
        Controller(maxAllowedHeight: maxAllowedHeight)
    }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.maxAllowedHeight = maxAllowedHeight
        uiViewController.applyFullWidthIfNeeded()
    }
    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
    }

    final class Controller: UIViewController {
        var maxAllowedHeight: CGFloat?
        private var isApplying = false
        private var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedBoundsObservation: NSKeyValueObservation?

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }
        }

        init(maxAllowedHeight: CGFloat? = nil) {
            self.maxAllowedHeight = maxAllowedHeight
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func tearDownObservations() {
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                applyFullWidthIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applyFullWidthIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            applyFullWidthIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyFullWidthIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyFullWidthIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.applyFullWidthIfNeeded()
            }
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            applyFullWidthIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            applyFullWidthIfNeeded()
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(
                alongsideTransition: { [weak self] _ in self?.applyFullWidthIfNeeded() },
                completion: { [weak self] _ in self?.applyFullWidthIfNeeded() }
            )
        }

        private static func needsRegularVerticalOverride(_ overrides: UITraitOverrides) -> Bool {
            !overrides.contains(UITraitVerticalSizeClass.self) || overrides.verticalSizeClass != .regular
        }

        func applyFullWidthIfNeeded() {
            guard !isApplying else { return }
            guard let presentedVC = enclosingSheetPresentedController(),
                  let sheet = presentedVC.sheetPresentationController
            else {
                return
            }
            isApplying = true
            defer { isApplying = false }
            installObserversIfNeeded(sheet: sheet)
            let window = presentedVC.view.window ?? view.window ?? UIApplication.shared.playbackDetailForegroundKeyWindow
            let containerWidth = sheet.containerView?.bounds.width
                ?? window?.bounds.width
                ?? presentedVC.presentingViewController?.view.bounds.width
                ?? 0
            guard containerWidth.isFinite, containerWidth > 0 else { return }

            let windowSize = window?.bounds.size ?? sheet.containerView?.bounds.size ?? CGSize(width: containerWidth, height: 0)
            let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
            let isDuoContainer = AdaptiveLayoutPolicy.isDuoDisplay(
                containerSize: windowSize,
                userInterfaceIdiom: idiom
            )
            let isPortraitDuoFoldedCover =
                AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                    containerSize: windowSize,
                    userInterfaceIdiom: idiom
                ) && windowSize.height > windowSize.width
            if isPortraitDuoFoldedCover {
                // iPhone Duo 折叠外屏 (466x678) 的物理场景在 iOS 27.1 下报告 verticalSizeClass == .compact，
                // 会导致 UISheetPresentationController 忽略自定义高度档位并允许/强制全屏展开。
                // 在竖向外屏下将弹窗宿主的 verticalSizeClass 覆盖为 .regular，使系统严格执行视频下方双档限高。
                if Self.needsRegularVerticalOverride(sheet.traitOverrides) {
                    sheet.traitOverrides.verticalSizeClass = .regular
                }
                if let containerView = sheet.containerView,
                   Self.needsRegularVerticalOverride(containerView.traitOverrides)
                {
                    containerView.traitOverrides.verticalSizeClass = .regular
                }
                if Self.needsRegularVerticalOverride(presentedVC.traitOverrides) {
                    presentedVC.traitOverrides.verticalSizeClass = .regular
                }
            }

            let usesRegularWidthContainer =
                presentedVC.presentingViewController?.traitCollection.horizontalSizeClass == .regular
                || window?.traitCollection.horizontalSizeClass == .regular
                || UIDevice.current.userInterfaceIdiom == .pad
                || isDuoContainer

            if let maxAllowedHeight, maxAllowedHeight.isFinite, maxAllowedHeight > 0 {
                let hasUncappedSystemDetent = sheet.detents.contains {
                    $0.identifier == .large || $0.identifier == .medium
                }
                if hasUncappedSystemDetent {
                    let ceiling = max(maxAllowedHeight.rounded(.down), 136)
                    let lower = min(max((ceiling * 0.68).rounded(.down), 136), max(ceiling - 44, 136))
                    let lowerID = UISheetPresentationController.Detent.Identifier(
                        "cc.bili.belowVideo.lower.\(Int(lower))"
                    )
                    let maxID = UISheetPresentationController.Detent.Identifier(
                        "cc.bili.belowVideo.max.\(Int(ceiling))"
                    )
                    sheet.detents =
                        (usesRegularWidthContainer && abs(ceiling - lower) >= 1)
                        ? [
                            .custom(identifier: lowerID) { _ in lower },
                            .custom(identifier: maxID) { _ in ceiling },
                        ]
                        : [.custom(identifier: maxID) { _ in ceiling }]
                    sheet.selectedDetentIdentifier = maxID
                    sheet.largestUndimmedDetentIdentifier = maxID
                }
            }

            guard usesRegularWidthContainer else { return }

            if sheet.prefersPageSizing {
                sheet.prefersPageSizing = false
            }
            if !sheet.prefersEdgeAttachedInCompactHeight {
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
            if sheet.widthFollowsPreferredContentSizeWhenEdgeAttached {
                sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = false
            }
            if abs(presentedVC.preferredContentSize.width - containerWidth) > 0.5 {
                presentedVC.preferredContentSize = CGSize(
                    width: containerWidth,
                    height: presentedVC.preferredContentSize.height
                )
            }
            if isDuoContainer {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: window,
                    containerView: sheet.containerView
                )
            }
        }

        private func installObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let observer = ObserverView(frame: containerView.bounds)
                observer.backgroundColor = .clear
                observer.isUserInteractionEnabled = false
                observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                observer.onLayoutOrSafeAreaChange = { [weak self] in
                    self?.applyFullWidthIfNeeded()
                }
                installedContainerObserverView = observer
                containerView.insertSubview(observer, at: 0)
            }
            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.applyFullWidthIfNeeded()
                    }
                }
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            appEnclosingPresentedSheetController()
        }
    }
}

private extension UIViewController {
    /// 安全定位实际被系统以 `UISheetPresentationController` 呈递的宿主 VC。
    /// - Important: 绝不在 `presentingViewController == nil` 的子 VC 上直接读取 `sheetPresentationController`，
    ///   否则 UIKit 会为 `0×0` 子 VC 惰性创建并缓存孤立的假 `UISheetPresentationController`，
    ///   导致后续所有 `verticalSizeClass` 覆盖、限高与安全区中和全部写入假对象而对真实弹窗失效。
    func appEnclosingPresentedSheetController() -> UIViewController? {
        var cursor: UIViewController? = self
        while let current = cursor {
            if current.presentingViewController != nil,
               let sheet = current.sheetPresentationController
            {
                return sheet.presentedViewController
            }
            cursor = current.parent
        }
        var responder: UIResponder? = viewIfLoaded ?? self
        while let current = responder {
            if let vc = current as? UIViewController,
               vc.presentingViewController != nil,
               let sheet = vc.sheetPresentationController
            {
                return sheet.presentedViewController
            }
            responder = current.next
        }
        return nil
    }
}

@MainActor enum AppDuoSheetTrailingSafeAreaNeutralizer {
    static func inheritedTrailingSafeArea(
        for controller: UIViewController,
        window: UIWindow?,
        containerView: UIView?
    ) -> CGFloat {
        guard controller.isViewLoaded, let view = controller.view, view.bounds.width > 10 else {
            return 0
        }
        let superviewRight = view.superview?.safeAreaInsets.right ?? 0
        let windowOverlapRight: CGFloat = {
            guard let window, window.bounds.width > 0 else { return 0 }
            let referenceSafeRight = max(window.safeAreaInsets.right, containerView?.safeAreaInsets.right ?? 0)
            guard referenceSafeRight > 0.5 else { return 0 }
            let frameInWindow = view.convert(view.bounds, to: window)
            let windowSafeRightEdge = window.bounds.maxX - referenceSafeRight
            return max(0, (frameInWindow.maxX - windowSafeRightEdge).rounded(.up))
        }()
        let resolved = max(superviewRight, windowOverlapRight)
        if resolved > 0.5 || view.superview != nil || window != nil {
            return resolved
        }
        let currentAdditional = controller.additionalSafeAreaInsets.right
        if currentAdditional >= -0.5 {
            return max(0, view.safeAreaInsets.right)
        }
        return max(0, view.safeAreaInsets.right - currentAdditional)
    }

    static func neutralize(
        presentedVC: UIViewController,
        window: UIWindow?,
        containerView: UIView?
    ) {
        guard presentedVC.isViewLoaded else { return }
        let inheritedRight = inheritedTrailingSafeArea(
            for: presentedVC,
            window: window,
            containerView: containerView
        )
        let targetAdditionalRight = inheritedRight > 0.5 ? -inheritedRight : 0
        if abs(presentedVC.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
            presentedVC.additionalSafeAreaInsets.right = targetAdditionalRight
        }
        // iOS 27.1 的 UINavigationController 在 Duo 竖栏重叠时会向其子页 NavigationStackHostingController
        // 重新注入右侧竖栏安全区，并将子级 VC 的 systemMinimumLayoutMargins.trailing 置为 0pt（leading 仍为 16pt）。
        // 仅在根 presentedVC 与导航子页单次中和 inheritedRight（当脱离竖栏区域时全部清零），
        // 并用固定 top/bottom=0 的常量 directionalLayoutMargins 补齐对称 trailing，绝不读取回写避免安全区叠加。
        neutralizeNavigationDescendants(in: presentedVC, targetAdditionalRight: targetAdditionalRight)
        applySymmetricConstantHorizontalMarginsIfNeeded(in: presentedVC, active: inheritedRight > 0.5)
        let targetHorizontalListMargin = inheritedRight > 0.5
            ? symmetricHorizontalSystemMarginWhenTrailingCollapsed(in: presentedVC)
            : 0
        applyCompositionalListSymmetricHorizontalMargins(
            in: presentedVC.view,
            horizontalMargin: targetHorizontalListMargin
        )
    }

    private static let compensatedCollectionViews = NSMapTable<UICollectionView, NSNumber>.weakToStrongObjects()

    private static func neutralizeNavigationDescendants(
        in parent: UIViewController,
        targetAdditionalRight: CGFloat
    ) {
        for child in parent.children {
            if let nav = child as? UINavigationController {
                if abs(nav.additionalSafeAreaInsets.right) > 0.5 {
                    nav.additionalSafeAreaInsets.right = 0
                }
                for navChild in nav.children {
                    if abs(navChild.additionalSafeAreaInsets.right - targetAdditionalRight) > 0.5 {
                        navChild.additionalSafeAreaInsets.right = targetAdditionalRight
                    }
                    resetChildAdditionalTrailingSafeArea(in: navChild)
                }
            } else {
                if child.additionalSafeAreaInsets.right < -0.5 {
                    child.additionalSafeAreaInsets.right = 0
                }
                neutralizeNavigationDescendants(in: child, targetAdditionalRight: targetAdditionalRight)
            }
        }
    }

    private static func resetChildAdditionalTrailingSafeArea(in parent: UIViewController) {
        for child in parent.children {
            if child.additionalSafeAreaInsets.right < -0.5 {
                child.additionalSafeAreaInsets.right = 0
            }
            resetChildAdditionalTrailingSafeArea(in: child)
        }
    }

    private static func symmetricHorizontalSystemMarginWhenTrailingCollapsed(in controller: UIViewController) -> CGFloat {
        var resolved: CGFloat = 0
        let sysMin = controller.systemMinimumLayoutMargins
        if sysMin.leading > 0.5, sysMin.trailing < sysMin.leading - 0.5 {
            resolved = max(resolved, sysMin.leading)
        }
        for child in controller.children {
            resolved = max(resolved, symmetricHorizontalSystemMarginWhenTrailingCollapsed(in: child))
        }
        return resolved
    }

    /// iOS 27.1 的 UINavigationController 在 Duo 竖栏重叠区会把 systemMinimumLayoutMargins.trailing 置为 0，
    /// 导致底层 UICollectionViewCompositionalLayout（SwiftUI List(.insetGrouped) / Form）左缩 16pt、右缩 0pt。
    /// 为受影响的纵向 Compositional UICollectionView 设置 top/bottom=0 的常量对称 directionalLayoutMargins，
    /// 使右侧 section 边距恢复为 max(sysMin.trailing, directionalLayoutMargins.trailing) == 16pt，且不产生横向滚动。
    private static func applyCompositionalListSymmetricHorizontalMargins(
        in rootView: UIView?,
        horizontalMargin: CGFloat
    ) {
        guard let rootView else { return }
        if let collectionView = rootView as? UICollectionView,
           collectionView.collectionViewLayout is UICollectionViewCompositionalLayout,
           !collectionView.alwaysBounceHorizontal
        {
            if horizontalMargin > 0.5 {
                compensatedCollectionViews.setObject(NSNumber(value: Double(horizontalMargin)), forKey: collectionView)
                let safeLeft = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.left : 0
                let safeRight = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.right : 0
                let currentLeftWithoutSafe = collectionView.layoutMargins.left - safeLeft
                let currentRightWithoutSafe = collectionView.layoutMargins.right - safeRight
                if abs(currentLeftWithoutSafe - horizontalMargin) > 0.5
                    || abs(currentRightWithoutSafe - horizontalMargin) > 0.5
                {
                    collectionView.directionalLayoutMargins = NSDirectionalEdgeInsets(
                        top: 0,
                        leading: horizontalMargin,
                        bottom: 0,
                        trailing: horizontalMargin
                    )
                    collectionView.collectionViewLayout.invalidateLayout()
                }
            } else if compensatedCollectionViews.object(forKey: collectionView) != nil {
                compensatedCollectionViews.removeObject(forKey: collectionView)
                let safeLeft = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.left : 0
                let safeRight = collectionView.insetsLayoutMarginsFromSafeArea ? collectionView.safeAreaInsets.right : 0
                let currentLeftWithoutSafe = collectionView.layoutMargins.left - safeLeft
                let currentRightWithoutSafe = collectionView.layoutMargins.right - safeRight
                if abs(currentLeftWithoutSafe) > 0.5 || abs(currentRightWithoutSafe) > 0.5 {
                    collectionView.directionalLayoutMargins = .zero
                    collectionView.collectionViewLayout.invalidateLayout()
                }
            }
            return
        }
        for subview in rootView.subviews {
            applyCompositionalListSymmetricHorizontalMargins(in: subview, horizontalMargin: horizontalMargin)
        }
    }

    private static func applySymmetricConstantHorizontalMarginsIfNeeded(
        in controller: UIViewController,
        active: Bool
    ) {
        if controller.isViewLoaded, let view = controller.view {
            let sysMin = controller.systemMinimumLayoutMargins
            if active, sysMin.leading > 0.5, sysMin.trailing < sysMin.leading - 0.5 {
                let expected = NSDirectionalEdgeInsets(
                    top: 0,
                    leading: sysMin.leading,
                    bottom: 0,
                    trailing: sysMin.leading
                )
                let currentRightWithoutSafe = view.layoutMargins.right - (view.insetsLayoutMarginsFromSafeArea ? view.safeAreaInsets.right : 0)
                if abs(currentRightWithoutSafe - sysMin.leading) > 0.5 {
                    view.directionalLayoutMargins = expected
                }
            }
        }
        for child in controller.children {
            applySymmetricConstantHorizontalMarginsIfNeeded(in: child, active: active)
        }
    }
}

private struct AppDuoSheetNeutralizerTrigger: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> Controller { Controller() }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.neutralizeIfNeeded()
    }
    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
    }

    final class Controller: UIViewController {
        private var isNeutralizing = false
        private var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedBoundsObservation: NSKeyValueObservation?

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }
        }

        func tearDownObservations() {
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        override func loadView() {
            let v = UIView(frame: .zero)
            v.backgroundColor = .clear
            v.isUserInteractionEnabled = false
            self.view = v
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                neutralizeIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.neutralizeIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            neutralizeIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            neutralizeIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.neutralizeIfNeeded()
            }
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            neutralizeIfNeeded()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            neutralizeIfNeeded()
        }

        func neutralizeIfNeeded() {
            guard !isNeutralizing else { return }
            guard let presentedVC = appEnclosingPresentedSheetController(),
                  let sheet = presentedVC.sheetPresentationController
            else { return }
            isNeutralizing = true
            defer { isNeutralizing = false }
            installObserversIfNeeded(sheet: sheet)
            let window = presentedVC.view.window ?? view.window
            guard let window else { return }
            let isDuo = AdaptiveLayoutPolicy.isDuoDisplay(
                containerSize: window.bounds.size,
                userInterfaceIdiom: window.traitCollection.userInterfaceIdiom
            )
            guard isDuo else { return }
            AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                presentedVC: presentedVC,
                window: window,
                containerView: sheet.containerView
            )
        }

        private func installObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let observer = ObserverView(frame: containerView.bounds)
                observer.backgroundColor = .clear
                observer.isUserInteractionEnabled = false
                observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                observer.onLayoutOrSafeAreaChange = { [weak self] in
                    self?.neutralizeIfNeeded()
                }
                installedContainerObserverView = observer
                containerView.insertSubview(observer, at: 0)
            }
            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.neutralizeIfNeeded()
                    }
                }
            }
        }
    }
}

struct AppSplitCommentsSheetPresentationSizing: PresentationSizing, Sendable {
    let targetWidth: CGFloat
    let targetHeight: CGFloat?

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: max(targetWidth, 300), height: targetHeight)
    }
}

private enum AppSplitColumnSheetEdgePlacement: Equatable {
    case leading
    case trailing
}

private struct AppSplitCommentsSheetConfigurator: UIViewControllerRepresentable {
    var placement: AppSplitColumnSheetEdgePlacement = .trailing
    let columnWidth: CGFloat
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    var locksFullColumnHeightWhenTargetNil = true
    weak var anchorView: UIView?

    func makeUIViewController(context _: Context) -> Controller {
        Controller(
            placement: placement,
            columnWidth: columnWidth,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            locksFullColumnHeightWhenTargetNil: locksFullColumnHeightWhenTargetNil,
            anchorView: anchorView
        )
    }

    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.placement = placement
        uiViewController.columnWidth = columnWidth
        uiViewController.targetWidth = targetWidth
        uiViewController.targetHeight = targetHeight
        uiViewController.locksFullColumnHeightWhenTargetNil = locksFullColumnHeightWhenTargetNil
        uiViewController.anchorView = anchorView
        uiViewController.applySplitCommentsSheetLayoutIfNeeded()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.tearDownObservations()
    }

    final class Controller: UIViewController {
        private final class AnchorProbeView: UIView {
            var onWindowOrLayoutChange: (() -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window != nil {
                    onWindowOrLayoutChange?()
                }
            }

            override func didMoveToSuperview() {
                super.didMoveToSuperview()
                if superview != nil {
                    onWindowOrLayoutChange?()
                }
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                onWindowOrLayoutChange?()
            }
        }

        private final class ObserverView: UIView {
            var onLayoutOrSafeAreaChange: (() -> Void)?

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                onLayoutOrSafeAreaChange?()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                onLayoutOrSafeAreaChange?()
            }
        }

        var placement: AppSplitColumnSheetEdgePlacement
        var columnWidth: CGFloat
        var targetWidth: CGFloat
        var targetHeight: CGFloat?
        var locksFullColumnHeightWhenTargetNil: Bool
        weak var anchorView: UIView?
        private weak var installedObserverView: ObserverView?
        private weak var installedContainerObserverView: ObserverView?
        private weak var observedPresentedView: UIView?
        private var presentedCenterObservation: NSKeyValueObservation?
        private var presentedBoundsObservation: NSKeyValueObservation?
        private var isAligningPresentedCenter = false

        init(
            placement: AppSplitColumnSheetEdgePlacement,
            columnWidth: CGFloat,
            targetWidth: CGFloat,
            targetHeight: CGFloat?,
            locksFullColumnHeightWhenTargetNil: Bool,
            anchorView: UIView?
        ) {
            self.placement = placement
            self.columnWidth = columnWidth
            self.targetWidth = targetWidth
            self.targetHeight = targetHeight
            self.locksFullColumnHeightWhenTargetNil = locksFullColumnHeightWhenTargetNil
            self.anchorView = anchorView
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func loadView() {
            let view = AnchorProbeView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.onWindowOrLayoutChange = { [weak self] in
                self?.applySplitCommentsSheetLayoutIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applySplitCommentsSheetLayoutIfNeeded()
                }
            }
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                applySplitCommentsSheetLayoutIfNeeded()
                DispatchQueue.main.async { [weak self] in
                    self?.applySplitCommentsSheetLayoutIfNeeded()
                }
            }
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applySplitCommentsSheetLayoutIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.applySplitCommentsSheetLayoutIfNeeded()
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            applySplitCommentsSheetLayoutIfNeeded()
        }

        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(
                alongsideTransition: { [weak self] _ in self?.applySplitCommentsSheetLayoutIfNeeded() },
                completion: { [weak self] _ in self?.applySplitCommentsSheetLayoutIfNeeded() }
            )
        }

        func applySplitCommentsSheetLayoutIfNeeded() {
            guard let presentedVC = enclosingSheetPresentedController(),
                  let sheet = presentedVC.sheetPresentationController
            else {
                return
            }
            installObserverIfNeeded(on: presentedVC)
            let clampedWidth = max(targetWidth.rounded(), 300)
            let resolvedHeight: CGFloat? = {
                if let targetHeight, targetHeight.isFinite, targetHeight > 0 {
                    return targetHeight.rounded()
                }
                guard locksFullColumnHeightWhenTargetNil else {
                    return nil
                }
                let containerHeight = sheet.containerView?.bounds.height
                    ?? presentedVC.viewIfLoaded?.window?.bounds.height
                    ?? 0
                return containerHeight > 200 ? (containerHeight - 16).rounded() : nil
            }()
            if sheet.prefersPageSizing {
                sheet.prefersPageSizing = false
            }
            if !sheet.prefersEdgeAttachedInCompactHeight {
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
            if !sheet.widthFollowsPreferredContentSizeWhenEdgeAttached {
                sheet.widthFollowsPreferredContentSizeWhenEdgeAttached = true
            }
            if locksFullColumnHeightWhenTargetNil || sheet.detents.count <= 1 {
                let targetUndimmedID = sheet.detents.last?.identifier ?? .large
                if sheet.largestUndimmedDetentIdentifier != targetUndimmedID {
                    sheet.largestUndimmedDetentIdentifier = targetUndimmedID
                }
            }
            if #available(iOS 27.0, *) {
                if sheet.sourceView != nil {
                    sheet.sourceView = nil
                }
                let desiredPlacement: UISheetPresentationController.Placement =
                    placement == .leading ? .leading : .trailing
                if sheet.preferredPlacement != desiredPlacement {
                    sheet.preferredPlacement = desiredPlacement
                }
            } else if let anchorView, anchorView.window != nil, sheet.sourceView !== anchorView {
                sheet.sourceView = anchorView
            }
            if let resolvedHeight, resolvedHeight > 0 {
                if abs(presentedVC.preferredContentSize.width - clampedWidth) > 0.5
                    || abs(presentedVC.preferredContentSize.height - resolvedHeight) > 0.5
                {
                    presentedVC.preferredContentSize = CGSize(width: clampedWidth, height: resolvedHeight)
                }
            } else if abs(presentedVC.preferredContentSize.width - clampedWidth) > 0.5 {
                presentedVC.preferredContentSize = CGSize(width: clampedWidth, height: 0)
            }
            installSheetAlignmentObserversIfNeeded(sheet: sheet)
            alignPresentedSheetHorizontallyIfNeeded(sheet: sheet)
            if placement == .trailing {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: presentedVC.view.window ?? view.window,
                    containerView: sheet.containerView
                )
            }
        }

        func tearDownObservations() {
            presentedCenterObservation?.invalidate()
            presentedCenterObservation = nil
            presentedBoundsObservation?.invalidate()
            presentedBoundsObservation = nil
            observedPresentedView = nil
            installedObserverView?.removeFromSuperview()
            installedObserverView = nil
            installedContainerObserverView?.removeFromSuperview()
            installedContainerObserverView = nil
        }

        private func installSheetAlignmentObserversIfNeeded(sheet: UISheetPresentationController) {
            if let containerView = sheet.containerView,
               installedContainerObserverView?.superview !== containerView
            {
                installedContainerObserverView?.onLayoutOrSafeAreaChange = nil
                installedContainerObserverView?.removeFromSuperview()
                let containerObserver = ObserverView(frame: containerView.bounds)
                containerObserver.backgroundColor = .clear
                containerObserver.isUserInteractionEnabled = false
                containerObserver.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                containerObserver.onLayoutOrSafeAreaChange = { [weak self] in
                    guard let self else { return }
                    if self.placement == .trailing,
                       let presentedVC = self.enclosingSheetPresentedController()
                    {
                        AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                            presentedVC: presentedVC,
                            window: presentedVC.view.window ?? self.view.window,
                            containerView: presentedVC.sheetPresentationController?.containerView
                        )
                    }
                    self.alignPresentedSheetHorizontallyIfNeeded()
                }
                installedContainerObserverView = containerObserver
                containerView.insertSubview(containerObserver, at: 0)
            }

            if let presentedView = sheet.presentedView,
               observedPresentedView !== presentedView
            {
                presentedCenterObservation?.invalidate()
                presentedBoundsObservation?.invalidate()
                observedPresentedView = presentedView
                presentedCenterObservation = presentedView.observe(\.center, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.alignPresentedSheetHorizontallyIfNeeded()
                    }
                }
                presentedBoundsObservation = presentedView.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.alignPresentedSheetHorizontallyIfNeeded()
                    }
                }
            }
        }

        private func alignPresentedSheetHorizontallyIfNeeded(sheet explicitSheet: UISheetPresentationController? = nil) {
            guard !isAligningPresentedCenter else { return }
            guard let sheet = explicitSheet ?? enclosingSheetPresentedController()?.sheetPresentationController,
                  let containerView = sheet.containerView,
                  let presentedView = sheet.presentedView
            else {
                return
            }
            let anchorRect: CGRect? = {
                guard placement == .trailing,
                      let anchorView,
                      anchorView.window != nil,
                      anchorView.window === containerView.window,
                      !anchorView.isHidden,
                      anchorView.bounds.width >= 260
                else {
                    return nil
                }
                return anchorView.convert(anchorView.bounds, to: containerView)
            }()
            guard let desiredCenterX = AppSheetSizingPolicy.splitColumnSheetCenterX(
                containerBounds: containerView.bounds,
                columnWidth: columnWidth,
                presentedWidth: presentedView.bounds.width,
                isLeading: placement == .leading,
                anchorFrameInContainer: anchorRect
            ) else {
                return
            }
            guard abs(presentedView.center.x - desiredCenterX) > 0.5 else {
                return
            }
            isAligningPresentedCenter = true
            defer { isAligningPresentedCenter = false }
            presentedView.center = CGPoint(x: desiredCenterX, y: presentedView.center.y)
            if placement == .trailing, let presentedVC = enclosingSheetPresentedController() {
                AppDuoSheetTrailingSafeAreaNeutralizer.neutralize(
                    presentedVC: presentedVC,
                    window: presentedVC.view.window ?? view.window,
                    containerView: containerView
                )
            }
        }

        private func installObserverIfNeeded(on presentedVC: UIViewController) {
            if let sheet = presentedVC.sheetPresentationController {
                installSheetAlignmentObserversIfNeeded(sheet: sheet)
            }
        }

        private func enclosingSheetPresentedController() -> UIViewController? {
            appEnclosingPresentedSheetController()
        }
    }
}

private struct AppSplitCommentsSheetPresentationModifier: ViewModifier {
    let columnWidth: CGFloat
    let targetWidth: CGFloat
    let targetHeight: CGFloat?
    weak var anchorView: UIView?

    @ViewBuilder
    func body(content: Content) -> some View {
        let configured = content
            .ignoresSafeArea(.container, edges: .trailing)
            .environment(\.usesSplitCommentsTopBarChrome, true)
            .environment(\.videoDetailStandardHorizontalInset, 14)
            .presentationSizing(
                AppSplitCommentsSheetPresentationSizing(targetWidth: targetWidth, targetHeight: targetHeight)
            )
            .background {
                AppSplitCommentsSheetConfigurator(
                    columnWidth: columnWidth,
                    targetWidth: targetWidth,
                    targetHeight: targetHeight,
                    anchorView: anchorView
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
        if #available(iOS 27.0, *) {
            configured.presentationPlacement(.trailing)
        } else {
            configured
        }
    }
}

private struct AppSplitPlayerSheetPresentationModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let selectionItemCount: Int?
    @State private var selectedDetent: PresentationDetent?

    @ViewBuilder
    func body(content: Content) -> some View {
        let spec = AppSheetSizingPolicy.splitPlayerSheetSpec(
            context: context,
            kind: kind,
            selectionItemCount: selectionItemCount,
            isAccessibilityDynamicType: dynamicTypeSize.isAccessibilitySize
        )
        let selectionBinding = Binding<PresentationDetent>(
            get: {
                if let selectedDetent, spec.detents.contains(selectedDetent) {
                    return selectedDetent
                }
                return spec.restingDetent
            },
            set: { newValue in
                selectedDetent = newValue
            }
        )
        let configured = content
            .environment(\.usesSplitCommentsTopBarChrome, true)
            .environment(\.isSplitPlayerSelectionSheet, selectionItemCount != nil)
            .environment(\.isSplitPlayerTwoColumnGridEnabled, spec.usesTwoColumnGrid)
            .presentationDetents(spec.detents, selection: selectionBinding)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .presentationBackgroundInteraction(.enabled)
            .presentationSizing(
                AppSplitCommentsSheetPresentationSizing(
                    targetWidth: spec.targetWidth,
                    targetHeight: nil
                )
            )
            .background {
                AppSplitCommentsSheetConfigurator(
                    placement: .leading,
                    columnWidth: context.resolvedSplitPlayerColumnWidth,
                    targetWidth: spec.targetWidth,
                    targetHeight: nil,
                    locksFullColumnHeightWhenTargetNil: false,
                    anchorView: nil
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
            .onAppear {
                selectedDetent = spec.restingDetent
            }
        if #available(iOS 27.0, *) {
            configured.presentationPlacement(.leading)
        } else {
            configured
        }
    }
}

private struct AppFullWidthSheetPresentationModifier: ViewModifier {
    let fallbackWidth: CGFloat?
    var maxAllowedHeight: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .presentationSizing(AppFullWidthSheetPresentationSizing(fallbackWidth: fallbackWidth))
            .background {
                AppFullWidthSheetConfigurator(maxAllowedHeight: maxAllowedHeight)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
    }
}

private struct AppStackedBelowVideoSheetPresentationModifier: ViewModifier {
    let spec: AppStackedBelowVideoSheetSpec
    let allowBackgroundInteraction: Bool
    let fallbackWidth: CGFloat?
    let usesCompactTopBarChrome: Bool
    @StateObject private var selectionBox = AppManagedSheetDetentSelectionBox()

    func body(content: Content) -> some View {
        let selectionBinding = Binding<PresentationDetent>(
            get: {
                if let selectedDetent = selectionBox.selectedDetent, spec.detents.contains(selectedDetent) {
                    return selectedDetent
                }
                return spec.initialDetent
            },
            set: { newValue in
                selectionBox.selectedDetent = newValue
            }
        )
        content
            .environment(\.usesSplitCommentsTopBarChrome, usesCompactTopBarChrome)
            .environment(\.appManagedStackedBelowVideoSheetSpec, spec)
            .environment(\.appManagedStackedBelowVideoSelectionBox, selectionBox)
            .presentationDetents(spec.detents, selection: selectionBinding)
            .presentationDragIndicator(.visible)
            .presentationContentInteraction(.scrolls)
            .appFullWidthSheetPresentation(fallbackWidth: fallbackWidth, maxAllowedHeight: spec.maxHeight)
            .modifier(
                AppSheetBackgroundInteractionModifier(
                    enabled: allowBackgroundInteraction,
                    availableDetents: spec.detents,
                    upThroughDetent: spec.maxDetent
                )
            )
            .onAppear {
                selectionBox.selectedDetent = spec.initialDetent
            }
            .onChange(of: spec) { _, nextSpec in
                selectionBox.selectedDetent = nextSpec.initialDetent
            }
    }
}

private struct AppFullWidthVideoSheetPresentedModifier<SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var isPresented: Bool
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let selectedDetent: Binding<PresentationDetent>?
    let overrideColorScheme: ColorScheme?
    let dragIndicatorVisibility: Visibility
    let prefersSystemPageSizingOnIPad: Bool
    let anchorsToSplitCommentsColumn: Bool
    let anchorsToSplitPlayerColumn: Bool
    let splitSelectionItemCount: Int?
    weak var splitCommentsAnchorView: UIView?
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = overrideColorScheme ?? AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let usesSplitCommentsSheet =
            anchorsToSplitCommentsColumn && context.adaptiveMode == .twoColumnSplit && !context.usesFullscreenLayout
        let usesSplitPlayerSheet =
            !usesSplitCommentsSheet
            && anchorsToSplitPlayerColumn
            && context.adaptiveMode == .twoColumnSplit
            && !context.usesFullscreenLayout
        let belowHeight = context.belowVideoDetentHeight
        let stackedBelowSpec: AppStackedBelowVideoSheetSpec? =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet && customDetents == nil && selectedDetent == nil)
            ? belowHeight.map {
                AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                    kind: kind,
                    belowVideoHeight: $0,
                    selectionItemCount: splitSelectionItemCount,
                    requiresDualDetentForEdgeAttachment: context.requiresDualDetentForBelowVideoEdgeAttachment
                )
            } : nil
        let portraitMaxFraction =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet)
            ? context.portraitVideoSheetMaxFraction : nil
        let detents: Set<PresentationDetent> =
            if usesSplitCommentsSheet {
                [.large]
            } else {
                customDetents ?? AppSheetSizingPolicy.resolveDetents(
                    kind: kind,
                    belowVideoHeight: belowHeight,
                    shortContentFraction: shortContentFraction,
                    maxFraction: portraitMaxFraction
                )
            }
        let interactionDetent: PresentationDetent? =
            if usesSplitCommentsSheet {
                .large
            } else {
                belowHeight.map { .height($0) }
                    ?? portraitMaxFraction.flatMap { fraction in
                        let maxDetent = PresentationDetent.fraction(fraction)
                        return detents.contains(maxDetent) ? maxDetent : .medium
                    }
            }
        let splitSheetWidth = max((context.resolvedSplitCommentsWidth - 12).rounded(), 300)
        let splitSheetHeight: CGFloat? = context.containerHeight > 200
            ? (context.containerHeight - 16).rounded() : nil

        content
            .sheet(isPresented: $isPresented) {
                let baseSheet = sheetContent()
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                if usesSplitPlayerSheet {
                    baseSheet.modifier(
                        AppSplitPlayerSheetPresentationModifier(
                            context: context,
                            kind: kind,
                            selectionItemCount: splitSelectionItemCount
                        )
                    )
                } else if let stackedBelowSpec {
                    baseSheet.modifier(
                        AppStackedBelowVideoSheetPresentationModifier(
                            spec: stackedBelowSpec,
                            allowBackgroundInteraction: allowBackgroundInteraction,
                            fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil,
                            usesCompactTopBarChrome: context.isDuoDisplay
                        )
                    )
                } else {
                    let detentedBase: AnyView = if let selectedDetent {
                        AnyView(baseSheet.presentationDetents(detents, selection: selectedDetent))
                    } else {
                        AnyView(baseSheet.presentationDetents(detents))
                    }
                    let configured = detentedBase
                        .modifier(AppSheetScrollInteractionModifier(prefersScrolls: portraitMaxFraction != nil))
                        .presentationDragIndicator(dragIndicatorVisibility)
                        .modifier(
                            AppSheetBackgroundInteractionModifier(
                                enabled: allowBackgroundInteraction || usesSplitCommentsSheet,
                                availableDetents: detents,
                                upThroughDetent: interactionDetent
                            )
                        )
                    if usesSplitCommentsSheet {
                        configured.modifier(
                            AppSplitCommentsSheetPresentationModifier(
                                columnWidth: context.resolvedSplitCommentsWidth,
                                targetWidth: splitSheetWidth,
                                targetHeight: splitSheetHeight,
                                anchorView: splitCommentsAnchorView
                            )
                        )
                    } else if prefersSystemPageSizingOnIPad
                        && !context.isDuoDisplay
                        && UIDevice.current.userInterfaceIdiom == .pad
                    {
                        configured
                            .presentationSizing(.page)
                    } else {
                        configured
                            .environment(\.usesSplitCommentsTopBarChrome, context.isDuoDisplay)
                            .appFullWidthSheetPresentation(
                                fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                            )
                    }
                }
            }
    }
}

private struct AppFullWidthVideoSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let context: AppVideoSheetContext
    let kind: AppSheetPresentationKind
    let allowBackgroundInteraction: Bool
    let shortContentFraction: CGFloat
    let customDetents: Set<PresentationDetent>?
    let anchorsToSplitCommentsColumn: Bool
    let anchorsToSplitPlayerColumn: Bool
    let splitSelectionItemCount: ((Item) -> Int)?
    weak var splitCommentsAnchorView: UIView?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        let usesSplitCommentsSheet =
            anchorsToSplitCommentsColumn && context.adaptiveMode == .twoColumnSplit && !context.usesFullscreenLayout
        let usesSplitPlayerSheet =
            !usesSplitCommentsSheet
            && anchorsToSplitPlayerColumn
            && context.adaptiveMode == .twoColumnSplit
            && !context.usesFullscreenLayout
        let belowHeight = context.belowVideoDetentHeight
        let portraitMaxFraction =
            (!usesSplitCommentsSheet && !usesSplitPlayerSheet)
            ? context.portraitVideoSheetMaxFraction : nil
        let detents: Set<PresentationDetent> =
            if usesSplitCommentsSheet {
                [.large]
            } else {
                customDetents ?? AppSheetSizingPolicy.resolveDetents(
                    kind: kind,
                    belowVideoHeight: belowHeight,
                    shortContentFraction: shortContentFraction,
                    maxFraction: portraitMaxFraction
                )
            }
        let interactionDetent: PresentationDetent? =
            if usesSplitCommentsSheet {
                .large
            } else {
                belowHeight.map { .height($0) }
                    ?? portraitMaxFraction.flatMap { fraction in
                        let maxDetent = PresentationDetent.fraction(fraction)
                        return detents.contains(maxDetent) ? maxDetent : .medium
                    }
            }
        let splitSheetWidth = max((context.resolvedSplitCommentsWidth - 12).rounded(), 300)
        let splitSheetHeight: CGFloat? = context.containerHeight > 200
            ? (context.containerHeight - 16).rounded() : nil

        content
            .sheet(item: $item) { current in
                let rawSheet = sheetContent(current)
                    .softTopScrollEdgeContainer()
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.appAdaptiveVideoSheetManagedDetents, true)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                if usesSplitPlayerSheet {
                    rawSheet.modifier(
                        AppSplitPlayerSheetPresentationModifier(
                            context: context,
                            kind: kind,
                            selectionItemCount: splitSelectionItemCount?(current)
                        )
                    )
                } else if !usesSplitCommentsSheet, customDetents == nil, let belowHeight {
                    let stackedBelowSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                        kind: kind,
                        belowVideoHeight: belowHeight,
                        selectionItemCount: splitSelectionItemCount?(current),
                        requiresDualDetentForEdgeAttachment: context.requiresDualDetentForBelowVideoEdgeAttachment
                    )
                    rawSheet.modifier(
                        AppStackedBelowVideoSheetPresentationModifier(
                            spec: stackedBelowSpec,
                            allowBackgroundInteraction: allowBackgroundInteraction,
                            fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil,
                            usesCompactTopBarChrome: context.isDuoDisplay
                        )
                    )
                } else {
                    let baseSheet = rawSheet
                        .presentationDetents(detents)
                        .modifier(AppSheetScrollInteractionModifier(prefersScrolls: portraitMaxFraction != nil))
                        .presentationDragIndicator(.visible)
                        .modifier(
                            AppSheetBackgroundInteractionModifier(
                                enabled: allowBackgroundInteraction || usesSplitCommentsSheet,
                                availableDetents: detents,
                                upThroughDetent: interactionDetent
                            )
                        )
                    if usesSplitCommentsSheet {
                        baseSheet.modifier(
                            AppSplitCommentsSheetPresentationModifier(
                                columnWidth: context.resolvedSplitCommentsWidth,
                                targetWidth: splitSheetWidth,
                                targetHeight: splitSheetHeight,
                                anchorView: splitCommentsAnchorView
                            )
                        )
                    } else {
                        baseSheet
                            .environment(\.usesSplitCommentsTopBarChrome, context.isDuoDisplay)
                            .appFullWidthSheetPresentation(
                                fallbackWidth: context.containerWidth > 0 ? context.containerWidth : nil
                            )
                    }
                }
            }
    }
}

private struct AppFullWidthCommentSheetItemModifier<Item: Identifiable, SheetContent: View>: ViewModifier {
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Binding var item: Item?
    let sheetContent: (Item) -> SheetContent

    func body(content: Content) -> some View {
        let resolvedSheetColorScheme = AppSheetAppearancePolicy.resolvedColorScheme(
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        content
            .sheet(item: $item) { current in
                sheetContent(current)
                    .appSynchronizedSheetAppearance(colorScheme: resolvedSheetColorScheme)
                    .environment(\.videoDetailSplitColumnOverlay, nil)
                    .environment(\.videoDetailSplitSheetDismiss, nil)
                    .appFullWidthSheetPresentation()
            }
    }
}

private struct AppSheetScrollInteractionModifier: ViewModifier {
    let prefersScrolls: Bool

    func body(content: Content) -> some View {
        if prefersScrolls {
            content.presentationContentInteraction(.scrolls)
        } else {
            content
        }
    }
}

private struct AppSheetBackgroundInteractionModifier: ViewModifier {
    let enabled: Bool
    let availableDetents: Set<PresentationDetent>
    let upThroughDetent: PresentationDetent?

    func body(content: Content) -> some View {
        let targetDetent = upThroughDetent ?? .medium
        if enabled, availableDetents.contains(targetDetent) {
            content.presentationBackgroundInteraction(.enabled(upThrough: targetDetent))
        } else {
            content
        }
    }
}

extension View {
    func appNativeSheetRootChrome(
        title: String,
        closeAccessibilityIdentifier: String = "",
        onClose: @escaping () -> Void
    ) -> some View {
        modifier(
            AppNativeSheetRootCloseOnlyChromeModifier(
                title: title,
                closeAccessibilityIdentifier: closeAccessibilityIdentifier,
                onClose: onClose
            )
        )
    }

    func appNativeSheetRootChrome<TrailingContent: View>(
        title: String,
        closeAccessibilityIdentifier: String = "",
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: () -> TrailingContent
    ) -> some View {
        modifier(
            AppNativeSheetRootChromeModifier(
                title: title,
                closeAccessibilityIdentifier: closeAccessibilityIdentifier,
                onClose: onClose,
                trailingContent: trailing()
            )
        )
    }

    func appNativeSheetSubpageChrome(
        title: String,
        backAccessibilityIdentifier: String = "",
        onBack: @escaping () -> Void
    ) -> some View {
        modifier(
            AppNativeSheetSubpageBackOnlyChromeModifier(
                title: title,
                backAccessibilityIdentifier: backAccessibilityIdentifier,
                onBack: onBack
            )
        )
    }

    func appNativeSheetSubpageChrome<TrailingContent: View>(
        title: String,
        backAccessibilityIdentifier: String = "",
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: () -> TrailingContent
    ) -> some View {
        modifier(
            AppNativeSheetSubpageChromeModifier(
                title: title,
                backAccessibilityIdentifier: backAccessibilityIdentifier,
                onBack: onBack,
                trailingContent: trailing()
            )
        )
    }

    func appSynchronizedSheetAppearance(colorScheme: ColorScheme? = nil) -> some View {
        modifier(AppSynchronizedSheetAppearanceModifier(explicitColorScheme: colorScheme))
    }

    func appNativeNonVideoSheetSizing(
        kind: AppSheetPresentationKind = .mediumOrLarge,
        wideSizing: AppNonVideoWideSizing = .form,
        shortContentFraction: CGFloat = 0.42
    ) -> some View {
        modifier(
            AppNativeNonVideoSheetSizingModifier(
                kind: kind,
                wideSizing: wideSizing,
                shortContentFraction: shortContentFraction
            )
        )
    }

    func appFullWidthSheetPresentation(
        fallbackWidth: CGFloat? = nil,
        maxAllowedHeight: CGFloat? = nil
    ) -> some View {
        modifier(
            AppFullWidthSheetPresentationModifier(
                fallbackWidth: fallbackWidth,
                maxAllowedHeight: maxAllowedHeight
            )
        )
    }

    func appFullWidthVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        selectedDetent: Binding<PresentationDetent>? = nil,
        overrideColorScheme: ColorScheme? = nil,
        dragIndicatorVisibility: Visibility = .visible,
        prefersSystemPageSizingOnIPad: Bool = false,
        anchorsToSplitCommentsColumn: Bool = false,
        anchorsToSplitPlayerColumn: Bool = false,
        splitSelectionItemCount: Int? = nil,
        splitCommentsAnchorView: UIView? = nil,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppFullWidthVideoSheetPresentedModifier(
                isPresented: isPresented,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                selectedDetent: selectedDetent,
                overrideColorScheme: overrideColorScheme,
                dragIndicatorVisibility: dragIndicatorVisibility,
                prefersSystemPageSizingOnIPad: prefersSystemPageSizingOnIPad,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn,
                splitSelectionItemCount: splitSelectionItemCount,
                splitCommentsAnchorView: splitCommentsAnchorView,
                sheetContent: content
            )
        )
    }

    func appFullWidthVideoSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        anchorsToSplitCommentsColumn: Bool = false,
        anchorsToSplitPlayerColumn: Bool = false,
        splitSelectionItemCount: ((Item) -> Int)? = nil,
        splitCommentsAnchorView: UIView? = nil,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(
            AppFullWidthVideoSheetItemModifier(
                item: item,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                anchorsToSplitCommentsColumn: anchorsToSplitCommentsColumn,
                anchorsToSplitPlayerColumn: anchorsToSplitPlayerColumn,
                splitSelectionItemCount: splitSelectionItemCount,
                splitCommentsAnchorView: splitCommentsAnchorView,
                sheetContent: content
            )
        )
    }

    func appFullWidthCommentSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(AppFullWidthCommentSheetItemModifier(item: item, sheetContent: content))
    }

    func appAdaptiveVideoSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        handlesInspector: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(
            AppAdaptiveVideoSheetPresentedModifier(
                isPresented: isPresented,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                handlesInspector: handlesInspector,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                sheetContent: content
            )
        )
    }

    func appAdaptiveVideoSheet<Item: Identifiable, SheetContent: View>(
        item: Binding<Item?>,
        context: AppVideoSheetContext,
        kind: AppSheetPresentationKind = .mediumOrLarge,
        allowBackgroundInteraction: Bool = true,
        handlesInspector: Bool = true,
        shortContentFraction: CGFloat = 0.42,
        customDetents: Set<PresentationDetent>? = nil,
        @ViewBuilder content: @escaping (Item) -> SheetContent
    ) -> some View {
        modifier(
            AppAdaptiveVideoSheetItemModifier(
                item: item,
                context: context,
                kind: kind,
                allowBackgroundInteraction: allowBackgroundInteraction,
                handlesInspector: handlesInspector,
                shortContentFraction: shortContentFraction,
                customDetents: customDetents,
                sheetContent: content
            )
        )
    }
}
