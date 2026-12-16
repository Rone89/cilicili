import Foundation

/// Native Bilibili primary region catalog used by Daily Picks for affinity grouping and regional chart fetching.
nonisolated struct DailyPicksRegion: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let title: String
    let systemImage: String
    let supportsRankingChart: Bool

    static let other = DailyPicksRegion(
        id: 0, title: "精选", systemImage: "sparkles", supportsRankingChart: false)

    static let allPrimary: [DailyPicksRegion] = [
        DailyPicksRegion(id: 1, title: "动画", systemImage: "sparkles.tv", supportsRankingChart: true),
        DailyPicksRegion(id: 3, title: "音乐", systemImage: "music.note", supportsRankingChart: true),
        DailyPicksRegion(id: 129, title: "舞蹈", systemImage: "figure.dance", supportsRankingChart: true),
        DailyPicksRegion(id: 4, title: "游戏", systemImage: "gamecontroller", supportsRankingChart: true),
        DailyPicksRegion(id: 36, title: "知识", systemImage: "book.closed", supportsRankingChart: true),
        DailyPicksRegion(id: 188, title: "科技", systemImage: "cpu", supportsRankingChart: true),
        DailyPicksRegion(id: 234, title: "运动", systemImage: "figure.run", supportsRankingChart: true),
        DailyPicksRegion(id: 223, title: "汽车", systemImage: "car", supportsRankingChart: true),
        DailyPicksRegion(id: 160, title: "生活", systemImage: "cup.and.saucer", supportsRankingChart: true),
        DailyPicksRegion(id: 211, title: "美食", systemImage: "fork.knife", supportsRankingChart: true),
        DailyPicksRegion(id: 217, title: "动物圈", systemImage: "pawprint", supportsRankingChart: true),
        DailyPicksRegion(id: 119, title: "鬼畜", systemImage: "waveform.path.ecg", supportsRankingChart: true),
        DailyPicksRegion(id: 155, title: "时尚", systemImage: "tshirt", supportsRankingChart: true),
        DailyPicksRegion(id: 5, title: "娱乐", systemImage: "star", supportsRankingChart: true),
        DailyPicksRegion(id: 181, title: "影视", systemImage: "film", supportsRankingChart: true),
        DailyPicksRegion(id: 177, title: "纪录片", systemImage: "video", supportsRankingChart: false),
        DailyPicksRegion(id: 13, title: "番剧", systemImage: "play.tv", supportsRankingChart: false),
        DailyPicksRegion(id: 167, title: "国创", systemImage: "sparkles.rectangle.stack", supportsRankingChart: false),
    ]

    /// Balanced default primary regions used when a user is signed out or has sparse local history.
    static let coldStartRankingRegionIDs: [Int] = [36, 188, 4, 160, 181]

    private static let byID: [Int: DailyPicksRegion] = Dictionary(
        uniqueKeysWithValues: allPrimary.map { ($0.id, $0) })

    /// Maps common Bilibili leaf region IDs (`tid`) to their primary region ID.
    private static let leafToPrimaryID: [Int: Int] = [
        // 动画 (1)
        24: 1, 25: 1, 47: 1, 210: 1, 86: 1, 253: 1, 257: 1, 27: 1,
        // 番剧 (13)
        32: 13, 33: 13, 51: 13, 152: 13,
        // 国创 (167)
        153: 167, 168: 167, 169: 167, 195: 167, 170: 167,
        // 音乐 (3)
        28: 3, 31: 3, 30: 3, 194: 3, 59: 3, 193: 3, 29: 3, 130: 3, 243: 3, 244: 3, 265: 3, 266: 3, 267: 3,
        // 舞蹈 (129)
        20: 129, 198: 129, 199: 129, 200: 129, 255: 129, 154: 129, 156: 129,
        // 游戏 (4)
        17: 4, 171: 4, 172: 4, 65: 4, 173: 4, 121: 4, 136: 4, 19: 4,
        // 知识 (36)
        201: 36, 124: 36, 228: 36, 207: 36, 208: 36, 209: 36, 229: 36, 122: 36,
        // 科技 (188)
        95: 188, 230: 188, 231: 188, 232: 188, 233: 188, 189: 188, 190: 188, 191: 188,
        // 运动 (234)
        235: 234, 249: 234, 164: 234, 236: 234, 237: 234, 238: 234,
        // 汽车 (223)
        258: 223, 245: 223, 246: 223, 247: 223, 248: 223, 240: 223, 227: 223, 176: 223,
        // 生活 (160)
        138: 160, 250: 160, 251: 160, 239: 160, 161: 160, 162: 160, 21: 160, 254: 160,
        // 美食 (211)
        76: 211, 212: 211, 213: 211, 214: 211, 215: 211,
        // 动物圈 (217)
        218: 217, 219: 217, 220: 217, 221: 217, 222: 217, 75: 217,
        // 鬼畜 (119)
        22: 119, 26: 119, 126: 119, 216: 119, 127: 119,
        // 时尚 (155)
        157: 155, 252: 155, 158: 155, 159: 155,
        // 娱乐 (5)
        71: 5, 241: 5, 242: 5, 137: 5, 262: 5, 263: 5, 264: 5,
        // 影视 (181)
        182: 181, 183: 181, 85: 181, 184: 181, 256: 181, 259: 181, 260: 181,
        // 纪录片 (177)
        37: 177, 178: 177, 179: 177, 180: 177,
    ]

    /// Fallback matching from Bilibili `tname` / history `tag_name` strings when `tid` is absent or newly added.
    private static let nameKeywordToPrimaryID: [(keywords: [String], id: Int)] = [
        (["数码", "电脑", "软件", "硬件", "极客", "科技", "科技猎手", "AI", "人工智能", "编程", "开发", "手机", "装机"], 188),
        (["科学", "科普", "人文", "历史", "人文社科", "财经", "财经商业", "商业", "校园", "职业", "职场", "野生技术", "知识", "社科", "设计"], 36),
        (["单机", "电竞", "电子竞技", "手机游戏", "网络游戏", "桌游", "音游", "游戏", "Mugen", "GMV"], 4),
        (["搞笑", "日常", "家居", "手工", "绘画", "出行", "户外", "摄影", "生活", "VLOG", "vlog", "亲子"], 160),
        (["美食", "探店", "测评", "做饭", "烘焙", "厨艺", "田园美食"], 211),
        (["影视", "电影", "剧集", "预告", "影评", "短片", "配音"], 181),
        (["音乐", "翻唱", "演奏", "乐器", "MV", "乐评", "原创音乐", "VOCALOID", "电音", "说唱"], 3),
        (["动画", "MAD", "AMV", "MMD", "手书", "动漫", "二次元", "特摄", "手办"], 1),
        (["番剧", "连载动画", "完结动画"], 13),
        (["国创", "国产动画", "国产原创", "布袋戏"], 167),
        (["舞蹈", "宅舞", "街舞", "翻跳", "中国舞"], 129),
        (["汽车", "赛车", "机车", "摩托", "改装", "新能源"], 223),
        (["运动", "篮球", "足球", "健身", "竞技", "田径", "羽毛球", "乒乓球", "滑雪"], 234),
        (["喵星人", "汪星人", "动物", "萌宠", "宠物", "猫", "狗", "爬宠"], 217),
        (["鬼畜", "音MAD", "人力VOCALOID"], 119),
        (["美妆", "穿搭", "仿妆", "时尚", "潮流", "护肤"], 155),
        (["综艺", "明星", "娱乐", "八卦", "粉丝创作"], 5),
        (["纪录片", "自然", "人文历史", "探险"], 177),
    ]

    static func primary(for id: Int) -> DailyPicksRegion? {
        if let direct = byID[id] { return direct }
        if let mapped = leafToPrimaryID[id] { return byID[mapped] }
        return nil
    }

    static func resolve(tid: Int?, tname: String?) -> DailyPicksRegion {
        if let tid, tid > 0, let matched = primary(for: tid) {
            return matched
        }
        if let rawName = tname?.trimmingCharacters(in: .whitespacesAndNewlines), !rawName.isEmpty {
            if let exact = allPrimary.first(where: { $0.title == rawName }) {
                return exact
            }
            let lower = rawName.lowercased()
            for entry in nameKeywordToPrimaryID {
                if entry.keywords.contains(where: { lower.contains($0.lowercased()) }),
                    let matched = byID[entry.id]
                {
                    return matched
                }
            }
        }
        return .other
    }
}

