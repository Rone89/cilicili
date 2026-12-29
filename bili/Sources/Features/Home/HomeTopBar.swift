import Combine
import SwiftUI
import UIKit

final class FeedChromeCompactPillState: ObservableObject {
    @Published fileprivate(set) var isActive = false
}

final class FeedChromeTitleState: ObservableObject {
    static let fadeDistance: CGFloat = 44
    static let slideDistance: CGFloat = 24
    static let compactActivateProgress: CGFloat = 0.50
    static let compactDeactivateProgress: CGFloat = 0.28
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var isCompactPillActive = false
    let compactPillState = FeedChromeCompactPillState()
    private var restingInsetsTop: CGFloat = 0
    private func setCompactPillActive(_ next: Bool) {
        if isCompactPillActive != next { isCompactPillActive = next }
        if compactPillState.isActive != next { compactPillState.isActive = next }
    }
    func update(
        scrollSum: CGFloat, insetsTop: CGFloat, isRefreshing: Bool = false, tracksRefreshInsetInflation: Bool = true
    ) {
        if restingInsetsTop == 0 || scrollSum <= 0.5 || (!isRefreshing && insetsTop < restingInsetsTop - 0.5) {
            restingInsetsTop = insetsTop
        }
        if isRefreshing {
            if progress != 0 { progress = 0 }
            setCompactPillActive(false)
            return
        }
        if tracksRefreshInsetInflation {
            let insetDelta = max(0, insetsTop - restingInsetsTop)
            if insetDelta > 1 {
                if scrollSum <= insetDelta + 0.5 {
                    if progress != 0 { progress = 0 }
                    setCompactPillActive(false)
                    return
                }
                restingInsetsTop = insetsTop
            }
        } else {
            restingInsetsTop = insetsTop
        }
        let next = Self.progress(forContentOffsetY: scrollSum)
        guard abs(next - progress) >= 0.01 else { return }
        progress = next
        if !isCompactPillActive, next >= Self.compactActivateProgress {
            setCompactPillActive(true)
        } else if isCompactPillActive, next <= Self.compactDeactivateProgress {
            setCompactPillActive(false)
        }
    }
    func reset() {
        if progress != 0 { progress = 0 }
        setCompactPillActive(false)
    }
    func resetBaseline() {
        restingInsetsTop = 0
        if progress != 0 { progress = 0 }
        setCompactPillActive(false)
    }
    static func progress(forContentOffsetY offset: CGFloat) -> CGFloat {
        min(max(offset, 0), fadeDistance) / fadeDistance
    }
}

private struct FeedChromeTitleStateKey: EnvironmentKey { static let defaultValue: FeedChromeTitleState? = nil }
private struct IsRootTabContentKey: EnvironmentKey { static let defaultValue = false }
private struct HomeTopBarActionsKey: EnvironmentKey { static let defaultValue = HomeTopBarActions.none }
private struct PortraitFeedHomeSwitcherActionsKey: EnvironmentKey {
    static let defaultValue = PortraitFeedHomeSwitcherActions.none
}

extension EnvironmentValues {
    var feedChromeTitleState: FeedChromeTitleState? {
        get { self[FeedChromeTitleStateKey.self] }
        set { self[FeedChromeTitleStateKey.self] = newValue }
    }
    var isRootTabContent: Bool {
        get { self[IsRootTabContentKey.self] }
        set { self[IsRootTabContentKey.self] = newValue }
    }
    var homeTopBarActions: HomeTopBarActions {
        get { self[HomeTopBarActionsKey.self] }
        set { self[HomeTopBarActionsKey.self] = newValue }
    }
    var portraitFeedHomeSwitcherActions: PortraitFeedHomeSwitcherActions {
        get { self[PortraitFeedHomeSwitcherActionsKey.self] }
        set { self[PortraitFeedHomeSwitcherActionsKey.self] = newValue }
    }
}

struct PortraitFeedHomeSwitcherActions {
    let onSelectHomePage: (HomePageSelection) -> Void
    let onOpenRootPage: (AppTab) -> Void
    let onOpenVideoDetail: (VideoItem, TimeInterval?) -> Void
    static let none = PortraitFeedHomeSwitcherActions(
        onSelectHomePage: { _ in }, onOpenRootPage: { _ in }, onOpenVideoDetail: { _, _ in })
}

struct HomeTopBarActions {
    let accountMessageViewModel: AccountMessageCenterViewModel?
    let onOpenProfile: () -> Void
    let onOpenMessages: () -> Void
    let onOpenRootPage: (AppTab) -> Void
    static let none = HomeTopBarActions(
        accountMessageViewModel: nil, onOpenProfile: {}, onOpenMessages: {}, onOpenRootPage: { _ in })
}

nonisolated enum HomeTopBarUnreadPolicy {
    static func unreadDotUIColor() -> UIColor {
        AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()
    }

    static func messagesMenuTitle(unreadBadgeText: String?) -> String {
        guard let badge = unreadBadgeText?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty else {
            return "消息"
        }
        return "消息（\(badge)）"
    }

    static func avatarAccessibilityValue(isLoggedIn: Bool, unreadBadgeText: String?) -> String {
        guard isLoggedIn else { return "未登录" }
        if let badge = unreadBadgeText?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            return "有 \(badge) 条未读消息"
        }
        return "全部已读"
    }
}

