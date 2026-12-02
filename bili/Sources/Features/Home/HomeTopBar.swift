import SwiftUI
import UIKit

/// Actions wired by the root tab shell for the home top bar.
struct HomeTopBarActions {
    let accountMessageViewModel: AccountMessageCenterViewModel?
    let onOpenProfile: () -> Void
    let onOpenMessages: () -> Void
    let onOpenRootPage: (AppTab) -> Void

    static let none = HomeTopBarActions(
        accountMessageViewModel: nil,
        onOpenProfile: {},
        onOpenMessages: {},
        onOpenRootPage: { _ in }
    )
}

private struct HomeTopBarActionsKey: EnvironmentKey {
    static let defaultValue = HomeTopBarActions.none
}

extension EnvironmentValues {
    var homeTopBarActions: HomeTopBarActions {
        get { self[HomeTopBarActionsKey.self] }
        set { self[HomeTopBarActionsKey.self] = newValue }
    }
}

struct HomeTopBar: ToolbarContent {
    let selection: HomePageSelection
    let titleState: FeedChromeTitleState
    let hiddenTabs: [AppTab]
    let actions: HomeTopBarActions
    let liveViewModel: LiveViewModel?
    let onSelect: (HomePageSelection) -> Void

    var body: some ToolbarContent {
        if let liveViewModel {
            ToolbarItem(placement: .topBarTrailing) {
                LiveRefreshToolbarButton(
                    isLoading: liveViewModel.isRefreshing || (liveViewModel.rooms.isEmpty && liveViewModel.state.isLoading),
                    source: liveViewModel.source,
                    requiresLogin: liveViewModel.requiresLogin
                ) {
                    Task { await liveViewModel.refresh() }
                }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }

        ToolbarItem(placement: .topBarTrailing) {
            HomeModeMenuButton(
                selection: selection,
                hiddenTabs: hiddenTabs,
                onSelect: onSelect,
                onOpenRootPage: actions.onOpenRootPage
            )
        }

        ToolbarItem(placement: .topBarTrailing) {
            HomeTopBarProfileButton(actions: actions)
        }
    }
}

struct FeedToolbarTitle: View {
    let title: String
    @ObservedObject var state: FeedChromeTitleState
    let accessibilityID: String

    var body: some View {
        let progress = state.progress
        Text(title)
            .appTypography(.pageTitle, fallback: .largeTitle.bold())
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: true, vertical: false)
            .offset(y: -progress * FeedChromeTitleState.slideDistance)
            .opacity(progress <= 0.9 ? 1 - progress : 0)
            .accessibilityHidden(progress > 0.9)
            .accessibilityIdentifier(accessibilityID)
            .accessibilityAddTraits(.isHeader)
            .allowsHitTesting(false)
    }
}

/// Toolbar-safe variant of `FeedToolbarTitle`: removes the text node from the
/// hosting view once scrolled past `0.9` so UIKit `UIBarButtonItem` does not
/// keep an invisible static text in the accessibility hierarchy.
struct FeedScrolledToolbarTitle: View {
    let title: String
    let accessibilityID: String
    @ObservedObject var state: FeedChromeTitleState

    var body: some View {
        if state.progress <= 0.9 {
            FeedToolbarTitle(title: title, state: state, accessibilityID: accessibilityID)
        } else {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        }
    }
}

nonisolated struct RootFloatingFeedTitlePlacement: Equatable, Sendable {
    let usesInlineTopChrome: Bool
    let titleOffsetY: CGFloat
    let extraTopSafeAreaPadding: CGFloat
}

nonisolated enum RootFloatingFeedTitleLayout {
    static let navigationBarTitleOffsetY: CGFloat = -50
    static let inlineTitleOffsetY: CGFloat = 0
    static let inlineTopSafeAreaPadding: CGFloat = 48
    static let minimumNavigationBarTopSafeArea: CGFloat = 54
    static let minimumTopEdgeMargin: CGFloat = 4

    static func resolve(
        containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        windowBoundsSize: CGSize? = nil,
        windowSafeAreaInsets: EdgeInsets? = nil
    ) -> RootFloatingFeedTitlePlacement {
        let isVerticalTrailingRail = AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
            containerSize: containerSize,
            safeAreaInsets: safeAreaInsets
        ) || (
            windowBoundsSize.flatMap { windowSize in
                windowSafeAreaInsets.map { windowInsets in
                    AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                        containerSize: windowSize,
                        safeAreaInsets: windowInsets
                    )
                }
            } ?? false
        )

        if isVerticalTrailingRail {
            return RootFloatingFeedTitlePlacement(
                usesInlineTopChrome: true,
                titleOffsetY: inlineTitleOffsetY,
                extraTopSafeAreaPadding: inlineTopSafeAreaPadding
            )
        }

        let effectiveTopSafeArea = max(safeAreaInsets.top, windowSafeAreaInsets?.top ?? 0)
        let titleOffsetY: CGFloat
        if effectiveTopSafeArea > 0 && effectiveTopSafeArea < minimumNavigationBarTopSafeArea {
            titleOffsetY = -max(effectiveTopSafeArea - minimumTopEdgeMargin, 0)
        } else {
            titleOffsetY = navigationBarTitleOffsetY
        }

        return RootFloatingFeedTitlePlacement(
            usesInlineTopChrome: false,
            titleOffsetY: titleOffsetY,
            extraTopSafeAreaPadding: 0
        )
    }
}

