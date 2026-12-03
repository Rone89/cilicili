import Foundation

enum MineSearchSection: CaseIterable, Identifiable {
    case account
    case settings
    case diagnostics

    var id: Self { self }

    var title: String {
        switch self {
        case .account:
            return "账号"
        case .settings:
            return "设置"
        case .diagnostics:
            return "诊断与实验"
        }
    }
}

struct MineSearchItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let section: MineSearchSection
    let route: MineOverlayRoute
    let keywords: [String]

    var searchableText: String {
        ([title, subtitle] + keywords).joined(separator: " ")
    }
}

enum MineSearchCatalog {
    static let items: [MineSearchItem] = [
        MineSearchItem(
            id: "account-management",
            title: "账号管理",
            subtitle: "切换账号、添加账号和分配账号用途",
            systemImage: "person.2",
            section: .account,
            route: .accountManagement,
            keywords: ["多账号", "主账号", "切换账号", "添加账号", "账号用途", "视频取流", "动态取流", "互动账号"]
        ),
        MineSearchItem(
            id: "account-messages",
            title: "账号消息",
            subtitle: "查看回复、点赞和系统通知",
            systemImage: "bell.badge",
            section: .account,
            route: .accountMessages,
            keywords: ["通知", "消息", "私信"]
        ),
        MineSearchItem(
            id: "history",
            title: "观看记录",
            subtitle: "查看已观看的视频",
            systemImage: "clock.arrow.circlepath",
            section: .account,
            route: .history,
            keywords: ["历史", "播放记录"]
        ),
        MineSearchItem(
            id: "favorites",
            title: "账号收藏",
            subtitle: "查看收藏夹和已收藏内容",
            systemImage: "star",
            section: .account,
            route: .favorites,
            keywords: ["收藏夹", "收藏"]
        ),
        MineSearchItem(
            id: "watch-later",
            title: "稍后再看",
            subtitle: "查看暂存的视频",
            systemImage: "clock.badge.checkmark",
            section: .account,
            route: .watchLater,
            keywords: ["稍后", "待看"]
        ),
        MineSearchItem(
            id: "interface-settings",
            title: "外观与显示",
            subtitle: "外观、字号、主题色和导航显示",
            systemImage: "paintpalette",
            section: .settings,
            route: .interfaceSettings,
            keywords: [
                "外观", "深色模式", "浅色模式", "应用图标", "主色调", "主题色", "使用系统字号",
                "固定 App 字号", "固定字号", "图片质量", "图片清晰度",
                "滚动时最小化 TabBar", "底部栏 Liquid Glass 材质", "液态玻璃",
                "强制 120Hz 滚动", "高刷新率"
            ]
        ),
        MineSearchItem(
            id: "home-search-settings",
            title: "首页、动态与搜索",
            subtitle: "首页布局、推荐来源、动态样式和搜索选项",
            systemImage: "newspaper",
            section: .settings,
            route: .homeAndSearchSettings,
            keywords: [
                "首页布局", "首页推荐内容来源", "推荐来源", "显示视频封面时长", "封面时长",
                "封面显示播放量", "封面播放量", "封面统计",
                "原生下拉刷新", "下拉刷新距离",
                "动态页默认样式", "动态默认样式", "打开时默认样式", "信息流布局", "经典列表",
                "动态页顶部选项", "动态顶部分段", "动态选项显示", "动态大标题", "瀑布流", "等高网格",
                "显示热门搜索", "热门搜索", "热搜", "搜索"
            ]
        ),
        MineSearchItem(
            id: "detail-comment-settings",
            title: "详情与评论",
            subtitle: "视频简介展开、滑动切换和评论区设置",
            systemImage: "bubble.left.and.bubble.right",
            section: .settings,
            route: .detailAndCommentSettings,
            keywords: [
                "操作按钮样式", "详情页操作按钮样式", "普通按钮",
                "默认展开视频页简介", "始终展开视频页简介", "展开视频页简介", "展开视频简介", "视频页简介", "视频简介", "视频页简介不折叠", "不折叠",
                "左右滑切换简介和评论", "左右滑切换", "滑动切换评论", "全局右滑返回", "简介和评论",
                "评论弹窗不展开到最大高度", "评论弹窗高度", "长按评论显示操作", "评论默认排序", "楼中楼默认排序", "评论正文折叠行数", "评论折叠行数", "评论默认展示回复数", "默认展示前几条回复", "默认展示回复数", "少量回复直接展示", "评论回复直接展示", "回复直接展开", "评论弹窗默认查看方式", "评论默认查看方式", "树状视图", "线性视图", "树状评论"
            ]
        ),
        MineSearchItem(
            id: "playback-settings",
            title: "播放偏好",
            subtitle: "视频画质、解码、自动播放和播放工具",
            systemImage: "play.rectangle",
            section: .settings,
            route: .playbackSettings,
            keywords: [
                "进入详情自动播放", "播放顺序", "播完暂停", "顺序播放", "单个循环", "列表循环", "自动连播",
                "竖屏转横屏自动全屏", "横屏自动全屏", "自动全屏",
                "画中画播放", "观看记录同步门槛", "默认画质",
                "蜂窝网络画质", "视频编码", "硬解优先", "视频三分手势",
                "双指缩放全屏", "双指放大", "双指缩小", "缩放全屏",
                "默认倍速", "空降助手", "高能进度条", "高能曲线", "热度曲线",
                "视频窗口底部进度条", "听视频列表排序", "播放", "画质", "解码", "自动播放", "画中画", "弹幕"
            ]
        ),
        MineSearchItem(
            id: "cache-settings",
            title: "缓存空间与清理",
            subtitle: "查看缓存占用并清理可重新获取的内容",
            systemImage: "internaldrive",
            section: .settings,
            route: .cacheSettings,
            keywords: ["缓存", "清理", "磁盘", "空间"]
        ),
        MineSearchItem(
            id: "settings-backup",
            title: "设置备份与恢复",
            subtitle: "导出或导入不含登录凭证的本地偏好配置",
            systemImage: "arrow.up.arrow.down.circle",
            section: .settings,
            route: .settingsBackup,
            keywords: ["备份", "恢复", "导出", "导入", "JSON", "配置", "迁移", "重签", "自签"]
        ),
        MineSearchItem(
            id: "content-filter-settings",
            title: "内容过滤",
            subtitle: "过滤动态、推荐视频和评论内容",
            systemImage: "line.3.horizontal.decrease.circle",
            section: .settings,
            route: .contentFilterSettings,
            keywords: [
                "屏蔽广告动态", "屏蔽带货动态", "屏蔽带货评论", "屏蔽纯@评论", "屏蔽过多@评论", "自定义评论关键词", "评论正则", "评论过滤",
                "屏蔽充电视频", "充电视频", "自定义动态关键词", "推荐过滤",
                "最短时长", "最低播放量", "最低点赞率", "标题关键词", "应用到相关推荐", "过滤", "屏蔽", "关键词", "广告"
            ]
        ),
        MineSearchItem(
            id: "privacy-settings",
            title: "隐私",
            subtitle: "无痕模式和游客推荐模式",
            systemImage: "hand.raised",
            section: .settings,
            route: .privacySettings,
            keywords: ["无痕模式", "游客推荐模式", "隐私", "无痕", "游客"]
        ),
        MineSearchItem(
            id: "developer-diagnostics",
            title: "开发者与诊断",
            subtitle: "诊断、实验和高级播放工具",
            systemImage: "wrench.and.screwdriver",
            section: .diagnostics,
            route: .developerDiagnostics,
            keywords: [
                "图片加载诊断", "播放性能诊断", "网络诊断", "页面导航耗时",
                "资源加载诊断", "首页推荐诊断", "点击区域", "性能日志", "资源命中统计", "缓存上限", "实验开关",
                "原生播放器控件", "speeds", "showsPlaybackControls", "allowsPictureInPicturePlayback"
            ]
        )
    ]

    static func search(_ query: String) -> [MineSearchItem] {
        let compactQuery = compact(query)
        guard !compactQuery.isEmpty else { return [] }
        let queryTerms = terms(in: query)

        return items.filter { item in
            let searchableText = compact(item.searchableText)
            return searchableText.contains(compactQuery)
                || queryTerms.allSatisfy(searchableText.contains)
        }
    }

    private static func compact(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: searchSeparators)
            .joined()
    }

    private static func terms(in query: String) -> [String] {
        query
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()
            .components(separatedBy: searchSeparators)
            .map(compact)
            .filter { !$0.isEmpty }
    }

    private static let searchSeparators = CharacterSet.whitespacesAndNewlines
        .union(.punctuationCharacters)
        .union(.symbols)
}
