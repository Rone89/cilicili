import Combine
import SwiftUI
import UIKit

final class FeedChromeTitleState: ObservableObject {
    static let fadeDistance: CGFloat = 44
    static let slideDistance: CGFloat = 24
    @Published private(set) var progress: CGFloat = 0
    private var restingInsetsTop: CGFloat = 0
    func update(
        scrollSum: CGFloat, insetsTop: CGFloat, isRefreshing: Bool = false, tracksRefreshInsetInflation: Bool = true
    ) {
        if restingInsetsTop == 0 || scrollSum <= 0.5 || (!isRefreshing && insetsTop < restingInsetsTop - 0.5) {
            restingInsetsTop = insetsTop
        }
        if isRefreshing {
            if progress != 0 { progress = 0 }
            return
        }
        if tracksRefreshInsetInflation {
            let insetDelta = max(0, insetsTop - restingInsetsTop)
            if insetDelta > 1 {
                if scrollSum <= insetDelta + 0.5 {
                    if progress != 0 { progress = 0 }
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
    }
    func reset() { if progress != 0 { progress = 0 } }
    func resetBaseline() {
        restingInsetsTop = 0
        if progress != 0 { progress = 0 }
    }
    static func progress(forContentOffsetY offset: CGFloat) -> CGFloat {
        min(max(offset, 0), fadeDistance) / fadeDistance
    }
}

private struct FeedChromeTitleStateKey: EnvironmentKey { static let defaultValue: FeedChromeTitleState? = nil }
private struct IsRootTabContentKey: EnvironmentKey { static let defaultValue = false }
private struct HomeTopBarActionsKey: EnvironmentKey { static let defaultValue = HomeTopBarActions.none }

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
    static let avatarDiameter: CGFloat = 36
    static let avatarPixelSize: Int = 108
    static let unreadDotDiameter: CGFloat = 9
    static let unreadDotBorderWidth: CGFloat = 1.5
    static let separatesFromModeMenuWithSpacer = true
    static let hidesSharedGlassBackground = true

    static func borderLineWidth(increasedContrast: Bool) -> CGFloat {
        increasedContrast ? 1.0 : 0.5
    }

    static func borderOpacity(increasedContrast: Bool) -> Double {
        increasedContrast ? 0.28 : 0.10
    }
}

struct HomeTopBar: ToolbarContent {
    let selection: HomePageSelection
    let titleState: FeedChromeTitleState
    let hiddenTabs: [AppTab]
    let actions: HomeTopBarActions
    let liveViewModel: LiveViewModel?
    var usesDuoVerticalBar = false
    let onRefreshLive: () -> Void
    let onSelect: (HomePageSelection) -> Void
    var body: some ToolbarContent {
        if let liveViewModel {
            LiveFeedToolbar(viewModel: liveViewModel, onRefresh: onRefreshLive)
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            HomeModeMenuButton(
                selection: selection, hiddenTabs: hiddenTabs, onSelect: onSelect,
                onOpenRootPage: actions.onOpenRootPage)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            if let vm = actions.accountMessageViewModel {
                HomeTopBarProfileButtonWithUnread(
                    viewModel: vm, usesVerticalBar: usesDuoVerticalBar, action: actions.onOpenProfile,
                    onOpenMessages: actions.onOpenMessages)
            } else {
                HomeTopBarProfileButtonContent(
                    unreadBadgeText: nil, usesVerticalBar: usesDuoVerticalBar, action: actions.onOpenProfile,
                    onOpenMessages: actions.onOpenMessages)
            }
        }
        .sharedBackgroundVisibility(.hidden)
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
    let title: String
    let state: FeedChromeTitleState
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
    func body(content: Content) -> some View {
        let activePlacement = effectivePlacement
        let activeVerticalBar = usesDuoVerticalBar
        let attachedTopSearchBar = hasAttachedTopSearchBar
        content.safeAreaPadding(.top, isEnabled ? activePlacement.extraTopSafeAreaPadding : 0).onGeometryChange(
            for: RootFloatingFeedTitlePlacement.self
        ) { proxy in
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let windowInsets = window.map {
                let i = $0.safeAreaInsets
                return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            }
            return RootFloatingFeedTitleLayout.resolve(
                containerSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets, windowBoundsSize: window?.bounds.size,
                windowSafeAreaInsets: windowInsets, usesDuoVerticalBar: activeVerticalBar,
                hasAttachedTopSearchBar: attachedTopSearchBar)
        } action: { next in
            if next != placement {
                placement = next
                state.resetBaseline()
            }
        }.onChange(of: disablesDuoVerticalBar) { _, _ in
            state.resetBaseline()
        }.onChange(of: usesDuoVerticalBar) { _, _ in
            state.resetBaseline()
        }.overlay(alignment: .topLeading) {
            if isEnabled {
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

private struct HomeModeMenuButton: View {
    let selection: HomePageSelection
    let hiddenTabs: [AppTab]
    let onSelect: (HomePageSelection) -> Void
    let onOpenRootPage: (AppTab) -> Void
    var body: some View {
        let binding = Binding(
            get: { selection.title },
            set: { title in
                if let item = HomePageSelection.menuOrder.first(where: { $0.title == title }), item != selection {
                    Haptics.light()
                    onSelect(item)
                }
            })
        Menu {
            Picker("切换首页页面", selection: binding) {
                ForEach(HomePageSelection.menuOrder, id: \.title) { item in
                    Label(item.title, systemImage: item.menuSystemImage).tag(item.title)
                }
            }
            if !hiddenTabs.isEmpty {
                Section {
                    ForEach(hiddenTabs, id: \.self) { tab in
                        Button {
                            onOpenRootPage(tab)
                        } label: {
                            Label(tab.title, systemImage: tab == .mine ? "slider.horizontal.3" : tab.systemImage)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: selection.toolbarSystemImage).font(.system(size: 17, weight: .semibold)).foregroundStyle(
                .primary)
        }.tint(.primary).accessibilityLabel("切换首页页面").accessibilityValue(selection.title).accessibilityIdentifier(
            "home.feed.modeMenu")
    }
}

private struct HomeTopBarProfileButtonWithUnread: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    var usesVerticalBar = false
    let action: () -> Void
    let onOpenMessages: () -> Void
    var body: some View {
        HomeTopBarProfileButtonContent(
            unreadBadgeText: viewModel.hasUnreadMessages ? (viewModel.totalUnreadBadgeText ?? "1") : nil,
            usesVerticalBar: usesVerticalBar, action: action,
            onOpenMessages: onOpenMessages)
    }
}

private struct HomeTopBarProfileButtonContent: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var sessionStore: SessionStore
    let unreadBadgeText: String?
    var usesVerticalBar = false
    let action: () -> Void
    let onOpenMessages: () -> Void
    var body: some View {
        let activeBadgeText = sessionStore.isLoggedIn ? unreadBadgeText : nil
        let showsUnread = activeBadgeText != nil
        let increasedContrast = colorSchemeContrast == .increased
        let avatarSide = HomeTopBarAvatarLayoutPolicy.avatarDiameter
        Menu {
            Button("个人空间", systemImage: "person.crop.circle", action: action)
            Button(
                HomeTopBarUnreadPolicy.messagesMenuTitle(unreadBadgeText: activeBadgeText),
                systemImage: "bubble.left.and.bubble.right", action: onOpenMessages)
        } label: {
            AvatarRemoteImage(
                urlString: sessionStore.isLoggedIn ? sessionStore.user?.face : nil,
                pixelSize: HomeTopBarAvatarLayoutPolicy.avatarPixelSize
            ) {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
            .frame(width: avatarSide, height: avatarSide)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(
                    Color.primary.opacity(
                        HomeTopBarAvatarLayoutPolicy.borderOpacity(increasedContrast: increasedContrast)),
                    lineWidth: HomeTopBarAvatarLayoutPolicy.borderLineWidth(increasedContrast: increasedContrast)
                )
            }
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(Color(uiColor: HomeTopBarUnreadPolicy.unreadDotUIColor()))
                    .frame(
                        width: HomeTopBarAvatarLayoutPolicy.unreadDotDiameter,
                        height: HomeTopBarAvatarLayoutPolicy.unreadDotDiameter
                    )
                    .overlay {
                        Circle().stroke(
                            Color(.systemBackground),
                            lineWidth: HomeTopBarAvatarLayoutPolicy.unreadDotBorderWidth)
                    }
                    .offset(x: 1, y: -1)
                    .opacity(showsUnread ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transaction {
                        $0.animation = nil
                        $0.disablesAnimations = true
                    }
            }
            .contentShape(Circle())
            .accessibilityHidden(true)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("个人空间与消息")
        .accessibilityValue(
            HomeTopBarUnreadPolicy.avatarAccessibilityValue(
                isLoggedIn: sessionStore.isLoggedIn, unreadBadgeText: activeBadgeText)
        )
        .accessibilityIdentifier("home.account.avatar")
    }
}