nonisolated enum DailyPicksSourceKind: Hashable, Codable, Sendable {
    case popular
    case ranking(regionID: Int)
    case weekly
    case recommend
    case related
    case followingFeed

    var shortLabel: String {
        switch self {
        case .popular: "热门"
        case .ranking(let regionID):
            regionID == 0 ? "全站榜" : "\(DailyPicksRegion.primary(for: regionID)?.title ?? "分区")榜"
        case .weekly: "每周必看"
        case .recommend: "推荐"
        case .related: "延伸"
        case .followingFeed: "关注新作"
        }
    }
}

nonisolated enum DailyPicksSignalKind: String, Codable, Hashable, Sendable {
    case history
    case favorite
    case watchLater
    case following
}

nonisolated struct DailyPicksSignalEntry: Codable, Hashable, Sendable {
    let bvid: String?
    let aid: Int?
    let title: String
    let ownerMID: Int?
    let ownerName: String?
    let tid: Int?
    let tname: String?
    let duration: Int?
    let timestamp: Date
    let completionRatio: Double?
    let kind: DailyPicksSignalKind
    let tags: [String]

    init(
        bvid: String?,
        aid: Int?,
        title: String,
        ownerMID: Int?,
        ownerName: String?,
        tid: Int?,
        tname: String?,
        duration: Int?,
        timestamp: Date,
        completionRatio: Double?,
        kind: DailyPicksSignalKind,
        tags: [String] = []
    ) {
        self.bvid = bvid
        self.aid = aid
        self.title = title
        self.ownerMID = ownerMID
        self.ownerName = ownerName
        self.tid = tid
        self.tname = tname
        self.duration = duration
        self.timestamp = timestamp
        self.completionRatio = completionRatio
        self.kind = kind
        self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = try c.decodeIfPresent(String.self, forKey: .bvid)
        aid = try c.decodeIfPresent(Int.self, forKey: .aid)
        title = try c.decode(String.self, forKey: .title)
        ownerMID = try c.decodeIfPresent(Int.self, forKey: .ownerMID)
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName)
        tid = try c.decodeIfPresent(Int.self, forKey: .tid)
        tname = try c.decodeIfPresent(String.self, forKey: .tname)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        completionRatio = try c.decodeIfPresent(Double.self, forKey: .completionRatio)
        kind = try c.decode(DailyPicksSignalKind.self, forKey: .kind)
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
    }

    func withTags(_ nextTags: [String]) -> DailyPicksSignalEntry {
        DailyPicksSignalEntry(
            bvid: bvid, aid: aid, title: title, ownerMID: ownerMID, ownerName: ownerName, tid: tid, tname: tname,
            duration: duration, timestamp: timestamp, completionRatio: completionRatio, kind: kind, tags: nextTags)
    }
}