private struct RootFloatingFeedTitleModifier: ViewModifier {
    let title: String
    let state: FeedChromeTitleState
    let accessibilityID: String
    let isEnabled: Bool
    @State private var placement: RootFloatingFeedTitlePlacement

    init(
        title: String,
        state: FeedChromeTitleState,
        accessibilityID: String,
        isEnabled: Bool
    ) {
        self.title = title
        self.state = state
        self.accessibilityID = accessibilityID
        self.isEnabled = isEnabled
        if let window = UIApplication.shared.playbackDetailForegroundKeyWindow {
            let insets = window.safeAreaInsets
            let windowInsets = EdgeInsets(
                top: insets.top,
                leading: insets.left,
                bottom: insets.bottom,
                trailing: insets.right
            )
            _placement = State(
                initialValue: RootFloatingFeedTitleLayout.resolve(
                    containerSize: window.bounds.size,
                    safeAreaInsets: windowInsets,
                    windowBoundsSize: window.bounds.size,
                    windowSafeAreaInsets: windowInsets
                )
            )
        } else {
            _placement = State(
                initialValue: RootFloatingFeedTitlePlacement(
                    usesInlineTopChrome: false,
                    titleOffsetY: RootFloatingFeedTitleLayout.navigationBarTitleOffsetY,
                    extraTopSafeAreaPadding: 0
                )
            )
        }
    }

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.top, isEnabled ? placement.extraTopSafeAreaPadding : 0)
            .onGeometryChange(for: RootFloatingFeedTitlePlacement.self) { proxy in
                let window = UIApplication.shared.playbackDetailForegroundKeyWindow
                let windowInsets = window.map {
                    let insets = $0.safeAreaInsets
                    return EdgeInsets(
                        top: insets.top,
                        leading: insets.left,
                        bottom: insets.bottom,
                        trailing: insets.right
                    )
                }
                return RootFloatingFeedTitleLayout.resolve(
                    containerSize: proxy.size,
                    safeAreaInsets: proxy.safeAreaInsets,
                    windowBoundsSize: window?.bounds.size,
                    windowSafeAreaInsets: windowInsets
                )
            } action: { next in
                if next != placement {
                    placement = next
                }
            }
            .overlay(alignment: .topLeading) {
                if isEnabled {
                    FeedScrolledToolbarTitle(
                        title: title,
                        accessibilityID: accessibilityID,
                        state: state
                    )
                    .padding(.leading, 20)
                    .offset(y: placement.titleOffsetY)
                }
            }
    }
}

extension View {
    /// Floats a root feed large title in the inline navigation-bar leading slot
    /// outside `UINavigationBar` (matching Ibili's `FeedChromeFloatingTitle`), or
    /// falls back to top safe-area inline placement when iPhone Duo's folded cover
    /// display moves system chrome to a vertical trailing rail.
    @ViewBuilder
    func rootFloatingFeedTitle(
        _ title: String,
        state: FeedChromeTitleState,
        accessibilityID: String,
        isEnabled: Bool = true
    ) -> some View {
        modifier(
            RootFloatingFeedTitleModifier(
                title: title,
                state: state,
                accessibilityID: accessibilityID,
                isEnabled: isEnabled
            )
        )
    }
}

/// Native SwiftUI menu button to pick the home feed mode (and hidden root tabs
/// when tabs are collapsed). Staying pure SwiftUI lets iOS 26/27 Liquid Glass
/// group it with the profile button horizontally on regular screens and
/// vertically inside the right rail on iPhone Duo's cover display.
private struct HomeModeMenuButton: View {
    let selection: HomePageSelection
    let hiddenTabs: [AppTab]
    let onSelect: (HomePageSelection) -> Void
    let onOpenRootPage: (AppTab) -> Void

