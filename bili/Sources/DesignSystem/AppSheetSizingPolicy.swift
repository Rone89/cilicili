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