/// Compact Codable video representation stored inside Daily Picks snapshots and daily candidate caches.
nonisolated struct DailyPicksStoredVideo: Codable, Hashable, Sendable {
    let bvid: String
    let aid: Int?
    let title: String
    let pic: String?
    let desc: String?
    let duration: Int?
    let pubdate: Int?
    let ownerMID: Int?
    let ownerName: String?
    let ownerFace: String?
    let view: Int?
    let danmaku: Int?
    let reply: Int?
    let like: Int?
    let coin: Int?
    let favorite: Int?
    let cid: Int?
    let isChargingExclusive: Bool

    init(video: VideoItem) {
        self.bvid = video.bvid
        self.aid = video.aid
        self.title = video.title
        self.pic = video.pic
        self.desc = video.desc
        self.duration = video.duration
        self.pubdate = video.pubdate
        self.ownerMID = video.owner?.mid
        self.ownerName = video.owner?.name
        self.ownerFace = video.owner?.face
        self.view = video.stat?.view
        self.danmaku = video.stat?.danmaku
        self.reply = video.stat?.reply
        self.like = video.stat?.like
        self.coin = video.stat?.coin
        self.favorite = video.stat?.favorite
        self.cid = video.cid
        self.isChargingExclusive = video.isChargingExclusive
    }

    func toVideoItem(recommendReasonOverride: String? = nil) -> VideoItem {
        let owner: VideoOwner? =
            (ownerMID != nil || ownerName != nil || ownerFace != nil)
            ? VideoOwner(mid: ownerMID ?? 0, name: ownerName ?? "", face: ownerFace) : nil
        let stat: VideoStat? =
            (view != nil || danmaku != nil || reply != nil || like != nil || coin != nil || favorite != nil)
            ? VideoStat(view: view, danmaku: danmaku, reply: reply, like: like, coin: coin, favorite: favorite) : nil
        return VideoItem(
            bvid: bvid, aid: aid, title: title, pic: pic, desc: desc, duration: duration, pubdate: pubdate,
            owner: owner, stat: stat, cid: cid, pages: nil, dimension: nil,
            recommendReason: recommendReasonOverride, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct DailyPicksCandidate: Codable, Hashable, Sendable {
    let video: DailyPicksStoredVideo
    let tid: Int?
    let tname: String?
    let sources: [DailyPicksSourceKind]
    let rankPosition: Int?
    let weeklyIssueTitle: String?
    let tags: [String]

    var bvid: String { video.bvid }

    init(
        video: DailyPicksStoredVideo,
        tid: Int?,
        tname: String?,
        sources: [DailyPicksSourceKind],
        rankPosition: Int?,
        weeklyIssueTitle: String?,
        tags: [String] = []
    ) {
        self.video = video
        self.tid = tid
        self.tname = tname
        self.sources = sources
        self.rankPosition = rankPosition
        self.weeklyIssueTitle = weeklyIssueTitle
        self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(DailyPicksStoredVideo.self, forKey: .video)
        tid = try c.decodeIfPresent(Int.self, forKey: .tid)
        tname = try c.decodeIfPresent(String.self, forKey: .tname)
        sources = try c.decode([DailyPicksSourceKind].self, forKey: .sources)
        rankPosition = try c.decodeIfPresent(Int.self, forKey: .rankPosition)
        weeklyIssueTitle = try c.decodeIfPresent(String.self, forKey: .weeklyIssueTitle)
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
    }

    func withTags(_ nextTags: [String]) -> DailyPicksCandidate {
        DailyPicksCandidate(
            video: video, tid: tid, tname: tname, sources: sources, rankPosition: rankPosition,
            weeklyIssueTitle: weeklyIssueTitle, tags: nextTags)
    }

    func merged(with other: DailyPicksCandidate) -> DailyPicksCandidate {
        var combinedSources = sources
        for source in other.sources where !combinedSources.contains(source) {
            combinedSources.append(source)
        }
        var combinedTags = tags
        for tag in other.tags where !combinedTags.contains(tag) {
            combinedTags.append(tag)
        }
        let bestRank: Int? = switch (rankPosition, other.rankPosition) {
        case (let lhs?, let rhs?): min(lhs, rhs)
        case (let lhs?, nil): lhs
        case (nil, let rhs?): rhs
        case (nil, nil): nil
        }
        let richerVideo = DailyPicksStoredVideo(
            video: VideoItem(
                bvid: video.bvid, aid: video.aid ?? other.video.aid,
                title: video.title.isEmpty ? other.video.title : video.title,
                pic: video.pic ?? other.video.pic,
                desc: video.desc ?? other.video.desc,
                duration: video.duration ?? other.video.duration,
                pubdate: video.pubdate ?? other.video.pubdate,
                owner: (video.ownerMID ?? 0) > 0
                    ? VideoOwner(
                        mid: video.ownerMID ?? 0,
                        name: video.ownerName ?? other.video.ownerName ?? "",
                        face: video.ownerFace ?? other.video.ownerFace)
                    : other.video.toVideoItem().owner,
                stat: VideoStat(
                    view: maxOptional(video.view, other.video.view),
                    danmaku: maxOptional(video.danmaku, other.video.danmaku),
                    reply: maxOptional(video.reply, other.video.reply),
                    like: maxOptional(video.like, other.video.like),
                    coin: maxOptional(video.coin, other.video.coin),
                    favorite: maxOptional(video.favorite, other.video.favorite)),
                cid: video.cid ?? other.video.cid, pages: nil, dimension: nil,
                isChargingExclusive: video.isChargingExclusive || other.video.isChargingExclusive))
        return DailyPicksCandidate(
            video: richerVideo,
            tid: (tid ?? 0) > 0 ? tid : other.tid,
            tname: (tname?.isEmpty == false) ? tname : other.tname,
            sources: combinedSources,
            rankPosition: bestRank,
            weeklyIssueTitle: weeklyIssueTitle ?? other.weeklyIssueTitle,
            tags: combinedTags)
    }

    private func maxOptional(_ lhs: Int?, _ rhs: Int?) -> Int? {
        switch (lhs, rhs) {
        case (let a?, let b?): max(a, b)
        case (let a?, nil): a
        case (nil, let b?): b
        case (nil, nil): nil
        }
    }
}

/// Point-in-time engagement snapshot stored locally per BVID to measure real 24-hour growth velocity.
nonisolated struct DailyPicksStatSample: Codable, Equatable, Sendable {
    let bvid: String
    let capturedAt: Date
    let view: Int
    let favorite: Int
    let reply: Int
    let coin: Int
    let like: Int
}

nonisolated struct DailyPicksGrowthMetric: Codable, Hashable, Sendable {
    let viewDeltaPer24h: Double
    let favoriteDeltaPer24h: Double
    let replyDeltaPer24h: Double
    let velocityScore: Double
    let isEstimated: Bool
    let badgeText: String
}

nonisolated struct DailyPicksWeightedTag: Identifiable, Codable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let weight: Double
    let isRealTag: Bool
}

nonisolated struct DailyPicksRegionStat: Identifiable, Codable, Hashable, Sendable {
    var id: Int { regionID }
    let regionID: Int
    let title: String
    let systemImage: String
    let share: Double
    let sampleCount: Int
}

nonisolated struct DailyPicksOwnerStat: Identifiable, Codable, Hashable, Sendable {
    var id: Int { mid }
    let mid: Int
    let name: String
    let sampleCount: Int
    let isFollowed: Bool
}

nonisolated enum DailyPicksProfileWindow: String, CaseIterable, Identifiable, Sendable {
    case week
    case month
    case all

    var id: String { rawValue }
    var title: String {
        switch self {
        case .week: "近一周"
        case .month: "近一月"
        case .all: "全部"
        }
    }
    var lookbackDays: Double {
        switch self {
        case .week: 7
        case .month: 30
        case .all: 90
        }
    }
}

nonisolated struct DailyPicksProfileInsights: Codable, Equatable, Sendable {
    let topTags: [DailyPicksWeightedTag]
    let regionBreakdown: [DailyPicksRegionStat]
    let topOwners: [DailyPicksOwnerStat]
    /// 24-bucket local-hour viewing histogram (`0...23`).
    let hourlyDistribution: [Int]
    let peakHourRangeLabel: String?
    let averageCompletionRate: Double?
    let realTagSampledCount: Int

    static let empty = DailyPicksProfileInsights(
        topTags: [], regionBreakdown: [], topOwners: [], hourlyDistribution: Array(repeating: 0, count: 24),
        peakHourRangeLabel: nil, averageCompletionRate: nil, realTagSampledCount: 0)
}

nonisolated enum DailyPicksRecommendationStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case focused
    case balanced
    case discovery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focused: "精准贴合"
        case .balanced: "均衡精选"
        case .discovery: "破圈探索"
        }
    }

    var shortTitle: String {
        switch self {
        case .focused: "精准"
        case .balanced: "均衡"
        case .discovery: "破圈"
        }
    }

    var summaryDescription: String {
        switch self {
        case .focused: "提高常看分区、UP 主与高频标签权重，贴合既有口味"
        case .balanced: "在个人偏好、互动口碑、增长动能与跨区多样性间保持平衡"
        case .discovery: "弱化分区惯性，每批引入 1–2 条常看之外的高口碑破圈发现"
        }
    }

    var systemImage: String {
        switch self {
        case .focused: "scope"
        case .balanced: "slider.horizontal.3"
        case .discovery: "safari"
        }
    }
}