    private var selectionTitleBinding: Binding<String> {
        Binding(
            get: { selection.title },
            set: { title in
                guard let item = HomePageSelection.menuOrder.first(where: { $0.title == title }),
                      item != selection
                else { return }
                onSelect(item)
            }
        )
    }

    var body: some View {
        Menu {
            Picker("切换首页页面", selection: selectionTitleBinding) {
                ForEach(HomePageSelection.menuOrder, id: \.title) { item in
                    Text(item.title).tag(item.title)
                }
            }

            if !hiddenTabs.isEmpty {
                Section {
                    ForEach(hiddenTabs, id: \.self) { tab in
                        Button {
                            onOpenRootPage(tab)
                        } label: {
                            Label(
                                tab.title,
                                systemImage: tab == .mine ? "slider.horizontal.3" : tab.systemImage
                            )
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .tint(.primary)
        .accessibilityLabel("切换首页页面")
        .accessibilityValue(selection.title)
        .accessibilityIdentifier("home.feed.modeMenu")
    }
}

private struct HomeTopBarProfileButton: View {
    let actions: HomeTopBarActions

    var body: some View {
        if let viewModel = actions.accountMessageViewModel {
            HomeTopBarProfileButtonWithUnread(
                viewModel: viewModel,
                action: actions.onOpenProfile,
                onOpenMessages: actions.onOpenMessages
            )
        } else {
            HomeTopBarProfileButtonContent(
                hasUnread: false,
                action: actions.onOpenProfile,
                onOpenMessages: actions.onOpenMessages
            )
        }
    }
}

private struct HomeTopBarProfileButtonWithUnread: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    let action: () -> Void
    let onOpenMessages: () -> Void

    var body: some View {
        HomeTopBarProfileButtonContent(
            hasUnread: viewModel.hasUnreadMessages,
            action: action,
            onOpenMessages: onOpenMessages
        )
    }
}

private struct HomeTopBarProfileButtonContent: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @EnvironmentObject private var sessionStore: SessionStore
    @State private var usesHorizontalBarOpticalOffset = true
    let hasUnread: Bool
    let action: () -> Void
    let onOpenMessages: () -> Void

    private var horizontalOpticalOffset: CGFloat {
        usesHorizontalBarOpticalOffset ? 5 : 0
    }

    var body: some View {
        let showsUnread = sessionStore.isLoggedIn && hasUnread
        Menu {
            Button("个人空间", systemImage: "person.crop.circle", action: action)
            Button("消息", systemImage: "bubble.left.and.bubble.right", action: onOpenMessages)
        } label: {
            avatar
                .overlay(alignment: .topLeading) { unreadDot(showsUnread: showsUnread) }
                .offset(x: horizontalOpticalOffset)
                .onGeometryChange(for: Bool.self) { proxy in
                    // Regular top navigation bars (iPhone, iPad, Duo inner screen)
                    // place toolbar items near the top edge (minY < 130pt), whereas
                    // iPhone Duo's outer cover screen moves them into a vertical
                    // right rail below the top status area (minY > 180pt) where
                    // the circular avatar is already concentric with the end cap.
                    proxy.frame(in: .global).minY < 130
                } action: { isInTopHorizontalBar in
                    usesHorizontalBarOpticalOffset = isInTopHorizontalBar
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("个人空间与消息")
        .accessibilityValue(sessionStore.isLoggedIn ? (hasUnread ? "有未读消息" : "全部已读") : "未登录")
        .accessibilityIdentifier("home.account.avatar")
    }

    /// Unread badge overlaid on the avatar view itself so its position rides
    /// with whatever transform the toolbar/Menu applies to the label content —
    /// as a ZStack sibling it drifted away from the photo on device (193).
    /// The center sits on the photo circle's upper-left edge (45° diagonal).
    private func unreadDot(showsUnread: Bool) -> some View {
        Circle()
            .fill(appTintColor)
            .frame(width: 8, height: 8)
            .offset(x: 1, y: 1)
            .opacity(showsUnread ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transaction {
                $0.animation = nil
                $0.disablesAnimations = true
            }
    }

    private var avatar: some View {
        AvatarRemoteImage(urlString: sessionStore.isLoggedIn ? sessionStore.user?.face : nil, pixelSize: 96) {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
        }
        .frame(width: 32, height: 32)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
