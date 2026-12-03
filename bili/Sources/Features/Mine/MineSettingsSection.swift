import SwiftUI

struct MineSettingsSection: View {
    @Environment(\.restrictsHomeFeedLayoutToAdaptiveGrid) private var restrictsHomeFeedLayoutToAdaptiveGrid
    @ObservedObject var libraryStore: LibraryStore
    let onOpenRoute: (MineOverlayRoute) -> Void

    @ViewBuilder
    var body: some View {
        groupedSettings
    }

    @ViewBuilder
    private var groupedSettings: some View {
        Section("体验与浏览") {
            interfaceSettingsLink
            homeAndSearchSettingsLink
            detailAndCommentSettingsLink
            playbackSettingsLink
        }

        Section("内容与隐私") {
            contentFilterSettingsLink
            privacySettingsLink
        }

        Section("存储与高级") {
            cacheSettingsLink
            settingsBackupLink
            developerDiagnosticsLink
        }
    }

    private var interfaceSettingsLink: some View {
        settingsLink(
            route: .interfaceSettings,
            title: "外观与显示",
            subtitle: interfaceSettingsSummary,
            systemImage: "paintpalette.fill",
            iconBackgroundColor: .blue
        )
        .accessibilityIdentifier("mine.settings.interface")
    }

    private var homeAndSearchSettingsLink: some View {
        settingsLink(
            route: .homeAndSearchSettings,
            title: "首页、动态与搜索",
            subtitle: homeAndSearchSummary,
            systemImage: "newspaper.fill",
            iconBackgroundColor: .pink
        )
        .accessibilityIdentifier("mine.settings.homeAndSearch")
    }

    private var detailAndCommentSettingsLink: some View {
        settingsLink(
            route: .detailAndCommentSettings,
            title: "详情与评论",
            subtitle: detailAndCommentSummary,
            systemImage: "bubble.left.and.bubble.right.fill",
            iconBackgroundColor: .purple
        )
        .accessibilityIdentifier("mine.settings.detailAndComment")
    }

    private var playbackSettingsLink: some View {
        settingsLink(
            route: .playbackSettings,
            title: "播放设置",
            subtitle: playbackSettingsSummary,
            systemImage: "play.rectangle.fill",
            iconBackgroundColor: .green
        )
    }

    private var cacheSettingsLink: some View {
        settingsLink(
            route: .cacheSettings,
            title: "缓存空间与清理",
            subtitle: "查看占用并清理可重新获取的内容",
            systemImage: "internaldrive.fill",
            iconBackgroundColor: .secondary
        )
    }

    private var settingsBackupLink: some View {
        settingsLink(
            route: .settingsBackup,
            title: "设置备份与恢复",
            subtitle: "导出或导入不含登录凭证的本地偏好配置",
            systemImage: "arrow.up.arrow.down.circle.fill",
            iconBackgroundColor: .teal
        )
        .accessibilityIdentifier("mine.settings.backup")
    }

    private var developerDiagnosticsLink: some View {
        settingsLink(
            route: .developerDiagnostics,
            title: "开发者与诊断",
            subtitle: "诊断、实验和高级播放工具",
            systemImage: "wrench.and.screwdriver.fill",
            iconBackgroundColor: .secondary
        )
    }

    private var contentFilterSettingsLink: some View {
        settingsLink(
            route: .contentFilterSettings,
            title: "内容过滤",
            subtitle: contentFilterSummary,
            systemImage: "line.3.horizontal.decrease.circle.fill",
            iconBackgroundColor: .orange
        )
    }

    private var privacySettingsLink: some View {
        settingsLink(
            route: .privacySettings,
            title: "隐私",
            subtitle: privacySummary,
            systemImage: "hand.raised.fill",
            iconBackgroundColor: .blue
        )
    }

    private func settingsLink(
        route: MineOverlayRoute,
        title: String,
        subtitle: String,
        systemImage: String,
        iconBackgroundColor: Color
    ) -> some View {
        MineOverlayNavigationButton {
            onOpenRoute(route)
        } label: {
            SettingsNavigationRow(
                title: title,
                subtitle: subtitle,
                systemImage: systemImage,
                iconBackgroundColor: iconBackgroundColor
            )
        }
    }

    private var interfaceSettingsSummary: String {
        let fontText = libraryStore.followsSystemFontSize
            ? "系统字号"
            : "字号 \(libraryStore.manualFontSize.title)"
        var parts = [libraryStore.appearanceMode.title, fontText]
        if libraryStore.force120HzScrollingEnabled {
            parts.append("120Hz")
        }
        return parts.joined(separator: " · ")
    }

    private var homeAndSearchSummary: String {
        let hotSearch = libraryStore.showsHotSearches ? "热搜开启" : "热搜关闭"
        let effectiveLayout = AdaptiveLayoutPolicy.effectiveHomeFeedLayout(
            libraryStore.homeFeedLayout,
            restrictsToAdaptiveGrid: restrictsHomeFeedLayoutToAdaptiveGrid
        )
        return "\(effectiveLayout.title) · 动态 \(libraryStore.dynamicFeedDefaultLayoutMode.title) · \(hotSearch)"
    }

    private var detailAndCommentSummary: String {
        "\(libraryStore.defaultCommentReplySheetViewMode.title) · \(libraryStore.defaultCommentSort.title)"
    }

    private var privacySummary: String {
        var enabled = [String]()
        if libraryStore.incognitoModeEnabled {
            enabled.append("无痕")
        }
        if libraryStore.guestModeEnabled {
            enabled.append("游客")
        }
        return enabled.isEmpty ? "默认" : enabled.joined(separator: "、")
    }

    private var contentFilterSummary: String {
        var parts = ["动态 \(libraryStore.blockedDynamicKeywords.count) 个关键词"]
        if libraryStore.blocksChargingVideos {
            parts.append("屏蔽充电视频")
        }
        if libraryStore.videoRecommendationFilterConfiguration.isRecommendRuleActive {
            parts.append("推荐过滤开启")
        }
        return parts.joined(separator: "，")
    }

    private var playbackSettingsSummary: String {
        var parts = [
            libraryStore.videoDetailAutoplayEnabled ? "详情自动播放" : "详情手动播放",
            libraryStore.videoCodecPreference.title
        ]
        if libraryStore.forceHardwareDecodeEnabled {
            parts.append("硬解优先")
        }
        return parts.joined(separator: " · ")
    }
}
