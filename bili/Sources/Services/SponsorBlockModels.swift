import Foundation

// MARK: - SponsorBlock Models

nonisolated enum SponsorBlockDataSourceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case hybrid, remoteOnly, localOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hybrid: "混合模式（推荐）"
        case .remoteOnly: "仅远程社区"
        case .localOnly: "仅本地识别"
        }
    }
    var subtitle: String {
        switch self {
        case .hybrid: "优先社区片段，未覆盖区间由本地识别补全"
        case .remoteOnly: "只从空降助手服务器获取社区片段"
        case .localOnly: "不请求外部服务器，按章节/评论/弹幕/字幕识别"
        }
    }
}

nonisolated enum SponsorBlockCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case sponsor, selfpromo, intro, outro, interaction, preview, filler
    static let defaultEnabledCategories: Set<SponsorBlockCategory> = [
        .sponsor, .selfpromo, .intro, .outro, .interaction, .preview,
    ]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sponsor: "恰饭 / 商业推广"
        case .selfpromo: "自我推广"
        case .intro: "开场 / 片头动画"
        case .outro: "片尾 / 鸣谢画面"
        case .interaction: "一键三连 / 互动提醒"
        case .preview: "预告 / 内容回顾"
        case .filler: "离题 / 无关片段"
        }
    }
    var subtitle: String {
        switch self {
        case .sponsor: "付费赞助口播、商单推广片段"
        case .selfpromo: "个人店铺、关注点赞引导、公众号等自我宣传"
        case .intro: "无正片内容的开场动画或过场"
        case .outro: "鸣谢名单、片尾黑屏或结束画面"
        case .interaction: "求三连、点赞投币收藏等互动提示"
        case .preview: "下期预告、本集精华前置或回顾"
        case .filler: "与主题无关的闲聊或跑题片段"
        }
    }
}

nonisolated enum SponsorBlockSegmentSource: String, Codable, Equatable, Sendable {
    case remote, localChapter, localComment, localDanmaku, localSubtitle
    var priority: Int {
        switch self {
        case .remote: 80
        case .localChapter: 70
        case .localComment: 55
        case .localDanmaku: 50
        case .localSubtitle: 45
        }
    }
    var displayLabel: String {
        switch self {
        case .remote: "社区"
        case .localChapter: "章节"
        case .localComment: "评论"
        case .localDanmaku: "弹幕"
        case .localSubtitle: "字幕"
        }
    }
}

nonisolated struct SponsorBlockConfig: Equatable, Sendable {
    var isEnabled: Bool
    var dataSourceMode: SponsorBlockDataSourceMode
    var customServerURL: String
    var enabledCategories: Set<SponsorBlockCategory>
    var localChaptersEnabled, localCommentsEnabled, localDanmakuEnabled, localSubtitlesEnabled: Bool
    var resolvedServerURL: URL { SponsorBlockServerPolicy.resolveServerURL(customServerURL) }
    var usesCustomServer: Bool { SponsorBlockServerPolicy.isCustomServerURL(customServerURL) }
    var sortedEnabledCategoryRawValues: [String] { enabledCategories.map(\.rawValue).sorted() }
}

nonisolated struct SponsorBlockServerStatus: Equatable, Sendable {
    let reachable: Bool
    let latencyMilliseconds: Int?
    let message: String
}

nonisolated enum SponsorBlockServerPolicy {
    static let defaultBaseURL = URL(string: "https://bsb.prts.cc/api")!
    static let backupBaseURL = URL(string: "https://bsb.mugendaimewtype.com/api")!
    private static let retiredServerURLs: Set<String> = ["https://bsbsb.top/api", "https://www.bsbsb.top/api"]

    static func normalizeServerURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var withoutTrailingSlash = trimmed
        while withoutTrailingSlash.last == "/" { withoutTrailingSlash.removeLast() }
        guard var components = URLComponents(string: withoutTrailingSlash),
            let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = components.host, !host.isEmpty,
            components.query == nil, components.fragment == nil, components.user == nil, components.password == nil
        else { return nil }
        let cleanedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanedPath.isEmpty { components.path = "/api" }
        return components.url
    }

    static func resolveServerURL(_ raw: String?) -> URL {
        if let raw, let normalized = normalizeServerURL(raw),
            !retiredServerURLs.contains(normalized.absoluteString.lowercased())
        {
            return normalized
        }
        return defaultBaseURL
    }

    static func isCustomServerURL(_ raw: String?) -> Bool {
        resolveServerURL(raw) != defaultBaseURL
    }

    static func endpointURL(baseURL: URL, endpoint: String) -> URL? {
        let cleanEndpoint = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        let existingPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if existingPath.isEmpty {
            components.path = "/api/\(cleanEndpoint)"
        } else {
            components.path = "/\(existingPath)/\(cleanEndpoint)"
        }
        return components.url
    }
}

nonisolated struct SponsorBlockSegment: Identifiable, Codable, Equatable, Sendable {
    private static let titles: [String: String] = ["sponsor": "赞助", "selfpromo": "推广", "interaction": "互动提醒",
        "intro": "开场", "outro": "片尾", "preview": "预览", "padding": "填充", "filler": "离题", "music_offtopic": "非音乐"]
    var id: String { uuid }
    let uuid, category, actionType: String
    let startTime, endTime: TimeInterval
    let videoDuration: TimeInterval?
    let votes: Int?
    let source: SponsorBlockSegmentSource
    let confidence: Double
    let note: String?
    let remoteServerBaseURL: URL?
    init(uuid: String, category: String, actionType: String, startTime: TimeInterval, endTime: TimeInterval,
        videoDuration: TimeInterval? = nil, votes: Int? = nil, source: SponsorBlockSegmentSource = .remote,
        confidence: Double = 1.0, note: String? = nil, remoteServerBaseURL: URL? = nil) {
        self.uuid = uuid
        self.category = category
        self.actionType = actionType
        self.startTime = startTime
        self.endTime = endTime
        self.videoDuration = videoDuration
        self.votes = votes
        self.source = source
        self.confidence = confidence
        self.note = note
        self.remoteServerBaseURL = remoteServerBaseURL
    }
    var isSkippable: Bool { actionType.lowercased() == "skip" && endTime > startTime }
    var title: String { Self.titles[category.lowercased()] ?? "空降片段" }
}

nonisolated struct SponsorBlockSkipEvent: Equatable, Sendable {
    let segment: SponsorBlockSegment
    let fromTime: TimeInterval
    let skippedAt: Date
}
