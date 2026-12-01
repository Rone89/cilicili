import SwiftUI

struct MineHomeSettingsSection: View {
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @EnvironmentObject private var homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject var libraryStore: LibraryStore

    private var availableHomeFeedLayouts: [HomeFeedLayout] {
        AdaptiveLayoutPolicy.availableHomeFeedLayouts(
            restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid
        )
    }

    private var displayedHomeFeedLayout: HomeFeedLayout {
        AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            libraryStore.homeFeedLayout,
            restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid
        )
    }

    var body: some View {
        Section("首页") {
            Picker(selection: Binding(
                get: { displayedHomeFeedLayout },
                set: { libraryStore.setHomeFeedLayout($0) }
            )) {
                ForEach(availableHomeFeedLayouts) { layout in
                    Text(layout.title).tag(layout)
                }
            } label: {
                MineSettingsLabel("首页布局", systemImage: "rectangle.grid.1x2")
            }
            .pickerStyle(.menu)

            Picker(selection: Binding(
                get: { libraryStore.homeRecommendFeedSourcePreference },
                set: { libraryStore.setHomeRecommendFeedSourcePreference($0) }
            )) {
                ForEach(HomeRecommendFeedSourcePreference.allCases) { source in
                    Text(source.title).tag(source)
                }
            } label: {
                MineSettingsLabel(
                    "首页推荐内容来源",
                    systemImage: "sparkles.tv",
                    info: recommendSourceHint
                )
            }
            .pickerStyle(.menu)

            Toggle(
                isOn: Binding(
                    get: { libraryStore.showsVideoCoverDurationBadges },
                    set: { libraryStore.setShowsVideoCoverDurationBadges($0) }
                )
            ) {
                MineSettingsLabel("显示视频封面时长", systemImage: "timer")
            }

            Toggle(
                isOn: Binding(
                    get: { libraryStore.showsVideoCoverStats },
                    set: { libraryStore.setShowsVideoCoverStats($0) }
                )
            ) {
                MineSettingsLabel("封面显示播放量", systemImage: "play.rectangle")
            }
            .accessibilityIdentifier("settings.display.videoCoverStats")
        }

        Section("动态") {
            DynamicFeedDefaultLayoutPicker(libraryStore: libraryStore) {
                MineSettingsLabel(
                    "动态页默认样式",
                    systemImage: "square.grid.2x2",
                    info: "每次打开或切回动态页时默认使用的布局（经典列表、瀑布流、等高网格）；页内右上角仍可临时切换。"
                )
            }
            .accessibilityIdentifier("settings.display.dynamicDefaultLayoutMode")

            NavigationLink {
                DynamicFeedTabSettingsView(libraryStore: libraryStore)
            } label: {
                PlainSettingsNavigationRow(
                    title: "动态页顶部选项",
                    subtitle: dynamicFeedTabsSummary
                )
            }
            .accessibilityIdentifier("settings.dynamicFeedTabs.entry")
        }
    }

    private var dynamicFeedTabsSummary: String {
        let kinds = libraryStore.visibleDynamicFeedKinds
        if kinds.count == 1, let only = kinds.first {
            return "仅显示\(only.title)"
        }
        return kinds.map(\.title).joined(separator: "、")
    }

    private var recommendSourceHint: String {
        switch libraryStore.homeRecommendFeedSourcePreference {
        case .web:
            switch sessionStore.loginCredentialKind {
            case .appQRCodeTV:
                return "当前是扫码登录：按实测，网页端推荐会比 App 端更接近官方。"
            case .appSMS:
                return "当前是短信登录：如果想更像官方 App，可尝试切到 App 端推荐。"
            case .web:
                return "当前是网页登录：网页端推荐更稳定，App 端个性化会较弱。"
            case .unknown:
                return "网页端更稳定；如果 App 端推荐不准，优先保留网页端。"
            }
        case .app:
            if libraryStore.guestModeEnabled {
                return "当前是 App 端游客推荐：隐私里的游客推荐模式已开启，不会使用你的账号画像。"
            }
            if sessionStore.appAccessKey() != nil {
                switch sessionStore.loginCredentialKind {
                case .appSMS:
                    return "当前是 App 端账号推荐 + 短信登录：已带移动端凭证，这是目前最接近官方 App 推荐的组合。"
                case .appQRCodeTV:
                    return "当前是 App 端账号推荐 + 扫码登录：已带移动端凭证；如推荐不准，可改用短信登录或切网页端。"
                case .web, .unknown:
                    return "当前是 App 端账号推荐：已带移动端凭证，更接近官方客户端推荐。"
                }
            }
            let snapshot = homeRecommendDiagnosticsStore.snapshot
            if snapshot.source == .app,
               snapshot.status != .idle,
               snapshot.isLoggedIn,
               !snapshot.hasAccessKey {
                return "当前是 App 端账号推荐，但缺少移动端 access_key；请在“我的”里用 App 短信验证码登录。"
            }
            switch sessionStore.loginCredentialKind {
            case .appSMS:
                return "当前是 App 端账号推荐 + 短信登录：这是目前最接近官方 App 推荐的组合。"
            case .appQRCodeTV:
                return "当前是 App 端账号推荐 + 扫码登录：扫码凭证偏 TV 端，如推荐不准请改用短信登录或切网页端。"
            case .web:
                return "当前是 App 端账号推荐，但你是网页登录；如推荐偏泛，请改用短信验证码登录。"
            case .unknown:
                return "当前是 App 端账号推荐；如推荐不像官方，建议用 App 短信验证码重新登录。"
            }
        }
    }
}
