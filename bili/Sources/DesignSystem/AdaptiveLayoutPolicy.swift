import CoreGraphics
import SwiftUI
import UIKit

nonisolated enum AdaptiveWidthTier: Int, Comparable, Sendable {
    case compact = 0
    case medium = 1
    case expanded = 2
    case wide = 3
    static func < (lhs: AdaptiveWidthTier, rhs: AdaptiveWidthTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

nonisolated enum VideoDetailAdaptiveMode: Equatable, Sendable {
    case compactStacked
    case twoColumnSplit
    case fullscreen
}

nonisolated enum DuoBarAxisPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case horizontal
    case vertical
    var id: String { rawValue }
    var title: String { self == .horizontal ? "横向底栏" : "右侧竖栏" }
    var disablesVerticalBar: Bool { self == .horizontal }
}

nonisolated enum PadGridColumnDensity: String, CaseIterable, Hashable, Identifiable, Codable, Sendable {
    case spacious
    case standard
    case compact

    static let storageKey = "cc.bili.display.padGridColumnDensity.v1"
    static let defaultValue: Self = .standard

    var id: String { rawValue }

    var portraitCap: Int {
        switch self {
        case .spacious: 2
        case .standard: 3
        case .compact: 4
        }
    }

    var landscapeCap: Int {
        switch self {
        case .spacious: 3
        case .standard: 4
        case .compact: 5
        }
    }

    var title: String {
        switch self {
        case .spacious: "宽松（竖 2 横 3）"
        case .standard: "标准（竖 3 横 4）"
        case .compact: "紧凑（竖 4 横 5）"
        }
    }

    static func normalized(_ rawValue: String?) -> Self {
        guard let rawValue, let value = Self(rawValue: rawValue) else { return defaultValue }
        return value
    }
}

extension EnvironmentValues {
    @Entry var padGridColumnDensity: PadGridColumnDensity = .defaultValue
}

nonisolated enum SplitDetailRotationFullscreenAction: Equatable, Sendable {
    case keepCurrent
    case enterInPlaceFullscreen
    case exitInPlaceFullscreen
}

nonisolated enum AdaptiveLayoutPolicy {
    static let compactSmallHorizontalInset: CGFloat = LibraryStore.compactPageHorizontalInset
    static let compactHorizontalInset: CGFloat = LibraryStore.regularPageHorizontalInset
    /// Compact media cover grids (Home/DailyPicks/Live/Dynamic multi-column) use a tighter 12pt outer frame
    /// so two-column 16:9 covers gain ~7% area while keeping outer margin strictly wider than the 10pt column gutter.
    static let compactMediaGridHorizontalInset: CGFloat = 12
    static let compactMediaGridColumnSpacing: CGFloat = 10
    static let regularBorderlessMediaGridColumnSpacing: CGFloat = 14
    static let regularBorderedMediaGridColumnSpacing: CGFloat = 12
    static let compactBorderlessMediaGridRowSpacing: CGFloat = 18
    static let regularBorderlessMediaGridRowSpacing: CGFloat = 20
    static let compactBorderedMediaGridRowSpacing: CGFloat = 14
    static let regularBorderedMediaGridRowSpacing: CGFloat = 16
    static let mediumHorizontalInset: CGFloat = 24
    static let expandedHorizontalInset: CGFloat = 28
    static let wideHorizontalInset: CGFloat = 32
    static let readingColumnMaxWidth: CGFloat = 720
    static let formListMaxWidth: CGFloat = 680
    static let readableListMaxWidth: CGFloat = 760
    static let singleColumnFeedMaxWidth: CGFloat = 640
    static let multiColumnFeedMaxWidth: CGFloat = 1360
    static let searchResultsMaxWidth: CGFloat = 1280
    static let videoDetailSplitMinWidth: CGFloat = 700
    static let videoDetailSplitMinHeight: CGFloat = 460
    static func widthTier(
        containerSize: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil, adaptiveEnabled: Bool = true
    ) -> AdaptiveWidthTier {
        guard adaptiveEnabled else { return .compact }
        let width = max(containerSize.width, 0)
        let height = max(containerSize.height, 0)
        guard width > 0 else { return .compact }
        if horizontalSizeClass == .compact, height > 0, height < 500 { return .compact }
        switch width {
        case ..<560: return .compact
        case 560..<840: return .medium
        case 840..<1120: return .expanded
        default: return .wide
        }
    }
    static func horizontalInset(
        for containerWidth: CGFloat, horizontalSizeClass: UserInterfaceSizeClass? = nil, containerHeight: CGFloat = 900,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        switch widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        {
        case .compact:
            let effectiveWidth =
                (horizontalSizeClass == .compact && containerHeight > 0 && containerHeight < 500
                    && containerWidth > containerHeight) ? containerHeight : containerWidth
            return LibraryStore.standardPageHorizontalInset(forWidth: effectiveWidth)
        case .medium: return mediumHorizontalInset
        case .expanded: return expandedHorizontalInset
        case .wide: return wideHorizontalInset
        }
    }
    static func mediaGridHorizontalInset(
        for containerWidth: CGFloat, horizontalSizeClass: UserInterfaceSizeClass? = nil, containerHeight: CGFloat = 900,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        switch widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        {
        case .compact: return compactMediaGridHorizontalInset
        case .medium: return mediumHorizontalInset
        case .expanded: return expandedHorizontalInset
        case .wide: return wideHorizontalInset
        }
    }
    static func mediaGridColumnSpacing(
        for containerWidth: CGFloat, horizontalSizeClass: UserInterfaceSizeClass? = nil, containerHeight: CGFloat = 900,
        isBordered: Bool, adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let tier = widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        if tier == .compact {
            return compactMediaGridColumnSpacing
        }
        return isBordered ? regularBorderedMediaGridColumnSpacing : regularBorderlessMediaGridColumnSpacing
    }
    static func mediaGridRowSpacing(
        for containerWidth: CGFloat, horizontalSizeClass: UserInterfaceSizeClass? = nil, containerHeight: CGFloat = 900,
        isBordered: Bool, adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let tier = widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        if tier == .compact {
            return isBordered ? compactBorderedMediaGridRowSpacing : compactBorderlessMediaGridRowSpacing
        }
        return isBordered ? regularBorderedMediaGridRowSpacing : regularBorderlessMediaGridRowSpacing
    }
    static func duoAdjustedGridColumns(
        _ columns: Int, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom = .phone
    ) -> Int {
        guard isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) else {
            return columns
        }
        // Portrait Duo inner display keeps 3 columns per explicit UX decision;
        // landscape Duo inner display enforces even column counts so no column crosses the center fold.
        guard containerSize.width > containerSize.height, columns > 2, columns % 2 == 1 else {
            return columns
        }
        return columns - 1
    }
    static func isPadGridCanvas(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Bool {
        if userInterfaceIdiom == .pad { return true }
        if userInterfaceIdiom == .phone { return false }
        let minSide = min(containerSize.width, containerSize.height)
        let maxSide = max(containerSize.width, containerSize.height)
        return minSide >= 700 || (maxSide >= 1024 && minSide >= 500)
    }
    private static func resolvedDuoCheckIdiom(
        containerWidth: CGFloat, userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> UIUserInterfaceIdiom {
        switch userInterfaceIdiom {
        case .pad: return .pad
        case .phone: return .phone
        default: return containerWidth >= 1024 ? .pad : .phone
        }
    }
    static func padAdjustedGridColumns(
        _ columns: Int, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified,
        density: PadGridColumnDensity = .defaultValue
    ) -> Int {
        guard isPadGridCanvas(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) else {
            return columns
        }
        let cap = containerSize.height > containerSize.width ? density.portraitCap : density.landscapeCap
        return min(columns, cap)
    }
    static func shouldHideRootBrowsingStatusBar(
        isDuoInnerDisplay: Bool,
        isDuoFoldedCoverDisplay: Bool = false,
        isPadDisplay: Bool = false,
        hidesPlaybackStatusBar: Bool
    ) -> Bool {
        isDuoInnerDisplay || isDuoFoldedCoverDisplay || isPadDisplay || hidesPlaybackStatusBar
    }
    static func shouldHideRootBrowsingHomeIndicator(hidesPlaybackStatusBar: Bool) -> Bool {
        hidesPlaybackStatusBar
    }
    static func feedGridColumnCount(
        containerWidth: CGFloat, containerHeight: CGFloat = 900, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        horizontalInset: CGFloat, columnSpacing: CGFloat, preferredMinimumCardWidth: CGFloat = 205, maxColumns: Int = 5,
        adaptiveEnabled: Bool = true, padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Int {
        let size = CGSize(width: containerWidth, height: containerHeight)
        let tier = widthTier(
            containerSize: size, horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        guard tier != .compact else { return 2 }
        let width = max(containerWidth, 0)
        let isCompactPad =
            padGridColumnDensity == .compact
            && isPadGridCanvas(containerSize: size, userInterfaceIdiom: userInterfaceIdiom)
        let rawColumns: Int
        if isCompactPad {
            switch width {
            case ..<560: rawColumns = 2
            case 560..<720: rawColumns = 3
            case 720..<1040: rawColumns = 4
            default:
                let availableWidth = max(min(width, multiColumnFeedMaxWidth) - horizontalInset * 2, 0)
                let minCompactWideCardWidth = min(preferredMinimumCardWidth, 190)
                rawColumns = max(
                    4, Int(floor((availableWidth + columnSpacing) / (minCompactWideCardWidth + columnSpacing))))
            }
        } else {
            switch width {
            case ..<560: rawColumns = 2
            case 560..<840: rawColumns = 3
            case 840..<1180: rawColumns = 4
            default:
                let availableWidth = max(min(width, multiColumnFeedMaxWidth) - horizontalInset * 2, 0)
                let minWideCardWidth = max(preferredMinimumCardWidth, 230)
                rawColumns = max(4, Int(floor((availableWidth + columnSpacing) / (minWideCardWidth + columnSpacing))))
            }
        }
        let clamped = max(2, min(maxColumns, rawColumns))
        let duoAdjusted = duoAdjustedGridColumns(
            clamped, containerSize: size,
            userInterfaceIdiom: resolvedDuoCheckIdiom(containerWidth: containerWidth, userInterfaceIdiom: userInterfaceIdiom))
        return padAdjustedGridColumns(
            duoAdjusted, containerSize: size, userInterfaceIdiom: userInterfaceIdiom, density: padGridColumnDensity)
    }
    static func listCardColumnCount(
        containerWidth: CGFloat, containerHeight: CGFloat = 900, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        adaptiveEnabled: Bool = true, userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Int {
        let size = CGSize(width: containerWidth, height: containerHeight)
        let base: Int
        switch widthTier(
            containerSize: size, horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        {
        case .compact: base = 1
        case .medium: base = containerWidth >= 680 ? 2 : 1
        case .expanded: base = 2
        case .wide: base = 3
        }
        return duoAdjustedGridColumns(
            base, containerSize: size,
            userInterfaceIdiom: resolvedDuoCheckIdiom(containerWidth: containerWidth, userInterfaceIdiom: userInterfaceIdiom))
    }
    static func searchDiscoveryColumnCount(
        containerWidth: CGFloat, containerHeight: CGFloat = 900, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        adaptiveEnabled: Bool = true, padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Int {
        let size = CGSize(width: containerWidth, height: containerHeight)
        let tier = widthTier(
            containerSize: size, horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        let isCompactPad =
            padGridColumnDensity == .compact
            && isPadGridCanvas(containerSize: size, userInterfaceIdiom: userInterfaceIdiom)
        let base: Int
        switch tier {
        case .compact: base = 2
        case .medium: base = (isCompactPad && containerWidth >= 720) ? 4 : 3
        case .expanded: base = (isCompactPad && containerWidth >= 1040) ? 5 : 4
        case .wide: base = isCompactPad ? 5 : 4
        }
        let duoAdjusted = duoAdjustedGridColumns(
            base, containerSize: size,
            userInterfaceIdiom: resolvedDuoCheckIdiom(containerWidth: containerWidth, userInterfaceIdiom: userInterfaceIdiom))
        return padAdjustedGridColumns(
            duoAdjusted, containerSize: size, userInterfaceIdiom: userInterfaceIdiom, density: padGridColumnDensity)
    }
    static func centeredContentWidth(containerWidth: CGFloat, maxContentWidth: CGFloat, horizontalInset: CGFloat)
        -> CGFloat
    { max(min(max(containerWidth, 0), maxContentWidth) - horizontalInset * 2, 0) }
    static func readableHorizontalContentMargin(
        containerWidth: CGFloat, baseInset: CGFloat, maxContentWidth: CGFloat = formListMaxWidth,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let normalizedBase = max(baseInset, 0)
        guard adaptiveEnabled, containerWidth > 0, maxContentWidth > 0 else { return normalizedBase }
        return max(normalizedBase, floor((containerWidth - maxContentWidth) / 2))
    }
    static func standardPageLeadingMargin(
        containerSize: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil, explicitBaseInset: CGFloat? = nil,
        maxContentWidth: CGFloat = formListMaxWidth, adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let resolvedBaseInset =
            explicitBaseInset
            ?? horizontalInset(
                for: containerSize.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: containerSize.height, adaptiveEnabled: adaptiveEnabled)
        let tier = widthTier(
            containerSize: containerSize, horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: adaptiveEnabled)
        guard tier != .compact else { return max(resolvedBaseInset, 0) }
        return readableHorizontalContentMargin(
            containerWidth: containerSize.width, baseInset: resolvedBaseInset, maxContentWidth: maxContentWidth,
            adaptiveEnabled: adaptiveEnabled)
    }
    static func dynamicWaterfallColumnCount(
        containerWidth: CGFloat, containerHeight: CGFloat = 900, horizontalSizeClass: UserInterfaceSizeClass? = nil,
        horizontalInset: CGFloat = 12, columnSpacing: CGFloat = 10, adaptiveEnabled: Bool = true,
        padGridColumnDensity: PadGridColumnDensity = .defaultValue,
        userInterfaceIdiom: UIUserInterfaceIdiom = .unspecified
    ) -> Int {
        feedGridColumnCount(
            containerWidth: containerWidth, containerHeight: containerHeight, horizontalSizeClass: horizontalSizeClass,
            horizontalInset: horizontalInset, columnSpacing: columnSpacing, preferredMinimumCardWidth: 230,
            maxColumns: 5, adaptiveEnabled: adaptiveEnabled, padGridColumnDensity: padGridColumnDensity,
            userInterfaceIdiom: userInterfaceIdiom)
    }
    static func videoDetailMode(
        containerSize: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil, isFullscreenActive: Bool,
        adaptiveEnabled: Bool = true
    ) -> VideoDetailAdaptiveMode {
        if isFullscreenActive { return .fullscreen }
        guard adaptiveEnabled else { return .compactStacked }
        if horizontalSizeClass == .compact, containerSize.height < 500 { return .compactStacked }
        if containerSize.width > containerSize.height, containerSize.width >= videoDetailSplitMinWidth,
            containerSize.height >= videoDetailSplitMinHeight
        {
            return .twoColumnSplit
        }
        return .compactStacked
    }
    static let videoDetailRelatedTwoColumnMinWidth: CGFloat = 660
    static func videoDetailSplitColumnWidths(totalWidth: CGFloat) -> (
        playerColumnWidth: CGFloat, contentColumnWidth: CGFloat
    ) {
        let safeTotal = max(totalWidth, videoDetailSplitMinWidth)
        let preferredRight = min(max((safeTotal * 0.34).rounded(), 320), 420)
        let playerColumnWidth = max(safeTotal - preferredRight, 360)
        return (playerColumnWidth, max(safeTotal - playerColumnWidth, 320))
    }
    static func videoDetailRelatedColumnCount(
        for layoutWidth: CGFloat, isAccessibilityDynamicType: Bool = false
    ) -> Int {
        guard !isAccessibilityDynamicType else { return 1 }
        return layoutWidth >= videoDetailRelatedTwoColumnMinWidth ? 2 : 1
    }
    static func usesVerticalTrailingChromeRail(containerSize: CGSize, safeAreaInsets: EdgeInsets) -> Bool {
        guard containerSize.width > 0, containerSize.height > 0 else { return false }
        let maxHorizontalInset = max(safeAreaInsets.leading, safeAreaInsets.trailing)
        let minHorizontalInset = min(safeAreaInsets.leading, safeAreaInsets.trailing)
        let supportsVerticalBar =
            containerSize.height > containerSize.width || min(containerSize.width, containerSize.height) >= 450
        return supportsVerticalBar && maxHorizontalInset >= 50 && minHorizontalInset <= 16
    }
    @MainActor static func usesVerticalTrailingChromeRail(for window: UIWindow?) -> Bool {
        guard let window else { return false }
        return usesVerticalTrailingChromeRail(
            containerSize: window.bounds.size, safeAreaInsets: edgeInsets(for: window))
    }
    static func hidesPlaybackStatusBarOnDuoFoldedCover(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, userInterfaceIdiom: UIUserInterfaceIdiom = .phone
    ) -> Bool {
        isDuoFoldedCoverDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
            || usesVerticalTrailingChromeRail(containerSize: containerSize, safeAreaInsets: safeAreaInsets)
    }
    @MainActor static func hidesPlaybackStatusBarOnDuoFoldedCover(for window: UIWindow?) -> Bool {
        isDuoFoldedCoverDisplay(for: window) || usesVerticalTrailingChromeRail(for: window)
    }
    static func isDuoFoldedCoverDisplay(containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        let minSide = min(containerSize.width, containerSize.height)
        return userInterfaceIdiom == .phone && minSide >= 450 && minSide < 540
    }
    static let duoFoldedOuterVerticalRailCommentsTrailingInset: CGFloat = 78
    static func videoDetailCommentsTrailingInset(
        baseInset: CGFloat, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        adaptiveMode: VideoDetailAdaptiveMode, barAxis: DuoBarAxisPreference
    ) -> CGFloat {
        guard adaptiveMode == .compactStacked, barAxis == .vertical, containerSize.height >= containerSize.width,
            isDuoFoldedCoverDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
        else { return baseInset }
        return max(baseInset, duoFoldedOuterVerticalRailCommentsTrailingInset)
    }
    @MainActor static func videoDetailCommentsTrailingInset(
        for window: UIWindow?, baseInset: CGFloat, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        adaptiveMode: VideoDetailAdaptiveMode, barAxis: DuoBarAxisPreference
    ) -> CGFloat {
        if let window, window.bounds.width > 0, window.bounds.height > 0 {
            return videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: window.bounds.size,
                userInterfaceIdiom: window.traitCollection.userInterfaceIdiom, adaptiveMode: adaptiveMode,
                barAxis: barAxis)
        }
        return videoDetailCommentsTrailingInset(
            baseInset: baseInset, containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom,
            adaptiveMode: adaptiveMode, barAxis: barAxis)
    }
    static func isDuoDisplay(containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        isDuoFoldedCoverDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
            || isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
    }
    @MainActor static func isDuoFoldedCoverDisplay(for window: UIWindow?) -> Bool {
        guard let window else { return false }
        return isDuoFoldedCoverDisplay(
            containerSize: window.bounds.size, userInterfaceIdiom: window.traitCollection.userInterfaceIdiom)
    }
    static func disablesDuoVerticalBar(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        barAxis: DuoBarAxisPreference
    ) -> Bool {
        disablesDuoVerticalBar(
            containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom,
            outerAxis: barAxis, innerAxis: barAxis)
    }
    @MainActor static func disablesDuoVerticalBar(
        for window: UIWindow?, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        barAxis: DuoBarAxisPreference
    ) -> Bool {
        disablesDuoVerticalBar(
            for: window, containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom,
            outerAxis: barAxis, innerAxis: barAxis)
    }
    static func disablesDuoVerticalBar(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        outerAxis: DuoBarAxisPreference, innerAxis: DuoBarAxisPreference
    ) -> Bool {
        if isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) {
            return innerAxis.disablesVerticalBar
        }
        if isDuoFoldedCoverDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) {
            return outerAxis.disablesVerticalBar
        }
        return false
    }
    @MainActor static func disablesDuoVerticalBar(
        for window: UIWindow?, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        outerAxis: DuoBarAxisPreference, innerAxis: DuoBarAxisPreference
    ) -> Bool {
        if let window {
            let winIdiom = window.traitCollection.userInterfaceIdiom
            if isDuoUnfoldedInnerDisplay(containerSize: window.bounds.size, userInterfaceIdiom: winIdiom) {
                return innerAxis.disablesVerticalBar
            }
            if isDuoFoldedCoverDisplay(containerSize: window.bounds.size, userInterfaceIdiom: winIdiom) {
                return outerAxis.disablesVerticalBar
            }
        }
        return disablesDuoVerticalBar(
            containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom,
            outerAxis: outerAxis, innerAxis: innerAxis)
    }
    static func supportsDuoNativeVerticalBar(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        if isDuoFoldedCoverDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) {
            return containerSize.height >= containerSize.width
        }
        if isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) {
            return containerSize.width > containerSize.height
        }
        return false
    }
    static func usesVerticalRailForTwoColumnVideoDetail(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom, barAxis: DuoBarAxisPreference
    ) -> Bool {
        usesVerticalRailForTwoColumnVideoDetail(
            containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom, innerAxis: barAxis)
    }
    @MainActor static func usesVerticalRailForTwoColumnVideoDetail(
        for window: UIWindow?, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        barAxis: DuoBarAxisPreference
    ) -> Bool {
        usesVerticalRailForTwoColumnVideoDetail(
            for: window, containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom, innerAxis: barAxis)
    }
    static func usesVerticalRailForTwoColumnVideoDetail(
        containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom, innerAxis: DuoBarAxisPreference
    ) -> Bool {
        isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
            && containerSize.width > containerSize.height && !innerAxis.disablesVerticalBar
    }
    @MainActor static func usesVerticalRailForTwoColumnVideoDetail(
        for window: UIWindow?, containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom,
        innerAxis: DuoBarAxisPreference
    ) -> Bool {
        if let window {
            let winIdiom = window.traitCollection.userInterfaceIdiom
            if isDuoUnfoldedInnerDisplay(containerSize: window.bounds.size, userInterfaceIdiom: winIdiom) {
                return window.bounds.size.width > window.bounds.size.height && !innerAxis.disablesVerticalBar
            }
        }
        return usesVerticalRailForTwoColumnVideoDetail(
            containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom, innerAxis: innerAxis)
    }
    static func duoFoldedContentHorizontalBounds(containerBounds: CGRect, safeAreaInsets: EdgeInsets) -> (
        minX: CGFloat, width: CGFloat
    )? {
        guard usesVerticalTrailingChromeRail(containerSize: containerBounds.size, safeAreaInsets: safeAreaInsets) else {
            return nil
        }
        let safeLeading = max(safeAreaInsets.leading, 0)
        let safeTrailing = max(safeAreaInsets.trailing, 0)
        let safeWidth = max(containerBounds.width - safeLeading - safeTrailing, 0)
        let contentWidth = min(safeWidth, (containerBounds.height * 9 / 16).rounded(.down))
        guard contentWidth > 0 else { return nil }
        return (minX: containerBounds.minX + safeLeading, width: contentWidth)
    }
    static func safeContentWidth(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil,
        userInterfaceIdiom: UIUserInterfaceIdiom = .phone
    ) -> CGFloat {
        let referenceSize = windowBoundsSize ?? containerSize
        if isDuoDisplay(containerSize: referenceSize, userInterfaceIdiom: userInterfaceIdiom) {
            let effectiveWidth = max(containerSize.width, referenceSize.width)
            let leading = max(safeAreaInsets.leading, windowSafeAreaInsets?.leading ?? 0, 0)
            return max(effectiveWidth - leading, 0)
        }
        return max(containerSize.width - max(safeAreaInsets.leading, 0) - max(safeAreaInsets.trailing, 0), 0)
    }
    @MainActor static func viewport(for proxy: GeometryProxy, kind: AdaptiveViewportGeometry.Kind)
        -> AdaptiveViewportGeometry
    {
        viewport(for: AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets), kind: kind)
    }

    @MainActor static func viewport(for input: AdaptiveGeometryInput, kind: AdaptiveViewportGeometry.Kind)
        -> AdaptiveViewportGeometry
    {
        let window = foregroundWindowContext()
        return viewport(for: input, kind: kind, windowSize: window.size, windowInsets: window.insets,
            idiom: UIDevice.current.userInterfaceIdiom)
    }

    static func viewport(
        for input: AdaptiveGeometryInput, kind: AdaptiveViewportGeometry.Kind,
        windowSize: CGSize?, windowInsets: EdgeInsets?, idiom: UIUserInterfaceIdiom
    ) -> AdaptiveViewportGeometry {
        let width = safeContentWidth(
            containerSize: input.size, safeAreaInsets: input.safeAreaInsets, windowBoundsSize: windowSize,
            windowSafeAreaInsets: windowInsets, userInterfaceIdiom: idiom)
        let size = kind == .grid
            ? gridViewportSize(containerSize: input.size, safeAreaInsets: input.safeAreaInsets, safeWidth: width)
            : CGSize(width: width.rounded(.down), height: input.size.height)
        let clearance = kind == .scrollMargins
            ? duoFoldedContentMarginsTrailingClearance(
                containerSize: input.size, safeAreaInsets: input.safeAreaInsets,
                windowBoundsSize: windowSize, windowSafeAreaInsets: windowInsets)
            : duoFoldedTrailingChromeClearance(
                containerSize: input.size, safeAreaInsets: input.safeAreaInsets,
                windowBoundsSize: windowSize, windowSafeAreaInsets: windowInsets)
        return AdaptiveViewportGeometry(safeSize: size, trailingChromeClearance: clearance)
    }

    static func gridViewportSize(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, safeWidth: CGFloat
    ) -> CGSize {
        let totalHeight =
            (containerSize.height + max(safeAreaInsets.top, 0) + max(safeAreaInsets.bottom, 0)).rounded(.down)
        return CGSize(width: safeWidth.rounded(.down), height: max(totalHeight, containerSize.height.rounded(.down)))
    }
    static func duoTrailingSafeAreaAdditionalInset(
        hostSafeAreaRight: CGFloat, hostAdditionalRight: CGFloat, parentSafeAreaRight: CGFloat
    ) -> CGFloat {
        if parentSafeAreaRight > 0.5 { return -parentSafeAreaRight }
        if hostSafeAreaRight > 0.5, hostAdditionalRight >= -0.5 { return -hostSafeAreaRight }
        return 0
    }
    static func duoFoldedTrailingChromeClearance(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> CGFloat {
        0
    }
    static func duoFoldedContentMarginsTrailingClearance(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> CGFloat {
        let referenceSize = windowBoundsSize ?? containerSize
        if isDuoDisplay(containerSize: referenceSize, userInterfaceIdiom: .phone) {
            return 0
        }
        let hasVerticalRail =
            usesVerticalTrailingChromeRail(containerSize: containerSize, safeAreaInsets: safeAreaInsets)
            || (windowBoundsSize.flatMap { ws in
                windowSafeAreaInsets.map { wi in usesVerticalTrailingChromeRail(containerSize: ws, safeAreaInsets: wi) }
            } ?? false)
        guard hasVerticalRail, safeAreaInsets.trailing > 0 else { return 0 }
        return max(safeAreaInsets.trailing, windowSafeAreaInsets?.trailing ?? 0, 0)
    }
    static func isDuoUnfoldedInnerDisplay(containerSize: CGSize, userInterfaceIdiom: UIUserInterfaceIdiom) -> Bool {
        userInterfaceIdiom == .phone && min(containerSize.width, containerSize.height) >= 540
    }
    @MainActor static func allowsUnrestrictedRootOrientation(for window: UIWindow?) -> Bool {
        guard let window else { return UIDevice.current.userInterfaceIdiom == .pad }
        if window.traitCollection.userInterfaceIdiom == .pad { return true }
        let minSide = min(window.bounds.size.width, window.bounds.size.height)
        if window.traitCollection.verticalSizeClass == .compact { return false }
        if minSide > 0, minSide < 540 { return false }
        return window.traitCollection.horizontalSizeClass == .regular || minSide >= 540
    }
    @MainActor static func treatsLandscapeRotationAsSplitDetail(
        containerSize: CGSize, traitCollection: UITraitCollection?, adaptiveEnabled: Bool
    ) -> Bool {
        guard adaptiveEnabled else { return false }
        if containerSize.height > 0, containerSize.height < videoDetailSplitMinHeight { return false }
        if traitCollection?.userInterfaceIdiom == .pad { return true }
        if traitCollection?.verticalSizeClass == .compact { return false }
        if min(containerSize.width, containerSize.height) >= 540 { return true }
        return traitCollection?.horizontalSizeClass == .regular && traitCollection?.verticalSizeClass == .regular
    }
    static func splitDetailRotationFullscreenAction(
        from currentSize: CGSize, to targetSize: CGSize, isCurrentlyInPlaceFullscreen: Bool,
        isCurrentlyPortraitFullscreen: Bool, targetTreatsLandscapeAsSplitDetail: Bool, autoFullscreenEnabled: Bool
    ) -> SplitDetailRotationFullscreenAction {
        guard currentSize.width > 0, currentSize.height > 0, targetSize.width > 0, targetSize.height > 0 else {
            return .keepCurrent
        }
        // Keep the portrait feed / 「视频流」 active when rotating between Duo inner portrait and landscape.
        if isCurrentlyPortraitFullscreen {
            return .keepCurrent
        }
        let wasLandscape = currentSize.width > currentSize.height
        let isTargetLandscape = targetSize.width > targetSize.height
        if !wasLandscape, isTargetLandscape, autoFullscreenEnabled, targetTreatsLandscapeAsSplitDetail {
            return isCurrentlyInPlaceFullscreen ? .keepCurrent : .enterInPlaceFullscreen
        }
        if wasLandscape, !isTargetLandscape, isCurrentlyInPlaceFullscreen { return .exitInPlaceFullscreen }
        return .keepCurrent
    }
    static func restrictsHomeFeedLayoutToAdaptiveGrid(
        containerSize: CGSize, safeAreaInsets: EdgeInsets = .init(), userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        if userInterfaceIdiom == .pad { return true }
        guard userInterfaceIdiom == .phone else { return false }
        return isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom)
            || usesVerticalTrailingChromeRail(containerSize: containerSize, safeAreaInsets: safeAreaInsets)
            || min(containerSize.width, containerSize.height) >= 450
    }
    @MainActor static func restrictsHomeFeedLayoutToAdaptiveGrid(for window: UIWindow?) -> Bool {
        let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
        if idiom == .pad { return true }
        guard let window else { return false }
        return restrictsHomeFeedLayoutToAdaptiveGrid(
            containerSize: window.bounds.size, safeAreaInsets: edgeInsets(for: window), userInterfaceIdiom: idiom)
    }
    static func availableHomeFeedLayouts(restrictsToAdaptiveGrid: Bool) -> [HomeFeedLayout] {
        restrictsToAdaptiveGrid
            ? [.doubleColumn, .borderedDoubleColumn]
            : [.doubleColumn, .borderedDoubleColumn, .borderedSingleColumn, .singleColumn]
    }
    static func effectiveHomeFeedLayout(_ preferred: HomeFeedLayout, restrictsToAdaptiveGrid: Bool) -> HomeFeedLayout {
        guard restrictsToAdaptiveGrid else { return preferred }
        switch preferred {
        case .doubleColumn, .borderedDoubleColumn: return preferred
        case .borderedSingleColumn: return .borderedDoubleColumn
        case .singleColumn: return .doubleColumn
        }
    }
    @MainActor private static func edgeInsets(for window: UIWindow) -> EdgeInsets {
        let insets = window.safeAreaInsets
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }
    @MainActor private static func foregroundWindowContext() -> (size: CGSize?, insets: EdgeInsets?) {
        guard let window = UIApplication.shared.playbackDetailForegroundKeyWindow else { return (nil, nil) }
        return (window.bounds.size, edgeInsets(for: window))
    }
}

nonisolated struct AdaptiveGeometryInput: Equatable, Sendable {
    let size: CGSize
    let safeAreaInsets: EdgeInsets
}

nonisolated struct AdaptiveViewportGeometry: Equatable, Sendable {
    enum Kind { case content, grid, scrollMargins }
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

extension View {
    func onAdaptiveViewportChange(
        _ kind: AdaptiveViewportGeometry.Kind,
        action: @escaping @MainActor (AdaptiveViewportGeometry) -> Void
    ) -> some View {
        onGeometryChange(for: AdaptiveGeometryInput.self) { proxy in
            AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
        } action: { input in
            action(AdaptiveLayoutPolicy.viewport(for: input, kind: kind))
        }
    }
}

struct AdaptiveReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat
    func body(content: Content) -> some View {
        content.frame(maxWidth: maxWidth, alignment: .leading).frame(maxWidth: .infinity, alignment: .center)
    }
}

struct AdaptiveCenteredFeedContainerModifier: ViewModifier {
    let maxWidth: CGFloat?
    var fixedWidth: CGFloat? = nil
    let horizontalInset, trailingChromeClearance: CGFloat
    @ViewBuilder private func constrained(_ content: Content) -> some View {
        if let fixedWidth {
            content.frame(width: fixedWidth, alignment: .leading)
        } else {
            content.frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
        }
    }
    func body(content: Content) -> some View {
        constrained(content).padding(.horizontal, horizontalInset).frame(maxWidth: .infinity, alignment: .center)
            .padding(.trailing, trailingChromeClearance)
    }
}

extension EnvironmentValues {
    @Entry var isDuoUnfoldedInnerDisplay = false
    @Entry var isDuoFoldedCoverDisplay = false
    @Entry var disablesDuoVerticalBar = false
    @Entry var isDuoVerticalBarSupported = false
    @Entry var restrictsHomeFeedLayoutToAdaptiveGrid = false
    var usesDuoVerticalBar: Bool { isDuoVerticalBarSupported && !disablesDuoVerticalBar }
}

@MainActor enum DuoCoverTrailingSafeAreaCoordinator {
    private static var activeTokensByHost: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]
    static func activate(
        token: ObjectIdentifier, host: UIViewController, parentSafeAreaRight: CGFloat
    ) {
        let hostID = ObjectIdentifier(host)
        var tokens = activeTokensByHost[hostID] ?? []
        tokens.insert(token)
        activeTokensByHost[hostID] = tokens
        let desiredRight = AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
            hostSafeAreaRight: host.view.safeAreaInsets.right,
            hostAdditionalRight: host.additionalSafeAreaInsets.right,
            parentSafeAreaRight: parentSafeAreaRight)
        if abs(host.additionalSafeAreaInsets.right - desiredRight) > 0.5 {
            host.additionalSafeAreaInsets.right = desiredRight
        }
    }
    static func deactivate(token: ObjectIdentifier, host: UIViewController) {
        let hostID = ObjectIdentifier(host)
        guard var tokens = activeTokensByHost[hostID] else { return }
        tokens.remove(token)
        if tokens.isEmpty {
            activeTokensByHost.removeValue(forKey: hostID)
            if abs(host.additionalSafeAreaInsets.right) > 0.5 {
                host.additionalSafeAreaInsets.right = 0
            }
        } else {
            activeTokensByHost[hostID] = tokens
        }
    }
    static func activeTokenCount(for host: UIViewController) -> Int {
        activeTokensByHost[ObjectIdentifier(host)]?.count ?? 0
    }
}

struct DuoCoverTrailingSafeAreaNeutralizer: UIViewControllerRepresentable {
    let isActive: Bool
    func makeUIViewController(context _: Context) -> Controller { Controller(isActive: isActive) }
    func updateUIViewController(_ uiViewController: Controller, context _: Context) {
        uiViewController.update(isActive: isActive)
    }
    static func dismantleUIViewController(_ uiViewController: Controller, coordinator _: ()) {
        uiViewController.restoreIfNeeded()
    }
    final class Controller: UIViewController {
        private var isActive: Bool
        private weak var adjustedHost: UIViewController?
        init(isActive: Bool) {
            self.isActive = isActive
            super.init(nibName: nil, bundle: nil)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            reconcile(deferZeroDuringTransition: true)
            if let coordinator = activeTransitionCoordinator {
                coordinator.animate(
                    alongsideTransition: { [weak self] _ in self?.reconcile(deferZeroDuringTransition: true) },
                    completion: { [weak self] _ in self?.reconcile(deferZeroDuringTransition: false) })
            }
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            reconcile()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            reconcile()
        }
        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            reconcile()
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if parent == nil || isMovingFromParent || adjustedHost?.isMovingFromParent == true {
                restoreIfNeeded()
            }
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { restoreIfNeeded() } else { reconcile() }
        }
        func update(isActive: Bool) {
            self.isActive = isActive
            if isActive {
                if view.window != nil { reconcile() }
            } else {
                reconcile()
            }
        }
        private var activeTransitionCoordinator: UIViewControllerTransitionCoordinator? {
            transitionCoordinator ?? adjustedHost?.transitionCoordinator ?? navigationChildHost()?.transitionCoordinator
                ?? navigationController?.transitionCoordinator
        }
        private func navigationChildHost() -> UIViewController? {
            var cursor: UIViewController? = self
            while let current = cursor {
                if current.parent is UINavigationController { return current }
                cursor = current.parent
            }
            return nil
        }
        private func reconcile(deferZeroDuringTransition: Bool = false) {
            guard isActive else {
                restoreIfNeeded()
                return
            }
            guard let host = navigationChildHost() else {
                restoreIfNeeded()
                return
            }
            // Keep the host's trailing safe area neutralization intact while covered off-window by a pushed detail page;
            // deactivation happens when `isActive` turns false, the controller leaves its parent, or dismantling runs.
            guard view.window != nil else { return }
            if let previousHost = adjustedHost, previousHost !== host {
                DuoCoverTrailingSafeAreaCoordinator.deactivate(token: ObjectIdentifier(self), host: previousHost)
                adjustedHost = nil
            }
            let parentRight = max(host.parent?.view.safeAreaInsets.right ?? 0, view.window?.safeAreaInsets.right ?? 0)
            if deferZeroDuringTransition, parentRight <= 0.5, host.additionalSafeAreaInsets.right < -0.5,
                let coordinator = activeTransitionCoordinator, !coordinator.isCancelled
            {
                return
            }
            DuoCoverTrailingSafeAreaCoordinator.activate(
                token: ObjectIdentifier(self), host: host, parentSafeAreaRight: parentRight)
            adjustedHost = host
        }
        func restoreIfNeeded() {
            guard let host = adjustedHost else { return }
            DuoCoverTrailingSafeAreaCoordinator.deactivate(token: ObjectIdentifier(self), host: host)
            adjustedHost = nil
        }
    }
}

