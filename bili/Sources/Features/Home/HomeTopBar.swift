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

enum DuoVerticalFloatingRailMetrics {
    static let capsuleWidth: CGFloat = 48
    static let buttonHeight: CGFloat = 46
    static let capsuleVerticalPadding: CGFloat = 4
    static let capsuleSpacing: CGFloat = 12
    static let trailingInset: CGFloat = 24
    static let topOffset: CGFloat = 104
}

struct DuoVerticalActionCapsule<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }.padding(.vertical, DuoVerticalFloatingRailMetrics.capsuleVerticalPadding)
            .frame(width: DuoVerticalFloatingRailMetrics.capsuleWidth).glassEffect(.regular.interactive(), in: Capsule())
    }
}

private struct DuoVerticalFloatingActionRailModifier<Actions: View>: ViewModifier {
    let isEnabled: Bool
    let topOffset: CGFloat
    @ViewBuilder let actions: () -> Actions
    func body(content: Content) -> some View {
        content.overlay {
            if isEnabled {
                ZStack(alignment: .topTrailing) {
                    Color.clear.allowsHitTesting(false)
                    GlassEffectContainer(spacing: DuoVerticalFloatingRailMetrics.capsuleSpacing) {
                        VStack(spacing: DuoVerticalFloatingRailMetrics.capsuleSpacing) { actions() }
                    }.padding(.top, topOffset).padding(.trailing, DuoVerticalFloatingRailMetrics.trailingInset)
                }.ignoresSafeArea(.container, edges: [.top, .trailing])
            }
        }
    }
}

extension View {
    func duoVerticalFloatingActionRail<Actions: View>(
        isEnabled: Bool, topOffset: CGFloat = DuoVerticalFloatingRailMetrics.topOffset,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        modifier(DuoVerticalFloatingActionRailModifier(isEnabled: isEnabled, topOffset: topOffset, actions: actions))
    }
}

struct HomeVerticalFloatingTopBarActions: View {
    let selection: HomePageSelection
    let hiddenTabs: [AppTab]
    let actions: HomeTopBarActions
    let liveViewModel: LiveViewModel?
    let onRefreshLive: () -> Void
    let onSelect: (HomePageSelection) -> Void
    var body: some View {
        if let liveViewModel {
            DuoVerticalActionCapsule { LiveFeedVerticalActionButtons(viewModel: liveViewModel, onRefresh: onRefreshLive) }
        }
        DuoVerticalActionCapsule {
            HomeModeMenuButton(
                selection: selection, hiddenTabs: hiddenTabs, onSelect: onSelect, onOpenRootPage: actions.onOpenRootPage
            ).frame(width: DuoVerticalFloatingRailMetrics.capsuleWidth, height: DuoVerticalFloatingRailMetrics.buttonHeight)
            Group {
                if let vm = actions.accountMessageViewModel {
                    HomeTopBarProfileButtonWithUnread(
                        viewModel: vm, usesVerticalBar: true, action: actions.onOpenProfile,
                        onOpenMessages: actions.onOpenMessages)
                } else {
                    HomeTopBarProfileButtonContent(
                        hasUnread: false, usesVerticalBar: true, action: actions.onOpenProfile,
                        onOpenMessages: actions.onOpenMessages)
                }
            }.frame(width: DuoVerticalFloatingRailMetrics.capsuleWidth, height: DuoVerticalFloatingRailMetrics.buttonHeight)
        }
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
        if !usesDuoVerticalBar {
            if let liveViewModel {
                LiveFeedToolbar(viewModel: liveViewModel, onRefresh: onRefreshLive)
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                HomeModeMenuButton(
                    selection: selection, hiddenTabs: hiddenTabs, onSelect: onSelect,
                    onOpenRootPage: actions.onOpenRootPage)
            }
            ToolbarItem(placement: .topBarTrailing) {
                if let vm = actions.accountMessageViewModel {
                    HomeTopBarProfileButtonWithUnread(
                        viewModel: vm, usesVerticalBar: false, action: actions.onOpenProfile,
                        onOpenMessages: actions.onOpenMessages)
                } else {
                    HomeTopBarProfileButtonContent(
                        hasUnread: false, usesVerticalBar: false, action: actions.onOpenProfile,
                        onOpenMessages: actions.onOpenMessages)
                }
            }
        }
    }
}

