import Combine
import Foundation
import Observation
import SwiftUI
import UIKit

@Observable @MainActor final class LibraryAppearanceState {
    var appearanceMode: AppAppearanceMode = .system
    var appIconStyle: AppIconStyle = .defaultStyle
    var appTintColorHex: String = LibraryStore.defaultAppTintColorHex
    var followsSystemFontSize = true
    var manualFontSize: AppManualFontSize = .defaultValue
    var videoDetailActionButtonStyle: VideoDetailActionButtonStyle = .plain
    var showsVideoDetailActionCounts: Bool = LibraryStore.defaultShowsVideoDetailActionCounts
    var showsTabBarLabels: Bool = LibraryStore.defaultShowsTabBarLabels
    var bottomScrollEdgeBlurEnabled: Bool = BottomScrollEdgeBlurPolicy.defaultIsEnabled
    var minimizesTabBarOnScroll = true
    var duoBarAxis: DuoBarAxisPreference = .horizontal
    var hidesDuoVerticalRailDanmakuButton = false
    var liquidGlassStylePreference = AppLiquidGlassStylePreference(storedRawValue: nil)
    var remoteImageClarityPreset: RemoteImageClarityPreset = .defaultValue
    var videoCoverBadgeShadowOpacity = VideoCoverBadgeShadow.defaultOpacity
    var videoCoverBottomScrimEnabled = VideoCoverBottomScrimSettings.defaultIsEnabled
    var showsVideoCoverDurationBadges = VideoCoverDurationBadgeSettings.defaultIsEnabled
    var showsVideoCoverStats = false
    var videoCoverAspectRatio: VideoCoverAspectRatio = .defaultValue
    var padGridColumnDensity: PadGridColumnDensity = .defaultValue
    var remoteImageDiagnosticsEnabled = RemoteImageDiagnosticsSettings.defaultIsEnabled
    var force120HzScrollingEnabled = false

    @ObservationIgnored let appearanceModeSubject = CurrentValueSubject<AppAppearanceMode, Never>(.system)
    @ObservationIgnored let duoBarAxisSubject = CurrentValueSubject<DuoBarAxisPreference, Never>(.horizontal)
}

@Observable @MainActor final class LibraryNavigationState {
    var dynamicCommentHitAreaVisualizationExperimentEnabled = false
    var visibleRootTabs: [AppTab] = AppTab.defaultVisibleTabs
    var visibleHomePageOptions: [HomePageOption] = HomePageOption.defaultOrder
    var defaultHomePageOption: HomePageOption = HomePageOption.defaultDefaultPage
    var homePageSwipeSwitchEnabled: Bool = LibraryStore.defaultHomePageSwipeSwitchEnabled
    var dailyPicksPerRegionCount: Int = DailyPicksScoringConfiguration.defaultItemsPerRegion
    var dailyPicksRecommendationStyle: DailyPicksRecommendationStyle = .balanced
    var visibleDynamicFeedKinds: [DynamicFeedKind] = DynamicFeedKind.defaultOrder
    var visibleDynamicFeedLayoutModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    var dynamicFeedDefaultLayoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var dynamicFeedLayoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var homeFeedLayout: HomeFeedLayout = LibraryStore.defaultHomeFeedLayout
    var homeVideoPlaybackMode: HomeVideoPlaybackMode = LibraryStore.defaultHomeVideoPlaybackMode
    var nativePullRefreshSensitivity: NativePullRefreshSensitivity = LibraryStore.defaultNativePullRefreshSensitivity
    var homeRecommendFeedSourcePreference: HomeRecommendFeedSourcePreference =
        LibraryStore.defaultHomeRecommendFeedSourcePreference
    var portraitFeedStreamSourcePreference: PortraitFeedStreamSourcePreference =
        LibraryStore.defaultPortraitFeedStreamSourcePreference
    var showsHotSearches = true

