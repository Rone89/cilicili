import CoreGraphics
import SwiftUI
import UIKit

/// Unified width tier resolved from container geometry and SwiftUI size classes
/// rather than device model names.
nonisolated enum AdaptiveWidthTier: Int, Comparable, Sendable {
    case compact = 0
    case medium = 1
    case expanded = 2
    case wide = 3

    static func < (lhs: AdaptiveWidthTier, rhs: AdaptiveWidthTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Adaptive presentation mode for the video detail page.
nonisolated enum VideoDetailAdaptiveMode: Equatable, Sendable {
    case compactStacked
    case twoColumnSplit
    case fullscreen
}

/// Automatic in-place fullscreen action when rotating a split-detail-capable device
/// (iPad / unfolded iPhone Duo) between portrait and landscape on the video detail page.
nonisolated enum SplitDetailRotationFullscreenAction: Equatable, Sendable {
    case keepCurrent
    case enterInPlaceFullscreen
    case exitInPlaceFullscreen
}

/// Shared, pure-geometry layout policy for iPhone, iPhone Duo (cover/unfolded),
/// iPad (full screen, Split View, Stage Manager), and external displays.
nonisolated enum AdaptiveLayoutPolicy {
    static let compactSmallHorizontalInset: CGFloat = LibraryStore.compactPageHorizontalInset
    static let compactHorizontalInset: CGFloat = LibraryStore.regularPageHorizontalInset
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
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        adaptiveEnabled: Bool = true
    ) -> AdaptiveWidthTier {
        guard adaptiveEnabled else { return .compact }
        let width = max(containerSize.width, 0)
        let height = max(containerSize.height, 0)
        guard width > 0 else { return .compact }

        // Keep short compact-width phone landscape (e.g. 956x440 iPhone landscape)
        // in compact tier when height is clearly phone-landscape constrained and
        // horizontalSizeClass is compact.
        if horizontalSizeClass == .compact, height > 0, height < 500 {
            return .compact
        }

        switch width {
        case ..<560:
            return .compact
        case 560..<840:
            return .medium
        case 840..<1120:
            return .expanded
        default:
            return .wide
        }
    }

    static func horizontalInset(
        for containerWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        containerHeight: CGFloat = 900,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        switch widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass,
            adaptiveEnabled: adaptiveEnabled
        ) {
        case .compact:
            let effectiveCompactWidth: CGFloat
            if horizontalSizeClass == .compact,
               containerHeight > 0,
               containerHeight < 500,
               containerWidth > containerHeight
            {
                effectiveCompactWidth = containerHeight
            } else {
                effectiveCompactWidth = containerWidth
            }
            return LibraryStore.standardPageHorizontalInset(forWidth: effectiveCompactWidth)
        case .medium:
            return mediumHorizontalInset
        case .expanded:
            return expandedHorizontalInset
        case .wide:
            return wideHorizontalInset
        }
    }

    /// Unified adaptive column count for card grids (Home double-column, Live rooms,
    /// Uploader videos) and multi-column Dynamic feeds:
    /// - Compact (`< 560pt` or compact phone landscape with height `< 500pt`): 2 cols
    /// - Medium (`560..<840pt`, e.g. Duo unfolded portrait `669pt`, iPad mini/11" portrait): 3 cols
    /// - Expanded (`840..<1180pt`, e.g. Duo unfolded landscape `951pt`, iPad 13" portrait): 4 cols
    /// - Wide (`>= 1180pt`, e.g. iPad 13" landscape+): 4–5 cols based on card width
    static func feedGridColumnCount(
        containerWidth: CGFloat,
        containerHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        horizontalInset: CGFloat,
        columnSpacing: CGFloat,
        preferredMinimumCardWidth: CGFloat = 205,
        maxColumns: Int = 5,
        adaptiveEnabled: Bool = true
    ) -> Int {
        let tier = widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass,
            adaptiveEnabled: adaptiveEnabled
        )
        guard tier != .compact else { return 2 }

        let width = max(containerWidth, 0)
        let rawColumns: Int
        switch width {
        case ..<560:
            rawColumns = 2
        case 560..<840:
            rawColumns = 3
        case 840..<1180:
            rawColumns = 4
        default:
            let effectiveWidth = min(width, multiColumnFeedMaxWidth)
            let availableWidth = max(effectiveWidth - horizontalInset * 2, 0)
            let minWideCardWidth = max(preferredMinimumCardWidth, 230)
            let computed = Int(floor((availableWidth + columnSpacing) / (minWideCardWidth + columnSpacing)))
            rawColumns = max(4, computed)
        }
        return max(2, min(maxColumns, rawColumns))
    }

    /// Adaptive column count for bordered compact horizontal rows (Search results, bordered single-column).
    static func listCardColumnCount(
        containerWidth: CGFloat,
        containerHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        adaptiveEnabled: Bool = true
    ) -> Int {
        let tier = widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass,
            adaptiveEnabled: adaptiveEnabled
        )
        switch tier {
        case .compact:
            return 1
        case .medium:
            return containerWidth >= 680 ? 2 : 1
        case .expanded:
            return 2
        case .wide:
            return 3
        }
    }

    static func searchDiscoveryColumnCount(
        containerWidth: CGFloat,
        containerHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        adaptiveEnabled: Bool = true
    ) -> Int {
        switch widthTier(
            containerSize: CGSize(width: containerWidth, height: containerHeight),
            horizontalSizeClass: horizontalSizeClass,
            adaptiveEnabled: adaptiveEnabled
        ) {
        case .compact:
            return 2
        case .medium:
            return 3
        case .expanded, .wide:
            return 4
        }
    }

    static func centeredContentWidth(
        containerWidth: CGFloat,
        maxContentWidth: CGFloat,
        horizontalInset: CGFloat
    ) -> CGFloat {
        let bounded = min(max(containerWidth, 0), maxContentWidth)
        return max(bounded - horizontalInset * 2, 0)
    }

    /// Computes horizontal scroll content margins that keep insetGrouped lists /
    /// settings / notification pages within a comfortable readable width on large
    /// screens while preserving full-width scrolling and edge scroll indicators.
    static func readableHorizontalContentMargin(
        containerWidth: CGFloat,
        baseInset: CGFloat,
        maxContentWidth: CGFloat = formListMaxWidth,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let normalizedBase = max(baseInset, 0)
        guard adaptiveEnabled, containerWidth > 0, maxContentWidth > 0 else {
            return normalizedBase
        }
        let centeredMargin = floor((containerWidth - maxContentWidth) / 2)
        return max(normalizedBase, centeredMargin)
    }

    static func standardPageLeadingMargin(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        explicitBaseInset: CGFloat? = nil,
        maxContentWidth: CGFloat = formListMaxWidth,
        adaptiveEnabled: Bool = true
    ) -> CGFloat {
        let resolvedBaseInset = explicitBaseInset ?? horizontalInset(
            for: containerSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: containerSize.height,
            adaptiveEnabled: adaptiveEnabled
        )
        let tier = widthTier(
            containerSize: containerSize,
            horizontalSizeClass: horizontalSizeClass,
            adaptiveEnabled: adaptiveEnabled
        )
        guard tier != .compact else {
            return max(resolvedBaseInset, 0)
        }
        return readableHorizontalContentMargin(
            containerWidth: containerSize.width,
            baseInset: resolvedBaseInset,
            maxContentWidth: maxContentWidth,
            adaptiveEnabled: adaptiveEnabled
        )
    }

    /// Adaptive column count for Xiaohongshu-style masonry waterfall and uniform-grid
    /// dynamic feeds, sharing the exact same breakpoints as `feedGridColumnCount`
    /// (2 cols on iPhone/Duo cover, 3 cols on Duo inner portrait, 4 cols on Duo inner
    /// landscape / iPad portrait, 5 cols on iPad 13" landscape+).
    static func dynamicWaterfallColumnCount(
        containerWidth: CGFloat,
        containerHeight: CGFloat = 900,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        horizontalInset: CGFloat = 12,
        columnSpacing: CGFloat = 10,
        adaptiveEnabled: Bool = true
    ) -> Int {
        feedGridColumnCount(
            containerWidth: containerWidth,
            containerHeight: containerHeight,
            horizontalSizeClass: horizontalSizeClass,
            horizontalInset: horizontalInset,
            columnSpacing: columnSpacing,
            preferredMinimumCardWidth: 230,
            maxColumns: 5,
            adaptiveEnabled: adaptiveEnabled
        )
    }

    /// Determines whether the video detail page should use a side-by-side two-column layout,
    /// stacked portrait layout, or fullscreen playback.
    static func videoDetailMode(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass? = nil,
        isFullscreenActive: Bool,
        adaptiveEnabled: Bool = true
    ) -> VideoDetailAdaptiveMode {
        if isFullscreenActive {
            return .fullscreen
        }
        guard adaptiveEnabled else {
            return .compactStacked
        }
        if horizontalSizeClass == .compact, containerSize.height < 500 {
            return .compactStacked
        }
        if containerSize.width > containerSize.height,
           containerSize.width >= videoDetailSplitMinWidth,
           containerSize.height >= videoDetailSplitMinHeight {
            return .twoColumnSplit
        }
        return .compactStacked
    }

    /// Computes left (player stage) and right (info/comments) column widths for `.twoColumnSplit`.
    static func videoDetailSplitColumnWidths(totalWidth: CGFloat) -> (playerColumnWidth: CGFloat, contentColumnWidth: CGFloat) {
        let safeTotal = max(totalWidth, videoDetailSplitMinWidth)
        let preferredRight = min(max((safeTotal * 0.40).rounded(), 330), 460)
        let playerColumnWidth = max(safeTotal - preferredRight, 360)
        let contentColumnWidth = max(safeTotal - playerColumnWidth, 320)
        return (playerColumnWidth, contentColumnWidth)
    }

    /// Whether the active container/window exposes a portrait asymmetric vertical
    /// system chrome rail (iPhone Duo folded cover display in portrait, where one
    /// horizontal edge reserves ~84pt for the vertical status/toolbar/tab rail while
    /// the opposite horizontal edge stays minimal). Large-screen landscape (Duo inner
    /// landscape / iPad landscape) uses `.twoColumnSplit` with its own right-column
    /// phone-style bottom toolbar instead.
    static func usesVerticalTrailingChromeRail(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets
    ) -> Bool {
        guard containerSize.width > 0, containerSize.height > 0 else { return false }
        let maxHorizontalInset = max(safeAreaInsets.leading, safeAreaInsets.trailing)
        let minHorizontalInset = min(safeAreaInsets.leading, safeAreaInsets.trailing)
        return containerSize.height > containerSize.width
            && maxHorizontalInset >= 50
            && minHorizontalInset <= 16
    }

    @MainActor
    static func usesVerticalTrailingChromeRail(for window: UIWindow?) -> Bool {
        guard let window else { return false }
        let insets = window.safeAreaInsets
        return usesVerticalTrailingChromeRail(
            containerSize: window.bounds.size,
            safeAreaInsets: EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            )
        )
    }

    /// Returns the horizontal content bounds (left `height:width = 16:9` strip)
    /// for an iPhone Duo folded cover display when a vertical system chrome rail
    /// occupies the trailing edge (e.g. `466×678pt` with ~84pt trailing rail).
    ///
    /// Page backgrounds continue to span the full container width underneath the
    /// right-side controls, while foreground display elements remain inside this
    /// left 9:16 portrait region and never intersect the trailing chrome rail.
    /// Returns `nil` when not in folded Duo vertical-rail mode.
    static func duoFoldedContentHorizontalBounds(
        containerBounds: CGRect,
        safeAreaInsets: EdgeInsets
    ) -> (minX: CGFloat, width: CGFloat)? {
        guard usesVerticalTrailingChromeRail(
            containerSize: containerBounds.size,
            safeAreaInsets: safeAreaInsets
        ) else {
            return nil
        }
        let safeLeading = max(safeAreaInsets.leading, 0)
        let safeTrailing = max(safeAreaInsets.trailing, 0)
        let safeWidth = max(containerBounds.width - safeLeading - safeTrailing, 0)
        let portrait16By9Width = (containerBounds.height * 9 / 16).rounded(.down)
        let contentWidth = min(safeWidth, portrait16By9Width)
        guard contentWidth > 0 else { return nil }
        return (minX: containerBounds.minX + safeLeading, width: contentWidth)
    }

    /// Resolves the usable horizontal content width from a container's size and
    /// safe area insets, ensuring scroll views whose background extends under
    /// iPhone Duo's folded trailing chrome rail still measure only the left
    /// `height:width = 16:9` foreground region without double-subtracting insets.
    static func safeContentWidth(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> CGFloat {
        if let windowBoundsSize,
           let windowSafeAreaInsets,
           let windowDuoBounds = duoFoldedContentHorizontalBounds(
               containerBounds: CGRect(origin: .zero, size: windowBoundsSize),
               safeAreaInsets: windowSafeAreaInsets
           ) {
            return min(max(containerSize.width, 0), windowDuoBounds.width)
        }
        let containerBounds = CGRect(origin: .zero, size: containerSize)
        if let duoBounds = duoFoldedContentHorizontalBounds(
            containerBounds: containerBounds,
            safeAreaInsets: safeAreaInsets
        ) {
            return duoBounds.width
        }
        let horizontalInset = max(safeAreaInsets.leading, 0) + max(safeAreaInsets.trailing, 0)
        return max(containerSize.width - horizontalInset, 0)
    }

    @MainActor
    static func safeContentWidth(for geometry: GeometryProxy) -> CGFloat {
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        let windowSafeAreaInsets = window.map {
            let insets = $0.safeAreaInsets
            return EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            )
        }
        return safeContentWidth(
            containerSize: geometry.size,
            safeAreaInsets: geometry.safeAreaInsets,
            windowBoundsSize: window?.bounds.size,
            windowSafeAreaInsets: windowSafeAreaInsets
        )
    }

    @MainActor
    static func safeContentSize(for geometry: GeometryProxy) -> CGSize {
        CGSize(
            width: safeContentWidth(for: geometry).rounded(.down),
            height: geometry.size.height
        )
    }

    /// Returns only the additional trailing clearance needed beyond `safeAreaInsets.trailing`
    /// already respected by SwiftUI `ScrollView`/`Form`/`List`, preventing double-subtraction
    /// of the ~84pt right vertical chrome rail on folded Duo.
    static func duoFoldedTrailingChromeClearance(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> CGFloat {
        if let windowBoundsSize,
           let windowSafeAreaInsets,
           let windowDuoBounds = duoFoldedContentHorizontalBounds(
               containerBounds: CGRect(origin: .zero, size: windowBoundsSize),
               safeAreaInsets: windowSafeAreaInsets
           ) {
            let windowSafeWidth = max(
                windowBoundsSize.width
                    - max(windowSafeAreaInsets.leading, 0)
                    - max(windowSafeAreaInsets.trailing, 0),
                0
            )
            if containerSize.width <= windowSafeWidth + 1 {
                return max(containerSize.width - windowDuoBounds.width, 0)
            }
            let totalClearance = max(
                containerSize.width - (windowDuoBounds.minX + windowDuoBounds.width),
                0
            )
            return max(totalClearance - max(safeAreaInsets.trailing, 0), 0)
        }
        let containerBounds = CGRect(origin: .zero, size: containerSize)
        if let duoBounds = duoFoldedContentHorizontalBounds(
            containerBounds: containerBounds,
            safeAreaInsets: safeAreaInsets
        ) {
            let totalClearance = max(
                containerSize.width - (duoBounds.minX + duoBounds.width),
                0
            )
            return max(totalClearance - max(safeAreaInsets.trailing, 0), 0)
        }
        return 0
    }

    /// Returns the absolute trailing clearance needed by SwiftUI `.contentMargins(.trailing, ..., for: .scrollContent)`,
    /// which *replaces* the automatic `safeAreaInsets.trailing` on `Form`/`List` when `safeAreaInsets.trailing > 0`.
    static func duoFoldedContentMarginsTrailingClearance(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> CGFloat {
        if let windowBoundsSize,
           let windowSafeAreaInsets,
           let windowDuoBounds = duoFoldedContentHorizontalBounds(
               containerBounds: CGRect(origin: .zero, size: windowBoundsSize),
               safeAreaInsets: windowSafeAreaInsets
           ) {
            let totalClearance = max(
                windowBoundsSize.width - (windowDuoBounds.minX + windowDuoBounds.width),
                0
            )
            // If this ScrollView/Form itself receives trailing safeAreaInsets, `.contentMargins`
            // overrides it completely, so return the full clearance (~85pt). Otherwise fall back
            // to the incremental clearance beyond container width.
            if safeAreaInsets.trailing > 0 {
                return totalClearance
            }
            return duoFoldedTrailingChromeClearance(
                containerSize: containerSize,
                safeAreaInsets: safeAreaInsets,
                windowBoundsSize: windowBoundsSize,
                windowSafeAreaInsets: windowSafeAreaInsets
            )
        }
        let containerBounds = CGRect(origin: .zero, size: containerSize)
        if let duoBounds = duoFoldedContentHorizontalBounds(
            containerBounds: containerBounds,
            safeAreaInsets: safeAreaInsets
        ) {
            return max(containerSize.width - (duoBounds.minX + duoBounds.width), 0)
        }
        return 0
    }

    @MainActor
    static func duoFoldedContentMarginsTrailingClearance(for geometry: GeometryProxy) -> CGFloat {
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        let windowSafeAreaInsets = window.map {
            let insets = $0.safeAreaInsets
            return EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            )
        }
        return duoFoldedContentMarginsTrailingClearance(
            containerSize: geometry.size,
            safeAreaInsets: geometry.safeAreaInsets,
            windowBoundsSize: window?.bounds.size,
            windowSafeAreaInsets: windowSafeAreaInsets
        )
    }

    @MainActor
    static func duoFoldedTrailingChromeClearance(for geometry: GeometryProxy) -> CGFloat {
        let window = UIApplication.shared.playbackDetailForegroundKeyWindow
        let windowSafeAreaInsets = window.map {
            let insets = $0.safeAreaInsets
            return EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            )
        }
        return duoFoldedTrailingChromeClearance(
            containerSize: geometry.size,
            safeAreaInsets: geometry.safeAreaInsets,
            windowBoundsSize: window?.bounds.size,
            windowSafeAreaInsets: windowSafeAreaInsets
        )
    }

    /// Whether the active container/window is the unfolded inner display of an
    /// iPhone Duo (phone idiom with short side >= 540pt, covering both portrait
    /// `669×951pt` and landscape `951×669pt`). Excludes the folded Duo cover
    /// display (`466×678pt`), all standard iPhones (short side <= 440pt), and
    /// all iPads (`userInterfaceIdiom == .pad`).
    static func isDuoUnfoldedInnerDisplay(
        containerSize: CGSize,
        userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        guard userInterfaceIdiom == .phone else { return false }
        let minSide = min(containerSize.width, containerSize.height)
        return minSide >= 540
    }

    /// Whether a scene/window should allow all orientations natively (iPad, Duo unfolded,
    /// regular-width multitasking) instead of locking root screens to portrait.
    @MainActor
    static func allowsUnrestrictedRootOrientation(
        for window: UIWindow?
    ) -> Bool {
        guard let window else {
            return UIDevice.current.userInterfaceIdiom == .pad
        }
        if window.traitCollection.userInterfaceIdiom == .pad {
            return true
        }
        let bounds = window.bounds.size
        let minSide = min(bounds.width, bounds.height)
        if window.traitCollection.verticalSizeClass == .compact {
            return false
        }
        if minSide > 0, minSide < 540 {
            return false
        }
        if window.traitCollection.horizontalSizeClass == .regular {
            return true
        }
        return minSide >= 540
    }

    /// Whether window resize/rotation in this window should keep embedded video detail
    /// in adaptive split/stacked mode rather than auto-entering fullscreen-only playback.
    @MainActor
    static func treatsLandscapeRotationAsSplitDetail(
        containerSize: CGSize,
        traitCollection: UITraitCollection?,
        adaptiveEnabled: Bool
    ) -> Bool {
        guard adaptiveEnabled else { return false }
        if containerSize.height > 0, containerSize.height < videoDetailSplitMinHeight {
            return false
        }
        if traitCollection?.userInterfaceIdiom == .pad {
            return true
        }
        if traitCollection?.verticalSizeClass == .compact {
            return false
        }
        if min(containerSize.width, containerSize.height) >= 540 {
            return true
        }
        return traitCollection?.horizontalSizeClass == .regular && traitCollection?.verticalSizeClass == .regular
    }

    /// Resolves whether a portrait ↔ landscape rotation on an iPad / unfolded iPhone Duo
    /// video detail page should automatically enter or exit in-place fullscreen.
    static func splitDetailRotationFullscreenAction(
        from currentSize: CGSize,
        to targetSize: CGSize,
        isCurrentlyInPlaceFullscreen: Bool,
        isCurrentlyPortraitFullscreen: Bool,
        targetTreatsLandscapeAsSplitDetail: Bool,
        autoFullscreenEnabled: Bool
    ) -> SplitDetailRotationFullscreenAction {
        guard currentSize.width > 0, currentSize.height > 0,
              targetSize.width > 0, targetSize.height > 0
        else {
            return .keepCurrent
        }

        let wasLandscape = currentSize.width > currentSize.height
        let isTargetLandscape = targetSize.width > targetSize.height

        if !wasLandscape, isTargetLandscape, autoFullscreenEnabled, targetTreatsLandscapeAsSplitDetail {
            if isCurrentlyInPlaceFullscreen {
                return .keepCurrent
            }
            return .enterInPlaceFullscreen
        }

        if wasLandscape, !isTargetLandscape, isCurrentlyInPlaceFullscreen {
            return .exitInPlaceFullscreen
        }

        _ = isCurrentlyPortraitFullscreen
        return .keepCurrent
    }

    /// Whether single-column Home feed layouts (`.singleColumn`, `.borderedSingleColumn`)
    /// should be hidden and coerced to adaptive grid layouts.
    ///
    /// Returns `true` on all iPads (`userInterfaceIdiom == .pad`) and on iPhone Duo in
    /// both folded cover (`466×678pt` / `678×466pt`, trailing vertical chrome rail or
    /// short side `>= 450pt`) and unfolded inner (`669×951pt` / `951×669pt`) states.
    /// Returns `false` on standard iPhones (short side `<= 440pt`, no trailing chrome rail).
    static func restrictsHomeFeedLayoutToAdaptiveGrid(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets = .init(),
        userInterfaceIdiom: UIUserInterfaceIdiom
    ) -> Bool {
        if userInterfaceIdiom == .pad {
            return true
        }
        guard userInterfaceIdiom == .phone else { return false }
        if isDuoUnfoldedInnerDisplay(containerSize: containerSize, userInterfaceIdiom: userInterfaceIdiom) {
            return true
        }
        if usesVerticalTrailingChromeRail(containerSize: containerSize, safeAreaInsets: safeAreaInsets) {
            return true
        }
        return min(containerSize.width, containerSize.height) >= 450
    }

    @MainActor
    static func restrictsHomeFeedLayoutToAdaptiveGrid(for window: UIWindow?) -> Bool {
        let idiom = window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom
        if idiom == .pad {
            return true
        }
        guard let window else { return false }
        let insets = window.safeAreaInsets
        return restrictsHomeFeedLayoutToAdaptiveGrid(
            containerSize: window.bounds.size,
            safeAreaInsets: EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            ),
            userInterfaceIdiom: idiom
        )
    }

    static func availableHomeFeedLayouts(restrictsToAdaptiveGrid: Bool) -> [HomeFeedLayout] {
        if restrictsToAdaptiveGrid {
            return [.doubleColumn, .borderedDoubleColumn]
        }
        return [.doubleColumn, .borderedDoubleColumn, .borderedSingleColumn, .singleColumn]
    }

    static func effectiveHomeFeedLayout(
        _ preferred: HomeFeedLayout,
        restrictsToAdaptiveGrid: Bool
    ) -> HomeFeedLayout {
        guard restrictsToAdaptiveGrid else { return preferred }
        switch preferred {
        case .doubleColumn, .borderedDoubleColumn:
            return preferred
        case .borderedSingleColumn:
            return .borderedDoubleColumn
        case .singleColumn:
            return .doubleColumn
        }
    }
}

