import SwiftUI
import UIKit

struct PortraitFeedLegibilityScrim: View {
    let topSafeInset: CGFloat
    let bottomSafeInset: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.42), location: 0),
                    .init(color: Color.black.opacity(0.14), location: 0.58),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: max(topSafeInset, 0) + 74)
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Color.black.opacity(0.20), location: 0.30),
                    .init(color: Color.black.opacity(0.54), location: 0.64),
                    .init(color: Color.black.opacity(0.76), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: max(bottomSafeInset, 0) + 258)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Observable state bridging portrait player top & bottom `.toolbar` visibility, mode, and actions to SwiftUI.
struct PortraitFeedTopToolbarModifier: ViewModifier {
    @Environment(\.visibleHomePageOptions) private var visibleHomePageOptions
    @Environment(\.defaultHomePageOption) private var defaultHomePageOption
    @Environment(\.visibleRootTabs) private var visibleRootTabs
    @Environment(\.hiddenRootMenuPages) private var hiddenRootMenuPages
    @Environment(\.homeTopBarActions) private var homeTopBarActions
    @Environment(\.portraitFeedHomeSwitcherActions) private var homeSwitcherActions
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @Environment(\.usesDuoVerticalBar) private var envUsesDuoVerticalBar
    @ObservedObject var model: PortraitFeedTopToolbarModel
    @ObservedObject var interactionStore: VideoDetailInteractionRenderStore
    @State private var detectedVerticalRightRail = false
    @State private var detectedTrailingSafeInset: CGFloat = 0
    @State private var toolbarContainerWidth: CGFloat = PortraitFeedTopToolbarModifier.initialContainerWidth()

    private nonisolated struct RailGeometry: Equatable, Sendable {
        let usesVerticalTrailingRail: Bool
        let trailingSafeInset: CGFloat
        let containerWidth: CGFloat
    }

    private static func initialContainerWidth() -> CGFloat {
        if let width = UIApplication.shared.playbackDetailForegroundKeyWindow?.bounds.width,
            width.isFinite, width > 0
        {
            return width.rounded()
        }
        return PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
    }