nonisolated enum HomeTopBarAvatarLayoutPolicy {
    static let glassDiameter: CGFloat = 44
    static let avatarDiameter: CGFloat = 34
    static let avatarPixelSize: Int = 108
    static let usesSystemLiquidGlassPlatter = true
    static let usesNativeBarButtonItemBadge = true
    static let opensMessagesDirectly = true

    static func normalizedUnreadBadgeText(_ rawText: String?, isLoggedIn: Bool) -> String? {
        guard isLoggedIn, let trimmed = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func borderLineWidth(increasedContrast: Bool) -> CGFloat {
        increasedContrast ? 1.0 : 0.5
    }

    static func borderOpacity(increasedContrast: Bool) -> Double {
        increasedContrast ? 0.28 : 0.12
    }
}

nonisolated enum RootTitleSwitcherPolicy {
    static let minimumHitHeight: CGFloat = 44
    static let compactFadeStartProgress: CGFloat = 0.50
    static let compactFadeEndProgress: CGFloat = 0.85
    static let restingTitleFadeMultiplier: CGFloat = 1.6
    static let compactPillHeight: CGFloat = HomeTopBarAvatarLayoutPolicy.glassDiameter
    static let compactPillHorizontalPadding: CGFloat = 6
    static let restingChevronPointSize: CGFloat = 13
    static let compactChevronPointSize: CGFloat = 12
    static let toolbarOpticalLeadingOffsetX: CGFloat = -6
    static let usesSystemGlassWhenScrolled = true

    static func restingOpacity(for progress: CGFloat) -> Double {
        let clamped = min(max(progress, 0), 1)
        return Double(max(0, 1 - clamped * restingTitleFadeMultiplier))
    }

    static func compactPillOpacity(for progress: CGFloat) -> Double {
        let clamped = min(max(progress, 0), 1)
        guard clamped > compactFadeStartProgress else { return 0 }
        let span = max(compactFadeEndProgress - compactFadeStartProgress, 0.01)
        return Double(min(1, (clamped - compactFadeStartProgress) / span))
    }
}

nonisolated enum HomeTopBarLayoutPolicy {
    static func usesPadInlinePageToolbar(
        userInterfaceIdiom: UIUserInterfaceIdiom,
        isDuoUnfoldedInnerDisplay: Bool = false,
        usesDuoVerticalBar: Bool
    ) -> Bool {
        (userInterfaceIdiom == .pad || isDuoUnfoldedInnerDisplay) && !usesDuoVerticalBar
    }

    /// Uses a top overlay switcher on unfolded Duo inner screens when the trailing vertical bar is active,
    /// keeping the segmented picker centered above the feed instead of getting pulled into the vertical rail.
    static func usesDuoVerticalInnerOverlayPageSwitcher(
        isDuoUnfoldedInnerDisplay: Bool,
        usesDuoVerticalBar: Bool
    ) -> Bool {
        isDuoUnfoldedInnerDisplay && usesDuoVerticalBar
    }

    static func showsPadHiddenTabsToolbarButton(
        usesPadInlinePageToolbar: Bool,
        hiddenTabs: [AppTab]
    ) -> Bool {
        usesPadInlinePageToolbar && !hiddenTabs.isEmpty
    }
}

struct HomeTopBar: ToolbarContent {
    let selection: HomePageSelection
    let titleState: FeedChromeTitleState
    @ObservedObject private var compactPillState: FeedChromeCompactPillState
    let hiddenTabs: [AppTab]
    var visibleOptions: [HomePageOption] = HomePageOption.defaultOrder
    let actions: HomeTopBarActions
    let liveViewModel: LiveViewModel?
    var dailyPicksViewModel: DailyPicksViewModel? = nil
    var usesDuoVerticalBar = false
    var isDuoUnfoldedInnerDisplay = false
    let onRefreshLive: () -> Void
    let onSelect: (HomePageSelection) -> Void
    var onOpenPortraitStream: (() -> Void)? = nil
    init(
        selection: HomePageSelection,
        titleState: FeedChromeTitleState,
        hiddenTabs: [AppTab],
        visibleOptions: [HomePageOption] = HomePageOption.defaultOrder,
        actions: HomeTopBarActions,
        liveViewModel: LiveViewModel?,
        dailyPicksViewModel: DailyPicksViewModel? = nil,
        usesDuoVerticalBar: Bool = false,
        isDuoUnfoldedInnerDisplay: Bool = false,
        onRefreshLive: @escaping () -> Void,
        onSelect: @escaping (HomePageSelection) -> Void,
        onOpenPortraitStream: (() -> Void)? = nil
    ) {
        self.selection = selection
        self.titleState = titleState
        _compactPillState = ObservedObject(wrappedValue: titleState.compactPillState)
        self.hiddenTabs = hiddenTabs
        self.visibleOptions = visibleOptions
        self.actions = actions
        self.liveViewModel = liveViewModel
        self.dailyPicksViewModel = dailyPicksViewModel
        self.usesDuoVerticalBar = usesDuoVerticalBar
        self.isDuoUnfoldedInnerDisplay = isDuoUnfoldedInnerDisplay
        self.onRefreshLive = onRefreshLive
        self.onSelect = onSelect
        self.onOpenPortraitStream = onOpenPortraitStream
    }
    @ViewBuilder private var profileToolbarButton: some View {
        HomeTopBarProfileToolbarButton(actions: actions, usesVerticalBar: usesDuoVerticalBar)
    }
    var body: some ToolbarContent {
        let usesPadInlineToolbar = HomeTopBarLayoutPolicy.usesPadInlinePageToolbar(
            userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
            usesDuoVerticalBar: usesDuoVerticalBar)
        let usesDuoVerticalInnerOverlay = HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher(
            isDuoUnfoldedInnerDisplay: isDuoUnfoldedInnerDisplay,
            usesDuoVerticalBar: usesDuoVerticalBar)
        let usesSwappedTopBar = usesPadInlineToolbar || usesDuoVerticalInnerOverlay
        let showsTrailingHiddenTabsButton = usesSwappedTopBar && !hiddenTabs.isEmpty
        if usesPadInlineToolbar {
            ToolbarItem(placement: .topBarLeading) {
                profileToolbarButton
            }
            let menuOptions = HomePageOption.homeMenuOptions(
                from: visibleOptions, allowsPortraitStream: onOpenPortraitStream != nil)
            if menuOptions.count > 1 {
                ToolbarItem(placement: .principal) {
                    HomePadPageSwitcherToolbarControl(
                        selection: selection, menuOptions: menuOptions,
                        onSelect: onSelect, onOpenPortraitStream: onOpenPortraitStream)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        } else if !usesDuoVerticalBar {
            let usesSystemGlass = compactPillState.isActive
            ToolbarItem(placement: .topBarLeading) {
                HomeTitleSwitcherMenu(
                    selection: selection, titleState: titleState, hiddenTabs: hiddenTabs,
                    visibleOptions: visibleOptions,
                    usesToolbarOpticalLeadingInset: !usesSystemGlass,
                    usesSystemGlassCompactPill: usesSystemGlass, onSelect: onSelect,
                    onOpenPortraitStream: onOpenPortraitStream,
                    onOpenRootPage: actions.onOpenRootPage)
            }
            .sharedBackgroundVisibility(usesSystemGlass ? .automatic : .hidden)
        }
        if let liveViewModel {
            LiveFeedToolbar(viewModel: liveViewModel, onRefresh: onRefreshLive)
            if !usesSwappedTopBar || showsTrailingHiddenTabsButton {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        } else if let dailyPicksViewModel {
            DailyPicksToolbar(viewModel: dailyPicksViewModel)
            if !usesSwappedTopBar || showsTrailingHiddenTabsButton {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
        if usesSwappedTopBar {
            if showsTrailingHiddenTabsButton {
                ToolbarItem(placement: .topBarTrailing) {
                    HomePadHiddenTabsMenuButton(
                        hiddenTabs: hiddenTabs, onOpenRootPage: actions.onOpenRootPage)
                }
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                profileToolbarButton
            }
        }
    }
}

struct HomeTopBarProfileToolbarButton: View {
    let actions: HomeTopBarActions
    var usesVerticalBar = false
    var body: some View {
        if let vm = actions.accountMessageViewModel {
            HomeTopBarProfileButtonWithUnread(
                viewModel: vm, usesVerticalBar: usesVerticalBar, action: actions.onOpenProfile,
                onOpenMessages: actions.onOpenMessages)
        } else {
            HomeTopBarProfileButtonContent(
                unreadBadgeText: nil, usesVerticalBar: usesVerticalBar, action: actions.onOpenProfile,
                onOpenMessages: actions.onOpenMessages)
        }
    }
}

struct HomePadHiddenTabsMenuButton: View {
    let hiddenTabs: [AppTab]
    let onOpenRootPage: (AppTab) -> Void
    var body: some View {
        Menu {
            Section("已隐藏页面") {
                ForEach(hiddenTabs, id: \.self) { tab in
                    Button {
                        Haptics.light()
                        onOpenRootPage(tab)
                    } label: {
                        Label(tab.title, systemImage: tab == .mine ? "slider.horizontal.3" : tab.systemImage)
                    }
                }
            }
        } label: {
            Label("更多页面", systemImage: "line.3.horizontal")
                .labelStyle(.iconOnly)
        }
        .tint(.primary)
        .accessibilityLabel("已隐藏页面")
        .accessibilityIdentifier("home.pad.hiddenTabsMenu")
    }
}

struct HomePadPageSwitcherToolbarControl: View {
    let selection: HomePageSelection
    let menuOptions: [HomePageOption]
    var wrapsInGlassCapsule = false
    let onSelect: (HomePageSelection) -> Void
    let onOpenPortraitStream: (() -> Void)?
    var body: some View {
        PadSegmentedSwitcherControl(
            selection: HomePageOption(pageSelection: selection),
            options: menuOptions,
            title: { $0.title },
            selectedTitle: selection.title,
            systemImage: { $0.systemImage },
            optionAccessibilityIdentifier: {
                $0 == .portraitStream ? "home.feed.portraitStream" : "home.feed.\($0.rawValue)"
            },
            accessibilityLabel: "切换首页页面",
            accessibilityIdentifier: "home.pad.pageSwitcher",
            wrapsInGlassCapsule: wrapsInGlassCapsule,
            shouldKeepCurrentSelection: { $0 == .portraitStream },
            onSelect: { option in
                if option == .portraitStream {
                    onOpenPortraitStream?()
                } else if let item = option.asPageSelection, item != selection {
                    onSelect(item)
                }
            })
    }
}

nonisolated enum PadSegmentedSwitcherLayoutPolicy {
    /// Matches Home's 5-option regular-width segmented switcher (390pt / 5 = 78pt per segment)
    /// so short 2-character Dynamic tabs share the same spacious rhythm and touch targets.
    static let minimumSegmentWidth: CGFloat = 78

    static func minimumControlWidth(optionCount: Int) -> CGFloat {
        CGFloat(max(optionCount, 0)) * minimumSegmentWidth
    }
}

private struct MinimumSegmentWidthLayout: Layout {
    let minimumWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let natural = subview.sizeThatFits(.unspecified)
        let targetWidth = max(natural.width, minimumWidth)
        let clampedWidth = proposal.width.map { min(targetWidth, $0) } ?? targetWidth
        return subview.sizeThatFits(ProposedViewSize(width: clampedWidth, height: proposal.height))
    }

    func placeSubviews(
        in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()
    ) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

struct PadSegmentedSwitcherControl<Option: Hashable>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let selection: Option
    let options: [Option]
    let title: (Option) -> String
    var selectedTitle: String? = nil
    let systemImage: (Option) -> String
    let optionAccessibilityIdentifier: (Option) -> String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    var wrapsInGlassCapsule = false
    var shouldKeepCurrentSelection: ((Option) -> Bool)? = nil
    let onSelect: (Option) -> Void

    private var resolvedSelectedTitle: String { selectedTitle ?? title(selection) }

    var body: some View {
        let optionBinding = Binding<Option>(
            get: { selection },
            set: { option in
                let keepsSelection = shouldKeepCurrentSelection?(option) == true
                guard keepsSelection || option != selection else { return }
                Haptics.light()
                onSelect(option)
            })
        if horizontalSizeClass == .compact {
            Menu {
                Picker(accessibilityLabel, selection: optionBinding) {
                    ForEach(options, id: \.self) { option in
                        Label(title(option), systemImage: systemImage(option))
                            .tag(option)
                            .accessibilityIdentifier(optionAccessibilityIdentifier(option))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(resolvedSelectedTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .biliGlassEffect(interactive: true, in: Capsule())
            }
            .menuIndicator(.hidden)
            .tint(.primary)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(resolvedSelectedTitle)
            .accessibilityIdentifier(accessibilityIdentifier)
        } else if wrapsInGlassCapsule {
            NativeGlassSegmentedControl(
                selection: selection,
                options: options,
                title: title,
                selectedTitle: resolvedSelectedTitle,
                accessibilityLabel: accessibilityLabel,
                accessibilityIdentifier: accessibilityIdentifier,
                shouldKeepCurrentSelection: shouldKeepCurrentSelection,
                onSelect: onSelect)
            .padding(.horizontal, 4)
            .frame(height: HomeTopBarAvatarLayoutPolicy.glassDiameter)
            .fixedSize(horizontal: true, vertical: false)
            .biliGlassEffect(interactive: true, in: Capsule())
        } else {
            let minimumWidth = PadSegmentedSwitcherLayoutPolicy.minimumControlWidth(optionCount: options.count)
            MinimumSegmentWidthLayout(minimumWidth: minimumWidth) {
                Picker(accessibilityLabel, selection: optionBinding) {
                    ForEach(options, id: \.self) { option in
                        Text(title(option))
                            .tag(option)
                            .accessibilityIdentifier(optionAccessibilityIdentifier(option))
                    }
                }
                .pickerStyle(.segmented)
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(resolvedSelectedTitle)
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }
}

private struct NativeGlassSegmentedControl<Option: Hashable>: UIViewRepresentable {
    let selection: Option
    let options: [Option]
    let title: (Option) -> String
    let selectedTitle: String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let shouldKeepCurrentSelection: ((Option) -> Bool)?
    let onSelect: (Option) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UISegmentedControl {
        let titles = options.map(title)
        let control = TransparentTrackSegmentedControl(items: titles)
        control.backgroundColor = .clear
        control.apportionsSegmentWidthsByContent = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        control.accessibilityLabel = accessibilityLabel
        control.accessibilityIdentifier = accessibilityIdentifier
        let font = UIFont.systemFont(ofSize: 14.5, weight: .medium)
        let selectedFont = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
        control.setTitleTextAttributes(
            [.font: font, .foregroundColor: UIColor.label.withAlphaComponent(0.78)], for: .normal)
        control.setTitleTextAttributes(
            [.font: selectedFont, .foregroundColor: UIColor.label], for: .selected)
        control.addTarget(context.coordinator, action: #selector(Coordinator.valueChanged(_:)), for: .valueChanged)
        context.coordinator.cachedTitles = titles
        syncSelection(on: control)
        return control
    }

    /// Hides only the flat outer segment track views so the native `_UILiquidLensView` sliding thumb
    /// renders directly inside the surrounding single-layer `44pt` Liquid Glass capsule.
    private final class TransparentTrackSegmentedControl: UISegmentedControl {
        override func layoutSubviews() {
            super.layoutSubviews()
            for child in subviews {
                if child is UIImageView {
                    child.alpha = 0
                } else if type(of: child) == UIView.self && child.subviews.isEmpty {
                    child.alpha = 0
                }
            }
        }
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.parent = self
        let titles = options.map(title)
        if context.coordinator.cachedTitles != titles {
            control.removeAllSegments()
            for (index, itemTitle) in titles.enumerated() {
                control.insertSegment(withTitle: itemTitle, at: index, animated: false)
            }
            context.coordinator.cachedTitles = titles
        }
        control.accessibilityLabel = accessibilityLabel
        control.accessibilityIdentifier = accessibilityIdentifier
        let targetColorScheme = control.traitCollection.userInterfaceStyle == .dark
        control.selectedSegmentTintColor =
            targetColorScheme ? UIColor.white.withAlphaComponent(0.22) : UIColor.black.withAlphaComponent(0.08)
        syncSelection(on: control)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context _: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let width = max(intrinsic.width, PadSegmentedSwitcherLayoutPolicy.minimumControlWidth(optionCount: options.count))
        return CGSize(width: width, height: HomeTopBarAvatarLayoutPolicy.glassDiameter - 8)
    }

    private func syncSelection(on control: UISegmentedControl) {
        let targetIndex = options.firstIndex(of: selection) ?? UISegmentedControl.noSegment
        if control.selectedSegmentIndex != targetIndex {
            control.selectedSegmentIndex = targetIndex
        }
        control.accessibilityValue = selectedTitle
    }

    final class Coordinator: NSObject {
        var parent: NativeGlassSegmentedControl
        var cachedTitles: [String] = []
        init(parent: NativeGlassSegmentedControl) { self.parent = parent }

        @objc func valueChanged(_ sender: UISegmentedControl) {
            let idx = sender.selectedSegmentIndex
            guard parent.options.indices.contains(idx) else { return }
            let option = parent.options[idx]
            let keepsSelection = parent.shouldKeepCurrentSelection?(option) == true
            if keepsSelection {
                Haptics.light()
                parent.syncSelection(on: sender)
                parent.onSelect(option)
            } else if option != parent.selection {
                Haptics.light()
                parent.onSelect(option)
            }
        }
    }
}

struct RootTitleSwitcherLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    @ObservedObject var state: FeedChromeTitleState
    var usesToolbarOpticalLeadingInset = false
    var usesSystemGlassCompactPill = false
    var body: some View {
        let progress = state.progress
        if usesSystemGlassCompactPill {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: RootTitleSwitcherPolicy.compactChevronPointSize, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, RootTitleSwitcherPolicy.compactPillHorizontalPadding)
            .contentShape(Capsule())
        } else {
            let restingOpacity = RootTitleSwitcherPolicy.restingOpacity(for: progress)
            let compactOpacity = RootTitleSwitcherPolicy.compactPillOpacity(for: progress)
            let leadingOpticalOffsetX: CGFloat =
                usesToolbarOpticalLeadingInset ? RootTitleSwitcherPolicy.toolbarOpticalLeadingOffsetX : 0
            ZStack(alignment: .leading) {
                HStack(spacing: 5) {
                    Text(title)
                        .appTypography(.pageTitle, fallback: .largeTitle.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down")
                        .font(.system(size: RootTitleSwitcherPolicy.restingChevronPointSize, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .offset(
                    x: leadingOpticalOffsetX,
                    y: reduceMotion ? 0 : -progress * FeedChromeTitleState.slideDistance * 0.45
                )
                .opacity(restingOpacity)

                if compactOpacity > 0.01 {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.system(size: RootTitleSwitcherPolicy.compactChevronPointSize, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: RootTitleSwitcherPolicy.compactPillHeight)
                    .biliGlassEffect(interactive: true, in: Capsule())
                    .offset(x: leadingOpticalOffsetX)
                    .opacity(compactOpacity)
                }
            }
            .frame(minHeight: RootTitleSwitcherPolicy.minimumHitHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
    }
}

struct HomeTitleSwitcherMenu: View {
    let selection: HomePageSelection
    let titleState: FeedChromeTitleState
    let hiddenTabs: [AppTab]
    var visibleOptions: [HomePageOption] = HomePageOption.defaultOrder
    var usesToolbarOpticalLeadingInset = false
    var usesSystemGlassCompactPill = false
    let onSelect: (HomePageSelection) -> Void
    var onOpenPortraitStream: (() -> Void)? = nil
    let onOpenRootPage: (AppTab) -> Void
    var body: some View {
        let menuOptions = HomePageOption.homeMenuOptions(
            from: visibleOptions, allowsPortraitStream: onOpenPortraitStream != nil)
        let activeOption = HomePageOption(pageSelection: selection)
        let showsInteractiveMenu = menuOptions.count > 1 || !hiddenTabs.isEmpty
        let optionBinding = Binding<HomePageOption>(
            get: { activeOption },
            set: { option in
                if option == .portraitStream {
                    Haptics.light()
                    onOpenPortraitStream?()
                } else if let item = option.asPageSelection, item != selection {
                    Haptics.light()
                    onSelect(item)
                }
            })
        if showsInteractiveMenu {
            Menu {
                if menuOptions.count > 1 {
                    Picker("切换首页页面", selection: optionBinding) {
                        ForEach(menuOptions) { option in
                            Label(option.title, systemImage: option.systemImage)
                                .tag(option)
                                .accessibilityIdentifier(
                                    option == .portraitStream
                                        ? "home.feed.portraitStream" : "home.feed.\(option.rawValue)")
                        }
                    }
                }
                if !hiddenTabs.isEmpty {
                    Section {
                        ForEach(hiddenTabs, id: \.self) { tab in
                            Button {
                                Haptics.light()
                                onOpenRootPage(tab)
                            } label: {
                                Label(tab.title, systemImage: tab == .mine ? "slider.horizontal.3" : tab.systemImage)
                            }
                        }
                    }
                }
            } label: {
                RootTitleSwitcherLabel(
                    title: selection.title, state: titleState,
                    usesToolbarOpticalLeadingInset: usesToolbarOpticalLeadingInset,
                    usesSystemGlassCompactPill: usesSystemGlassCompactPill)
            }
            .menuIndicator(.hidden)
            .tint(.primary)
            .accessibilityLabel("切换首页页面")
            .accessibilityValue(selection.title)
            .accessibilityIdentifier("home.feed.modeMenu")
        } else if usesSystemGlassCompactPill {
            Text(selection.title)
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, RootTitleSwitcherPolicy.compactPillHorizontalPadding)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home.feed.modeTitle")
        } else {
            let leadingOpticalOffsetX: CGFloat =
                usesToolbarOpticalLeadingInset ? RootTitleSwitcherPolicy.toolbarOpticalLeadingOffsetX : 0
            Text(selection.title)
                .appTypography(.pageTitle, fallback: .largeTitle.bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .offset(x: leadingOpticalOffsetX)
                .frame(minHeight: RootTitleSwitcherPolicy.minimumHitHeight, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home.feed.modeTitle")
        }
    }
}

struct RootHiddenPageTitleSwitcherMenu: View {
    let title: String
    let state: FeedChromeTitleState
    let switcher: RootHiddenPageSwitcher
    var usesToolbarOpticalLeadingInset = false
    var usesSystemGlassCompactPill = false
    var body: some View {
        Menu {
            if let onSelectHomeOption = switcher.onSelectHomeOption, !switcher.homeOptions.isEmpty {
                Section {
                    ForEach(switcher.homeOptions) { option in
                        Button {
                            Haptics.light()
                            onSelectHomeOption(option)
                        } label: {
                            Label(option.title, systemImage: option.systemImage)
                        }
                    }
                }
                let rootPages = switcher.pages.filter { $0 != .home }
                if !rootPages.isEmpty {
                    Section {
                        ForEach(rootPages) { page in
                            Button {
                                if page != switcher.currentPage {
                                    Haptics.light()
                                }
                                switcher.onSelect(page)
                            } label: {
                                Label(
                                    page.title,
                                    systemImage: page == switcher.currentPage
                                        ? "checkmark" : (page == .mine ? "slider.horizontal.3" : page.systemImage))
                            }
                        }
                    }
                }
            } else {
                ForEach(switcher.pages) { page in
                    Button {
                        if page != switcher.currentPage {
                            Haptics.light()
                        }
                        switcher.onSelect(page)
                    } label: {
                        Label(page.title, systemImage: page == switcher.currentPage ? "checkmark" : page.systemImage)
                    }
                }
            }
        } label: {
            RootTitleSwitcherLabel(
                title: title, state: state, usesToolbarOpticalLeadingInset: usesToolbarOpticalLeadingInset,
                usesSystemGlassCompactPill: usesSystemGlassCompactPill)
        }
        .menuIndicator(.hidden)
        .tint(.primary)
        .accessibilityLabel("切换页面")
        .accessibilityValue(title)
        .accessibilityIdentifier("root.hiddenPageSwitcher")
    }
}

struct FeedToolbarTitle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    @ObservedObject var state: FeedChromeTitleState
    let accessibilityID: String
    var body: some View {
        let progress = state.progress
        Text(title).appTypography(.pageTitle, fallback: .largeTitle.bold()).foregroundStyle(.primary).lineLimit(1)
            .minimumScaleFactor(0.75).fixedSize(horizontal: true, vertical: false).offset(
                y: reduceMotion ? 0 : -progress * FeedChromeTitleState.slideDistance
            ).opacity(progress <= 0.9 ? 1 - progress : 0).accessibilityHidden(progress > 0.9).accessibilityIdentifier(
                accessibilityID
            ).accessibilityAddTraits(.isHeader).allowsHitTesting(false)
    }
}

struct FeedScrolledToolbarTitle: View {
    let title, accessibilityID: String
    @ObservedObject var state: FeedChromeTitleState
    var body: some View {
        if state.progress <= 0.9 {
            FeedToolbarTitle(title: title, state: state, accessibilityID: accessibilityID)
        } else {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }
}

nonisolated struct RootFloatingFeedTitlePlacement: Equatable, Sendable {
    let usesInlineTopChrome: Bool
    let titleOffsetY, extraTopSafeAreaPadding: CGFloat
}

nonisolated enum RootFloatingFeedTitleLayout {
    static let navigationBarTitleOffsetY: CGFloat = -50
    static let navigationBarWithSearchDrawerMinHeight: CGFloat = 74
    static let inlineTitleOffsetY: CGFloat = 0
    static let inlineTopSafeAreaPadding: CGFloat = 48
    static let minimumNavigationBarTopSafeArea: CGFloat = 54
    static let minimumTopEdgeMargin: CGFloat = 4
    static func resolve(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil, usesDuoVerticalBar: Bool = false,
        hasAttachedTopSearchBar: Bool = false
    ) -> RootFloatingFeedTitlePlacement {
        if hasAttachedTopSearchBar, let windowSafeAreaInsets {
            let windowTopInset = max(windowSafeAreaInsets.top, 0)
            let navigationBarHeight = max(safeAreaInsets.top - windowTopInset, 0)
            if navigationBarHeight > navigationBarWithSearchDrawerMinHeight {
                let titleOffsetY = -max(navigationBarHeight - minimumTopEdgeMargin, -navigationBarTitleOffsetY)
                return RootFloatingFeedTitlePlacement(
                    usesInlineTopChrome: false, titleOffsetY: titleOffsetY, extraTopSafeAreaPadding: 0)
            }
        }
        let isVerticalTrailingRail =
            usesDuoVerticalBar
            || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: containerSize, safeAreaInsets: safeAreaInsets)
            || (windowBoundsSize.flatMap { windowSize in
                windowSafeAreaInsets.map { windowInsets in
                    AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                        containerSize: windowSize, safeAreaInsets: windowInsets)
                }
            } ?? false)
        if isVerticalTrailingRail {
            return RootFloatingFeedTitlePlacement(
                usesInlineTopChrome: true, titleOffsetY: inlineTitleOffsetY,
                extraTopSafeAreaPadding: inlineTopSafeAreaPadding)
        }
        let effectiveTopSafeArea = max(safeAreaInsets.top, windowSafeAreaInsets?.top ?? 0)
        let titleOffsetY =
            (effectiveTopSafeArea > 0 && effectiveTopSafeArea < minimumNavigationBarTopSafeArea)
            ? -max(effectiveTopSafeArea - minimumTopEdgeMargin, 0) : navigationBarTitleOffsetY
        return RootFloatingFeedTitlePlacement(
            usesInlineTopChrome: false, titleOffsetY: titleOffsetY, extraTopSafeAreaPadding: 0)
    }
}

private struct RootFloatingFeedTitleModifier: ViewModifier {
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @Environment(\.usesDuoVerticalBar) private var usesDuoVerticalBar
    @Environment(\.rootHiddenPageSwitcher) private var rootHiddenPageSwitcher
    let title: String
    let state: FeedChromeTitleState
    @ObservedObject private var compactPillState: FeedChromeCompactPillState
    let accessibilityID: String
    let isEnabled: Bool
    let hasAttachedTopSearchBar: Bool
    @State private var placement: RootFloatingFeedTitlePlacement
    init(
        title: String, state: FeedChromeTitleState, accessibilityID: String, isEnabled: Bool,
        hasAttachedTopSearchBar: Bool = false
    ) {
        self.title = title
        self.state = state
        _compactPillState = ObservedObject(wrappedValue: state.compactPillState)
        self.accessibilityID = accessibilityID
        self.isEnabled = isEnabled
        self.hasAttachedTopSearchBar = hasAttachedTopSearchBar
        if let window = UIApplication.shared.playbackDetailForegroundKeyWindow {
            let i = window.safeAreaInsets
            let windowInsets = EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            _placement = State(
                initialValue: RootFloatingFeedTitleLayout.resolve(
                    containerSize: window.bounds.size, safeAreaInsets: windowInsets,
                    windowBoundsSize: window.bounds.size, windowSafeAreaInsets: windowInsets,
                    hasAttachedTopSearchBar: hasAttachedTopSearchBar))
        } else {
            _placement = State(
                initialValue: RootFloatingFeedTitlePlacement(
                    usesInlineTopChrome: false, titleOffsetY: RootFloatingFeedTitleLayout.navigationBarTitleOffsetY,
                    extraTopSafeAreaPadding: 0))
        }
    }
    private var effectivePlacement: RootFloatingFeedTitlePlacement {
        if usesDuoVerticalBar,
            !(hasAttachedTopSearchBar && placement.titleOffsetY < RootFloatingFeedTitleLayout.navigationBarTitleOffsetY)
        {
            return RootFloatingFeedTitlePlacement(
                usesInlineTopChrome: true, titleOffsetY: RootFloatingFeedTitleLayout.inlineTitleOffsetY,
                extraTopSafeAreaPadding: RootFloatingFeedTitleLayout.inlineTopSafeAreaPadding)
        }
        return placement
    }
    private nonisolated struct FloatingTitleGeometryInput: Equatable, Sendable {
        let geometry: AdaptiveGeometryInput
        let usesDuoVerticalBar: Bool
        let hasAttachedTopSearchBar: Bool
    }
    func body(content: Content) -> some View {
        let activePlacement = effectivePlacement
        let activeVerticalBar = usesDuoVerticalBar
        let attachedTopSearchBar = hasAttachedTopSearchBar
        let activeSwitcher = isEnabled ? rootHiddenPageSwitcher : nil
        let usesLeadingToolbarSwitcher = activeSwitcher != nil && !activePlacement.usesInlineTopChrome
        let usesInlineSwitcher = activeSwitcher != nil && activePlacement.usesInlineTopChrome
        let usesSystemGlassCompactPill = compactPillState.isActive
        content.safeAreaPadding(.top, isEnabled ? activePlacement.extraTopSafeAreaPadding : 0).onGeometryChange(
            for: FloatingTitleGeometryInput.self
        ) { proxy in
            FloatingTitleGeometryInput(
                geometry: AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets),
                usesDuoVerticalBar: activeVerticalBar, hasAttachedTopSearchBar: attachedTopSearchBar)
        } action: { input in
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let windowInsets = window.map {
                let i = $0.safeAreaInsets
                return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            }
            let next = RootFloatingFeedTitleLayout.resolve(
                containerSize: input.geometry.size, safeAreaInsets: input.geometry.safeAreaInsets,
                windowBoundsSize: window?.bounds.size, windowSafeAreaInsets: windowInsets,
                usesDuoVerticalBar: input.usesDuoVerticalBar,
                hasAttachedTopSearchBar: input.hasAttachedTopSearchBar)
            if next != placement {
                placement = next
                state.resetBaseline()
            }
        }.onChange(of: disablesDuoVerticalBar) { _, _ in
            state.resetBaseline()
        }.onChange(of: usesDuoVerticalBar) { _, _ in
            state.resetBaseline()
        }.toolbar {
            if usesLeadingToolbarSwitcher, let switcher = activeSwitcher {
                ToolbarItem(placement: .topBarLeading) {
                    RootHiddenPageTitleSwitcherMenu(
                        title: title, state: state, switcher: switcher,
                        usesToolbarOpticalLeadingInset: !usesSystemGlassCompactPill,
                        usesSystemGlassCompactPill: usesSystemGlassCompactPill)
                }
                .sharedBackgroundVisibility(usesSystemGlassCompactPill ? .automatic : .hidden)
            }
        }.overlay(alignment: .topLeading) {
            if usesInlineSwitcher, let switcher = activeSwitcher {
                RootHiddenPageTitleSwitcherMenu(title: title, state: state, switcher: switcher)
                    .padding(.leading, 20)
                    .offset(y: activePlacement.titleOffsetY)
            } else if isEnabled && !usesLeadingToolbarSwitcher {
                FeedScrolledToolbarTitle(title: title, accessibilityID: accessibilityID, state: state).padding(
                    .leading, 20
                ).offset(y: activePlacement.titleOffsetY)
            }
        }
    }
}

extension View {
    @ViewBuilder func rootFloatingFeedTitle(
        _ title: String, state: FeedChromeTitleState, accessibilityID: String, isEnabled: Bool = true,
        hasAttachedTopSearchBar: Bool = false
    ) -> some View {
        modifier(
            RootFloatingFeedTitleModifier(
                title: title, state: state, accessibilityID: accessibilityID, isEnabled: isEnabled,
                hasAttachedTopSearchBar: hasAttachedTopSearchBar))
    }
}

struct HomeTopBarProfileButtonWithUnread: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    var usesVerticalBar = false
    var isDarkOverlaySurface = false
    let action: () -> Void
    let onOpenMessages: () -> Void
    var body: some View {
        HomeTopBarProfileButtonContent(
            unreadBadgeText: viewModel.hasUnreadMessages ? (viewModel.totalUnreadBadgeText ?? "1") : nil,
            usesVerticalBar: usesVerticalBar, isDarkOverlaySurface: isDarkOverlaySurface, action: action,
            onOpenMessages: onOpenMessages)
    }
}

struct HomeTopBarProfileButtonContent: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var sessionStore: SessionStore
    let unreadBadgeText: String?
    var usesVerticalBar = false
    var isDarkOverlaySurface = false
    let action: () -> Void
    let onOpenMessages: () -> Void
    var body: some View {
        let activeBadgeText = HomeTopBarAvatarLayoutPolicy.normalizedUnreadBadgeText(
            unreadBadgeText, isLoggedIn: sessionStore.isLoggedIn)
        let increasedContrast = colorSchemeContrast == .increased
        let avatarSide = HomeTopBarAvatarLayoutPolicy.avatarDiameter
        let borderColor: Color = isDarkOverlaySurface ? .white : .primary
        let fallbackForeground: Color = isDarkOverlaySurface ? Color.white.opacity(0.78) : Color(.secondaryLabel)
        let buttonTint: Color = isDarkOverlaySurface ? .white : .primary
        Button {
            Haptics.light()
            onOpenMessages()
        } label: {
            AvatarRemoteImage(
                urlString: sessionStore.isLoggedIn ? sessionStore.user?.face : nil,
                pixelSize: HomeTopBarAvatarLayoutPolicy.avatarPixelSize
            ) {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(fallbackForeground)
            }
            .frame(width: avatarSide, height: avatarSide)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(
                    borderColor.opacity(
                        HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: increasedContrast)),
                    lineWidth: HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: increasedContrast)
                )
            }
            .contentShape(Circle())
            .accessibilityHidden(true)
        }
        .tint(buttonTint)
        .badge(activeBadgeText.map(Text.init))
        .accessibilityLabel("消息")
        .accessibilityValue(
            HomeTopBarUnreadPolicy.avatarAccessibilityValue(
                isLoggedIn: sessionStore.isLoggedIn, unreadBadgeText: activeBadgeText)
        )
        .accessibilityIdentifier("home.account.avatar")
    }
}