/// Optional SwiftUI modifier to constrain reading-heavy columns (Dynamic feed, Article reader)
/// while keeping full-width edge-to-edge scrolling and pull-to-refresh intact.
struct AdaptiveReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

struct AdaptiveCenteredFeedContainerModifier: ViewModifier {
    let maxWidth: CGFloat?
    var fixedWidth: CGFloat? = nil
    let horizontalInset: CGFloat
    let trailingChromeClearance: CGFloat

    @ViewBuilder
    private func constrained(_ content: Content) -> some View {
        if let fixedWidth {
            content
                .frame(width: fixedWidth, alignment: .leading)
        } else {
            content
                .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
        }
    }

    func body(content: Content) -> some View {
        constrained(content)
            .padding(.horizontal, horizontalInset)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.trailing, trailingChromeClearance)
    }
}

extension EnvironmentValues {
    @Entry var isDuoUnfoldedInnerDisplay = false
    @Entry var restrictsHomeFeedLayoutToAdaptiveGrid = false
}

extension View {
    func adaptiveReadableWidth(maxWidth: CGFloat = AdaptiveLayoutPolicy.readingColumnMaxWidth) -> some View {
        modifier(AdaptiveReadableWidthModifier(maxWidth: maxWidth))
    }

    func adaptiveCenteredFeedContainer(
        maxWidth: CGFloat?,
        fixedWidth: CGFloat? = nil,
        horizontalInset: CGFloat,
        trailingChromeClearance: CGFloat = 0
    ) -> some View {
        modifier(
            AdaptiveCenteredFeedContainerModifier(
                maxWidth: maxWidth,
                fixedWidth: fixedWidth,
                horizontalInset: horizontalInset,
                trailingChromeClearance: trailingChromeClearance
            )
        )
    }