    func body(content: Content) -> some View {
        let counts = model.interactionCounts
        let usesHomeRootChrome = PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
            showsHomePageSwitcher: model.showsHomePageSwitcher,
            defaultHomePage: defaultHomePageOption,
            visibleHomeOptions: visibleHomePageOptions)
        let showsTopBarHomeSwitcherPill = PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
            isPortraitFeedActive: model.isPortraitFeedActive,
            allowsVerticalPaging: model.showsHomePageSwitcher,
            defaultHomePage: defaultHomePageOption,
            visibleHomeOptions: visibleHomePageOptions)
        let isVerticalRightRail = PortraitFeedChromePolicy.usesVerticalRightRail(
            disablesDuoVerticalBar: disablesDuoVerticalBar,
            envUsesDuoVerticalBar: envUsesDuoVerticalBar,
            detectedVerticalTrailingRail: detectedVerticalRightRail)
        let effectiveVerticalRailTrailingInset = PortraitFeedChromePolicy.swipeFeedTrailingClearance(
            usesVerticalRightRail: isVerticalRightRail,
            detectedTrailingSafeInset: detectedTrailingSafeInset)
        content.onGeometryChange(for: AdaptiveGeometryInput.self) { proxy in
            AdaptiveGeometryInput(size: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
        } action: { input in
            let keyWindow = UIApplication.shared.playbackDetailForegroundKeyWindow
            let usesRail =
                AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                    containerSize: input.size, safeAreaInsets: input.safeAreaInsets)
                || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: keyWindow)
            let trailingInset = max(input.safeAreaInsets.trailing, keyWindow?.safeAreaInsets.right ?? 0)
            let containerWidth: CGFloat = {
                if input.size.width.isFinite, input.size.width > 0 {
                    return input.size.width.rounded()
                }
                if let windowWidth = keyWindow?.bounds.width, windowWidth.isFinite, windowWidth > 0 {
                    return windowWidth.rounded()
                }
                return PortraitFeedSwipeBottomActionPillLayout.referenceScreenWidth
            }()
            let nextValue = RailGeometry(
                usesVerticalTrailingRail: usesRail,
                trailingSafeInset: trailingInset,
                containerWidth: containerWidth)
            if detectedVerticalRightRail != nextValue.usesVerticalTrailingRail {
                detectedVerticalRightRail = nextValue.usesVerticalTrailingRail
            }
            if abs(detectedTrailingSafeInset - nextValue.trailingSafeInset) > 0.5 {
                detectedTrailingSafeInset = nextValue.trailingSafeInset
            }
            if abs(toolbarContainerWidth - nextValue.containerWidth) > 0.5 {
                toolbarContainerWidth = nextValue.containerWidth
            }
        }.onChange(of: envUsesDuoVerticalBar) { _, nextValue in
            detectedVerticalRightRail = nextValue
        }.onChange(of: disablesDuoVerticalBar) { _, isDisabled in
            if isDisabled { detectedVerticalRightRail = false }
        }.onChange(of: effectiveVerticalRailTrailingInset, initial: true) { _, nextInset in
            let targetModel = model
            DispatchQueue.main.async { [weak targetModel] in
                targetModel?.updateVerticalRailTrailingInset(nextInset)
            }
        }.toolbar {
            if model.isVisible {
                if showsTopBarHomeSwitcherPill {
                    ToolbarItem(placement: .topBarLeading) {
                        PortraitFeedHomeSwitcherMenu(
                            visibleOptions: visibleHomePageOptions,
                            hiddenTabs: hiddenRootMenuPages ?? AppTab.hiddenDefaultRootPages(visibleTabs: visibleRootTabs),
                            onSelectHomePage: { selection in
                                homeSwitcherActions.onSelectHomePage(selection)
                                model.onBack?()
                            },
                            onOpenRootPage: { tab in
                                model.onPrepareExitToRootPage?()
                                homeSwitcherActions.onOpenRootPage(tab)
                            }
                        )
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed, placement: .topBarLeading)
                }
                ToolbarItem(placement: .topBarLeading) {
                    PortraitFeedClearGlassCircleButton(
                        systemName: PortraitFeedChromePolicy.collapseToDetailSymbolName,
                        accessibilityLabel: "进入视频详情页",
                        accessibilityIdentifier: "ui.player.portraitFeed.collapse"
                    ) {
                        if model.showsHomePageSwitcher, let (video, resumeTime) = model.onPrepareOpenDetailRoute?() {
                            homeSwitcherActions.onOpenVideoDetail(video, resumeTime)
                        } else {
                            model.onCollapse?()
                        }
                    }
                    .environment(\.colorScheme, .dark)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if usesHomeRootChrome {
                        let openMessages: () -> Void = {
                            model.onPreparePushOverlayRoute?()
                            homeTopBarActions.onOpenMessages()
                        }
                        let openProfile: () -> Void = {
                            model.onPreparePushOverlayRoute?()
                            homeTopBarActions.onOpenProfile()
                        }
                        Group {
                            if let vm = homeTopBarActions.accountMessageViewModel {
                                HomeTopBarProfileButtonWithUnread(
                                    viewModel: vm, isDarkOverlaySurface: true, action: openProfile,
                                    onOpenMessages: openMessages)
                            } else {
                                HomeTopBarProfileButtonContent(
                                    unreadBadgeText: nil, isDarkOverlaySurface: true, action: openProfile,
                                    onOpenMessages: openMessages)
                            }
                        }
                        .frame(
                            width: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter,
                            height: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter
                        )
                        .biliPlayerClearGlass(interactive: true, in: Circle())
                        .environment(\.colorScheme, .dark)
                    } else if model.isSwipeFeedMode {
                        PortraitFeedClearGlassCircleButton(
                            systemName: "gear",
                            accessibilityLabel: "更多播放设置",
                            accessibilityIdentifier: "ui.player.more"
                        ) {
                            model.onShowMoreControls?()
                        }
                        .environment(\.colorScheme, .dark)
                    } else {
                        PortraitFeedClearGlassCircleButton(
                            systemName: "tv.badge.wifi",
                            accessibilityLabel: "投屏",
                            accessibilityIdentifier: "ui.player.portraitFeed.cast"
                        ) {
                            model.onCast?()
                        }
                        .environment(\.colorScheme, .dark)
                    }
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if model.isBottomBarVisible {
                if isVerticalRightRail {
                    // iPhone Duo right vertical rail keeps native shared background so consecutive items
                    // natively merge into one vertical Liquid Glass capsule without demoting to horizontal.
                    ToolbarItem(placement: .bottomBar) {
                        if usesHomeRootChrome {
                            Button {
                                Haptics.light()
                                model.onShowMoreControls?()
                            } label: {
                                Image(systemName: "gear")
                            }
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                            .accessibilityLabel("更多播放设置")
                            .accessibilityIdentifier("ui.player.more")
                        } else {
                            Button {
                                Haptics.light()
                                model.onBack?()
                            } label: {
                                Image(systemName: "chevron.backward")
                            }
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                            .accessibilityLabel("返回")
                            .accessibilityIdentifier("ui.player.portraitFeed.back")
                        }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .like, interactionStore: interactionStore, counts: counts,
                            action: { model.onLike?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .comment, interactionStore: interactionStore, counts: counts,
                            action: { model.onComment?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .coin, interactionStore: interactionStore, counts: counts,
                            action: { model.onCoin?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedVerticalRailActionButton(
                            kind: .favorite, interactionStore: interactionStore, counts: counts,
                            action: { model.onFavorite?() })
                            .environment(\.colorScheme, .dark)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            Haptics.light()
                            model.onOpenDanmakuComposer?()
                        } label: {
                            Image("DanmakuCompose")
                        }
                        .foregroundStyle(.white)
                        .environment(\.colorScheme, .dark)
                        .accessibilityLabel("发弹幕")
                        .accessibilityIdentifier("ui.player.danmaku.send")
                    }
                } else {
                    // Horizontal bottom bar uses pure `.clear` Liquid Glass (`UIGlassEffectStyleClear`) via
                    // `.sharedBackgroundVisibility(.hidden)` so buttons stay uniformly translucent over media
                    // without `.regular` frosted light/dark switching or Light Mode push white flashes.
                    ToolbarItem(placement: .bottomBar) {
                        if usesHomeRootChrome {
                            PortraitFeedClearGlassCircleButton(
                                systemName: "gear",
                                accessibilityLabel: "更多播放设置",
                                accessibilityIdentifier: "ui.player.more"
                            ) {
                                model.onShowMoreControls?()
                            }
                            .environment(\.colorScheme, .dark)
                        } else {
                            PortraitFeedClearGlassCircleButton(
                                systemName: "chevron.backward",
                                accessibilityLabel: "返回",
                                accessibilityIdentifier: "ui.player.portraitFeed.back"
                            ) {
                                model.onBack?()
                            }
                            .environment(\.colorScheme, .dark)
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedSwipeBottomActionPill(
                            interactionStore: interactionStore,
                            counts: counts,
                            screenWidth: toolbarContainerWidth,
                            onLike: { model.onLike?() },
                            onComment: { model.onComment?() },
                            onCoin: { model.onCoin?() },
                            onFavorite: { model.onFavorite?() }
                        )
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        PortraitFeedClearGlassCircleButton(
                            assetName: "DanmakuCompose",
                            accessibilityLabel: "发弹幕",
                            accessibilityIdentifier: "ui.player.danmaku.send"
                        ) {
                            model.onOpenDanmakuComposer?()
                        }
                        .environment(\.colorScheme, .dark)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        }
    }
}

/// Pure clear Liquid Glass circular button (`44 × 44 pt`) hosted in portrait-feed native toolbars with
/// `.sharedBackgroundVisibility(.hidden)` so it stays uniformly translucent without light/dark `.regular` frost.
private struct PortraitFeedClearGlassCircleButton: View {
    private enum IconSource {
        case system(String)
        case asset(String)
    }

    private let iconSource: IconSource
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    init(
        systemName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.iconSource = .system(systemName)
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    init(
        assetName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.iconSource = .asset(assetName)
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        let diameter = PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter
        Button {
            Haptics.light()
            action()
        } label: {
            Group {
                switch iconSource {
                case .system(let name):
                    Image(systemName: name)
                case .asset(let name):
                    Image(name)
                }
            }
            .font(.system(size: PortraitFeedSwipeBottomActionPillLayout.iconOnlySize, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .biliPlayerClearGlass(interactive: true, in: Circle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Top-leading compact Liquid Glass page switcher shown in 「刷视频」, matching the scrolled Home switcher pill
/// (`RootTitleSwitcherLabel` compact pill typography and chevron proportions) on top of the dark video bar.
struct PortraitFeedHomeSwitcherMenu: View {
    let visibleOptions: [HomePageOption]
    let hiddenTabs: [AppTab]
    let onSelectHomePage: (HomePageSelection) -> Void
    let onOpenRootPage: (AppTab) -> Void

    var body: some View {
        let menuOptions = PortraitFeedChromePolicy.homeSwitcherMenuOptions(for: visibleOptions)
        let selectionBinding = Binding<HomePageOption>(
            get: { .portraitStream },
            set: { option in
                guard option != .portraitStream, let selection = option.asPageSelection else { return }
                Haptics.light()
                onSelectHomePage(selection)
            })
        Menu {
            Picker("切换首页页面", selection: selectionBinding) {
                ForEach(menuOptions) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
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
            HStack(spacing: 4) {
                Text(HomePageOption.portraitStream.title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: RootTitleSwitcherPolicy.compactChevronPointSize, weight: .bold))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .padding(.horizontal, max(RootTitleSwitcherPolicy.compactPillHorizontalPadding, 14))
            .frame(height: PortraitFeedSwipeBottomActionPillLayout.clearGlassButtonDiameter)
            .contentShape(Capsule())
            .biliPlayerClearGlass(interactive: true, in: Capsule())
        }
        .menuIndicator(.hidden)
        .tint(.primary)
        .accessibilityLabel("切换首页页面")
        .accessibilityValue(HomePageOption.portraitStream.title)
        .accessibilityIdentifier("ui.player.portraitFeed.homeSwitcher")
    }
}

/// Centered 4-action Liquid Glass capsule hosted in the swipe-feed native `.bottomBar`.
/// When interaction counts are enabled, each slot stacks a crisp symbol above an 11 pt monospaced rounded count
/// inside the 44 pt capsule — zero floating overhang, clear icon ownership, and immediate per-slot press feedback.