nonisolated enum DailyPicksDurationFilter: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case all
    case short
    case medium
    case long

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "不限时长"
        case .short: "短视频（≤5 分钟）"
        case .medium: "中视频（5–15 分钟）"
        case .long: "深度长视频（≥15 分钟）"
        }
    }

    var shortTitle: String {
        switch self {
        case .all: "不限时长"
        case .short: "≤5 分钟"
        case .medium: "5–15 分钟"
        case .long: "≥15 分钟"
        }
    }

    func matches(durationSeconds: Int?) -> Bool {
        switch self {
        case .all:
            return true
        case .short:
            guard let d = durationSeconds, d > 0 else { return false }
            return d <= 300
        case .medium:
            guard let d = durationSeconds, d > 0 else { return false }
            return d > 300 && d <= 900
        case .long:
            guard let d = durationSeconds, d > 0 else { return false }
            return d > 900
        }
    }
}

nonisolated struct DailyPicksScoreBreakdown: Codable, Hashable, Sendable {
    let interestScore: Double
    let interestMax: Double
    let qualityScore: Double
    let qualityMax: Double
    let growthScore: Double
    let growthMax: Double
    let authorityScore: Double
    let authorityMax: Double
    let freshnessScore: Double
    let freshnessMax: Double
    let adjustmentScore: Double
    let isDiscoveryPick: Bool
    let highlights: [String]

    func withDiscoveryPickHighlight(_ line: String) -> DailyPicksScoreBreakdown {
        var next = highlights
        if !next.contains(line) {
            next.insert(line, at: 0)
        }
        return DailyPicksScoreBreakdown(
            interestScore: interestScore, interestMax: interestMax,
            qualityScore: qualityScore, qualityMax: qualityMax,
            growthScore: growthScore, growthMax: growthMax,
            authorityScore: authorityScore, authorityMax: authorityMax,
            freshnessScore: freshnessScore, freshnessMax: freshnessMax,
            adjustmentScore: adjustmentScore, isDiscoveryPick: true, highlights: next)
    }
}