    /// Disables the iOS 27.1 vertical system bar and hides status bar / persistent
    /// system overlays when full-bleed fullscreen is requested (e.g. whenever
    /// iPhone Duo's unfolded inner display is active or during immersive video).
    @ViewBuilder
    func adaptiveDuoFullscreenChrome(isHidden: Bool) -> some View {
        if #available(iOS 27.1, *) {
            self
                .toolbarVerticalBehavior(isHidden ? .disabled : .automatic)
                .statusBarHidden(isHidden)
                .persistentSystemOverlays(isHidden ? .hidden : .visible)
        } else {
            self
                .statusBarHidden(isHidden)
                .persistentSystemOverlays(isHidden ? .hidden : .visible)
        }
    }

    /// Respects iPhone Duo / iOS 27.1 hardware occlusion and hinge division reserved regions
    /// when running on iOS 27.1+, while remaining a clean no-op on iOS 26.1–27.0.
    @ViewBuilder
    func adaptiveReservedRegionPadding(edges: Edge.Set = [.horizontal]) -> some View {
        if #available(iOS 27.1, *) {
            modifier(AdaptiveReservedRegionPaddingModifier(edges: edges))
        } else {
            self
        }
    }
}

@available(iOS 27.1, *)
private struct AdaptiveReservedRegionPaddingModifier: ViewModifier {
    let edges: Edge.Set
    @State private var leadingOcclusionInset: CGFloat = 0
    @State private var trailingOcclusionInset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.leading, edges.contains(.leading) ? leadingOcclusionInset : 0)
            .padding(.trailing, edges.contains(.trailing) ? trailingOcclusionInset : 0)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { updateInsets(proxy: proxy) }
                        .onChange(of: proxy.size) { _, _ in updateInsets(proxy: proxy) }
                }
            }
    }

    private func updateInsets(proxy: GeometryProxy) {
        let regions = proxy.reservedRegions(kind: .occlusion)
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        let width = proxy.size.width
        guard width > 0 else { return }
        for region in regions {
            guard region.isActive else { continue }
            let rect = region.frame
            guard rect.width > 0, rect.height > 0 else { continue }
            if rect.minX <= 8, rect.maxX < width * 0.4 {
                leading = max(leading, rect.maxX)
            } else if rect.maxX >= width - 8, rect.minX > width * 0.6 {
                trailing = max(trailing, width - rect.minX)
            }
        }
        if abs(leadingOcclusionInset - leading) > 0.5 {
            leadingOcclusionInset = leading
        }
        if abs(trailingOcclusionInset - trailing) > 0.5 {
            trailingOcclusionInset = trailing
        }
    }
}