struct FeedToolbarTitle: View {
    let title: String
    @ObservedObject var state: FeedChromeTitleState
    let accessibilityID: String
    var body: some View {
        let progress = state.progress
        Text(title).appTypography(.pageTitle, fallback: .largeTitle.bold()).foregroundStyle(.primary).lineLimit(1)
            .minimumScaleFactor(0.75).fixedSize(horizontal: true, vertical: false).offset(
                y: -progress * FeedChromeTitleState.slideDistance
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
    static let inlineTitleOffsetY: CGFloat = 0
    static let inlineTopSafeAreaPadding: CGFloat = 48
    static let minimumNavigationBarTopSafeArea: CGFloat = 54
    static let minimumTopEdgeMargin: CGFloat = 4
    static func resolve(
        containerSize: CGSize, safeAreaInsets: EdgeInsets, windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> RootFloatingFeedTitlePlacement {
        let isVerticalTrailingRail =
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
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
    let title: String
    let state: FeedChromeTitleState
    let accessibilityID: String
    let isEnabled: Bool
    @State private var placement: RootFloatingFeedTitlePlacement
    init(title: String, state: FeedChromeTitleState, accessibilityID: String, isEnabled: Bool) {
        self.title = title
        self.state = state
        self.accessibilityID = accessibilityID
        self.isEnabled = isEnabled
        if let window = UIApplication.shared.playbackDetailForegroundKeyWindow {
            let i = window.safeAreaInsets
            let windowInsets = EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            _placement = State(
                initialValue: RootFloatingFeedTitleLayout.resolve(
                    containerSize: window.bounds.size, safeAreaInsets: windowInsets,
                    windowBoundsSize: window.bounds.size, windowSafeAreaInsets: windowInsets))
        } else {
            _placement = State(
                initialValue: RootFloatingFeedTitlePlacement(
                    usesInlineTopChrome: false, titleOffsetY: RootFloatingFeedTitleLayout.navigationBarTitleOffsetY,
                    extraTopSafeAreaPadding: 0))
        }
    }
    func body(content: Content) -> some View {
        content.safeAreaPadding(.top, isEnabled ? placement.extraTopSafeAreaPadding : 0).onGeometryChange(
            for: RootFloatingFeedTitlePlacement.self
        ) { proxy in
            let window = UIApplication.shared.playbackDetailForegroundKeyWindow
            let windowInsets = window.map {
                let i = $0.safeAreaInsets
                return EdgeInsets(top: i.top, leading: i.left, bottom: i.bottom, trailing: i.right)
            }
            return RootFloatingFeedTitleLayout.resolve(
                containerSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets, windowBoundsSize: window?.bounds.size,
                windowSafeAreaInsets: windowInsets)
        } action: { next in
            if next != placement {
                placement = next
                state.resetBaseline()
            }
        }.onChange(of: disablesDuoVerticalBar) { _, _ in
            state.resetBaseline()
        }.overlay(alignment: .topLeading) {
            if isEnabled {
                FeedScrolledToolbarTitle(title: title, accessibilityID: accessibilityID, state: state).padding(
                    .leading, 20
                ).offset(y: placement.titleOffsetY)
            }
        }
    }
}

extension View {
    @ViewBuilder func rootFloatingFeedTitle(
        _ title: String, state: FeedChromeTitleState, accessibilityID: String, isEnabled: Bool = true
    ) -> some View {
        modifier(
            RootFloatingFeedTitleModifier(
                title: title, state: state, accessibilityID: accessibilityID, isEnabled: isEnabled))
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
                    onSelect(item)
                }
            })
        Menu {
            Picker("切换首页页面", selection: binding) {
                ForEach(HomePageSelection.menuOrder, id: \.title) { item in Text(item.title).tag(item.title) }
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
            Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .semibold)).foregroundStyle(.primary)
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
            hasUnread: viewModel.hasUnreadMessages, usesVerticalBar: usesVerticalBar, action: action,
            onOpenMessages: onOpenMessages)
    }
}

private struct HomeTopBarProfileButtonContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.usesDuoVerticalBar) private var envUsesDuoVerticalBar
    @EnvironmentObject private var sessionStore: SessionStore
    let hasUnread: Bool
    var usesVerticalBar = false
    let action: () -> Void
    let onOpenMessages: () -> Void
    var body: some View {
        let isVerticalBar = usesVerticalBar || envUsesDuoVerticalBar
        let showsUnread = sessionStore.isLoggedIn && hasUnread
        Menu {
            Button("个人空间", systemImage: "person.crop.circle", action: action)
            Button("消息", systemImage: "bubble.left.and.bubble.right", action: onOpenMessages)
        } label: {
            AvatarRemoteImage(urlString: sessionStore.isLoggedIn ? sessionStore.user?.face : nil, pixelSize: 96) {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }.frame(width: 32, height: 32).clipShape(Circle()).accessibilityHidden(true).overlay(alignment: .topLeading)
            {
                Circle().fill(appTintColor).frame(width: 8, height: 8).offset(x: 1, y: 1).opacity(showsUnread ? 1 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true).transaction {
                        $0.animation = nil
                        $0.disablesAnimations = true
                    }
            }.offset(x: isVerticalBar ? 0 : 5)
        }.buttonStyle(.plain).accessibilityLabel("个人空间与消息").accessibilityValue(
            sessionStore.isLoggedIn ? (hasUnread ? "有未读消息" : "全部已读") : "未登录"
        ).accessibilityIdentifier("home.account.avatar")
    }
}