    @ObservationIgnored let dailyPicksPerRegionCountSubject = CurrentValueSubject<Int, Never>(
        DailyPicksScoringConfiguration.defaultItemsPerRegion)
    @ObservationIgnored let dailyPicksRecommendationStyleSubject =
        CurrentValueSubject<DailyPicksRecommendationStyle, Never>(.balanced)
    @ObservationIgnored let homeRecommendFeedSourcePreferenceSubject =
        CurrentValueSubject<HomeRecommendFeedSourcePreference, Never>(
            LibraryStore.defaultHomeRecommendFeedSourcePreference)
    @ObservationIgnored let showsHotSearchesSubject = CurrentValueSubject<Bool, Never>(true)
}

extension LibraryStore {
    var appIconStyle: AppIconStyle { appearanceState.appIconStyle }
    var appTintColorHex: String { appearanceState.appTintColorHex }
    var followsSystemFontSize: Bool { appearanceState.followsSystemFontSize }
    var manualFontSize: AppManualFontSize { appearanceState.manualFontSize }
    var videoDetailActionButtonStyle: VideoDetailActionButtonStyle { appearanceState.videoDetailActionButtonStyle }
    var showsVideoDetailActionCounts: Bool { appearanceState.showsVideoDetailActionCounts }
    var showsTabBarLabels: Bool { appearanceState.showsTabBarLabels }
    var bottomScrollEdgeBlurEnabled: Bool { appearanceState.bottomScrollEdgeBlurEnabled }
    var minimizesTabBarOnScroll: Bool { appearanceState.minimizesTabBarOnScroll }
    var duoOuterBarAxis: DuoBarAxisPreference { appearanceState.duoBarAxis }
    var duoInnerBarAxis: DuoBarAxisPreference { appearanceState.duoBarAxis }
    var hidesDuoVerticalRailDanmakuButton: Bool { appearanceState.hidesDuoVerticalRailDanmakuButton }
    var liquidGlassStylePreference: AppLiquidGlassStylePreference { appearanceState.liquidGlassStylePreference }
    var remoteImageClarityPreset: RemoteImageClarityPreset { appearanceState.remoteImageClarityPreset }
    var videoCoverBadgeShadowOpacity: Double { appearanceState.videoCoverBadgeShadowOpacity }
    var videoCoverBottomScrimEnabled: Bool { appearanceState.videoCoverBottomScrimEnabled }
    var showsVideoCoverDurationBadges: Bool { appearanceState.showsVideoCoverDurationBadges }
    var showsVideoCoverStats: Bool { appearanceState.showsVideoCoverStats }
    var videoCoverAspectRatio: VideoCoverAspectRatio { appearanceState.videoCoverAspectRatio }
    var padGridColumnDensity: PadGridColumnDensity { appearanceState.padGridColumnDensity }
    var remoteImageDiagnosticsEnabled: Bool { appearanceState.remoteImageDiagnosticsEnabled }
    var force120HzScrollingEnabled: Bool { appearanceState.force120HzScrollingEnabled }

    var dynamicCommentHitAreaVisualizationExperimentEnabled: Bool {
        navigationState.dynamicCommentHitAreaVisualizationExperimentEnabled
    }
    var visibleRootTabs: [AppTab] { navigationState.visibleRootTabs }
    var visibleHomePageOptions: [HomePageOption] { navigationState.visibleHomePageOptions }
    var defaultHomePageOption: HomePageOption { navigationState.defaultHomePageOption }
    var homePageSwipeSwitchEnabled: Bool { navigationState.homePageSwipeSwitchEnabled }
    var visibleDynamicFeedKinds: [DynamicFeedKind] { navigationState.visibleDynamicFeedKinds }
    var visibleDynamicFeedLayoutModes: [DynamicFeedLayoutMode] { navigationState.visibleDynamicFeedLayoutModes }
    var dynamicFeedDefaultLayoutMode: DynamicFeedLayoutMode { navigationState.dynamicFeedDefaultLayoutMode }
    var dynamicFeedLayoutMode: DynamicFeedLayoutMode { navigationState.dynamicFeedLayoutMode }
    var homeFeedLayout: HomeFeedLayout { navigationState.homeFeedLayout }
    var homeVideoPlaybackMode: HomeVideoPlaybackMode { navigationState.homeVideoPlaybackMode }
    var nativePullRefreshSensitivity: NativePullRefreshSensitivity { navigationState.nativePullRefreshSensitivity }
    var portraitFeedStreamSourcePreference: PortraitFeedStreamSourcePreference {
        navigationState.portraitFeedStreamSourcePreference
    }