nonisolated struct DailyPicksScoredVideo: Identifiable, Codable, Hashable, Sendable {
    var id: String { video.bvid }
    let video: DailyPicksStoredVideo
    let primaryRegionID: Int
    let primaryRegionTitle: String
    let score: Double
    let reasonText: String
    let sourceLabels: [String]
    let growthMetric: DailyPicksGrowthMetric?
    let scoreBreakdown: DailyPicksScoreBreakdown?

    init(
        video: DailyPicksStoredVideo,
        primaryRegionID: Int,
        primaryRegionTitle: String,
        score: Double,
        reasonText: String,
        sourceLabels: [String],
        growthMetric: DailyPicksGrowthMetric? = nil,
        scoreBreakdown: DailyPicksScoreBreakdown? = nil
    ) {
        self.video = video
        self.primaryRegionID = primaryRegionID
        self.primaryRegionTitle = primaryRegionTitle
        self.score = score
        self.reasonText = reasonText
        self.sourceLabels = sourceLabels
        self.growthMetric = growthMetric
        self.scoreBreakdown = scoreBreakdown
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(DailyPicksStoredVideo.self, forKey: .video)
        primaryRegionID = try c.decode(Int.self, forKey: .primaryRegionID)
        primaryRegionTitle = try c.decode(String.self, forKey: .primaryRegionTitle)
        score = try c.decode(Double.self, forKey: .score)
        reasonText = try c.decode(String.self, forKey: .reasonText)
        sourceLabels = try c.decode([String].self, forKey: .sourceLabels)
        growthMetric = try? c.decodeIfPresent(DailyPicksGrowthMetric.self, forKey: .growthMetric)
        scoreBreakdown = try? c.decodeIfPresent(DailyPicksScoreBreakdown.self, forKey: .scoreBreakdown)
    }

    var videoItem: VideoItem {
        video.toVideoItem(recommendReasonOverride: reasonText)
    }

    func withReasonText(_ nextReason: String) -> DailyPicksScoredVideo {
        DailyPicksScoredVideo(
            video: video, primaryRegionID: primaryRegionID, primaryRegionTitle: primaryRegionTitle,
            score: score, reasonText: nextReason, sourceLabels: sourceLabels, growthMetric: growthMetric,
            scoreBreakdown: scoreBreakdown)
    }

    func withDiscoveryPick(reasonText nextReason: String, highlight: String) -> DailyPicksScoredVideo {
        DailyPicksScoredVideo(
            video: video, primaryRegionID: primaryRegionID, primaryRegionTitle: primaryRegionTitle,
            score: score, reasonText: nextReason, sourceLabels: sourceLabels, growthMetric: growthMetric,
            scoreBreakdown: scoreBreakdown?.withDiscoveryPickHighlight(highlight))
    }
}