private struct DuoCoverFullWidthContainerModifier: ViewModifier {
    @Environment(\.isDuoFoldedCoverDisplay) private var isDuoFoldedCoverDisplay
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @ViewBuilder func body(content: Content) -> some View {
        let isDuoFullWidthDisplay = isDuoFoldedCoverDisplay || isDuoUnfoldedInnerDisplay
        let base = content.background {
            DuoCoverTrailingSafeAreaNeutralizer(isActive: isDuoFullWidthDisplay)
                .frame(width: 0, height: 0).allowsHitTesting(false)
        }
        if isDuoFullWidthDisplay {
            base.contentMargins(.trailing, 0, for: .scrollContent)
                .ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
}

extension View {
    func duoCoverFullWidthContainer() -> some View {
        modifier(DuoCoverFullWidthContainerModifier())
    }
    func adaptiveReadableWidth(maxWidth: CGFloat = AdaptiveLayoutPolicy.readingColumnMaxWidth) -> some View {
        modifier(AdaptiveReadableWidthModifier(maxWidth: maxWidth))
    }
    func adaptiveCenteredFeedContainer(
        maxWidth: CGFloat?, fixedWidth: CGFloat? = nil, horizontalInset: CGFloat, trailingChromeClearance: CGFloat = 0
    ) -> some View {
        modifier(
            AdaptiveCenteredFeedContainerModifier(
                maxWidth: maxWidth, fixedWidth: fixedWidth, horizontalInset: horizontalInset,
                trailingChromeClearance: trailingChromeClearance))
    }
    @ViewBuilder func adaptiveDuoFullscreenChrome(
        isHidden: Bool, statusBarHidden: Bool? = nil, persistentOverlaysHidden: Bool? = nil
    ) -> some View {
        let effectiveStatusBarHidden = statusBarHidden ?? isHidden
        let effectiveOverlaysHidden = persistentOverlaysHidden ?? isHidden
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                self.toolbarVerticalBehavior(isHidden ? .disabled : .automatic)
                    .toolbarVisibility(effectiveStatusBarHidden ? .hidden : .automatic, for: .statusBar)
                    .persistentSystemOverlays(effectiveOverlaysHidden ? .hidden : .visible)
            } else if #available(iOS 27.0, *) {
                self.toolbarVisibility(effectiveStatusBarHidden ? .hidden : .automatic, for: .statusBar)
                    .persistentSystemOverlays(effectiveOverlaysHidden ? .hidden : .visible)
            } else {
                self.persistentSystemOverlays(effectiveOverlaysHidden ? .hidden : .visible)
            }
        #else
            self.persistentSystemOverlays(effectiveOverlaysHidden ? .hidden : .visible)
        #endif
    }
}