    var appTintColor: Color { AppThemeTintColor.color(for: appTintColorHex) }
    nonisolated static let compactPageHorizontalInset: CGFloat = 16
    nonisolated static let regularPageHorizontalInset: CGFloat = 16
    nonisolated static let largeScreenHorizontalInsetBreakpoint: CGFloat = 414
    nonisolated static func standardPageHorizontalInset(forWidth width: CGFloat) -> CGFloat {
        (width.isFinite && width > 0 && width < largeScreenHorizontalInsetBreakpoint)
            ? compactPageHorizontalInset : regularPageHorizontalInset
    }
    @MainActor static var standardPageHorizontalInset: CGFloat {
        standardPageHorizontalInset(forWidth: activeReferenceScreenWidth)
    }
    var standardPageHorizontalInset: CGFloat { Self.standardPageHorizontalInset }
    @MainActor private static var activeReferenceScreenWidth: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive } ?? scenes.first
        if let win = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first,
            win.bounds.width > 0, win.bounds.height > 0
        {
            return win.traitCollection.userInterfaceIdiom == .phone
                ? min(win.bounds.width, win.bounds.height) : win.bounds.width
        }
        if let bounds = scene?.screen.bounds, bounds.width > 0, bounds.height > 0 {
            return UIDevice.current.userInterfaceIdiom == .phone ? min(bounds.width, bounds.height) : bounds.width
        }
        return largeScreenHorizontalInsetBreakpoint
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        storeRaw(
            appearanceState, \.appearanceMode, mode, key: Self.appearanceModeKey,
            subject: appearanceState.appearanceModeSubject)
    }
    func setAppIconStyle(_ style: AppIconStyle) {
        storeRaw(appearanceState, \.appIconStyle, style, key: Self.appIconStyleKey)
    }
    func setFollowsSystemFontSize(_ v: Bool) {
        store(appearanceState, \.followsSystemFontSize, v, key: Self.followsSystemFontSizeKey)
    }
    func setManualFontSize(_ size: AppManualFontSize) {
        storeRaw(appearanceState, \.manualFontSize, size, key: Self.manualFontSizeKey)
    }
    @discardableResult func setAppTintColorHex(_ hex: String) -> Bool {
        guard let normalized = AppThemeTintColor.normalizedHex(hex) else { return false }
        store(appearanceState, \.appTintColorHex, normalized, key: Self.appTintColorHexKey)
        return true
    }
    func setAppTintColor(_ color: Color) {
        if let hex = AppThemeTintColor.hexString(from: color) { setAppTintColorHex(hex) }
    }
    func resetAppTintColor() { setAppTintColorHex(Self.defaultAppTintColorHex) }
    func setDynamicCommentHitAreaVisualizationExperimentEnabled(_ isEnabled: Bool) {
        store(
            navigationState, \.dynamicCommentHitAreaVisualizationExperimentEnabled, isEnabled,
            key: Self.dynamicCommentHitAreaVisualizationExperimentEnabledKey)
    }
    func setVideoDetailActionButtonStyle(_ style: VideoDetailActionButtonStyle) {
        storeRaw(
            appearanceState, \.videoDetailActionButtonStyle, style, key: Self.videoDetailActionButtonStyleKey)
    }
    func setShowsVideoDetailActionCounts(_ isEnabled: Bool) {
        store(appearanceState, \.showsVideoDetailActionCounts, isEnabled, key: Self.showsVideoDetailActionCountsKey)
    }
    func setShowsTabBarLabels(_ isEnabled: Bool) {
        store(appearanceState, \.showsTabBarLabels, isEnabled, key: Self.showsTabBarLabelsKey)
    }
    func setBottomScrollEdgeBlurEnabled(_ isEnabled: Bool) {
        store(appearanceState, \.bottomScrollEdgeBlurEnabled, isEnabled, key: BottomScrollEdgeBlurPolicy.storageKey)
    }
    func setMinimizesTabBarOnScroll(_ isEnabled: Bool) {
        store(appearanceState, \.minimizesTabBarOnScroll, isEnabled, key: Self.minimizesTabBarOnScrollKey)
    }
    func setDuoBarAxis(_ axis: DuoBarAxisPreference) {
        storeRaw(
            appearanceState, \.duoBarAxis, axis, key: Self.duoBarAxisKey,
            subject: appearanceState.duoBarAxisSubject)
        userDefaults.set(axis.rawValue, forKey: Self.duoOuterBarAxisKey)
        userDefaults.set(axis.rawValue, forKey: Self.duoInnerBarAxisKey)
    }
    func setDuoOuterBarAxis(_ axis: DuoBarAxisPreference) { setDuoBarAxis(axis) }
    func setDuoInnerBarAxis(_ axis: DuoBarAxisPreference) { setDuoBarAxis(axis) }
    func setHidesDuoVerticalRailDanmakuButton(_ isHidden: Bool) {
        store(
            appearanceState, \.hidesDuoVerticalRailDanmakuButton, isHidden,
            key: Self.hidesDuoVerticalRailDanmakuButtonKey)
    }
    func setRemoteImageClarityPreset(_ preset: RemoteImageClarityPreset) {
        storeRaw(appearanceState, \.remoteImageClarityPreset, preset, key: Self.remoteImageClarityPresetKey)
    }
    func setShowsVideoCoverDurationBadges(_ isEnabled: Bool) {
        store(appearanceState, \.showsVideoCoverDurationBadges, isEnabled, key: Self.videoCoverDurationBadgesEnabledKey)
    }
    func setShowsVideoCoverStats(_ isEnabled: Bool) {
        store(appearanceState, \.showsVideoCoverStats, isEnabled, key: VideoCoverStatsSettings.storageKey)
    }
    func setVideoCoverAspectRatio(_ aspectRatio: VideoCoverAspectRatio) {
        storeRaw(appearanceState, \.videoCoverAspectRatio, aspectRatio, key: VideoCoverAspectRatio.storageKey)
    }
    func setPadGridColumnDensity(_ density: PadGridColumnDensity) {
        storeRaw(appearanceState, \.padGridColumnDensity, density, key: PadGridColumnDensity.storageKey)
    }
    func setRemoteImageDiagnosticsEnabled(_ isEnabled: Bool) {
        updateValue(appearanceState, \.remoteImageDiagnosticsEnabled, isEnabled)
        RemoteImageDiagnosticsSettings.setEnabled(isEnabled, in: userDefaults)
        RemoteImageDisplayMemoryCache.shared.resetDiagnostics()
        RemoteImageCDNHealthMemory.shared.resetDiagnostics()
        Task { @MainActor [weak self] in
            guard let self, self.remoteImageDiagnosticsEnabled == isEnabled else { return }
            await RemoteImageCache.shared.resetDiagnostics()
            await RemoteImageLoadSuppressionGate.shared.resetDiagnostics()
        }
    }
    func setForce120HzScrollingEnabled(_ isEnabled: Bool) {
        updateValue(appearanceState, \.force120HzScrollingEnabled, isEnabled)
        RefreshRateManager.shared.setForce120HzEnabled(isEnabled)
    }
    func setRootTab(_ tab: AppTab, isVisible: Bool) {
        guard tab.canHideFromRootTabBar else { return }
        var tabs = visibleRootTabs
        if isVisible {
            guard !tabs.contains(tab), tabs.count < AppTab.maxVisibleTabCount else { return }
            if tab == .search {
                tabs.append(.search)
            } else {
                let canonicalOrder = AppTab.configurableTabs
                let targetIndex = canonicalOrder.firstIndex(of: tab) ?? canonicalOrder.count
                let searchIndex = tabs.firstIndex(of: .search) ?? tabs.count
                let predecessorIndex = tabs[..<searchIndex].lastIndex { existing in
                    existing != .search && (canonicalOrder.firstIndex(of: existing) ?? .max) < targetIndex
                }
                let insertionIndex = min(searchIndex, predecessorIndex.map { $0 + 1 } ?? 0)
                tabs.insert(tab, at: insertionIndex)
            }
        } else {
            guard tabs.contains(tab), tabs.count > 1 else { return }
            tabs.removeAll { $0 == tab }
        }
        setVisibleRootTabs(tabs)
    }
    func moveReorderableRootTabs(fromOffsets: IndexSet, toOffset: Int) {
        var updated = visibleRootTabs.filter(\.canReorderInRootTabBar)
        updated.move(fromOffsets: fromOffsets, toOffset: toOffset)
        if visibleRootTabs.contains(.search) { updated.append(.search) }
        setVisibleRootTabs(updated)
    }
    func resetVisibleRootTabs() { setVisibleRootTabs(AppTab.defaultVisibleTabs) }
    private func setVisibleRootTabs(_ tabs: [AppTab]) {
        let normalized = AppTab.normalizedVisibleTabs(tabs)
        guard normalized != visibleRootTabs else { return }
        updateValue(navigationState, \.visibleRootTabs, normalized)
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleRootTabsKey)
    }
    func setHomePageOption(_ option: HomePageOption, isVisible: Bool) {
        var options = visibleHomePageOptions
        if isVisible {
            guard !options.contains(option) else { return }
            let defaultIndex = HomePageOption.defaultOrder.firstIndex(of: option) ?? options.count
            let insertionIndex = options.firstIndex {
                (HomePageOption.defaultOrder.firstIndex(of: $0) ?? .max) > defaultIndex
            } ?? options.count
            options.insert(option, at: insertionIndex)
        } else {
            guard options.contains(option) else { return }
            if option.isBaseFeedPage, options.filter(\.isBaseFeedPage).count <= 1 { return }
            options.removeAll { $0 == option }
        }
        setVisibleHomePageOptions(options)
    }
    func moveVisibleHomePageOptions(fromOffsets: IndexSet, toOffset: Int) {
        var options = visibleHomePageOptions
        options.move(fromOffsets: fromOffsets, toOffset: toOffset)
        setVisibleHomePageOptions(options)
    }
    func setDefaultHomePageOption(_ option: HomePageOption) {
        let normalized = HomePageOption.normalizedDefaultPage(option.rawValue, visibleOptions: visibleHomePageOptions)
        guard normalized != defaultHomePageOption else { return }
        updateValue(navigationState, \.defaultHomePageOption, normalized)
        userDefaults.set(normalized.rawValue, forKey: Self.defaultHomePageOptionKey)
    }
    func setHomePageSwipeSwitchEnabled(_ isEnabled: Bool) {
        store(
            navigationState, \.homePageSwipeSwitchEnabled, isEnabled,
            key: Self.homePageSwipeSwitchEnabledKey)
    }
    func setDailyPicksPerRegionCount(_ count: Int) {
        let clamped = DailyPicksScoringConfiguration.clampedItemsPerRegion(count)
        guard clamped != dailyPicksPerRegionCount else { return }
        updateValue(
            navigationState, \.dailyPicksPerRegionCount, clamped,
            subject: navigationState.dailyPicksPerRegionCountSubject)
        userDefaults.set(clamped, forKey: Self.dailyPicksPerRegionCountKey)
    }
    func setDailyPicksRecommendationStyle(_ style: DailyPicksRecommendationStyle) {
        guard style != dailyPicksRecommendationStyle else { return }
        updateValue(
            navigationState, \.dailyPicksRecommendationStyle, style,
            subject: navigationState.dailyPicksRecommendationStyleSubject)
        userDefaults.set(style.rawValue, forKey: Self.dailyPicksRecommendationStyleKey)
    }
    func resetHomePageCustomization() {
        setVisibleHomePageOptions(HomePageOption.defaultOrder)
        setDefaultHomePageOption(HomePageOption.defaultDefaultPage)
    }
    private func setVisibleHomePageOptions(_ options: [HomePageOption]) {
        let normalized = HomePageOption.normalizedVisibleOptions(options.map(\.rawValue))
        if normalized != visibleHomePageOptions {
            updateValue(navigationState, \.visibleHomePageOptions, normalized)
            userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleHomePageOptionsKey)
        }
        let normalizedDefault = HomePageOption.normalizedDefaultPage(
            defaultHomePageOption.rawValue, visibleOptions: normalized)
        if normalizedDefault != defaultHomePageOption {
            updateValue(navigationState, \.defaultHomePageOption, normalizedDefault)
            userDefaults.set(normalizedDefault.rawValue, forKey: Self.defaultHomePageOptionKey)
        }
    }
    func setDynamicFeedTab(_ kind: DynamicFeedKind, isVisible: Bool) {
        var kinds = visibleDynamicFeedKinds
        if isVisible {
            guard !kinds.contains(kind) else { return }
            let defaultIndex = DynamicFeedKind.defaultOrder.firstIndex(of: kind) ?? kinds.count
            let insertionIndex = kinds.firstIndex {
                (DynamicFeedKind.defaultOrder.firstIndex(of: $0) ?? .max) > defaultIndex
            } ?? kinds.count
            kinds.insert(kind, at: insertionIndex)
        } else {
            guard kinds.contains(kind), kinds.count > 1 else { return }
            kinds.removeAll { $0 == kind }
        }
        setVisibleDynamicFeedKinds(kinds)
    }
    func moveDynamicFeedKinds(fromOffsets: IndexSet, toOffset: Int) {
        var kinds = visibleDynamicFeedKinds
        kinds.move(fromOffsets: fromOffsets, toOffset: toOffset)
        setVisibleDynamicFeedKinds(kinds)
    }
    func resetDynamicFeedTabs() { setVisibleDynamicFeedKinds(DynamicFeedKind.defaultOrder) }
    private func setVisibleDynamicFeedKinds(_ kinds: [DynamicFeedKind]) {
        let normalized = DynamicFeedKind.normalizedVisibleKinds(kinds.map(\.rawValue))
        guard normalized != visibleDynamicFeedKinds else { return }
        updateValue(navigationState, \.visibleDynamicFeedKinds, normalized)
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleDynamicFeedKindsKey)
    }
    func setDynamicFeedLayoutMode(_ mode: DynamicFeedLayoutMode, isVisible: Bool) {
        var modes = visibleDynamicFeedLayoutModes
        if isVisible {
            if !modes.contains(mode) {
                let allowed = Set(modes).union([mode])
                modes = DynamicFeedLayoutMode.defaultOrder.filter { allowed.contains($0) }
            }
        } else {
            guard modes.count > 1 else { return }
            modes.removeAll { $0 == mode }
        }
        setVisibleDynamicFeedLayoutModes(modes)
    }
    func resetDynamicFeedLayoutModes() {
        setVisibleDynamicFeedLayoutModes(DynamicFeedLayoutMode.defaultOrder)
    }
    private func setVisibleDynamicFeedLayoutModes(_ modes: [DynamicFeedLayoutMode]) {
        let normalized = DynamicFeedLayoutMode.normalizedVisibleModes(modes.map(\.rawValue))
        guard normalized != visibleDynamicFeedLayoutModes else { return }
        updateValue(navigationState, \.visibleDynamicFeedLayoutModes, normalized)
        userDefaults.set(normalized.map(\.rawValue), forKey: Self.visibleDynamicFeedLayoutModesKey)
        let fallbackMode = normalized.first ?? Self.defaultDynamicFeedLayoutMode
        if !normalized.contains(dynamicFeedDefaultLayoutMode) {
            updateValue(navigationState, \.dynamicFeedDefaultLayoutMode, fallbackMode)
            userDefaults.set(fallbackMode.rawValue, forKey: Self.dynamicFeedDefaultLayoutModeKey)
        }
        if !normalized.contains(dynamicFeedLayoutMode) {
            updateValue(navigationState, \.dynamicFeedLayoutMode, dynamicFeedDefaultLayoutMode)
        }
    }
    func setDynamicFeedDefaultLayoutMode(_ mode: DynamicFeedLayoutMode) {
        if !visibleDynamicFeedLayoutModes.contains(mode) { setDynamicFeedLayoutMode(mode, isVisible: true) }
        updateValue(navigationState, \.dynamicFeedDefaultLayoutMode, mode)
        updateValue(navigationState, \.dynamicFeedLayoutMode, mode)
        userDefaults.set(mode.rawValue, forKey: Self.dynamicFeedDefaultLayoutModeKey)
    }
    func setDynamicFeedLayoutMode(_ mode: DynamicFeedLayoutMode) {
        let resolvedMode = visibleDynamicFeedLayoutModes.contains(mode)
            ? mode : (visibleDynamicFeedLayoutModes.first ?? Self.defaultDynamicFeedLayoutMode)
        updateValue(navigationState, \.dynamicFeedLayoutMode, resolvedMode)
    }
    func resetDynamicFeedLayoutModeToDefault() {
        updateValue(navigationState, \.dynamicFeedLayoutMode, dynamicFeedDefaultLayoutMode)
    }
    func syncDynamicFeedLayoutModeOnTabSelectionChange(
        from previousTab: AppTab, to nextTab: AppTab, isDynamicDetailPresented: Bool
    ) {
        if nextTab == .dynamic, previousTab != .dynamic, !isDynamicDetailPresented {
            resetDynamicFeedLayoutModeToDefault()
        }
    }
    func setHomeFeedLayout(_ layout: HomeFeedLayout) {
        storeRaw(navigationState, \.homeFeedLayout, layout, key: Self.homeFeedLayoutKey)
    }
    func setHomeVideoPlaybackMode(_ mode: HomeVideoPlaybackMode) {
        storeRaw(navigationState, \.homeVideoPlaybackMode, mode, key: Self.homeVideoPlaybackModeKey)
    }
    func setNativePullRefreshSensitivity(_ sensitivity: NativePullRefreshSensitivity) {
        storeRaw(
            navigationState, \.nativePullRefreshSensitivity, sensitivity,
            key: Self.nativePullRefreshSensitivityKey)
    }
    func setHomeRecommendFeedSourcePreference(_ preference: HomeRecommendFeedSourcePreference) {
        storeRaw(
            navigationState, \.homeRecommendFeedSourcePreference, preference,
            key: Self.homeRecommendFeedSourcePreferenceKey,
            subject: navigationState.homeRecommendFeedSourcePreferenceSubject, syncsRequestSettings: true)
    }
    func setPortraitFeedStreamSourcePreference(_ preference: PortraitFeedStreamSourcePreference) {
        storeRaw(
            navigationState, \.portraitFeedStreamSourcePreference, preference,
            key: Self.portraitFeedStreamSourcePreferenceKey)
    }
    func setShowsHotSearches(_ isEnabled: Bool) {
        store(
            navigationState, \.showsHotSearches, isEnabled, key: Self.showsHotSearchesKey,
            subject: navigationState.showsHotSearchesSubject)
    }
}

nonisolated enum AppAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum VideoDetailActionButtonStyle: String, CaseIterable, Identifiable {
    case plain, liquidGlass
    var id: String { rawValue }
    var title: String { self == .plain ? "普通按钮" : "液态玻璃按钮" }
    var usesPlainStyle: Bool { self == .plain }
}

enum HomeFeedLayout: String, CaseIterable, Identifiable {
    case doubleColumn, borderedDoubleColumn, borderedSingleColumn, singleColumn
    var id: String { rawValue }
    var isDoubleColumn: Bool { self == .doubleColumn || self == .borderedDoubleColumn }
    var title: String {
        switch self {
        case .doubleColumn: "自适应布局"
        case .borderedDoubleColumn: "有边框自适应布局"
        case .borderedSingleColumn: "有边框单列"
        case .singleColumn: "单列"
        }
    }
    var systemImage: String {
        switch self {
        case .doubleColumn: "square.grid.2x2"
        case .borderedDoubleColumn: "square.grid.2x2.fill"
        case .borderedSingleColumn: "rectangle.grid.1x2.fill"
        case .singleColumn: "rectangle.grid.1x2"
        }
    }
}