nonisolated struct DailyPicksSection: Identifiable, Codable, Hashable, Sendable {
    var id: Int { regionID }
    let regionID: Int
    let title: String
    let systemImage: String
    let affinityScore: Double
    let isPinned: Bool
    let items: [DailyPicksScoredVideo]

    init(
        regionID: Int,
        title: String,
        systemImage: String,
        affinityScore: Double,
        isPinned: Bool = false,
        items: [DailyPicksScoredVideo]
    ) {
        self.regionID = regionID
        self.title = title
        self.systemImage = systemImage
        self.affinityScore = affinityScore
        self.isPinned = isPinned
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        regionID = try c.decode(Int.self, forKey: .regionID)
        title = try c.decode(String.self, forKey: .title)
        systemImage = try c.decode(String.self, forKey: .systemImage)
        affinityScore = try c.decode(Double.self, forKey: .affinityScore)
        isPinned = (try? c.decodeIfPresent(Bool.self, forKey: .isPinned)) ?? false
        items = try c.decode([DailyPicksScoredVideo].self, forKey: .items)
    }
}

nonisolated struct DailyPicksProfileSummary: Codable, Equatable, Sendable {
    let historySampleCount: Int
    let favoriteCount: Int
    let watchLaterCount: Int
    let followingCount: Int
    let topRegionTitles: [String]
    let preferredDurationSeconds: Int?
    let insights: DailyPicksProfileInsights?

    init(
        historySampleCount: Int,
        favoriteCount: Int,
        watchLaterCount: Int,
        followingCount: Int,
        topRegionTitles: [String],
        preferredDurationSeconds: Int?,
        insights: DailyPicksProfileInsights? = nil
    ) {
        self.historySampleCount = historySampleCount
        self.favoriteCount = favoriteCount
        self.watchLaterCount = watchLaterCount
        self.followingCount = followingCount
        self.topRegionTitles = topRegionTitles
        self.preferredDurationSeconds = preferredDurationSeconds
        self.insights = insights
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        historySampleCount = try c.decode(Int.self, forKey: .historySampleCount)
        favoriteCount = try c.decode(Int.self, forKey: .favoriteCount)
        watchLaterCount = try c.decode(Int.self, forKey: .watchLaterCount)
        followingCount = try c.decode(Int.self, forKey: .followingCount)
        topRegionTitles = try c.decode([String].self, forKey: .topRegionTitles)
        preferredDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .preferredDurationSeconds)
        insights = try? c.decodeIfPresent(DailyPicksProfileInsights.self, forKey: .insights)
    }

    var totalSignalCount: Int {
        historySampleCount + favoriteCount + watchLaterCount + followingCount
    }
}

nonisolated struct DailyPicksSnapshot: Codable, Equatable, Sendable {
    let dayKey: String
    let generatedAt: Date
    let batchIndex: Int
    let isSignedIn: Bool
    let accountMID: Int?
    let profileSummary: DailyPicksProfileSummary
    let todayPicks: [DailyPicksScoredVideo]
    let growthPicks: [DailyPicksScoredVideo]
    let hasMeasuredGrowthSnapshots: Bool
    let regionSections: [DailyPicksSection]
    let degradedSources: [String]
    let shownBVIDsToday: [String]
    let hasRemainingCandidates: Bool

    init(
        dayKey: String,
        generatedAt: Date,
        batchIndex: Int,
        isSignedIn: Bool,
        accountMID: Int?,
        profileSummary: DailyPicksProfileSummary,
        todayPicks: [DailyPicksScoredVideo],
        growthPicks: [DailyPicksScoredVideo] = [],
        hasMeasuredGrowthSnapshots: Bool = false,
        regionSections: [DailyPicksSection],
        degradedSources: [String],
        shownBVIDsToday: [String],
        hasRemainingCandidates: Bool
    ) {
        self.dayKey = dayKey
        self.generatedAt = generatedAt
        self.batchIndex = batchIndex
        self.isSignedIn = isSignedIn
        self.accountMID = accountMID
        self.profileSummary = profileSummary
        self.todayPicks = todayPicks
        self.growthPicks = growthPicks
        self.hasMeasuredGrowthSnapshots = hasMeasuredGrowthSnapshots
        self.regionSections = regionSections
        self.degradedSources = degradedSources
        self.shownBVIDsToday = shownBVIDsToday
        self.hasRemainingCandidates = hasRemainingCandidates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = try c.decode(String.self, forKey: .dayKey)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        batchIndex = try c.decode(Int.self, forKey: .batchIndex)
        isSignedIn = try c.decode(Bool.self, forKey: .isSignedIn)
        accountMID = try c.decodeIfPresent(Int.self, forKey: .accountMID)
        profileSummary = try c.decode(DailyPicksProfileSummary.self, forKey: .profileSummary)
        todayPicks = try c.decode([DailyPicksScoredVideo].self, forKey: .todayPicks)
        growthPicks = (try? c.decodeIfPresent([DailyPicksScoredVideo].self, forKey: .growthPicks)) ?? []
        hasMeasuredGrowthSnapshots =
            (try? c.decodeIfPresent(Bool.self, forKey: .hasMeasuredGrowthSnapshots)) ?? false
        regionSections = try c.decode([DailyPicksSection].self, forKey: .regionSections)
        degradedSources = try c.decode([String].self, forKey: .degradedSources)
        shownBVIDsToday = try c.decode([String].self, forKey: .shownBVIDsToday)
        hasRemainingCandidates = try c.decode(Bool.self, forKey: .hasRemainingCandidates)
    }

    var allDisplayedVideos: [DailyPicksScoredVideo] {
        todayPicks + growthPicks + regionSections.flatMap(\.items)
    }

    var isEmpty: Bool {
        todayPicks.isEmpty && growthPicks.isEmpty && regionSections.isEmpty
    }
}

nonisolated struct DailyPicksDailyPoolCache: Codable, Equatable, Sendable {
    let dayKey: String
    let fetchedAt: Date
    let isSignedIn: Bool
    let accountMID: Int?
    let signals: [DailyPicksSignalEntry]
    let candidates: [DailyPicksCandidate]
    let degradedSources: [String]
}

/// Reusable local cache of read-only personal signals (default 6h TTL) so refreshes and midnight rollovers
/// skip redundant history/favorites/following fetches.
nonisolated struct DailyPicksSignalCache: Codable, Equatable, Sendable {
    static let defaultTTLSeconds: TimeInterval = 6 * 3600

    let fetchedAt: Date
    let isSignedIn: Bool
    let accountMID: Int?
    let signals: [DailyPicksSignalEntry]
    let degradedSources: [String]

    func isFresh(now: Date = Date(), ttl: TimeInterval = Self.defaultTTLSeconds) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age <= ttl
    }
}

/// Pure local negative feedback persisted on-device to exclude disliked videos and gently demote regions/UPs/topics.
nonisolated struct DailyPicksNegativeFeedback: Codable, Equatable, Sendable {
    static let maxDislikedBVIDs = 300
    static let maxPenalizedKeywords = 120
    static let empty = DailyPicksNegativeFeedback()

    var dislikedBVIDs: [String]
    var penalizedRegionWeights: [Int: Double]
    var penalizedOwnerWeights: [Int: Double]
    var penalizedKeywordWeights: [String: Double]

    init(
        dislikedBVIDs: [String] = [],
        penalizedRegionWeights: [Int: Double] = [:],
        penalizedOwnerWeights: [Int: Double] = [:],
        penalizedKeywordWeights: [String: Double] = [:]
    ) {
        self.dislikedBVIDs = dislikedBVIDs
        self.penalizedRegionWeights = penalizedRegionWeights
        self.penalizedOwnerWeights = penalizedOwnerWeights
        self.penalizedKeywordWeights = penalizedKeywordWeights
    }

    var dislikedBVIDSet: Set<String> { Set(dislikedBVIDs) }

    var isEmpty: Bool {
        dislikedBVIDs.isEmpty && penalizedRegionWeights.isEmpty
            && penalizedOwnerWeights.isEmpty && penalizedKeywordWeights.isEmpty
    }

    var totalAdjustmentCount: Int {
        dislikedBVIDs.count + penalizedRegionWeights.count
            + penalizedKeywordWeights.values.filter { $0 >= 0.99 }.count
    }

    func isRegionPenalized(_ regionID: Int) -> Bool {
        (penalizedRegionWeights[regionID] ?? 0) >= 0.5
    }

    func isTagMuted(_ tag: String) -> Bool {
        let key = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return (penalizedKeywordWeights[key] ?? penalizedKeywordWeights[key.lowercased()] ?? 0) >= 0.99
    }

    mutating func toggleRegionPenalty(regionID: Int) -> Bool {
        guard regionID > 0 else { return false }
        if isRegionPenalized(regionID) {
            penalizedRegionWeights.removeValue(forKey: regionID)
            return false
        }
        penalizedRegionWeights[regionID] = 1.3
        return true
    }

    mutating func toggleTagMute(_ tag: String) -> Bool {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = trimmed.allSatisfy(\.isASCII) ? trimmed.lowercased() : trimmed
        if isTagMuted(normalized) {
            penalizedKeywordWeights.removeValue(forKey: normalized)
            penalizedKeywordWeights.removeValue(forKey: trimmed)
            return false
        }
        penalizedKeywordWeights[normalized] = 1.2
        return true
    }

    mutating func recordDislike(bvid: String, ownerMID: Int?, keywords: [String]) {
        let normalized = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalized.isEmpty {
            dislikedBVIDs.removeAll { $0 == normalized }
            dislikedBVIDs.insert(normalized, at: 0)
            if dislikedBVIDs.count > Self.maxDislikedBVIDs {
                dislikedBVIDs.removeLast(dislikedBVIDs.count - Self.maxDislikedBVIDs)
            }
        }
        if let ownerMID, ownerMID > 0 {
            let next = min(1.5, (penalizedOwnerWeights[ownerMID] ?? 0) + 0.35)
            penalizedOwnerWeights[ownerMID] = next
        }
        for keyword in keywords.prefix(4) {
            let next = min(1.5, (penalizedKeywordWeights[keyword] ?? 0) + 0.30)
            penalizedKeywordWeights[keyword] = next
        }
        if penalizedKeywordWeights.count > Self.maxPenalizedKeywords {
            let kept = penalizedKeywordWeights
                .sorted { lhs, rhs in
                    if abs(lhs.value - rhs.value) > 0.0001 { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .prefix(Self.maxPenalizedKeywords)
            penalizedKeywordWeights = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    mutating func recordReduceRegion(regionID: Int) {
        guard regionID > 0 else { return }
        let next = min(2.0, (penalizedRegionWeights[regionID] ?? 0) + 0.65)
        penalizedRegionWeights[regionID] = next
    }
}

/// Active positive local preferences (user-pinned primary regions and custom boosted topic keywords).
nonisolated struct DailyPicksUserPreferences: Codable, Equatable, Sendable {
    static let maxPinnedRegions = 4
    static let maxBoostedKeywords = 8
    static let empty = DailyPicksUserPreferences()

    var pinnedRegionIDs: [Int]
    var boostedKeywords: [String]

    init(pinnedRegionIDs: [Int] = [], boostedKeywords: [String] = []) {
        var uniqueRegions: [Int] = []
        for id in pinnedRegionIDs where id > 0 && DailyPicksRegion.primary(for: id)?.id == id && !uniqueRegions.contains(id) {
            uniqueRegions.append(id)
            if uniqueRegions.count >= Self.maxPinnedRegions { break }
        }
        self.pinnedRegionIDs = uniqueRegions

        var uniqueKeywords: [String] = []
        var seenLower = Set<String>()
        for raw in boostedKeywords {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, trimmed.count <= 16 else { continue }
            let key = trimmed.lowercased()
            if seenLower.insert(key).inserted {
                uniqueKeywords.append(trimmed)
                if uniqueKeywords.count >= Self.maxBoostedKeywords { break }
            }
        }
        self.boostedKeywords = uniqueKeywords
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedRegions = (try? c.decodeIfPresent([Int].self, forKey: .pinnedRegionIDs)) ?? []
        let decodedKeywords = (try? c.decodeIfPresent([String].self, forKey: .boostedKeywords)) ?? []
        self.init(pinnedRegionIDs: decodedRegions, boostedKeywords: decodedKeywords)
    }

    var isEmpty: Bool { pinnedRegionIDs.isEmpty && boostedKeywords.isEmpty }

    func isRegionPinned(_ regionID: Int) -> Bool {
        pinnedRegionIDs.contains(regionID)
    }

    func isKeywordBoosted(_ keyword: String) -> Bool {
        let lower = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return boostedKeywords.contains(where: { $0.lowercased() == lower })
    }

    @discardableResult
    mutating func togglePinRegion(_ regionID: Int) -> Bool {
        guard let primary = DailyPicksRegion.primary(for: regionID), primary.id > 0 else { return false }
        if let idx = pinnedRegionIDs.firstIndex(of: primary.id) {
            pinnedRegionIDs.remove(at: idx)
            return false
        }
        pinnedRegionIDs.append(primary.id)
        if pinnedRegionIDs.count > Self.maxPinnedRegions {
            pinnedRegionIDs.removeFirst(pinnedRegionIDs.count - Self.maxPinnedRegions)
        }
        return true
    }

    mutating func unpinRegion(_ regionID: Int) {
        pinnedRegionIDs.removeAll { $0 == regionID }
    }

    @discardableResult
    mutating func addBoostedKeyword(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 16 else { return nil }
        let lower = trimmed.lowercased()
        boostedKeywords.removeAll { $0.lowercased() == lower }
        boostedKeywords.insert(trimmed, at: 0)
        if boostedKeywords.count > Self.maxBoostedKeywords {
            boostedKeywords.removeLast(boostedKeywords.count - Self.maxBoostedKeywords)
        }
        return trimmed
    }

    mutating func removeBoostedKeyword(_ raw: String) {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return }
        boostedKeywords.removeAll { $0.lowercased() == lower }
    }
}

nonisolated enum DailyPicksDayKey {
    static func string(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func displayTitle(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.month, .day], from: date)
        let month = components.month ?? 1
        let day = components.day ?? 1
        return "\(month)月\(day)日"
    }

    static func relativeDisplayTitle(
        forDayKey dayKey: String,
        generatedAt: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let base = displayTitle(for: generatedAt, calendar: calendar)
        if dayKey == string(for: now, calendar: calendar) {
            return "今日 · \(base)"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            dayKey == string(for: yesterday, calendar: calendar)
        {
            return "昨天 · \(base)"
        }
        if let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: now),
            dayKey == string(for: twoDaysAgo, calendar: calendar)
        {
            return "前天 · \(base)"
        }
        return base
    }
}
