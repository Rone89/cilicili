import CoreGraphics
import Foundation
import os

enum BiliVideoQuality {
    nonisolated static let supportedQualities = [129, 127, 126, 125, 120, 116, 112, 80, 74, 64, 32, 16, 6]
    nonisolated private static let labels: [Int: (full: String, compact: String)] = [
        129: ("HDR Vivid", "HDR Vivid"), 127: ("8K", "8K"), 126: ("杜比视界", "杜比视界"), 125: ("真彩 HDR", "HDR"),
        120: ("4K", "4K"), 116: ("1080P 高帧率", "1080P60"), 112: ("1080P 高码率", "1080P+"), 80: ("1080P", "1080P"),
        74: ("720P 高帧率", "720P60"), 64: ("720P", "720P"), 32: ("480P", "480P"), 16: ("360P", "360P"),
        6: ("240P", "240P")]
    nonisolated static func title(for quality: Int?) -> String {
        guard let quality else { return "自动（快速开播）" }
        return labels[quality]?.full ?? "清晰度 \(quality)"
    }
    nonisolated static func compactTitle(for quality: Int, fallback: String) -> String {
        labels[quality]?.compact ?? (fallback.isEmpty ? "清晰度 \(quality)" : fallback)
    }
}

enum BiliVideoDynamicRange: String, Hashable, Sendable {
    case sdr, hdr10, hlg, dolbyVision
    nonisolated var isHDR: Bool { self != .sdr }
    nonisolated var hlsVideoRangeAttribute: String? {
        switch self {
        case .sdr, .hdr10: nil
        case .dolbyVision: "PQ"
        case .hlg: "HLG"
        }
    }
}

nonisolated struct BiliResponse<T: Decodable>: Decodable {
    let code: Int
    let message, msg: String?
    let data, result: T?
    nonisolated var payload: T? { data ?? result }
    nonisolated var displayMessage: String? { message ?? msg }
}

extension BiliResponse: Sendable where T: Sendable {}

nonisolated struct BiliPage<T: Decodable>: Decodable {
    let list, item, result: [T]?
}

extension BiliPage: Sendable where T: Sendable {}

nonisolated enum RecommendationFeedbackKind: String, Codable, Sendable {
    case dislike, feedback
    var requestKey: String { self == .dislike ? "reason_id" : "feedback_id" }
}

nonisolated struct RecommendationFeedbackReason: Codable, Hashable, Sendable, Identifiable {
    let id: Int?
    let name, toast: String?
    var isValid: Bool { id != nil && name?.trimmedNil != nil }
    enum CodingKeys: String, CodingKey { case id, name, toast }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        name = try c.opt(.name)
        toast = try c.opt(.toast)
    }
}

nonisolated struct RecommendationThreePoint: Codable, Hashable, Sendable {
    let type: String?
    let reasons: [RecommendationFeedbackReason]?
}

nonisolated struct HomeRecommendationFeedbackMetadata: Codable, Hashable, Sendable {
    let goto: String
    let targetID: Int
    let threePointV2: [RecommendationThreePoint]
    func reasons(for kind: RecommendationFeedbackKind) -> [RecommendationFeedbackReason] {
        var seen = Set<Int>()
        return threePointV2.filter { $0.type == kind.rawValue }.flatMap { $0.reasons ?? [] }
            .filter { $0.isValid && seen.insert($0.id!).inserted }
    }
    var hasReasons: Bool { !reasons(for: .dislike).isEmpty || !reasons(for: .feedback).isEmpty }
}

nonisolated enum HomeRecommendationFeedbackPolicy {
    static func isAvailable(mode: HomeFeedMode) -> Bool { mode == .recommend }
    static func filtered(_ videos: [VideoItem], blockedMIDs: Set<Int64>) -> [VideoItem] {
        guard !blockedMIDs.isEmpty else { return videos }
        return videos.filter { video in
            guard let mid = video.owner?.mid else { return true }
            return !blockedMIDs.contains(Int64(mid))
        }
    }
}

nonisolated struct VideoItem: Identifiable, Decodable, Hashable, Sendable {
    nonisolated var id: String { bvid }
    let bvid: String
    let aid: Int?
    let title: String
    let pic, desc: String?
    let duration, pubdate: Int?
    let owner: VideoOwner?
    let stat: VideoStat?
    let cid: Int?
    let pages: [VideoPage]?
    let dimension: VideoDimension?
    let historyResumeTime: TimeInterval?
    let historyCID: Int?
    let recommendReason: String?
    let recommendationFeedback: HomeRecommendationFeedbackMetadata?
    let pgcSeasonID, pgcEpisodeID: Int?
    let ugcSeason: UgcSeason?
    let isChargingExclusive: Bool
    /// The platform's notice under the title, such as 含AI生成内容 (`argue_info.argue_msg` of the view API).
    let contentNotice: String?
    let prefersPGCPlaceholder: Bool
    enum CodingKeys: String, CodingKey {
        case bvid, aid, title, pic, desc, duration, pubdate, owner, stat, cid, pages, dimension, historyResumeTime
        case argueInfo = "argue_info"
        case historyCID, recommendReason, recommendationFeedback, pgcSeasonID, pgcEpisodeID, ugcSeason = "ugc_season"
        case redirectURL = "redirect_url", snakeSeasonID = "season_id", snakeEpisodeID = "ep_id", epid
        case isChargingExclusive, isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isUpowerPreview = "is_upower_preview", isChargeVideo = "is_charge_video"
        case isChargingArc = "is_charging_arc", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = try c.req(.bvid)
        aid = try c.opt(.aid)
        title = try c.req(.title)
        pic = try c.opt(.pic)
        desc = try c.opt(.desc)
        duration = try c.opt(.duration)
        pubdate = try c.opt(.pubdate)
        owner = try c.opt(.owner)
        stat = try c.opt(.stat)
        cid = try c.opt(.cid)
        pages = try c.opt(.pages)
        dimension = try c.opt(.dimension)
        historyResumeTime = try c.opt(.historyResumeTime)
        historyCID = try c.opt(.historyCID)
        recommendReason = try c.opt(.recommendReason)
        recommendationFeedback = try c.opt(.recommendationFeedback)
        ugcSeason = try c.opt(.ugcSeason)
        let redirectURL: String? = try c.opt(.redirectURL)
        let routeEpisodeID = Self.pgcRouteID(from: redirectURL, prefix: "ep")
        let routeSeasonID = Self.pgcRouteID(from: redirectURL, prefix: "ss")
        let rawEpisodeID = (try c.opt(.pgcEpisodeID)) ?? c.lossyInt(.snakeEpisodeID, .epid) ?? routeEpisodeID
        pgcEpisodeID = (rawEpisodeID ?? 0) > 0 ? rawEpisodeID : nil
        let isBangumiRedirect = redirectURL?.lowercased().contains("/bangumi/play/") == true
        let explicitSeasonID: Int? = try c.opt(.pgcSeasonID)
        let fallbackPGCSeasonID: Int? = (ugcSeason == nil && (isBangumiRedirect || pgcEpisodeID != nil))
            ? (routeSeasonID ?? c.lossyInt(.snakeSeasonID))
            : nil
        let rawSeasonID = explicitSeasonID ?? fallbackPGCSeasonID
        pgcSeasonID = (rawSeasonID ?? 0) > 0 ? rawSeasonID : nil
        isChargingExclusive = c.anyTruthy(.isChargingExclusive, .isUpowerExclusive, .isUpowerPlay, .isUpowerPreview,
            .isChargeVideo, .isChargingArc, .chargingPay) || (c.lossyInt(.elecArcType) ?? 0) > 0
            || Self.isChargingBadgeText(recommendReason)
        contentNotice = (try? c.decodeIfPresent(VideoArgueInfo.self, forKey: .argueInfo))?.message?.trimmedNil
        prefersPGCPlaceholder = false
    }
    init(bvid: String, aid: Int?, title: String, pic: String?, desc: String?, duration: Int?, pubdate: Int?,
        owner: VideoOwner?, stat: VideoStat?, cid: Int?, pages: [VideoPage]?, dimension: VideoDimension?,
        historyResumeTime: TimeInterval? = nil, historyCID: Int? = nil, recommendReason: String? = nil,
        recommendationFeedback: HomeRecommendationFeedbackMetadata? = nil, pgcSeasonID: Int? = nil,
        pgcEpisodeID: Int? = nil, ugcSeason: UgcSeason? = nil, isChargingExclusive: Bool = false,
        contentNotice: String? = nil, prefersPGCPlaceholder: Bool = false) {
        self.contentNotice = contentNotice
        self.prefersPGCPlaceholder = prefersPGCPlaceholder
        self.bvid = bvid
        self.aid = aid
        self.title = title
        self.pic = pic
        self.desc = desc
        self.duration = duration
        self.pubdate = pubdate
        self.owner = owner
        self.stat = stat
        self.cid = cid
        self.pages = pages
        self.dimension = dimension
        self.historyResumeTime = historyResumeTime
        self.historyCID = historyCID
        self.recommendReason = recommendReason
        self.recommendationFeedback = recommendationFeedback
        self.pgcSeasonID = pgcSeasonID
        self.pgcEpisodeID = pgcEpisodeID
        self.ugcSeason = ugcSeason
        self.isChargingExclusive = isChargingExclusive
    }
    nonisolated static func pgcRouteID(from redirectURL: String?, prefix: String) -> Int? {
        guard let raw = redirectURL?.trimmedNil else { return nil }
        let lowered = raw.lowercased()
        guard lowered.contains("/bangumi/play/") || lowered.contains("bilibili://pgc/") else { return nil }
        let needle = "/\(prefix.lowercased())"
        var searchStart = lowered.startIndex
        while let range = lowered.range(of: needle, range: searchStart..<lowered.endIndex) {
            var cursor = range.upperBound
            if cursor < lowered.endIndex, lowered[cursor] == "/" {
                cursor = lowered.index(after: cursor)
            }
            let digitStart = cursor
            while cursor < lowered.endIndex, lowered[cursor].isASCII, lowered[cursor].isNumber {
                cursor = lowered.index(after: cursor)
            }
            if cursor > digitStart, let parsed = Int(lowered[digitStart..<cursor]), parsed > 0 {
                return parsed
            }
            searchStart = range.upperBound
        }
        return nil
    }
    nonisolated static func isChargingBadgeText(_ value: String?) -> Bool {
        guard let lower = value?.trimmedNil?.lowercased() else { return false }
        return lower.contains("充电") || lower.contains("upower") || lower.contains("onlyfans") || lower.contains("动态专属")
    }
    nonisolated func mergingFilledValues(from fullDetail: VideoItem) -> VideoItem {
        let mergedOwner = fullDetail.owner.map { owner?.mergingFilledValues(from: $0) ?? $0 } ?? owner
        let mergedDescription = fullDetail.desc?.trimmedNil != nil ? fullDetail.desc
            : (desc?.trimmedNil != nil ? desc : (fullDetail.desc ?? desc))
        return VideoItem(bvid: fullDetail.bvid.isEmpty ? bvid : fullDetail.bvid, aid: fullDetail.aid ?? aid,
            title: fullDetail.title.isEmpty ? title : fullDetail.title, pic: fullDetail.pic ?? pic,
            desc: mergedDescription, duration: fullDetail.duration ?? duration, pubdate: fullDetail.pubdate ?? pubdate,
            owner: mergedOwner, stat: fullDetail.stat ?? stat, cid: cid ?? fullDetail.cid,
            pages: fullDetail.pages ?? pages, dimension: fullDetail.dimension ?? dimension,
            historyResumeTime: historyResumeTime ?? fullDetail.historyResumeTime,
            historyCID: historyCID ?? fullDetail.historyCID,
            recommendReason: recommendReason ?? fullDetail.recommendReason,
            recommendationFeedback: recommendationFeedback ?? fullDetail.recommendationFeedback,
            pgcSeasonID: pgcSeasonID ?? fullDetail.pgcSeasonID, pgcEpisodeID: pgcEpisodeID ?? fullDetail.pgcEpisodeID,
            ugcSeason: fullDetail.ugcSeason ?? ugcSeason,
            isChargingExclusive: isChargingExclusive || fullDetail.isChargingExclusive,
            contentNotice: fullDetail.contentNotice ?? contentNotice,
            prefersPGCPlaceholder: fullDetail.prefersPGCPlaceholder)
    }
    nonisolated var isPGCEpisode: Bool {
        if (pgcEpisodeID ?? 0) > 0 || (pgcSeasonID ?? 0) > 0 { return true }
        return bvid.hasPrefix("ep") && Int(bvid.dropFirst(2)) != nil
    }
    nonisolated var usesPGCPlaceholderPresentation: Bool {
        isPGCEpisode || prefersPGCPlaceholder
    }
    nonisolated static func matchesPGCHistoryHint(badge: String?, ownerName: String?) -> Bool {
        if let badge = badge?.trimmedNil,
            ["番剧", "国创", "纪录片", "电影", "电视剧", "综艺"].contains(badge)
        {
            return true
        }
        if let ownerName = ownerName?.trimmedNil,
            ["哔哩哔哩番剧", "哔哩哔哩国创", "哔哩哔哩电影", "哔哩哔哩纪录片", "哔哩哔哩电视剧", "哔哩哔哩综艺", "哔哩哔哩番剧出差"]
                .contains(ownerName)
        {
            return true
        }
        return false
    }
    nonisolated func updatingInteractionCounts(likeDelta: Int = 0, coinDelta: Int = 0, favoriteDelta: Int = 0) -> VideoItem {
        guard likeDelta != 0 || coinDelta != 0 || favoriteDelta != 0, let stat else { return self }
        let updatedStat = stat.updatingInteractionCounts(
            likeDelta: likeDelta, coinDelta: coinDelta, favoriteDelta: favoriteDelta)
        guard updatedStat != stat else { return self }
        return updatingStat(updatedStat)
    }
    nonisolated func updatingStat(_ updatedStat: VideoStat?) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: aid, title: title, pic: pic, desc: desc, duration: duration, pubdate: pubdate,
            owner: owner, stat: updatedStat, cid: cid, pages: pages, dimension: dimension,
            historyResumeTime: historyResumeTime, historyCID: historyCID, recommendReason: recommendReason,
            recommendationFeedback: recommendationFeedback, pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID,
            ugcSeason: ugcSeason, isChargingExclusive: isChargingExclusive, contentNotice: contentNotice,
            prefersPGCPlaceholder: prefersPGCPlaceholder)
    }
}

/// `argue_info` of the view API: the notice shown under the title (含AI生成内容, 作者声明, risk warnings).
nonisolated struct VideoArgueInfo: Decodable, Sendable {
    let message: String?
    enum CodingKeys: String, CodingKey { case message = "argue_msg" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
    }
}

nonisolated struct VideoOwner: Hashable, Sendable {
    let mid: Int
    let name: String
    let face: String?
    nonisolated func mergingFilledValues(from richerOwner: VideoOwner) -> VideoOwner {
        let richerName = richerOwner.name.trimmedNil
        let mergedName = (richerName != nil && richerName != "Unknown") ? richerName! : (name.trimmedNil ?? "Unknown")
        return VideoOwner(mid: richerOwner.mid > 0 ? richerOwner.mid : mid, name: mergedName,
            face: richerOwner.face?.trimmedNil ?? face?.trimmedNil)
    }
}

nonisolated extension VideoOwner: Decodable {
    enum CodingKeys: String, CodingKey { case mid, name, face, avatar, faceURL = "face_url" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        name = try c.opt(.name) ?? "Unknown"
        face = try c.firstOpt(.face, .avatar, .faceURL)
    }
}

nonisolated struct VideoStat: Decodable, Hashable, Sendable {
    let view, danmaku, reply, like, coin, favorite: Int?
    init(view: Int?, danmaku: Int? = nil, reply: Int?, like: Int?, coin: Int?, favorite: Int?) {
        self.view = view
        self.danmaku = danmaku
        self.reply = reply
        self.like = like
        self.coin = coin
        self.favorite = favorite
    }
    private enum CodingKeys: String, CodingKey { case view, danmaku, reply, like, coin, favorite }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        view = try c.opt(.view)
        danmaku = Self.parseCoverCount(c.lossyStr(.danmaku))
        reply = try c.opt(.reply)
        like = try c.opt(.like)
        coin = try c.opt(.coin)
        favorite = try c.opt(.favorite)
    }
    static func parseCoverCount(_ text: String?) -> Int? {
        guard let text else { return nil }
        let count = text.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "播放", with: "")
            .replacingOccurrences(of: "弹幕", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if count.hasSuffix("万"), let value = Double(count.dropLast()) { return Int(exactly: (value * 10_000).rounded()) }
        if count.hasSuffix("亿"), let value = Double(count.dropLast()) { return Int(exactly: (value * 100_000_000).rounded()) }
        return Int(count)
    }
    func updatingInteractionCounts(likeDelta: Int = 0, coinDelta: Int = 0, favoriteDelta: Int = 0) -> VideoStat {
        VideoStat(
            view: view,
            danmaku: danmaku,
            reply: reply,
            like: like.map { max(0, $0 + likeDelta) },
            coin: coin.map { max(0, $0 + coinDelta) },
            favorite: favorite.map { max(0, $0 + favoriteDelta) })
    }
}

nonisolated struct VideoPage: Identifiable, Decodable, Hashable {
    var id: Int { cid }
    let cid: Int
    let page: Int?
    let part: String?
    let duration: Int?
    let dimension: VideoDimension?
}

nonisolated struct VideoDimension: Decodable, Hashable {
    let width, height, rotate: Int?
    var aspectRatio: Double? {
        guard var width, var height, width > 0, height > 0 else { return nil }
        let normalizedRotate = abs(rotate ?? 0)
        if normalizedRotate == 1 || normalizedRotate == 90 || normalizedRotate == 270 {
            swap(&width, &height)
        }
        return Double(width) / Double(height)
    }
}

nonisolated struct UgcSeason: Hashable, Sendable {
    let id: Int?
    let title, cover: String?
    let sections: [UgcSeasonSection]?
    var displayTitle: String? { title?.removingHTMLTags().trimmedNil }
    var normalizedCover: String? { cover?.trimmedNil?.normalizedBiliURL() }
    var episodes: [UgcSeasonEpisode] { (sections ?? []).flatMap { $0.episodes ?? [] } }
}

nonisolated extension UgcSeason: Decodable {
    enum CodingKeys: String, CodingKey { case id, title, cover, sections }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        title = c.lossyStr(.title)
        cover = c.lossyStr(.cover)
        sections = c.soft(.sections)
    }
}

nonisolated struct UgcSeasonSection: Decodable, Hashable, Sendable {
    let id: Int?
    let title: String?
    let episodes: [UgcSeasonEpisode]?
    enum CodingKeys: String, CodingKey { case id, title, episodes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        title = c.lossyStr(.title)
        episodes = c.soft(.episodes)
    }
}

nonisolated struct UgcSeasonEpisode: Decodable, Hashable, Sendable {
    let id, aid: Int?
    let bvid: String?
    let cid: Int?
    let title, cover: String?
    let duration, pubdate: Int?
    let dimension: VideoDimension?
    let arc: Arc?
    enum CodingKeys: String, CodingKey { case id, aid, bvid, cid, title, cover, duration, pubdate, dimension, arc }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        aid = c.lossyInt(.aid)
        bvid = c.lossyStr(.bvid)?.emptyToNil
        cid = c.lossyInt(.cid)
        title = c.lossyStr(.title)
        cover = c.lossyStr(.cover)
        duration = c.lossyInt(.duration)
        pubdate = c.lossyInt(.pubdate)
        dimension = c.soft(.dimension)
        arc = c.soft(.arc)
    }
    nonisolated struct Arc: Decodable, Hashable, Sendable {
        let aid: Int?
        let bvid: String?
        let cid: Int?
        let title, pic: String?
        let duration, pubdate: Int?
        enum CodingKeys: String, CodingKey { case aid, bvid, cid, title, pic, duration, pubdate }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            aid = c.lossyInt(.aid)
            bvid = c.lossyStr(.bvid)?.emptyToNil
            cid = c.lossyInt(.cid)
            title = c.lossyStr(.title)
            pic = c.lossyStr(.pic)
            duration = c.lossyInt(.duration)
            pubdate = c.lossyInt(.pubdate)
        }
    }
    var displayTitle: String {
        title?.removingHTMLTags().trimmedNil ?? arc?.title?.removingHTMLTags().trimmedNil ?? ""
    }
    var durationSeconds: Int? {
        guard let seconds = duration ?? arc?.duration, seconds > 0 else { return nil }
        return seconds > 10_000 ? seconds / 1000 : seconds
    }
    var resolvedCover: String? { (cover?.trimmedNil ?? arc?.pic?.trimmedNil)?.normalizedBiliURL() }
    private var resolvedBVID: String? { bvid?.trimmedNil ?? arc?.bvid }
    private var resolvedCID: Int? {
        if let cid, cid > 0 { return cid }
        if let arcCid = arc?.cid, arcCid > 0 { return arcCid }
        return nil
    }
    var isPlayable: Bool { resolvedBVID?.isEmpty == false && (resolvedCID ?? 0) > 0 }
    func videoItem(in season: UgcSeason) -> VideoItem? {
        guard isPlayable, let bvid = resolvedBVID, let cid = resolvedCID else { return nil }
        return VideoItem(
            bvid: bvid, aid: aid ?? arc?.aid, title: displayTitle, pic: resolvedCover ?? season.normalizedCover,
            desc: nil, duration: durationSeconds, pubdate: pubdate ?? arc?.pubdate, owner: nil, stat: nil, cid: cid,
            pages: [VideoPage(cid: cid, page: 1, part: displayTitle, duration: durationSeconds, dimension: dimension)],
            dimension: dimension, ugcSeason: season)
    }
}

nonisolated struct UploaderProfile: Hashable {
    let card: UploaderCard?
    let follower: Int?
    let following: Bool?
    let likeNum, archiveCount: Int?
    nonisolated var visibleFollowerCount: Int? { follower ?? card?.fans }
    nonisolated var visibleFollowingCount: Int? { card?.attention }
    nonisolated var visibleLikeCount: Int? { likeNum ?? card?.likes?.likeNum }
    nonisolated var visibleArchiveCount: Int? { archiveCount }
    nonisolated var hasVisibleStats: Bool {
        visibleFollowerCount != nil || visibleFollowingCount != nil || visibleLikeCount != nil
            || visibleArchiveCount != nil
    }
    nonisolated var hasProfileContent: Bool { hasVisibleStats || card?.hasProfileContent == true || following != nil }
    func merged(with other: UploaderProfile?) -> UploaderProfile {
        guard let other else { return self }
        return UploaderProfile(card: card?.merged(with: other.card) ?? other.card,
            follower: other.follower ?? follower, following: other.following ?? following,
            likeNum: other.likeNum ?? likeNum, archiveCount: other.archiveCount ?? archiveCount)
    }
}

nonisolated extension UploaderProfile: Decodable {
    enum CodingKeys: String, CodingKey {
        case card, follower, following, fans, relation, likes, archive, isFollowed = "is_followed"
        case likeNum = "like_num", archiveCount = "archive_count"
    }
    init(from card: UploaderCard, archiveCount: Int? = nil) {
        self.init(card: card, follower: card.fans, following: card.relation?.isFollowing, likeNum: card.likes?.likeNum,
            archiveCount: archiveCount)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        card = try c.opt(.card) ?? UploaderCard(from: decoder)
        follower = c.lossyInt(.follower, .fans) ?? card?.fans
        following = card?.relation?.isFollowing ?? (c.soft(.relation) as UploaderRelationState?)?.isFollowing
            ?? c.lossyBool(.isFollowed, .following)
        let likes: UploaderLikes? = try c.opt(.likes)
        likeNum = c.lossyInt(.likeNum) ?? likes?.likeNum ?? card?.likes?.likeNum
        let archive: UploaderArchiveStats? = try c.opt(.archive)
        archiveCount = c.lossyInt(.archiveCount) ?? archive?.count
    }
}

nonisolated struct UploaderViewerRelation: Decodable, Hashable {
    let following: Bool?
    enum CodingKeys: String, CodingKey { case attribute, special }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let attribute = c.lossyInt(.attribute) {
            following = attribute > 0 && attribute != 128
        } else if let special = c.lossyInt(.special) {
            following = special > 0
        } else { following = nil }
    }
    nonisolated var profilePatch: UploaderProfile {
        UploaderProfile(card: nil, follower: nil, following: following, likeNum: nil, archiveCount: nil)
    }
}

nonisolated struct UploaderCard: Decodable, Hashable {
    let mid: Int?
    let name, face, sign: String?
    let fans, attention: Int?
    let relation: UploaderRelationState?
    let likes: UploaderLikes?
    enum CodingKeys: String, CodingKey { case mid, name, face, sign, fans, attention, friend, relation, likes }
    init(mid: Int?, name: String?, face: String?, sign: String?, fans: Int?, attention: Int?,
        relation: UploaderRelationState? = nil, likes: UploaderLikes? = nil) {
        self.mid = mid
        self.name = name
        self.face = face
        self.sign = sign
        self.fans = fans
        self.attention = attention
        self.relation = relation
        self.likes = likes
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid)
        name = try c.opt(.name)
        face = try c.opt(.face)
        sign = try c.opt(.sign)
        fans = c.lossyInt(.fans)
        attention = c.lossyInt(.attention, .friend)
        relation = try c.opt(.relation)
        likes = try c.opt(.likes)
    }
    func merged(with other: UploaderCard?) -> UploaderCard {
        guard let other else { return self }
        return UploaderCard(mid: mid ?? other.mid, name: name ?? other.name, face: face ?? other.face,
            sign: sign ?? other.sign, fans: other.fans ?? fans, attention: other.attention ?? attention,
            relation: other.relation ?? relation, likes: other.likes ?? likes)
    }
    nonisolated var hasProfileContent: Bool {
        mid != nil || name?.isEmpty == false || face?.isEmpty == false || sign?.isEmpty == false || fans != nil
            || attention != nil || relation != nil || likes?.likeNum != nil
    }
}

nonisolated struct UploaderRelationState: Decodable, Hashable {
    let isFollowing, isFollowedByUploader: Bool?
    let status, attribute: Int?
    enum CodingKeys: String, CodingKey { case isFollow = "is_follow", isFollowed = "is_followed", status, attribute }
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let value = try? single.decode(Int.self) {
                isFollowing = value > 0 && value != 128
                isFollowedByUploader = nil
                status = value
                attribute = nil
                return
            }
            if let value = try? single.decode(Bool.self) {
                isFollowing = value
                isFollowedByUploader = nil
                status = nil
                attribute = nil
                return
            }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.lossyInt(.status)
        attribute = c.lossyInt(.attribute)
        isFollowedByUploader = c.lossyBool(.isFollowed)
        if let isFollow = c.lossyBool(.isFollow) {
            isFollowing = isFollow
        } else if let v = status ?? attribute {
            isFollowing = v > 0 && v != 128
        } else { isFollowing = isFollowedByUploader }
    }
}

nonisolated struct UploaderLikes: Hashable {
    let likeNum: Int?
}

nonisolated extension UploaderLikes: Decodable {
    enum CodingKeys: String, CodingKey { case likeNum = "like_num", count, likes }
    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(Int.self) {
            likeNum = value
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        likeNum = c.lossyInt(.likeNum, .count, .likes)
    }
}

nonisolated struct UploaderArchiveStats: Decodable, Hashable {
    let count: Int?
    enum CodingKeys: String, CodingKey { case count, item, items, archiveCount = "archive_count" }
    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(Int.self) {
            count = value
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let list: [DynamicJSONValue]? = c.soft(.item, .items)
        count = c.lossyInt(.count, .archiveCount) ?? list?.count
    }
}

nonisolated struct UploaderRelationStat: Decodable, Hashable {
    let following, follower: Int?
    enum CodingKeys: String, CodingKey { case following, follower }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        following = c.lossyInt(.following)
        follower = c.lossyInt(.follower)
    }
    nonisolated var profilePatch: UploaderProfile {
        UploaderProfile(
            card: UploaderCard(mid: nil, name: nil, face: nil, sign: nil, fans: follower, attention: following),
            follower: follower, following: nil, likeNum: nil, archiveCount: nil)
    }
}

nonisolated struct UploaderUpStat: Decodable, Hashable {
    let likes, archiveCount: Int?
    enum CodingKeys: String, CodingKey {
        case likes, like, archive, likeNum = "like_num", archiveCount = "archive_count"
    }
    enum ArchiveCodingKeys: String, CodingKey { case count }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        likes = c.lossyInt(.likes, .like, .likeNum)
        let nested = try? c.nestedContainer(keyedBy: ArchiveCodingKeys.self, forKey: .archive)
        archiveCount = c.lossyInt(.archiveCount) ?? nested?.lossyInt(.count) ?? c.soft(.archive)
    }
    nonisolated var profilePatch: UploaderProfile {
        UploaderProfile(card: nil, follower: nil, following: nil, likeNum: likes, archiveCount: archiveCount)
    }
}

nonisolated struct UploaderVideoData: Decodable {
    let list: UploaderVideoList?
    let page: UploaderVideoPageInfo?
}

nonisolated struct UploaderVideoList: Decodable { let vlist: [UploaderVideoItem]? }

nonisolated struct UploaderVideoPageInfo: Decodable, Hashable {
    let count: Int?
    enum CodingKeys: String, CodingKey { case count }
    init(from decoder: Decoder) throws { count = try decoder.container(keyedBy: CodingKeys.self).lossyInt(.count) }
}

nonisolated struct UploaderVideoPageResult: Hashable, Sendable {
    let videos: [VideoItem]
    let totalCount: Int?
    let hasMore: Bool
    let nextCursor: UploaderVideoPageCursor?
}

nonisolated struct UploaderVideoPageCursor: Hashable, Sendable {
    let aid: String?
    let next: Int?
    var isEmpty: Bool { (aid?.isEmpty ?? true) && next == nil }
}

nonisolated struct UploaderAppArchiveData: Decodable {
    let count: Int?
    let item: [UploaderAppArchiveItem]?
    let hasNext: Bool?
    let next: Int?
    enum CodingKeys: String, CodingKey { case count, item, next, hasNext = "has_next" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        item = try c.opt(.item)
        hasNext = c.lossyBool(.hasNext)
        next = c.lossyInt(.next)
    }
    nonisolated func pageCursor() -> UploaderVideoPageCursor? {
        let cursor = UploaderVideoPageCursor(aid: item?.last?.param, next: next)
        return cursor.isEmpty ? nil : cursor
    }
}

nonisolated private func parseColonDurationSeconds(_ value: String?) -> Int? {
    guard let value, !value.isEmpty else { return nil }
    let parts = value.split(separator: ":").compactMap { Int($0) }
    if parts.count == 2 { return parts[0] * 60 + parts[1] }
    if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
    return nil
}

nonisolated struct UploaderAppArchiveItem: Decodable, Hashable {
    let title: String
    let cover, param, uri, bvid: String?
    let cid, duration: Int?
    let length, author: String?
    let play, danmaku, pubdate: Int?
    let isChargingExclusive: Bool
    enum CodingKeys: String, CodingKey {
        case title, cover, param, uri, bvid, duration, length, author, play, danmaku, ctime, pubdate, badge
        case cid = "first_cid", publishTime = "publish_time", isUpowerExclusive = "is_upower_exclusive"
        case isUpowerPlay = "is_upower_play", isChargeVideo = "is_charge_video", isChargingArc = "is_charging_arc"
        case chargingPay = "charging_pay", elecArcType = "elec_arc_type"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.lossyStr(.title) ?? "Untitled"
        cover = c.lossyStr(.cover)
        param = c.lossyStr(.param)
        uri = c.lossyStr(.uri)
        bvid = c.lossyStr(.bvid)
        cid = c.lossyInt(.cid)
        length = c.lossyStr(.length)
        duration = c.lossyInt(.duration) ?? parseColonDurationSeconds(length)
        author = c.lossyStr(.author)
        play = c.lossyInt(.play)
        danmaku = c.lossyInt(.danmaku)
        pubdate = c.lossyInt(.pubdate, .publishTime, .ctime)
        isChargingExclusive = c.anyTruthy(
            .isUpowerExclusive, .isUpowerPlay, .isChargeVideo, .isChargingArc, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0 || VideoItem.isChargingBadgeText(c.lossyStr(.badge))
    }
    func asVideoItem(defaultMID: Int) -> VideoItem? {
        let aid = param.flatMap(Int.init)
        let resolvedBVID = (bvid?.emptyToNil).map(BiliVideoID.canonicalPlayableID)
            ?? BiliVideoID.extractBVID(from: uri) ?? ((aid ?? 0) > 0 ? (BiliVideoID.avToBV(aid!) ?? "av\(aid!)") : "")
        guard !resolvedBVID.isEmpty else { return nil }
        return VideoItem(bvid: resolvedBVID, aid: aid, title: title, pic: cover?.normalizedBiliURL(), desc: nil,
            duration: duration, pubdate: pubdate, owner: VideoOwner(mid: defaultMID, name: author ?? "", face: nil),
            stat: VideoStat(view: play, danmaku: danmaku, reply: nil, like: nil, coin: nil, favorite: nil), cid: cid,
            pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct UploaderVideoItem: Decodable, Hashable {
    let bvid: String
    let aid: Int?
    let author: String?
    let mid: Int?
    let title: String
    let pic, description, length: String?
    let pubdate, play, comment, danmaku: Int?
    let isChargingExclusive: Bool
    enum CodingKeys: String, CodingKey {
        case bvid, aid, author, mid, title, pic, description, length, pubdate, created, ctime, play, comment, badge
        case videoReview = "video_review", isChargingArc = "is_charging_arc"
        case isUpowerExclusive = "is_upower_exclusive", isChargeVideo = "is_charge_video"
        case chargingPay = "charging_pay", elecArcType = "elec_arc_type"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = try c.opt(.bvid) ?? ""
        aid = c.lossyInt(.aid)
        author = try c.opt(.author)
        mid = c.lossyInt(.mid)
        title = try c.opt(.title) ?? "Untitled"
        pic = try c.opt(.pic)
        description = try c.opt(.description)
        length = try c.opt(.length)
        pubdate = c.lossyInt(.pubdate, .created, .ctime)
        play = c.lossyInt(.play)
        comment = c.lossyInt(.comment)
        danmaku = c.lossyInt(.videoReview)
        isChargingExclusive = c.anyTruthy(.isChargingArc, .isUpowerExclusive, .isChargeVideo, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0 || VideoItem.isChargingBadgeText(c.lossyStr(.badge))
    }
    func asVideoItem(defaultMID: Int) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: aid, title: title, pic: pic?.normalizedBiliURL(), desc: description,
            duration: length.map { parseColonDurationSeconds($0) ?? 0 }, pubdate: pubdate,
            owner: VideoOwner(mid: mid ?? defaultMID, name: author ?? "", face: nil),
            stat: VideoStat(view: play, danmaku: danmaku, reply: comment, like: nil, coin: nil, favorite: nil),
            cid: nil, pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct AppRecommendNextIndexResult: Hashable, Sendable {
    let value: Int?
    let source: String?
}

nonisolated struct RecommendFeedData: Decodable, Sendable {
    let item, items: [RecommendFeedItem]?
    let config: RecommendFeedConfig?
    nonisolated var feedItems: [RecommendFeedItem] { item ?? items ?? [] }
    nonisolated func appNextIndexResult(after requestedIndex: Int) -> AppRecommendNextIndexResult {
        if let configIndex = config?.preferredNextIndex { return configIndex }
        if let lastIndex = feedItems.compactMap(\.idx).filter({ $0 > 0 }).last {
            return AppRecommendNextIndexResult(value: lastIndex, source: "item.idx")
        }
        guard !feedItems.isEmpty else { return AppRecommendNextIndexResult(value: nil, source: nil) }
        return AppRecommendNextIndexResult(value: requestedIndex + 1, source: "synthetic")
    }
}

nonisolated struct RecommendFeedConfig: Decodable, Hashable, Sendable {
    let idx, nextIdx, nextIndex, freshIdx, feedIdx, offset: Int?
    nonisolated var preferredNextIndex: AppRecommendNextIndexResult? {
        [
            (idx, "config.idx"), (nextIdx, "config.next_idx"), (nextIndex, "config.next_index"),
            (freshIdx, "config.fresh_idx"), (feedIdx, "config.feed_idx"), (offset, "config.offset"),
        ].compactMap { value, source in
            (value ?? 0) > 0 ? AppRecommendNextIndexResult(value: value, source: source) : nil
        }.first
    }
    enum CodingKeys: String, CodingKey {
        case idx, offset, nextIdx = "next_idx", nextIndex = "next_index", freshIdx = "fresh_idx"
        case freshIndex = "fresh_index", feedIdx = "feed_idx", feedIndex = "feed_index"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idx = c.lossyInt(.idx)
        nextIdx = c.lossyInt(.nextIdx)
        nextIndex = c.lossyInt(.nextIndex)
        freshIdx = c.lossyInt(.freshIdx, .freshIndex)
        feedIdx = c.lossyInt(.feedIdx, .feedIndex)
        offset = c.lossyInt(.offset)
    }
}

nonisolated struct RecommendFeedReason: Decodable, Hashable, Sendable {
    let content: String?
    enum CodingKeys: String, CodingKey { case content, text, reason }
    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self) {
            content = value
            return
        }
        content = (try? decoder.container(keyedBy: CodingKeys.self))?.lossyStr(.content, .text, .reason)
    }
}

nonisolated struct RecommendFeedItem: Identifiable, Decodable, Hashable, Sendable {
    nonisolated var id: String { bvid ?? String(aid ?? 0) }
    let idValue, aid: Int?
    let bvid: String?
    let cid: Int?
    let title, pic, cover, uri, param, goto, cardGoto: String?
    let duration, pubdate, idx: Int?
    let owner, ownerInfo: VideoOwner?
    let args: RecommendFeedItemArgs?
    let descButton: RecommendFeedDescButton?
    let desc: String?
    let recommendReason, bottomRecommendReason, topRecommendReason, recommendReasonStyle: RecommendFeedReason?
    let bottomRecommendReasonStyle, topRecommendReasonStyle: RecommendFeedReason?
    let stat: VideoStat?
    let dimension: VideoDimension?
    let threePointV2: [RecommendationThreePoint]?
    let isChargingExclusive: Bool
    nonisolated var resolvedCardKind: String { goto ?? cardGoto ?? "-" }
    nonisolated var isVideoCard: Bool {
        let target = goto ?? cardGoto
        return target == nil || target == "av" || target == "video"
    }
    enum CodingKeys: String, CodingKey {
        case aid, bvid, cid, title, pic, cover, uri, param, goto, idx, duration, pubdate, ctime, owner, args, desc
        case stat, dimension, badge, threePointV2 = "three_point_v2", idValue = "id", cardGoto = "card_goto"
        case ownerInfo = "owner_info", descButton = "desc_button", recommendReason = "rcmd_reason"
        case bottomRecommendReason = "bottom_rcmd_reason", topRecommendReason = "top_rcmd_reason"
        case recommendReasonStyle = "rcmd_reason_style", bottomRecommendReasonStyle = "bottom_rcmd_reason_style"
        case topRecommendReasonStyle = "top_rcmd_reason_style", badgeStyle = "badge_style", coverBadge = "cover_badge"
        case coverLeftBadge = "cover_left_badge", coverRightBadge = "cover_right_badge"
        case isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isUpowerPreview = "is_upower_preview", isChargeVideo = "is_charge_video"
        case isChargingArc = "is_charging_arc", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
        case pubDate = "pub_date", publishTime = "publish_time", coverLeftText1 = "cover_left_text_1"
        case coverLeftText2 = "cover_left_text_2", coverRightText = "cover_right_text", playerArgs = "player_args"
    }
    enum PlayerArgsCodingKeys: String, CodingKey {
        case aid, cid, duration, isUpowerExclusive = "is_upower_exclusive"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pa = try? c.nestedContainer(keyedBy: PlayerArgsCodingKeys.self, forKey: .playerArgs)
        idValue = c.lossyInt(.idValue)
        aid = c.lossyInt(.aid) ?? pa?.lossyInt(.aid) ?? c.lossyInt(.param)
        bvid = c.lossyStr(.bvid)
        cid = c.lossyInt(.cid) ?? pa?.lossyInt(.cid)
        title = c.lossyStr(.title)
        pic = c.lossyStr(.pic)
        cover = c.lossyStr(.cover)
        uri = c.lossyStr(.uri)
        param = c.lossyStr(.param)
        goto = c.lossyStr(.goto)
        cardGoto = c.lossyStr(.cardGoto)
        idx = c.lossyInt(.idx)
        duration = c.lossyInt(.duration) ?? pa?.lossyInt(.duration)
            ?? parseColonDurationSeconds(c.lossyStr(.coverRightText))
        pubdate = c.lossyInt(.pubdate, .pubDate, .publishTime, .ctime)
        owner = try c.opt(.owner)
        ownerInfo = try c.opt(.ownerInfo)
        args = try c.opt(.args)
        descButton = try c.opt(.descButton)
        desc = c.lossyStr(.desc)
        recommendReason = try c.opt(.recommendReason)
        bottomRecommendReason = try c.opt(.bottomRecommendReason)
        topRecommendReason = try c.opt(.topRecommendReason)
        recommendReasonStyle = try c.opt(.recommendReasonStyle)
        bottomRecommendReasonStyle = try c.opt(.bottomRecommendReasonStyle)
        topRecommendReasonStyle = try c.opt(.topRecommendReasonStyle)
        let stats: VideoStat? = try c.opt(.stat)
        let view = stats?.view ?? VideoStat.parseCoverCount(c.lossyStr(.coverLeftText1))
        let danmaku = stats?.danmaku ?? VideoStat.parseCoverCount(c.lossyStr(.coverLeftText2))
        stat = (stats != nil || view != nil || danmaku != nil)
            ? VideoStat(view: view, danmaku: danmaku, reply: stats?.reply, like: stats?.like, coin: stats?.coin,
                favorite: stats?.favorite) : nil
        dimension = try c.opt(.dimension)
        threePointV2 = try c.opt(.threePointV2)
        let badgeStyle: RecommendFeedReason? = c.soft(.badgeStyle)
        let badgeTexts: [String?] = [c.lossyStr(.badge), badgeStyle?.content, c.lossyStr(.coverBadge),
            c.lossyStr(.coverLeftBadge), c.lossyStr(.coverRightBadge), recommendReason?.content,
            bottomRecommendReason?.content, topRecommendReason?.content, recommendReasonStyle?.content,
            bottomRecommendReasonStyle?.content, topRecommendReasonStyle?.content]
        isChargingExclusive = c.anyTruthy(
            .isUpowerExclusive, .isUpowerPlay, .isUpowerPreview, .isChargeVideo, .isChargingArc, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0 || (pa?.anyTruthy(.isUpowerExclusive) ?? false)
            || badgeTexts.contains(where: VideoItem.isChargingBadgeText)
    }
    nonisolated func asVideoItem() -> VideoItem? {
        guard isVideoCard, let title else { return nil }
        let resolvedBVID: String? =
            if let bvid, !bvid.isEmpty { BiliVideoID.canonicalPlayableID(bvid) }
            else if let extracted = BiliVideoID.extractBVID(from: uri) { extracted }
            else if let aid = idValue ?? aid, aid > 0 { BiliVideoID.avToBV(aid) ?? "av\(aid)" }
            else { nil }
        guard let resolvedBVID else { return nil }
        let owners = [owner, ownerInfo, args?.owner, descButton?.owner].compactMap { $0 }
        let mergedOwner = owners.isEmpty ? nil : VideoOwner(
            mid: owners.first { $0.mid > 0 }?.mid ?? 0,
            name: owners.compactMap { $0.name.trimmedNil }.first { $0 != "Unknown" } ?? "Unknown",
            face: owners.compactMap { $0.face?.trimmedNil }.first)
        let feedback: HomeRecommendationFeedbackMetadata? = {
            guard let points = threePointV2, !points.isEmpty, let target = cardGoto ?? goto,
                let id = param.flatMap(Int.init) ?? idValue ?? aid, id > 0
            else { return nil }
            return HomeRecommendationFeedbackMetadata(goto: target, targetID: id, threePointV2: points)
        }()
        let reason = [
            recommendReason?.content, bottomRecommendReason?.content, topRecommendReason?.content,
            recommendReasonStyle?.content, bottomRecommendReasonStyle?.content, topRecommendReasonStyle?.content,
        ].compactMap { $0?.trimmedNil }.first { $0 != "已关注" && $0 != "新关注" }
        return VideoItem(bvid: resolvedBVID, aid: idValue ?? aid, title: title,
            pic: (pic ?? cover)?.normalizedBiliURL(), desc: desc, duration: duration, pubdate: pubdate,
            owner: mergedOwner, stat: stat, cid: cid, pages: nil, dimension: dimension, recommendReason: reason,
            recommendationFeedback: feedback, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct RecommendFeedItemArgs: Decodable, Hashable, Sendable {
    let upID: Int?
    let upName, upFace: String?
    enum CodingKeys: String, CodingKey {
        case mid, uid, uname, name, author, face, avatar, upID = "up_id", upMID = "up_mid", upName = "up_name"
        case upFace = "up_face"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upID = c.lossyInt(.upID, .upMID, .mid, .uid)
        upName = c.lossyStr(.upName, .uname, .name, .author)
        upFace = c.lossyStr(.upFace, .face, .avatar)
    }
    nonisolated var owner: VideoOwner? {
        guard upID != nil || upName != nil || upFace != nil else { return nil }
        return VideoOwner(mid: upID ?? 0, name: upName?.trimmedNil ?? "Unknown", face: upFace?.normalizedBiliURL())
    }
}

nonisolated struct StoryFeedData: Decodable, Sendable {
    let items: [StoryFeedItem]?
}

nonisolated struct StoryFeedPlayerArgs: Decodable, Hashable, Sendable {
    let aid, cid: Int?
    let type: String?
    enum CodingKeys: String, CodingKey { case aid, cid, type }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aid = c.lossyInt(.aid)
        cid = c.lossyInt(.cid)
        type = c.lossyStr(.type)
    }
}

nonisolated struct StoryFeedItem: Decodable, Hashable, Sendable {
    let bvid, param, goto, cardGoto, title, cover, desc: String?
    let duration, pubdate, idx, displayID: Int?
    let owner: VideoOwner?
    let stat: VideoStat?
    let dimension: VideoDimension?
    let playerArgs: StoryFeedPlayerArgs?
    let hasAdInfo: Bool
    let isChargingExclusive: Bool

    enum CodingKeys: String, CodingKey {
        case bvid, param, goto, title, cover, desc, duration, pubdate, idx, owner, stat, dimension
        case cardGoto = "card_goto", displayID = "display_id", playerArgs = "player_args", adInfo = "ad_info"
        case isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isUpowerPreview = "is_upower_preview", isChargeVideo = "is_charge_video"
        case isChargingArc = "is_charging_arc", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = c.lossyStr(.bvid)
        param = c.lossyStr(.param)
        goto = c.lossyStr(.goto)
        cardGoto = c.lossyStr(.cardGoto)
        title = c.lossyStr(.title)
        cover = c.lossyStr(.cover)
        desc = c.lossyStr(.desc)
        duration = c.lossyInt(.duration)
        pubdate = c.lossyInt(.pubdate)
        idx = c.lossyInt(.idx)
        displayID = c.lossyInt(.displayID)
        owner = try c.opt(.owner)
        stat = try c.opt(.stat)
        dimension = try c.opt(.dimension)
        playerArgs = try c.opt(.playerArgs)
        if c.contains(.adInfo) {
            hasAdInfo = (try? c.decodeNil(forKey: .adInfo)) == false
        } else {
            hasAdInfo = false
        }
        isChargingExclusive = c.anyTruthy(
            .isUpowerExclusive, .isUpowerPlay, .isUpowerPreview, .isChargeVideo, .isChargingArc, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0
    }

    nonisolated var resolvedCardKind: String {
        (cardGoto ?? goto ?? "").lowercased()
    }

    nonisolated var isOrganicVideoCard: Bool {
        guard !hasAdInfo else { return false }
        let blockedTokens = ["ad", "live", "ogv", "pgc", "bangumi", "web", "game", "cm"]
        for rawKind in [goto?.lowercased(), cardGoto?.lowercased()].compactMap({ $0 }) {
            if blockedTokens.contains(where: { rawKind == $0 || rawKind.contains("_\($0)") || rawKind.contains("\($0)_") }) {
                return false
            }
        }
        let kind = resolvedCardKind
        guard kind == "vertical_av" || kind == "av" || kind == "video" else { return false }
        if let playerType = playerArgs?.type?.lowercased(), !playerType.isEmpty, playerType != "av" {
            return false
        }
        return true
    }

    nonisolated func asVideoItem() -> VideoItem? {
        guard isOrganicVideoCard,
            let rawBVID = bvid?.trimmedNil, !rawBVID.isEmpty,
            let bvid = BiliVideoID.canonicalPlayableID(rawBVID) ?? (!rawBVID.isEmpty ? rawBVID : nil),
            let title = title?.trimmedNil, !title.isEmpty
        else { return nil }
        let resolvedAID = playerArgs?.aid ?? param.flatMap { Int($0) }
        return VideoItem(
            bvid: bvid, aid: resolvedAID, title: title, pic: cover?.trimmedNil?.normalizedBiliURL(),
            desc: desc?.trimmedNil, duration: duration, pubdate: pubdate, owner: owner, stat: stat,
            cid: playerArgs?.cid, pages: nil, dimension: dimension, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct RecommendFeedDescButton: Decodable, Hashable, Sendable {
    let text, uri: String?
    enum CodingKeys: String, CodingKey { case text, uri }
    nonisolated var owner: VideoOwner? {
        let trimmedName = text?.trimmedNil
        let mid = Self.mid(from: uri)
        guard mid != nil || trimmedName != nil else { return nil }
        return VideoOwner(mid: mid ?? 0, name: trimmedName ?? "Unknown", face: nil)
    }
    private nonisolated static func mid(from uri: String?) -> Int? {
        guard let uri, !uri.isEmpty else { return nil }
        for prefix in ["space/", "vmid="] {
            if let value = firstUnsignedInteger(after: prefix, in: uri) { return value }
        }
        return nil
    }
    private nonisolated static func firstUnsignedInteger(after prefix: String, in text: String) -> Int? {
        var searchStart = text.startIndex
        while let prefixRange = text.range(of: prefix, range: searchStart..<text.endIndex) {
            var digitEnd = prefixRange.upperBound
            while digitEnd < text.endIndex, text[digitEnd].isASCII, text[digitEnd].isNumber {
                digitEnd = text.index(after: digitEnd)
            }
            if digitEnd > prefixRange.upperBound, let parsed = Int(text[prefixRange.upperBound..<digitEnd]) {
                return parsed
            }
            searchStart = prefixRange.upperBound
        }
        return nil
    }
}

nonisolated struct PlayURLData: Decodable, Sendable {
    let code: Int?
    let message: String?
    let durl: [PlayDURL]?
    let dash: DASHInfo?
    let quality: Int?
    let acceptQuality: [Int]?
    let acceptDescription: [String]?
    let supportFormats: [PlaySupportFormat]?
    let lastPlayTime: TimeInterval?
    let lastPlayCID: Int?
    var verifiedUnavailableAboveQuality: Int? = nil
    enum CodingKeys: String, CodingKey {
        case code, message, durl, dash, quality, acceptQuality = "accept_quality"
        case acceptDescription = "accept_description", supportFormats = "support_formats"
        case lastPlayTime = "last_play_time", lastPlayCID = "last_play_cid"
    }
    nonisolated func withVerifiedUnavailableAboveQuality(_ maxQuality: Int) -> PlayURLData {
        var copy = self
        copy.verifiedUnavailableAboveQuality =
            verifiedUnavailableAboveQuality.map { min($0, maxQuality) } ?? maxQuality
        return copy
    }
    nonisolated func mergingPlayableStreams(from other: PlayURLData) -> PlayURLData {
        var merged = PlayURLData(code: code ?? other.code, message: message ?? other.message, durl: durl ?? other.durl,
            dash: dash?.mergingStreams(from: other.dash) ?? other.dash,
            quality: durl == nil && other.durl != nil ? (other.quality ?? quality) : (quality ?? other.quality),
            acceptQuality: mergedQualities(primary: acceptQuality, secondary: other.acceptQuality),
            acceptDescription: mergedDescriptions(metadata: other),
            supportFormats: mergedSupportFormats(primary: supportFormats, secondary: other.supportFormats),
            lastPlayTime: lastPlayTime ?? other.lastPlayTime, lastPlayCID: lastPlayCID ?? other.lastPlayCID)
        let mergedHighest = merged.highestPlayableQuality ?? 0
        if let ceiling = verifiedUnavailableAboveQuality ?? other.verifiedUnavailableAboveQuality,
            mergedHighest <= ceiling
        {
            merged.verifiedUnavailableAboveQuality = ceiling
        }
        return merged
    }
    nonisolated func removingHistoryMetadata() -> PlayURLData {
        PlayURLData(
            code: code, message: message, durl: durl, dash: dash, quality: quality, acceptQuality: acceptQuality,
            acceptDescription: acceptDescription, supportFormats: supportFormats, lastPlayTime: nil, lastPlayCID: nil,
            verifiedUnavailableAboveQuality: verifiedUnavailableAboveQuality)
    }
    nonisolated func resumeTime(duration: TimeInterval?,
        minimumProgress: TimeInterval = TimeInterval(LibraryStore.defaultPlaybackHistorySyncThresholdSeconds)
    ) -> TimeInterval? {
        guard let lastPlayTime, lastPlayTime > 0 else { return nil }
        let seconds = (duration.map { lastPlayTime <= $0 + 1 } == true) ? lastPlayTime : lastPlayTime / 1000
        guard seconds >= minimumProgress else { return nil }
        if let duration, duration > 0, duration - seconds <= 15 || seconds / duration >= 0.96 { return nil }
        return seconds
    }
    nonisolated var hasPlayableStreamPayload: Bool { playVariants.contains(where: \.isPlayable) }
    nonisolated var hasAnyPlayURLPayload: Bool {
        durl?.contains { $0.playURL != nil } == true
            || dash?.video?.contains { $0.playURL != nil } == true
            || dash?.audio?.contains { $0.playURL != nil } == true
    }
    nonisolated var inferredCIDFromStreamURLs: Int? {
        var candidateStrings = [String]()
        for stream in (dash?.video ?? []) + (dash?.audio ?? []) {
            if !stream.baseURL.isEmpty { candidateStrings.append(stream.baseURL) }
            if let backups = stream.backupURL { candidateStrings.append(contentsOf: backups) }
        }
        for item in durl ?? [] {
            if !item.url.isEmpty { candidateStrings.append(item.url) }
            if let backups = item.backupURL { candidateStrings.append(contentsOf: backups) }
        }
        var resolvedCIDs = Set<Int>()
        for raw in candidateStrings {
            guard let url = URL(string: raw), let cid = Self.inferredCID(fromStreamURL: url) else { continue }
            resolvedCIDs.insert(cid)
            if resolvedCIDs.count > 1 { return nil }
        }
        return resolvedCIDs.first
    }
    nonisolated static func inferredCID(fromStreamURL url: URL) -> Int? {
        let components = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let fileName = components.last, !fileName.isEmpty else { return nil }
        if components.count >= 2 {
            let parent = components[components.count - 2]
            if parent.count >= 4, parent.allSatisfy({ $0.isASCII && $0.isNumber }),
                let cid = Int(parent), cid >= 1_000,
                fileName.hasPrefix("\(parent)-") || fileName.hasPrefix("\(parent)_")
            {
                return cid
            }
        }
        if components.count >= 3,
            components[components.count - 3] == "v1",
            components[components.count - 2] == "resource"
        {
            let digits = fileName.prefix { $0.isASCII && $0.isNumber }
            if digits.count >= 5, let cid = Int(digits), cid >= 10_000 {
                let rest = fileName.dropFirst(digits.count)
                if rest.hasPrefix("-1-") || rest.hasPrefix("_") {
                    let lower = fileName.lowercased()
                    if lower.hasSuffix(".m4s") || lower.hasSuffix(".mp4") || lower.hasSuffix(".flv") {
                        return cid
                    }
                }
            }
        }
        return nil
    }
    nonisolated var rawPlayURLSummary: String {
        let v = dash?.video ?? []
        let a = dash?.audio ?? []
        return "dashVideo=\(v.count) dolby=\(v.filter(\.isDolbyVisionVideoCodec).count)"
            + " hevc=\(v.filter(\.isHEVCVideoCodec).count) av1=\(v.filter(\.isAV1VideoCodec).count)"
            + " avc=\(v.filter(\.isAVCVideoCodec).count) dashAudio=\(a.count)"
            + " aac=\(a.filter(\.isAACAudioCodec).count)"
            + " dolbyAudio=\(a.filter(\.isDolbyCompatibleAudioCodec).count) durl=\(durl?.count ?? 0)"
    }
    nonisolated var highestPlayableQuality: Int { playVariants.filter(\.isPlayable).map(\.quality).max() ?? 0 }
    nonisolated func hasPlayableQuality(_ quality: Int) -> Bool {
        playVariants.contains { $0.satisfiesPreferredQuality(quality) }
    }
    nonisolated func hasMediaPayloadQuality(_ quality: Int) -> Bool {
        playVariants.contains { $0.quality == quality && $0.videoURL != nil && ($0.audioURL != nil
            || $0.videoStream == nil) }
    }
    nonisolated func hasPlayableMediaQuality(_ quality: Int) -> Bool {
        hasPlayableQuality(quality) && hasMediaPayloadQuality(quality)
    }
    nonisolated var advertisedQualities: Set<Int> {
        let explicit = explicitlyAdvertisedQualities
        return explicit.isEmpty ? Set((dash?.video ?? []).compactMap(\.id) + [quality].compactMap { $0 }) : explicit
    }
    nonisolated func hasExplicitlyUnavailableQuality(_ quality: Int) -> Bool {
        let explicit = explicitlyAdvertisedQualities
        return !explicit.isEmpty && !explicit.contains(quality)
    }
    nonisolated private var explicitlyAdvertisedQualities: Set<Int> {
        Set((acceptQuality ?? []) + (supportFormats ?? []).compactMap(\.quality))
    }
    nonisolated func targetQualityAvailabilitySummary(
        _ requestedQuality: Int, cdnPreference: PlaybackCDNPreference = .automatic) -> String {
        func qualityList(_ values: [Int]) -> String {
            var seen = Set<Int>()
            let unique = values.filter { seen.insert($0).inserted }
            return unique.isEmpty ? "-" : unique.map(String.init).joined(separator: ",")
        }
        let allVideoStreams = (dash?.video ?? []).filter { $0.id != nil }
        let visible = allVideoStreams.prefix(8).map { s in
            let codec = s.codecs?.replacingOccurrences(of: " ", with: "") ?? "-"
            let payload = s.playURL(cdnPreference: cdnPreference) == nil ? "noURL" : "url"
            let hw = s.isHardwareDecodingCompatibleVideo ? "hw" : "noHW"
            return "q\(s.id.map(String.init) ?? "-"):\(codec)@\(s.displayFrameRate ?? "?")/\(s.resolutionLabel ?? "?")/\(payload)/\(hw)"
        }
        let omitted = max(allVideoStreams.count - visible.count, 0)
        let dashSummary = visible.isEmpty ? "-" : visible.joined(separator: ",") + (omitted > 0 ? ",+\(omitted)" : "")
        let targetStreams = allVideoStreams.filter { $0.id == requestedQuality }
        let targetRates = targetStreams.compactMap { DASHStream.numericFrameRate(from: $0.frameRate) }
        let isPlayable = hasPlayableMediaQuality(requestedQuality)
        let reason =
            if isPlayable { "playable" }
            else if hasExplicitlyUnavailableQuality(requestedQuality) { "notAdvertised" }
            else if targetStreams.isEmpty { "noVideoStream" }
            else if !targetStreams.contains(where: { $0.playURL(cdnPreference: cdnPreference) != nil }) { "videoURLMissing" }
            else if targetStreams.allSatisfy({ !$0.isHardwareDecodingCompatibleVideo }) { "hardwareFiltered" }
            else if !targetRates.isEmpty && targetRates.allSatisfy({ $0 < 50 }) { "notHighFrameRate" }
            else if targetRates.isEmpty { "frameRateUnknown" }
            else if dash?.bestAudioStream?.playURL(cdnPreference: cdnPreference) == nil { "audioMissing" }
            else { "codecOrPairingFiltered" }
        let accept = qualityList(acceptQuality ?? [])
        let support = qualityList((supportFormats ?? []).compactMap(\.quality))
        return "targetAvailability target=\(requestedQuality) accept=\(accept) support=\(support) dash=\(dashSummary) playable=\(isPlayable ? "yes" : "no") reason=\(reason)"
    }
    nonisolated func shouldRefetchForPreferredQuality(_ quality: Int) -> Bool {
        guard playVariants.contains(where: \.isPlayable), !hasPlayableMediaQuality(quality) else { return false }
        if let verifiedCeiling = verifiedUnavailableAboveQuality, quality > verifiedCeiling {
            return false
        }
        return advertisedQualities.isEmpty || advertisedQualities.contains(quality)
    }
    nonisolated var playVariants: [PlayVariant] { playVariants(cdnPreference: .automatic) }
    nonisolated func playVariants(cdnPreference: PlaybackCDNPreference) -> [PlayVariant] {
        playVariants(cdnPreference: cdnPreference, codecPreference: VideoCodecPreference.stored(),
            requiresHardwareDecode: PlaybackHardwareDecodePolicy.stored(),
            prefersBackupAudioURL: PlaybackAudioURLPolicy.stored())
    }
    nonisolated func playVariants(cdnPreference: PlaybackCDNPreference, codecPreference: VideoCodecPreference,
        requiresHardwareDecode: Bool = PlaybackHardwareDecodePolicy.defaultValue,
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored()) -> [PlayVariant] {
        let bestAudio = dash?.bestAudioStream
        let videosByQuality = Dictionary(grouping: dash?.video ?? [], by: { $0.id ?? 0 })
        let descriptions = Dictionary(uniqueKeysWithValues: zip(acceptQuality ?? [], acceptDescription ?? []))
        let supportByQuality = (supportFormats ?? []).reduce(into: [Int: PlaySupportFormat]()) { result, format in
            if let q = format.quality, result[q] == nil { result[q] = format }
        }
        var orderedQualities = [Int]()
        func appendQuality(_ q: Int?) { if let q, !orderedQualities.contains(q) { orderedQualities.append(q) } }
        supportFormats?.forEach { appendQuality($0.quality) }
        acceptQuality?.forEach(appendQuality)
        dash?.video?.forEach { appendQuality($0.id) }
        if orderedQualities.isEmpty { appendQuality(quality) }
        var variants = [PlayVariant]()
        for q in orderedQualities {
            let support = supportByQuality[q]
            let candidates = (videosByQuality[q] ?? []).filter(\.isHardwareDecodingCompatibleVideo)
            guard let stream = DashStreamDispatcher.selectBestStream(from: candidates, preference: codecPreference),
                let streamURL = stream.playURL(cdnPreference: cdnPreference), let bestAudio,
                let audioURL = bestAudio.playURL(cdnPreference: cdnPreference, prefersBackup: prefersBackupAudioURL)
            else { continue }
            let rawTitle = support?.title ?? descriptions[q]
            variants.append(
                PlayVariant(
                    quality: q, title: rawTitle ?? BiliVideoQuality.title(for: q), videoURL: streamURL,
                        audioURL: audioURL,
                    videoStream: stream, audioStream: bestAudio, codec: stream.codecLabel ?? support?.codecLabel,
                    resolution: stream.resolutionLabel, frameRate: stream.frameRate, bandwidth: stream.bandwidth,
                    isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge))
        }
        if (!requiresHardwareDecode || !variants.contains(where: \.isPlayable)), let durl, !durl.isEmpty {
            let q = quality ?? orderedQualities.first ?? 0
            let support = supportByQuality[q]
            let rawTitle = support?.title ?? descriptions[q]
            let title = rawTitle ?? BiliVideoQuality.title(for: q)
            for item in durl {
                guard let streamURL = item.playURL(cdnPreference: cdnPreference),
                    !variants.contains(where: { $0.videoURL == streamURL })
                else { continue }
                variants.append(
                    PlayVariant(
                        quality: q, title: title, videoURL: streamURL, audioURL: nil, videoStream: nil,
                            audioStream: nil,
                        codec: support?.codecLabel, resolution: nil, frameRate: nil, bandwidth: nil,
                        isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge))
            }
        }
        for q in orderedQualities where q > 0 && !variants.contains(where: { $0.quality == q }) {
            let support = supportByQuality[q]
            let advertised = videosByQuality[q] ?? []
            let rep = DashStreamDispatcher.selectBestStream(
                from: advertised.filter { !requiresHardwareDecode || $0.isHardwareDecodingCompatibleVideo },
                preference: codecPreference)
            let rawTitle = support?.title ?? descriptions[q]
            variants.append(
                PlayVariant(
                    quality: q, title: rawTitle ?? BiliVideoQuality.title(for: q), videoURL: nil, audioURL: nil,
                    videoStream: rep, audioStream: nil, codec: rep?.codecLabel ?? support?.codecLabel,
                    resolution: rep?.resolutionLabel, frameRate: rep?.frameRate, bandwidth: rep?.bandwidth,
                    isHDR: Self.isHDR(quality: q, title: rawTitle), badge: support?.badge,
                    isAvailabilityPending: advertised.isEmpty))
        }
        return variants
    }
    nonisolated func videoListenAudioVariants(cdnPreference: PlaybackCDNPreference,
        prefersBackupAudioURL: Bool = PlaybackAudioURLPolicy.stored()) -> [VideoListenAudioVariant] {
        var seen = Set<String>()
        let preference: PlaybackCDNPreference = prefersBackupAudioURL ? .backupURL : cdnPreference
        return (dash?.audio ?? []).filter(\.isHardwareDecodingCompatibleAudio).compactMap { stream in
            guard let url = stream.playURL(cdnPreference: preference) else { return nil }
            let variant = VideoListenAudioVariant(stream: stream, url: url)
            return seen.insert(variant.id).inserted ? variant : nil
        }.sorted {
            $0.kind.sortRank != $1.kind.sortRank
                ? $0.kind.sortRank < $1.kind.sortRank : ($0.stream.bandwidth ?? 0) > ($1.stream.bandwidth ?? 0)
        }
    }
    nonisolated private static func isHDR(quality: Int, title: String?) -> Bool {
        quality == 129 || quality == 125 || quality == 126 || title?.localizedCaseInsensitiveContains("HDR") == true
            || title?.localizedCaseInsensitiveContains("Vivid") == true || title?.contains("杜比视界") == true
    }
    nonisolated private func mergedQualities(primary: [Int]?, secondary: [Int]?) -> [Int]? {
        var result = [Int]()
        for q in (secondary ?? []) + (primary ?? []) where !result.contains(q) { result.append(q) }
        return result.isEmpty ? nil : result
    }
    nonisolated private func mergedDescriptions(metadata: PlayURLData) -> [String]? {
        let primary = Dictionary(uniqueKeysWithValues: zip(acceptQuality ?? [], acceptDescription ?? []))
        let secondary = Dictionary(uniqueKeysWithValues: zip(metadata.acceptQuality ?? [],
            metadata.acceptDescription ?? []))
        guard let qualities = mergedQualities(primary: acceptQuality, secondary: metadata.acceptQuality) else {
            return acceptDescription ?? metadata.acceptDescription
        }
        return qualities.map { primary[$0] ?? secondary[$0] ?? BiliVideoQuality.title(for: $0) }
    }
    nonisolated private func mergedSupportFormats(primary: [PlaySupportFormat]?, secondary: [PlaySupportFormat]?)
        -> [PlaySupportFormat]? {
        var result = [PlaySupportFormat]()
        for f in (secondary ?? []) + (primary ?? []) {
            if let q = f.quality, !result.contains(where: { $0.quality == q }) { result.append(f) }
        }
        return result.isEmpty ? nil : result
    }
}

nonisolated enum VideoListenAudioKind: String, Hashable, Sendable {
    case lossless, dolby, aac, other
    var sortRank: Int {
        switch self {
        case .lossless: 0
        case .dolby: 1
        case .aac: 2
        case .other: 3
        }
    }
}

nonisolated struct VideoListenAudioVariant: Identifiable, Hashable, Sendable {
    let stream: DASHStream
    let url: URL
    var kind: VideoListenAudioKind {
        if stream.isLosslessAudioCodec { return .lossless }
        if stream.isDolbyCompatibleAudioCodec { return .dolby }
        return stream.isAACAudioCodec ? .aac : .other
    }
    var preferenceKey: String {
        let codec = stream.codecs?.lowercased() ?? "unknown"
        return (stream.id ?? 0) > 0 ? "stream-\(stream.id!)-\(codec)" : "codec-\(codec)"
    }
    var id: String { preferenceKey }
    var title: String {
        switch kind {
        case .lossless: stream.codecLabel ?? "无损音频"
        case .dolby: "杜比音频"
        case .aac: "AAC"
        case .other: stream.codecLabel ?? "音频"
        }
    }
    var subtitle: String { [bitrateTitle, stream.codecs].compactMap { $0?.trimmedNil }.joined(separator: " · ") }
    var systemImage: String {
        switch kind {
        case .lossless: "waveform.circle"
        case .dolby: "dot.radiowaves.left.and.right"
        case .aac: "waveform"
        case .other: "speaker.wave.2"
        }
    }
    var diagnosticSummary: String {
        [title, bitrateTitle, stream.codecs].compactMap { $0?.trimmedNil }.joined(separator: " · ")
    }
    private var bitrateTitle: String? {
        guard let bw = stream.bandwidth, bw > 0 else { return nil }
        return bw >= 1_000_000
            ? "\(BiliFormatters.fixedDecimal(Double(bw) / 1_000_000, fractionDigits: 2)) Mbps"
            : "\(Int((Double(bw) / 1_000).rounded())) kbps"
    }
}

nonisolated struct PlayVariant: Identifiable, Hashable, Sendable {
    nonisolated var id: String { "\(quality)-\(videoURL?.absoluteString ?? "locked")" }
    let quality: Int
    let title: String
    let videoURL, audioURL: URL?
    let videoStream, audioStream: DASHStream?
    let codec, resolution, frameRate: String?
    let bandwidth: Int?
    let isHDR: Bool
    let badge: String?
    let dynamicRangeOverride: BiliVideoDynamicRange?
    let isAvailabilityPending: Bool
    init(quality: Int, title: String, videoURL: URL?, audioURL: URL?, videoStream: DASHStream?,
        audioStream: DASHStream?, codec: String?, resolution: String?, frameRate: String?, bandwidth: Int?,
        isHDR: Bool, badge: String?, dynamicRangeOverride: BiliVideoDynamicRange? = nil,
        isAvailabilityPending: Bool = false) {
        self.quality = quality
        self.title = title
        self.videoURL = videoURL
        self.audioURL = audioURL
        self.videoStream = videoStream
        self.audioStream = audioStream
        self.codec = codec
        self.resolution = resolution
        self.frameRate = frameRate
        self.bandwidth = bandwidth
        self.isHDR = isHDR
        self.badge = badge
        self.dynamicRangeOverride = dynamicRangeOverride
        self.isAvailabilityPending = isAvailabilityPending
    }
    nonisolated var dynamicRange: BiliVideoDynamicRange {
        if let dynamicRangeOverride { return dynamicRangeOverride }
        if quality == 126 || title.contains("杜比视界") { return .dolbyVision }
        if title.localizedCaseInsensitiveContains("HLG") || badge?.localizedCaseInsensitiveContains("HLG") == true {
            return .hlg
        }
        return isHDR ? .hdr10 : .sdr
    }
    nonisolated var isPlayable: Bool { videoURL != nil && isDynamicRangePlaybackCompatible }
    nonisolated var isSelectableFromQualityMenu: Bool { isPlayable || isAvailabilityPending }
    nonisolated var isHardwareDecodingCompatible: Bool {
        guard isDynamicRangePlaybackCompatible, let videoStream, videoStream.isHardwareDecodingCompatibleVideo else {
            return false
        }
        if let audioStream, !audioStream.isHardwareDecodingCompatibleAudio { return false }
        return videoURL != nil
    }
    nonisolated private var isDynamicRangePlaybackCompatible: Bool {
        PlaybackCodecPolicy.canDecode(dynamicRange: dynamicRange)
    }
    nonisolated var isProgressiveFastStart: Bool { audioURL == nil && videoStream == nil }
    nonisolated func satisfiesPreferredQuality(_ preferredQuality: Int) -> Bool {
        guard isPlayable, quality == preferredQuality else { return false }
        guard [116, 74].contains(preferredQuality) else { return true }
        if let frameRate = DASHStream.numericFrameRate(from: frameRate) { return frameRate >= 50 }
        return title.contains("高帧") || title.contains("60") || badge?.contains("高帧") == true || badge?.contains("60") == true
    }
    nonisolated var videoAspectRatio: Double? {
        if let s = videoStream, let w = s.width, let h = s.height, w > 0, h > 0 { return Double(w) / Double(h) }
        guard let parts = resolution?.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "x"),
            parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0
        else { return nil }
        return w / h
    }
    nonisolated var isPortraitVideo: Bool { (videoAspectRatio ?? 1) < 0.9 }
    nonisolated var qualityBadge: String? {
        if quality == 129 || title.localizedCaseInsensitiveContains("Vivid") { return "HDR Vivid" }
        if quality == 126 { return "杜比" }
        return isHDR ? "HDR" : badge?.emptyToNil
    }
    nonisolated var subtitle: String {
        var parts = [resolution, frameRateLabel, bitrateLabel, codec, isHDR ? "HDR" : nil].compactMap { $0 }
        if let badge, !badge.isEmpty, !parts.contains(badge) { parts.append(badge) }
        if !isPlayable, !isAvailabilityPending { parts.append(unavailableReason) }
        return parts.joined(separator: " · ")
    }
    nonisolated var qualityMenuTitle: String {
        let base = BiliVideoQuality.title(for: quality)
        return (!isPlayable && !isAvailabilityPending) ? "\(base)（\(unavailableReason)）" : base
    }
    nonisolated var compactAccessoryTitle: String {
        BiliVideoQuality.compactTitle(for: quality, fallback: title.replacingOccurrences(of: " ", with: ""))
    }
    nonisolated private var unavailableReason: String {
        if videoURL != nil, let reason = PlaybackCodecPolicy.unsupportedDynamicRangeReason(for: dynamicRange) {
            return reason
        }
        if let videoStream, !videoStream.isHardwareDecodingCompatibleVideo { return "当前设备暂不可播" }
        return "需要登录或权限"
    }
    nonisolated private var frameRateLabel: String? {
        if let display = DASHStream.displayFrameRate(from: frameRate) { return "\(display)fps" }
        if [116, 74].contains(quality) || title.contains("高帧") || title.contains("60")
            || badge?.contains("高帧") == true || badge?.contains("60") == true
        { return "60fps" }
        return nil
    }
    nonisolated private var bitrateLabel: String? {
        guard let bw = bandwidth, bw > 0 else { return nil }
        return bw >= 1_000_000
            ? "\(BiliFormatters.fixedDecimal(Double(bw) / 1_000_000, fractionDigits: 1)) Mbps"
            : "\(Int((Double(bw) / 1_000).rounded())) kbps"
    }
}

nonisolated struct PlaySupportFormat: Decodable, Sendable {
    let quality: Int?
    let format, newDescription, displayDescription, legacyDescription, superscript: String?
    let codecs: [String]?
    enum CodingKeys: String, CodingKey {
        case quality, format, superscript, codecs, newDescription = "new_description"
        case displayDescription = "display_desc", legacyDescription = "description"
    }
    nonisolated var title: String? { [newDescription, legacyDescription,
        displayDescription].compactMap { $0?.emptyToNil }.first }
    nonisolated var badge: String? { superscript?.emptyToNil }
    nonisolated var codecLabel: String? {
        guard let codecs, !codecs.isEmpty else { return nil }
        var labels = [String]()
        for codec in codecs {
            if let label = DASHStream.codecLabel(for: codec), !labels.contains(label) { labels.append(label) }
        }
        return labels.isEmpty ? nil : labels.joined(separator: "/")
    }
}

nonisolated struct PlayDURL: Decodable, Sendable {
    let url: String
    let backupURL: [String]?
    enum CodingKeys: String, CodingKey { case url, backupURL = "backup_url" }
    nonisolated var playURL: URL? { playURL(cdnPreference: .automatic) }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference) -> URL? {
        cdnPreference.preferredURLs(primary: URL(string: url),
            backups: backupURL?.compactMap(URL.init(string:)) ?? []).primary
    }
}

nonisolated struct DASHInfo: Sendable {
    let duration: Int?
    let video, audio: [DASHStream]?
    nonisolated var bestAudioStream: DASHStream? {
        audio?.filter(\.isHardwareDecodingCompatibleAudio).sorted {
            $0.audioPlaybackRank != $1.audioPlaybackRank
                ? $0.audioPlaybackRank < $1.audioPlaybackRank : ($0.bandwidth ?? 0) > ($1.bandwidth ?? 0)
        }.first
    }
    nonisolated func mergingStreams(from other: DASHInfo?) -> DASHInfo {
        DASHInfo(
            duration: duration ?? other?.duration, video: Self.mergedStreams(primary: video, secondary: other?.video),
            audio: Self.mergedStreams(primary: audio, secondary: other?.audio))
    }
    nonisolated fileprivate static func mergedStreams(primary: [DASHStream]?,
        secondary: [DASHStream]?) -> [DASHStream]? {
        var result = primary ?? []
        var seen = Set(result.map(streamKey))
        for stream in secondary ?? [] where seen.insert(streamKey(stream)).inserted { result.append(stream) }
        return result.isEmpty ? nil : result
    }
    nonisolated private static func streamKey(_ s: DASHStream) -> String {
        "\(s.id ?? 0)|\(s.codecs ?? "")|\(s.mimeType ?? "")|\(s.baseURL)"
    }
}

nonisolated extension DASHInfo: Decodable {
    enum CodingKeys: String, CodingKey { case duration, video, audio, dolby, flac }
    enum NestedMediaCodingKeys: String, CodingKey { case audio, video }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = c.lossyInt(.duration)
        let dolby = try? c.nestedContainer(keyedBy: NestedMediaCodingKeys.self, forKey: .dolby)
        video = Self.mergedStreams(primary: try c.opt(.video), secondary: try dolby?.opt(.video))
        let flacAudio: DASHStream? = try (try? c.nestedContainer(keyedBy: NestedMediaCodingKeys.self,
            forKey: .flac))?.opt(.audio)
        let dolbyAudio: [DASHStream]? = try dolby?.opt(.audio)
        audio = Self.mergedStreams(primary: (flacAudio.map { [$0] } ?? []) + (dolbyAudio ?? []),
            secondary: try c.opt(.audio))
    }
}

nonisolated struct DASHStream: Decodable, Hashable, Sendable {
    let id: Int?
    let baseURL: String
    let backupURL: [String]?
    let bandwidth: Int?
    let codecs: String?
    let codecid, width, height: Int?
    let frameRate, mimeType: String?
    let segmentBase: DASHSegmentBase?
    enum CodingKeys: String, CodingKey {
        case id, bandwidth, codecs, codecid, width, height, mimeType, frameRate, mimeTypeAlt = "mime_type"
        case baseURL = "baseUrl", baseURLAlt = "base_url", backupURL = "backupUrl", backupURLAlt = "backup_url"
        case frameRateAlt = "frame_rate", segmentBase = "SegmentBase", segmentBaseAlt = "segment_base"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        baseURL = try c.firstOpt(.baseURL, .baseURLAlt) ?? ""
        backupURL = try c.firstOpt(.backupURL, .backupURLAlt)
        bandwidth = c.lossyInt(.bandwidth)
        codecs = try c.opt(.codecs)
        codecid = c.lossyInt(.codecid)
        width = c.lossyInt(.width)
        height = c.lossyInt(.height)
        frameRate = c.lossyStr(.frameRate, .frameRateAlt)
        mimeType = c.lossyStr(.mimeType, .mimeTypeAlt)
        segmentBase = try c.firstOpt(.segmentBase, .segmentBaseAlt)
    }
    nonisolated var playURL: URL? { playURL(cdnPreference: .automatic) }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference) -> URL? {
        cdnPreference.preferredURLs(primary: URL(string: baseURL), backups: backupPlayURLs).primary
    }
    nonisolated func playURL(cdnPreference: PlaybackCDNPreference, prefersBackup: Bool) -> URL? {
        playURL(cdnPreference: prefersBackup ? .backupURL : cdnPreference)
    }
    nonisolated var backupPlayURLs: [URL] { backupURL?.compactMap(URL.init(string:)) ?? [] }
    nonisolated func backupPlayURLs(cdnPreference: PlaybackCDNPreference) -> [URL] {
        cdnPreference.preferredURLs(primary: URL(string: baseURL), backups: backupPlayURLs).backups
    }
    nonisolated func backupPlayURLs(cdnPreference: PlaybackCDNPreference, prefersBackup: Bool) -> [URL] {
        backupPlayURLs(cdnPreference: prefersBackup ? .backupURL : cdnPreference)
    }
    nonisolated func playbackURLCandidates(cdnPreference: PlaybackCDNPreference) -> [URL] {
        let primary = URL(string: baseURL)
        let preferred = cdnPreference.preferredURLs(primary: primary, backups: backupPlayURLs)
        return (
            [preferred.primary].compactMap { $0 } + preferred.backups + [primary].compactMap { $0 } + backupPlayURLs
        )
            .removingDuplicates()
    }
    nonisolated func fallbackPlayURLs(cdnPreference: PlaybackCDNPreference, selectedURL: URL?) -> [URL] {
        playbackURLCandidates(cdnPreference: cdnPreference).filter { $0 != selectedURL }
    }
    nonisolated var codecLabel: String? { Self.codecLabel(for: codecs, codecid: codecid) }
    nonisolated var isHEVCVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 12 }
        return lowered.contains("hvc1") || lowered.contains("hev1") || lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isDolbyVisionVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isAVCVideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 7 }
        return lowered.contains("avc1") || lowered.contains("avc3")
    }
    nonisolated var isAV1VideoCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 13 }
        return lowered.contains("av01")
    }
    nonisolated var isAACAudioCodec: Bool { codecs?.emptyToNil?.lowercased().contains("mp4a") ?? true }
    nonisolated var isDolbyCompatibleAudioCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("ec-3") || lowered.contains("ac-3")
    }
    nonisolated var isLosslessAudioCodec: Bool {
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return false }
        return lowered.contains("flac") || lowered.contains("alac")
    }
    nonisolated var audioPlaybackRank: Int {
        if isAACAudioCodec { return 0 }
        if isDolbyCompatibleAudioCodec { return 1 }
        return isLosslessAudioCodec ? 2 : 3
    }
    nonisolated static func codecLabel(for codecs: String?, codecid: Int? = nil) -> String? {
        if let codecs, !codecs.isEmpty {
            let mappings: [([String], String)] = [(["dvh1", "dvhe"], "Dolby Vision"), (["hev", "hvc"], "HEVC"),
                (["av01"], "AV1"), (["avc"], "AVC"), (["mp4a"], "AAC"), (["ec-3", "ac-3"], "Dolby Audio"),
                (["flac"], "FLAC"), (["alac"], "ALAC")]
            for (tokens, label) in mappings where tokens.contains(where: { codecs.localizedCaseInsensitiveContains(
                $0) }) {
                return label
            }
            return codecs
        }
        return [7: "AVC", 12: "HEVC", 13: "AV1"][codecid ?? 0]
    }
    nonisolated var resolutionLabel: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)x\(height)"
    }
    nonisolated var hlsDimensions: CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
    nonisolated var displayFrameRate: String? { Self.displayFrameRate(from: frameRate) }
    nonisolated var isHardwareDecodingCompatibleVideo: Bool {
        if isAV1VideoCodec { return PlaybackCodecPolicy.canDecodeAV1 }
        if isHEVCVideoCodec { return PlaybackCodecPolicy.canDecodeHEVC }
        if PlaybackCodecPolicy.requiresHEVCPlayback, !PlaybackCodecPolicy.allowsNonHEVCHardwareFallback { return false }
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return codecid == 7 }
        return lowered.contains("avc1") || lowered.contains("avc3") || lowered.contains("dvh1") || lowered.contains("dvhe")
    }
    nonisolated var isHardwareDecodingCompatibleAudio: Bool {
        if PlaybackCodecPolicy.requiresAACAudioPlayback {
            return isAACAudioCodec || isDolbyCompatibleAudioCodec || isLosslessAudioCodec
        }
        guard let lowered = codecs?.emptyToNil?.lowercased() else { return true }
        return ["mp4a", "alac", "ac-3", "ec-3", "opus"].contains { lowered.contains($0) }
    }
    nonisolated static func displayFrameRate(from rawValue: String?) -> String? {
        guard let value = numericFrameRate(from: rawValue) else { return rawValue?.trimmedNil }
        let rounded = value.rounded()
        return abs(rounded - value) < 0.05
            ? String(Int(rounded)) : BiliFormatters.fixedDecimal(value, fractionDigits: 1)
    }
    nonisolated static func numericFrameRate(from rawValue: String?) -> Double? {
        guard let trimmed = rawValue?.trimmedNil else { return nil }
        if let value = Double(trimmed) { return value }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den != 0 else { return nil }
        return num / den
    }
}

nonisolated struct DASHSegmentBase: Decodable, Hashable, Sendable {
    let initialization, indexRange: String?
    enum CodingKeys: String, CodingKey {
        case initialization, indexRange, initializationAlt = "Initialization", indexRangeAlt = "index_range"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        initialization = c.lossyStr(.initialization, .initializationAlt)
        indexRange = c.lossyStr(.indexRange, .indexRangeAlt)
    }
    nonisolated var initializationByteRange: HTTPByteRange? { HTTPByteRange(rawValue: initialization) }
    nonisolated var indexByteRange: HTTPByteRange? { HTTPByteRange(rawValue: indexRange) }
}

nonisolated struct HTTPByteRange: Hashable, Sendable {
    let start, endInclusive: Int64
    nonisolated var length: Int64 { max(endInclusive - start + 1, 0) }
    nonisolated init(start: Int64, endInclusive: Int64) {
        self.start = start
        self.endInclusive = endInclusive
    }
    nonisolated init?(httpHeaderValue: String?) {
        guard let normalized = httpHeaderValue?.trimmedNil?.lowercased(), normalized.hasPrefix("bytes=") else {
            return nil
        }
        let payload = String(normalized.dropFirst("bytes=".count))
        if let range = HTTPByteRange(rawValue: payload) {
            self = range
            return
        }
        let parts = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty, let suffixLength = Int64(parts[1]), suffixLength > 0 {
            self.init(start: -suffixLength, endInclusive: -1)
        } else if parts[1].isEmpty, let start = Int64(parts[0]), start >= 0 {
            self.init(start: start, endInclusive: .max)
        } else { return nil }
    }
    nonisolated init?(rawValue: String?) {
        guard let rawValue else { return nil }
        let parts = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Int64(parts[0]), let end = Int64(parts[1]), start >= 0, end >= start else {
            return nil
        }
        self.init(start: start, endInclusive: end)
    }
    nonisolated func clamped(toLength length: Int64) -> HTTPByteRange? {
        guard length > 0 else { return nil }
        if start < 0, endInclusive == -1 {
            let suffixLength = min(-start, length)
            return HTTPByteRange(start: length - suffixLength, endInclusive: length - 1)
        }
        let lower = min(max(start, 0), length - 1)
        return HTTPByteRange(start: lower, endInclusive: min(max(endInclusive, lower), length - 1))
    }
}

nonisolated struct CommentSubjectControl: Equatable, Hashable, Sendable {
    let upMid: Int?
    let inputDisable: Bool
    let rootText, title: String?
    let count: Int?
    init(upMid: Int? = nil, inputDisable: Bool = false, rootText: String? = nil, title: String? = nil,
        count: Int? = nil) {
        self.upMid = upMid
        self.inputDisable = inputDisable
        self.rootText = rootText
        self.title = title
        self.count = count
    }
}

private nonisolated struct CommentWebControlPayload: Decodable, Sendable {
    let inputDisable: Bool?
    let rootInputText: String?
    enum CodingKeys: String, CodingKey { case inputDisable = "input_disable", rootInputText = "root_input_text" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputDisable = c.lossyBool(.inputDisable)
        rootInputText = c.lossyStr(.rootInputText)
    }
}

private nonisolated struct CommentWebUpperPayload: Decodable, Sendable {
    let mid: Int?
    enum CodingKeys: String, CodingKey { case mid }
    init(from decoder: Decoder) throws { mid = try decoder.container(keyedBy: CodingKeys.self).lossyInt(.mid) }
}

nonisolated struct CommentFoldCard: Equatable, Hashable, Sendable {
    let bottomText: String
    let pageSize: Int?
    let offset: String
}

nonisolated struct CommentPage: Decodable, Sendable {
    let replies, topReplies: [Comment]?
    let root: Comment?
    let cursor: CommentCursor?
    let page: CommentReplyPagination?
    let subjectControl: CommentSubjectControl?
    let foldCard: CommentFoldCard?
    enum CodingKeys: String, CodingKey {
        case replies, root, cursor, page, control, upper, topReplies = "top_replies"
    }
    init(replies: [Comment]?, topReplies: [Comment]?, root: Comment? = nil, cursor: CommentCursor?,
        page: CommentReplyPagination? = nil, subjectControl: CommentSubjectControl? = nil,
        foldCard: CommentFoldCard? = nil) {
        self.replies = replies
        self.topReplies = topReplies
        self.root = root
        self.cursor = cursor
        self.page = page
        self.subjectControl = subjectControl
        self.foldCard = foldCard
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        replies = try c.opt(.replies)
        topReplies = (try c.opt(.topReplies) as [Comment]?)?.map { $0.markingPinned() }
        root = try c.opt(.root)
        cursor = try c.opt(.cursor)
        page = try c.opt(.page)
        foldCard = nil
        let webControl: CommentWebControlPayload? = c.soft(.control)
        let webUpper: CommentWebUpperPayload? = c.soft(.upper)
        subjectControl = (webControl != nil || webUpper != nil)
            ? CommentSubjectControl(upMid: webUpper?.mid, inputDisable: webControl?.inputDisable ?? false,
                rootText: webControl?.rootInputText?.trimmedNil, title: nil, count: page?.count) : nil
    }
    nonisolated func hasMoreReplyPages(requestedPage: Int) -> Bool {
        let receivedCount = replies?.count ?? 0
        guard receivedCount > 0 else { return false }
        if let p = page, let size = p.size, let num = p.num, let count = p.count, size > 0, num > 0, count >= 0 {
            return max(requestedPage, num) < (count + size - 1) / size
        }
        return receivedCount >= 20
    }
}

nonisolated struct CommentReplyPagination: Decodable, Sendable {
    let num, size, count: Int?
}

nonisolated enum CommentThreadPaginationPolicy {
    static func hasMoreReplies(page: CommentPage, requestedPage: Int, requestOffset: String?, reset: Bool,
        existingCount: Int, mergedCount: Int) -> Bool {
        guard (page.replies?.count ?? 0) > 0, reset || mergedCount > existingCount else { return false }
        if let serverTotal = page.root?.replyCount, serverTotal >= 0, mergedCount >= serverTotal { return false }
        if let cursor = page.cursor {
            guard cursor.isEnd != true, let nextOffset = cursor.effectiveNext, !nextOffset.isEmpty else { return false }
            return reset || requestOffset?.emptyToNil != nextOffset
        }
        return page.hasMoreReplyPages(requestedPage: requestedPage)
    }
    static func hasMoreDialogReplies(page: CommentPage, requestOffset: String?, reset: Bool, existingCount: Int,
        mergedCount: Int) -> Bool {
        guard (page.replies?.count ?? 0) > 0, reset || mergedCount > existingCount,
            let cursor = page.cursor, cursor.isEnd == false, let nextOffset = cursor.effectiveNext, !nextOffset.isEmpty
        else { return false }
        return reset || requestOffset?.emptyToNil != nextOffset
    }
}

nonisolated struct CommentCursor: Decodable, Sendable {
    let next, nextOffset: String?
    let isEnd: Bool?
    var effectiveNext: String? { nextOffset?.trimmedNil ?? next?.trimmedNil }
    enum CodingKeys: String, CodingKey {
        case next, nextOffset = "next_offset", isEnd = "is_end", paginationReply = "pagination_reply"
    }
    init(next: String?, nextOffset: String?, isEnd: Bool?) {
        self.next = next?.trimmedNil
        self.nextOffset = nextOffset?.trimmedNil
        self.isEnd = isEnd
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        next = c.lossyStr(.next)
        let nested: CommentCursorPaginationReply? = c.soft(.paginationReply)
        nextOffset = c.lossyStr(.nextOffset) ?? nested?.nextOffset
        isEnd = c.lossyBool(.isEnd) ?? nested?.isEnd
    }
}

nonisolated private struct CommentCursorPaginationReply: Decodable, Sendable {
    let nextOffset: String?
    let isEnd: Bool?
    enum CodingKeys: String, CodingKey { case nextOffset = "next_offset", isEnd = "is_end" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nextOffset = c.lossyStr(.nextOffset)
        isEnd = c.lossyBool(.isEnd)
    }
}

nonisolated struct CommentTopic: Decodable, Equatable, Hashable, Sendable {
    let title: String
    let link: String?
    let id: Int?
    enum CodingKeys: String, CodingKey { case link, id }
    init(title: String = "", link: String?, id: Int? = nil) {
        self.title = title
        self.link = link
        self.id = id
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = ""
        link = c.lossyStr(.link)
        id = c.lossyInt(.id)
    }
}

nonisolated struct CommentVoteRef: Decodable, Equatable, Hashable, Sendable {
    let id: Int
    let title: String
    let count: Int?
    enum CodingKeys: String, CodingKey { case id, title, count }
    init(id: Int, title: String, count: Int? = nil) {
        self.id = id
        self.title = title
        self.count = count
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id) ?? 0
        title = c.lossyStr(.title) ?? ""
        count = c.lossyInt(.count)
    }
}

nonisolated struct CommentRichNote: Decodable, Equatable, Hashable, Sendable {
    let summary, clickURL: String?
    let opusID: Int?
    enum CodingKeys: String, CodingKey { case summary, clickURL = "click_url", opusID = "opus_id" }
    init(summary: String? = nil, clickURL: String? = nil, opusID: Int? = nil) {
        self.summary = summary
        self.clickURL = clickURL
        self.opusID = opusID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = c.lossyStr(.summary)
        clickURL = c.lossyStr(.clickURL)
        opusID = c.lossyInt(.opusID)
    }
    var resolvedURL: URL? {
        if let raw = clickURL?.trimmedNil, let url = URL(string: raw.normalizedBiliURL()) ?? URL(string: raw) {
            return url
        }
        return (opusID ?? 0) > 0 ? URL(string: "https://www.bilibili.com/opus/\(opusID!)") : nil
    }
}

nonisolated struct CommentCardLabel: Decodable, Equatable, Hashable, Sendable {
    let textContent: String
    let jumpURL: String?
    enum CodingKeys: String, CodingKey { case textContent = "text_content", jumpURL = "jump_url" }
    init(textContent: String, jumpURL: String? = nil) {
        self.textContent = textContent
        self.jumpURL = jumpURL
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        textContent = c.lossyStr(.textContent) ?? ""
        jumpURL = c.lossyStr(.jumpURL)
    }
}

nonisolated struct CommentVoteOption: Decodable, Equatable, Hashable, Sendable {
    enum LabelKind: Int, Equatable, Hashable, Sendable {
        case unspecified = 0, red = 1, blue = 2, plain = 3
    }
    let labelKind: LabelKind
    let desc: String
    let idx, voteID: Int?
    enum CodingKeys: String, CodingKey { case desc, idx, labelKind = "label_kind", voteID = "vote_id" }
    init(labelKind: LabelKind, desc: String, idx: Int? = nil, voteID: Int? = nil) {
        self.labelKind = labelKind
        self.desc = desc
        self.idx = idx
        self.voteID = voteID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        labelKind = LabelKind(rawValue: c.lossyInt(.labelKind) ?? 0) ?? .unspecified
        desc = c.lossyStr(.desc) ?? ""
        idx = c.lossyInt(.idx)
        voteID = c.lossyInt(.voteID)
    }
}

nonisolated enum CommentTranslationSwitch: Int, Equatable, Hashable, Sendable {
    case unspecified = 0, unsupported = 1, showTranslation = 2, showOrigin = 3
}

nonisolated struct Comment: Identifiable, Decodable, Hashable, Sendable {
    let rpid: Int
    let rootID, parentID, dialogID: Int?
    let member: CommentMember?
    let content: CommentContent?
    let like, ctime: Int?
    let replies: [Comment]?
    let replyCount, likeState: Int?
    let isPinned, isUpLiked, isUpReplied: Bool
    let translationSwitch: CommentTranslationSwitch
    let cardLabels: [CommentCardLabel]
    let voteOption: CommentVoteOption?
    let isNote: Bool
    var id: Int { rpid }
    var canTranslate: Bool { translationSwitch == .showTranslation }
    var hasUpLikedCardLabel: Bool { cardLabels.contains { $0.textContent.trimmedNil == "UP主觉得很赞" } }
    var containsGoodsPromotion: Bool {
        content?.containsGoodsPromotion == true || replies?.contains(where: \.containsGoodsPromotion) == true
    }
    var pinnedDynamicLinkTargets: PinnedDynamicLinkTargets {
        guard isPinned else { return PinnedDynamicLinkTargets(dynamicIDs: [], shortURLs: []) }
        return BiliContentFilter.extractDynamicLinkTargets(from: content)
    }
    var containsPinnedLotteryDynamic: Bool {
        guard isPinned else { return false }
        if content?.containsLotteryMetadata == true { return true }
        if cardLabels.contains(where: {
            BiliContentFilter.isLotteryMetadataText($0.textContent)
                || ($0.jumpURL.map(BiliContentFilter.isLotteryMetadataText) == true)
        }) { return true }
        let titles = BiliContentFilter.jumpURLTitles(in: content?.jumpURLs)
        if titles.contains(where: BiliContentFilter.isLotteryMetadataText) { return true }
        let targets = BiliContentFilter.extractDynamicLinkTargets(from: content)
        let combinedText = ([content?.message] + titles.map(Optional.some))
            .compactMap { $0?.trimmedNil }
            .joined(separator: "\n")
        if targets.hasAnyCandidate {
            return !combinedText.isEmpty && BiliContentFilter.isPinnedLotteryLinkContextText(combinedText)
        }
        guard let message = content?.message?.trimmedNil else { return false }
        return BiliContentFilter.isStrictPinnedLotteryText(message)
    }
    enum CodingKeys: String, CodingKey {
        case rpid, member, content, like, ctime, replies, action, rootID = "root", parentID = "parent"
        case dialogID = "dialog", replyCount = "rcount", likeState = "like_state", isPinned = "is_pinned"
        case isUpLiked = "is_up_liked", isUpReplied = "is_up_replied", upAction = "up_action"
        case replyControl = "reply_control"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rpid = c.lossyInt(.rpid) ?? 0
        rootID = c.lossyInt(.rootID)
        parentID = c.lossyInt(.parentID)
        dialogID = c.lossyInt(.dialogID)
        member = try c.opt(.member)
        content = try c.opt(.content)
        like = c.lossyInt(.like)
        ctime = c.lossyInt(.ctime)
        replies = try c.opt(.replies)
        replyCount = c.lossyInt(.replyCount)
        likeState = c.lossyInt(.action, .likeState)
        let upAction: CommentUpAction? = c.soft(.upAction)
        let rc: CommentReplyControl? = c.soft(.replyControl)
        isPinned = (c.lossyBool(.isPinned) ?? false) || (rc?.isUpTop ?? false)
            || (rc?.isAdminTop ?? false) || (rc?.isVoteTop ?? false)
        isUpLiked = (c.lossyBool(.isUpLiked) ?? false) || (upAction?.like ?? false) || (rc?.upLike ?? false)
        isUpReplied = (c.lossyBool(.isUpReplied) ?? false) || (upAction?.reply ?? false) || (rc?.upReply ?? false)
        translationSwitch = rc?.translationSwitch.flatMap(CommentTranslationSwitch.init(rawValue:)) ?? .unspecified
        cardLabels = rc?.cardLabels?.filter { !$0.textContent.isEmpty } ?? []
        voteOption = rc?.voteOption
        isNote = (rc?.isNote ?? false) || (rc?.isNoteV2 ?? false)
    }
    init(rpid: Int, rootID: Int? = nil, parentID: Int? = nil, dialogID: Int? = nil, member: CommentMember? = nil,
        content: CommentContent? = nil, like: Int? = nil, ctime: Int? = nil, replies: [Comment]? = nil,
        replyCount: Int? = nil, likeState: Int? = nil, isPinned: Bool = false, isUpLiked: Bool = false,
        isUpReplied: Bool = false, translationSwitch: CommentTranslationSwitch = .unspecified,
        cardLabels: [CommentCardLabel] = [], voteOption: CommentVoteOption? = nil, isNote: Bool = false) {
        self.rpid = rpid
        self.rootID = rootID
        self.parentID = parentID
        self.dialogID = dialogID
        self.member = member
        self.content = content
        self.like = like
        self.ctime = ctime
        self.replies = replies
        self.replyCount = replyCount
        self.likeState = likeState
        self.isPinned = isPinned
        self.isUpLiked = isUpLiked
        self.isUpReplied = isUpReplied
        self.translationSwitch = translationSwitch
        self.cardLabels = cardLabels
        self.voteOption = voteOption
        self.isNote = isNote
    }
    private func copy(replies: [Comment]?, replyCount: Int?, isPinned: Bool) -> Comment {
        Comment(rpid: rpid, rootID: rootID, parentID: parentID, dialogID: dialogID, member: member, content: content,
            like: like, ctime: ctime, replies: replies, replyCount: replyCount, likeState: likeState,
            isPinned: isPinned, isUpLiked: isUpLiked, isUpReplied: isUpReplied, translationSwitch: translationSwitch,
            cardLabels: cardLabels, voteOption: voteOption, isNote: isNote)
    }
    func markingPinned() -> Comment { withPinned(true) }
    func withPinned(_ pinned: Bool) -> Comment {
        isPinned == pinned ? self : copy(replies: replies, replyCount: replyCount, isPinned: pinned)
    }
    func withReplies(_ updatedReplies: [Comment]?) -> Comment {
        replies == updatedReplies ? self : copy(replies: updatedReplies, replyCount: replyCount, isPinned: isPinned)
    }
    func withInsertedSubReply(_ reply: Comment) -> Comment {
        var existing = replies ?? []
        if !existing.contains(where: { $0.id == reply.id }) { existing.insert(reply, at: 0) }
        return copy(replies: existing, replyCount: max((replyCount ?? (replies?.count ?? 0)) + 1, existing.count),
            isPinned: isPinned)
    }
    func removingReplies(matching targetRPID: Int) -> Comment {
        guard let existing = replies, existing.contains(where: { $0.id == targetRPID }) else { return self }
        let remaining = existing.filter { $0.id != targetRPID }
        let nextCount = replyCount.map { max(remaining.count, $0 - (existing.count - remaining.count)) }
        return copy(replies: remaining, replyCount: nextCount, isPinned: isPinned)
    }
}

private nonisolated struct CommentUpAction: Decodable, Sendable {
    let like, reply: Bool?
    enum CodingKeys: String, CodingKey { case like, reply }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        like = c.lossyBool(.like)
        reply = c.lossyBool(.reply)
    }
}

private nonisolated struct CommentReplyControl: Decodable, Sendable {
    let upLike, upReply, isUpTop, isAdminTop, isVoteTop, isNote, isNoteV2: Bool?
    let cardLabels: [CommentCardLabel]?
    let voteOption: CommentVoteOption?
    let translationSwitch: Int?
    enum CodingKeys: String, CodingKey {
        case upLike = "up_like", upReply = "up_reply", isUpTop = "is_up_top", isAdminTop = "is_admin_top"
        case isVoteTop = "is_vote_top", isNote = "is_note", isNoteV2 = "is_note_v2", cardLabels = "card_labels"
        case voteOption = "vote_option", translationSwitch = "translation_switch"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upLike = c.lossyBool(.upLike)
        upReply = c.lossyBool(.upReply)
        isUpTop = c.lossyBool(.isUpTop)
        isAdminTop = c.lossyBool(.isAdminTop)
        isVoteTop = c.lossyBool(.isVoteTop)
        isNote = c.lossyBool(.isNote)
        isNoteV2 = c.lossyBool(.isNoteV2)
        cardLabels = c.soft(.cardLabels)
        voteOption = c.soft(.voteOption)
        translationSwitch = c.lossyInt(.translationSwitch)
    }
}

nonisolated struct CommentMember: Decodable, Hashable, Sendable {
    let mid, uname, avatar: String?
    let levelInfo: CommentLevelInfo?
    let isSeniorMember: Bool
    let vipType, vipStatus: Int
    let nicknameColor: String?
    enum CodingKeys: String, CodingKey {
        case mid, uname, avatar, vip, levelInfo = "level_info", isSeniorMember = "is_senior_member"
    }
    init(mid: String?, uname: String?, avatar: String?, levelInfo: CommentLevelInfo? = nil,
        isSeniorMember: Bool = false, vipType: Int = 0, vipStatus: Int = 0, nicknameColor: String? = nil) {
        self.mid = mid
        self.uname = uname
        self.avatar = avatar
        self.levelInfo = levelInfo
        self.isSeniorMember = isSeniorMember
        self.vipType = vipType
        self.vipStatus = vipStatus
        self.nicknameColor = nicknameColor
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyStr(.mid)
        uname = try c.opt(.uname)
        avatar = try c.opt(.avatar)
        levelInfo = try c.opt(.levelInfo)
        isSeniorMember = c.lossyInt(.isSeniorMember) == 1
        let vip: CommentMemberVIP? = c.soft(.vip)
        vipType = vip?.vipType ?? 0
        vipStatus = vip?.vipStatus ?? 0
        nicknameColor = vip?.nicknameColor
    }
    nonisolated var hasVIPNicknameColor: Bool { nicknameColor?.trimmedNil != nil || (vipStatus == 1 && vipType >= 2) }
    nonisolated var videoOwner: VideoOwner? {
        guard let numericMID = mid?.trimmedNil.flatMap(Int.init), numericMID > 0 else { return nil }
        return VideoOwner(mid: numericMID, name: uname?.trimmedNil ?? "用户 \(numericMID)", face: avatar)
    }
}

private nonisolated struct CommentMemberVIP: Decodable, Sendable {
    let vipType, vipStatus: Int?
    let nicknameColor: String?
    enum CodingKeys: String, CodingKey {
        case vipType, type, vipStatus, status, nicknameColorSnake = "nickname_color"
        case nicknameColorCamel = "nicknameColor"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vipType = c.lossyInt(.vipType, .type)
        vipStatus = c.lossyInt(.vipStatus, .status)
        nicknameColor = try c.firstOpt(.nicknameColorSnake, .nicknameColorCamel)
    }
}

nonisolated struct CommentLevelInfo: Hashable, Sendable {
    let currentLevel: Int?
}

nonisolated extension CommentLevelInfo: Decodable {
    enum CodingKeys: String, CodingKey { case currentLevel = "current_level" }
    init(from decoder: Decoder) throws {
        currentLevel = try decoder.container(keyedBy: CodingKeys.self).lossyInt(.currentLevel)
    }
}

private nonisolated struct CommentWebRichText: Decodable, Sendable { let note: CommentRichNote? }

nonisolated struct CommentContent: Decodable, Hashable, Sendable {
    let message: String?
    let emotes: [String: CommentEmote]
    let pictures: [DynamicImageItem]
    let jumpURLs: DynamicJSONValue?
    let mentions: [BiliMention]
    let topics: [String: CommentTopic]
    let vote: CommentVoteRef?
    let richNote: CommentRichNote?
    private let hasGoodsMetadata: Bool
    private let hasLotteryMetadata: Bool
    enum CodingKeys: String, CodingKey {
        case message, emote, emotes, urls, pictures, pics, images, topics, vote, jumpURL = "jump_url"
        case jumpURLs = "jump_urls", richText = "rich_text"
    }
    init(message: String?, emotes: [String: CommentEmote] = [:], pictures: [DynamicImageItem] = [],
        jumpURLs: DynamicJSONValue? = nil, mentions: [BiliMention] = [], topics: [String: CommentTopic] = [:],
        vote: CommentVoteRef? = nil, richNote: CommentRichNote? = nil, hasGoodsMetadata: Bool = false,
        hasLotteryMetadata: Bool = false) {
        self.message = message
        self.emotes = emotes
        self.pictures = pictures
        self.jumpURLs = jumpURLs
        self.mentions = mentions
        self.topics = topics
        self.vote = vote
        self.richNote = richNote
        self.hasGoodsMetadata = hasGoodsMetadata
        self.hasLotteryMetadata = hasLotteryMetadata
    }
    init(from decoder: Decoder) throws {
        let raw = try? DynamicJSONValue(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = c.lossyStr(.message)
        emotes = try c.firstOpt(.emote, .emotes) ?? [:]
        jumpURLs = c.soft(.jumpURL, .jumpURLs, .urls)
        pictures = c.soft(.pictures, .pics, .images) ?? []
        mentions = BiliMentionExtractor.commentMentions(raw: raw, message: message, jumpURLs: jumpURLs)
        topics = c.soft(.topics) ?? [:]
        vote = c.soft(.vote)
        richNote = (c.soft(.richText) as CommentWebRichText?)?.note
        hasGoodsMetadata = raw?.containsGoodsMetadata == true
        hasLotteryMetadata = raw?.containsLotteryMetadata == true
    }
    func emote(for text: String) -> CommentEmote? { emotes[text] ?? emotes.values.first { $0.text == text } }
    var containsGoodsPromotion: Bool {
        hasGoodsMetadata || message.map(BiliContentFilter.isGoodsText) == true
            || jumpURLs?.containsGoodsMetadata == true
    }
    var containsLotteryMetadata: Bool {
        hasLotteryMetadata
            || jumpURLs?.containsLotteryMetadata == true
            || topics.keys.contains(where: BiliContentFilter.isLotteryMetadataText)
            || topics.values.contains {
                BiliContentFilter.isLotteryMetadataText($0.title)
                    || ($0.link.map(BiliContentFilter.isLotteryMetadataText) == true)
            }
    }
}

private nonisolated struct CommentEmoteMeta: Decodable, Sendable { let size: Int? }

nonisolated struct CommentEmote: Decodable, Hashable, Sendable {
    let text, url, gifURL, webpURL: String?
    let width, height, size: Int?
    let jumpURL, jumpTitle: String?
    enum CodingKeys: String, CodingKey {
        case text, url, width, height, size, meta, gifUrl, webpUrl, jumpUrl, gifURL = "gif_url", webpURL = "webp_url"
        case jumpURL = "jump_url", jumpTitle = "jump_title", jumpTitleCamel = "jumpTitle"
    }
    init(text: String?, url: String?, gifURL: String? = nil, webpURL: String? = nil, width: Int? = nil,
        height: Int? = nil, size: Int? = nil, jumpURL: String? = nil, jumpTitle: String? = nil) {
        self.text = text
        self.url = url
        self.gifURL = gifURL
        self.webpURL = webpURL
        self.width = width
        self.height = height
        self.size = size
        self.jumpURL = jumpURL
        self.jumpTitle = jumpTitle
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.lossyStr(.text)
        url = c.lossyStr(.url)
        gifURL = c.lossyStr(.gifURL, .gifUrl)
        webpURL = c.lossyStr(.webpURL, .webpUrl)
        width = c.lossyInt(.width)
        height = c.lossyInt(.height)
        size = c.lossyInt(.size) ?? (c.soft(.meta) as CommentEmoteMeta?)?.size
        jumpURL = c.lossyStr(.jumpURL, .jumpUrl)
        jumpTitle = c.lossyStr(.jumpTitle, .jumpTitleCamel)
    }
    var displayURL: String? { (url ?? webpURL ?? gifURL)?.normalizedBiliURL() }
    var animatedPreviewURL: String? { (webpURL ?? gifURL ?? url)?.normalizedBiliURL() }
    var effectiveSizeScale: Int { max(size ?? 1, 1) }
}

nonisolated struct AccountVideoEntry: Identifiable, Hashable {
    var id: String { bvid }
    let bvid: String
    let aid: Int?
    let title: String
    let pic: String?
    let duration: Int?
    let owner: VideoOwner?
    let stat: VideoStat?
    let cid: Int?
    let savedAt: Date
    let playbackTime, playbackDuration: TimeInterval?
    let pgcSeasonID, pgcEpisodeID: Int?
    let prefersPGCPlaceholder: Bool
    let historyBusiness: String?
    let historyOID: Int?
    let historyBadge: String?
    let historyRawKID: String?
    init(
        bvid: String, aid: Int?, title: String, pic: String?, duration: Int?, owner: VideoOwner?, stat: VideoStat?,
        cid: Int?, savedAt: Date, playbackTime: TimeInterval?, playbackDuration: TimeInterval?,
        pgcSeasonID: Int?, pgcEpisodeID: Int?, prefersPGCPlaceholder: Bool = false,
        historyBusiness: String? = nil, historyOID: Int? = nil, historyBadge: String? = nil,
        historyRawKID: String? = nil
    ) {
        self.bvid = bvid
        self.aid = aid
        self.title = title
        self.pic = pic
        self.duration = duration
        self.owner = owner
        self.stat = stat
        self.cid = cid
        self.savedAt = savedAt
        self.playbackTime = playbackTime
        self.playbackDuration = playbackDuration
        self.pgcSeasonID = pgcSeasonID
        self.pgcEpisodeID = pgcEpisodeID
        self.prefersPGCPlaceholder = prefersPGCPlaceholder
        self.historyBusiness = historyBusiness
        self.historyOID = historyOID
        self.historyBadge = historyBadge
        self.historyRawKID = historyRawKID
    }
    var isPGCHistoryEntry: Bool {
        (pgcEpisodeID ?? 0) > 0 || (pgcSeasonID ?? 0) > 0 || prefersPGCPlaceholder
            || (historyBusiness?.lowercased().contains("pgc") == true)
    }
    var historyDeleteKID: String? {
        AccountHistoryPresentationPolicy.deleteKID(
            historyBusiness: historyBusiness,
            historyOID: historyOID,
            rawKID: historyRawKID,
            aid: aid,
            pgcSeasonID: pgcSeasonID,
            pgcEpisodeID: pgcEpisodeID)
    }
    var videoItem: VideoItem {
        VideoItem(bvid: bvid, aid: aid, title: title, pic: pic, desc: nil, duration: duration, pubdate: nil,
            owner: owner, stat: stat, cid: cid, pages: nil, dimension: nil, historyResumeTime: resumeTime,
            historyCID: cid, pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID,
            prefersPGCPlaceholder: prefersPGCPlaceholder)
    }
    var resumeTime: TimeInterval? {
        guard let playbackTime, playbackTime >= TimeInterval(LibraryStore.defaultPlaybackHistorySyncThresholdSeconds)
        else { return nil }
        if let d = playbackDuration, d > 0, d - playbackTime <= 15 || playbackTime / d >= 0.96 { return nil }
        return playbackTime
    }
    var playbackProgress: Double? {
        guard let playbackTime, playbackTime > 0, let playbackDuration, playbackDuration > 0 else { return nil }
        return min(max(playbackTime / playbackDuration, 0), 1)
    }
}

nonisolated struct VideoHistoryProgress: Decodable, Hashable {
    let progress: TimeInterval?
    let lastPlayCid: Int?
    enum CodingKeys: String, CodingKey { case progress, cid, lastPlayCid = "last_play_cid" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        progress = c.lossyDouble(.progress)
        lastPlayCid = c.lossyInt(.lastPlayCid, .cid)
    }
    func resumeTime(duration: TimeInterval?,
        minimumProgress: TimeInterval = TimeInterval(LibraryStore.defaultPlaybackHistorySyncThresholdSeconds)
    ) -> TimeInterval? {
        guard let progress, progress >= minimumProgress else { return nil }
        if let duration, duration > 0, duration - progress <= 15 || progress / duration >= 0.96 { return nil }
        return progress
    }
}

nonisolated struct SearchTypeData<Result: Decodable>: Decodable { let result: [Result]? }

extension SearchTypeData: Sendable where Result: Sendable {}

nonisolated struct SearchVideoItem: Identifiable, Decodable, Hashable, Sendable {
    var id: String { bvid }
    let bvid: String
    let aid: Int?
    let title: String
    let pic, author: String?
    let mid, play, danmaku: Int?
    let duration, description: String?
    let pubdate: Int?
    let isChargingExclusive: Bool
    enum CodingKeys: String, CodingKey {
        case bvid, aid, title, pic, author, mid, play, danmaku, duration, description, pubdate, badge
        case videoReview = "video_review", isChargeVideo = "is_charge_video"
        case isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play", chargingPay = "charging_pay"
        case elecArcType = "elec_arc_type"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = try c.opt(.bvid) ?? ""
        aid = c.lossyInt(.aid)
        title = try c.opt(.title) ?? "Untitled"
        pic = try c.opt(.pic)
        author = try c.opt(.author)
        mid = c.lossyInt(.mid)
        play = c.lossyInt(.play)
        danmaku = c.lossyInt(.danmaku, .videoReview)
        duration = c.lossyStr(.duration)
        description = try c.opt(.description)
        pubdate = c.lossyInt(.pubdate)
        isChargingExclusive = c.anyTruthy(.isChargeVideo, .isUpowerExclusive, .isUpowerPlay, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0 || VideoItem.isChargingBadgeText(c.lossyStr(.badge))
    }
    func asVideoItem() -> VideoItem {
        VideoItem(
            bvid: bvid, aid: aid, title: title.removingHTMLTags(), pic: pic?.normalizedBiliURL(), desc: description,
            duration: duration.map { parseColonDurationSeconds($0) ?? 0 }, pubdate: pubdate,
            owner: VideoOwner(mid: mid ?? 0, name: author ?? "", face: nil),
            stat: VideoStat(view: play, danmaku: danmaku, reply: nil, like: nil, coin: nil, favorite: nil), cid: nil,
            pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
    }
}

nonisolated struct SearchUserItem: Identifiable, Decodable, Hashable, Sendable {
    var id: Int { mid }
    let mid: Int
    let name: String
    let face, sign: String?
    let fans, videos: Int?
    let officialDescription: String?
    let isFollowing: Bool?
    enum CodingKeys: String, CodingKey {
        case mid, fans, videos, name = "uname", face = "upic", sign = "usign", officialVerify = "official_verify"
        case isFollowing = "is_atten"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        name = ((c.soft(.name) as String?) ?? "Unknown").removingHTMLTags()
        face = c.soft(.face)
        sign = c.soft(.sign)
        fans = c.lossyInt(.fans)
        videos = c.lossyInt(.videos)
        officialDescription = (c.soft(.officialVerify) as SearchUserOfficialVerify?)?.desc
        isFollowing = c.lossyBool(.isFollowing)
    }
    var owner: VideoOwner { VideoOwner(mid: mid, name: name, face: face?.normalizedBiliURL()) }
}

nonisolated struct SearchUserOfficialVerify: Decodable, Hashable, Sendable { let desc: String? }

nonisolated struct SearchMediaItem: Identifiable, Decodable, Hashable, Sendable {
    var id: String { mediaID.map { "media-\($0)" } ?? seasonID.map { "season-\($0)" } ?? title }
    let mediaID, seasonID: Int?
    let title: String
    let cover, description, typeName, indexShow, rating, stylesText, url, gotoURL: String?
    enum CodingKeys: String, CodingKey {
        case title, cover, url, rating, styles, mediaID = "media_id", seasonID = "season_id", description = "desc"
        case typeName = "season_type_name", indexShow = "index_show", gotoURL = "goto_url"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mediaID = c.lossyInt(.mediaID)
        seasonID = c.lossyInt(.seasonID)
        title = ((c.soft(.title) as String?) ?? "Untitled").removingHTMLTags()
        cover = c.soft(.cover)
        description = c.soft(.description)
        typeName = c.soft(.typeName)
        indexShow = c.soft(.indexShow)
        rating = (c.soft(.rating) as SearchMediaRating?)?.displayScore ?? c.lossyStr(.rating)
        stylesText = (c.soft(.styles) as [String]?)?.joined(separator: " / ") ?? c.lossyStr(.styles)
        url = c.soft(.url)
        gotoURL = c.soft(.gotoURL)
    }
    var destinationURL: URL? {
        if let destination = [url,
            gotoURL].compactMap({ $0?.emptyToNil?.normalizedBiliURL() }).compactMap(URL.init(string:)).first {
            return destination
        }
        if let seasonID { return URL(string: "https://www.bilibili.com/bangumi/play/ss\(seasonID)") }
        return mediaID.flatMap { URL(string: "https://www.bilibili.com/bangumi/media/md\($0)") }
    }
}

nonisolated struct SearchMediaRating: Decodable, Hashable, Sendable {
    let score: Double?
    enum CodingKeys: String, CodingKey { case score }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        score = c.soft(.score) ?? c.lossyStr(.score).flatMap(Double.init)
    }
    var displayScore: String? { score.map { BiliFormatters.fixedDecimal($0, fractionDigits: 1) } }
}

nonisolated struct SearchArticleItem: Identifiable, Decodable, Hashable, Sendable {
    var id: Int { articleID }
    let articleID: Int
    let title: String
    let description, author: String?
    let imageURLs: [String]
    let view, reply, like, pubTime: Int?
    let url: String?
    enum CodingKeys: String, CodingKey {
        case title, author, view, reply, like, url, articleID = "id", description = "desc", imageURLs = "image_urls"
        case pubTime = "pub_time", pubTimeAlt = "pubdate"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        articleID = c.lossyInt(.articleID) ?? 0
        title = ((c.soft(.title) as String?) ?? "Untitled").removingHTMLTags()
        description = c.soft(.description)
        author = c.soft(.author)
        imageURLs = ((c.soft(.imageURLs) as [String]?) ?? []).map { $0.normalizedBiliURL() }
        view = c.lossyInt(.view)
        reply = c.lossyInt(.reply)
        like = c.lossyInt(.like)
        pubTime = c.lossyInt(.pubTime, .pubTimeAlt)
        url = c.soft(.url)
    }
    var destinationURL: URL? {
        if let raw = url?.emptyToNil, let destination = URL(string: raw.normalizedBiliURL()) { return destination }
        return articleID > 0 ? URL(string: "https://www.bilibili.com/read/cv\(articleID)") : nil
    }
    var articleRoute: ArticleRoute? {
        let source: ArticleRoute.Source
        if articleID > 0 {
            source = .cv(id: articleID)
        } else if let destinationURL {
            source = ArticleRoute.parseSource(from: destinationURL)
        } else { return nil }
        return ArticleRoute(source: source, title: title, coverURL: imageURLs.first.flatMap(URL.init(string:)),
            authorName: author, commentOID: articleID > 0 ? String(articleID) : nil,
            commentType: articleID > 0 ? 12 : nil, webURL: destinationURL)
    }
}

nonisolated struct SearchSuggestResponse: Decodable, Sendable { let tag: [SearchSuggestItem]? }

nonisolated struct SearchSuggestItem: Identifiable, Decodable, Hashable, Sendable {
    var id: String { value }
    let value: String
    let ref: Int?
    let name: String?
    init(value: String, ref: Int? = nil, name: String? = nil) {
        self.value = value
        self.ref = ref
        self.name = name
    }
}

nonisolated struct HotSearchData: Decodable, Sendable { let trending: HotSearchTrending? }
nonisolated struct HotSearchTrending: Decodable, Sendable { let list: [HotSearchItem]? }

nonisolated struct HotSearchItem: Identifiable, Decodable, Hashable, Sendable {
    var id: String { keyword }
    let keyword: String
    let showName, icon: String?
    enum CodingKeys: String, CodingKey { case keyword, icon, showName = "show_name" }
}

nonisolated struct EmptyBiliPayload: Decodable, Sendable {}

nonisolated struct VideoInteractionState: Hashable, Sendable {
    var isLiked = false
    var coinCount = 0
    var isFavorited = false
    var isFollowing = false
    var isCoined: Bool { coinCount > 0 }
}

nonisolated struct VideoArchiveRelationState: Decodable, Hashable {
    let isLiked: Bool
    let coinCount: Int
    let isFavorited, isFollowing: Bool
    private enum CodingKeys: String, CodingKey { case like, coin, favorite, attention }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isLiked = c.lossyBool(.like) ?? false
        coinCount = c.lossyInt(.coin) ?? 0
        isFavorited = c.lossyBool(.favorite) ?? false
        isFollowing = c.lossyBool(.attention) ?? false
    }
    var interactionState: VideoInteractionState {
        VideoInteractionState(isLiked: isLiked, coinCount: coinCount, isFavorited: isFavorited,
            isFollowing: isFollowing)
    }
}

nonisolated struct VideoCoinState: Decodable, Hashable {
    let multiply: Int?
    private enum CodingKeys: String, CodingKey { case multiply }
    init(from decoder: Decoder) throws { multiply =
        try decoder.container(keyedBy: CodingKeys.self).lossyInt(.multiply) }
}

nonisolated struct VideoFavoriteState: Decodable, Hashable {
    let favoured: Bool?
    private enum CodingKeys: String, CodingKey { case favoured }
    init(from decoder: Decoder) throws { favoured =
        try decoder.container(keyedBy: CodingKeys.self).lossyBool(.favoured) }
}

nonisolated struct FavoriteFolderListData: Decodable, Hashable { let list: [FavoriteFolder]? }

nonisolated struct FavoriteFolder: Identifiable, Decodable, Hashable {
    let id: Int
    let ownerMID: Int?
    let title: String?
    let favState, mediaCount: Int?
    let cover, intro: String?
    let attr, state, ctime, mtime: Int?
    enum CodingKeys: String, CodingKey {
        case id, title, cover, intro, attr, state, ctime, mtime, ownerMID = "mid", mediaID = "media_id"
        case favState = "fav_state", mediaCount = "media_count"
    }
    init(
        id: Int, ownerMID: Int? = nil, title: String? = nil, favState: Int? = nil, mediaCount: Int? = nil,
        cover: String? = nil, intro: String? = nil, attr: Int? = nil, state: Int? = nil, ctime: Int? = nil,
        mtime: Int? = nil
    ) {
        self.id = id
        self.ownerMID = ownerMID
        self.title = title
        self.favState = favState
        self.mediaCount = mediaCount
        self.cover = cover
        self.intro = intro
        self.attr = attr
        self.state = state
        self.ctime = ctime
        self.mtime = mtime
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.mediaID, .id) ?? 0
        ownerMID = c.lossyInt(.ownerMID)
        title = try c.opt(.title)
        favState = c.lossyInt(.favState)
        mediaCount = c.lossyInt(.mediaCount)
        cover = try c.opt(.cover)
        intro = try c.opt(.intro)
        attr = c.lossyInt(.attr)
        state = c.lossyInt(.state)
        ctime = c.lossyInt(.ctime)
        mtime = c.lossyInt(.mtime)
    }
    var displayTitle: String { title?.trimmedNil ?? "未命名收藏夹" }
    var isDefaultFolder: Bool { attr.map { ($0 & 2) == 0 } ?? false }
    var isPrivateFolder: Bool { attr.map { ($0 & 1) != 0 } ?? false }
    func canManage(accountMID: Int?) -> Bool { id > 0 && attr != nil && accountMID != nil && ownerMID == accountMID }
    var isFavorited: Bool { favState == 1 }
    func updatingFavorited(_ isFavorited: Bool) -> FavoriteFolder {
        let wasFavorited = self.isFavorited
        let nextFavState = isFavorited ? 1 : 0
        let nextMediaCount: Int?
        if let mediaCount {
            if isFavorited && !wasFavorited {
                nextMediaCount = mediaCount + 1
            } else if !isFavorited && wasFavorited {
                nextMediaCount = max(0, mediaCount - 1)
            } else {
                nextMediaCount = mediaCount
            }
        } else {
            nextMediaCount = nil
        }
        return FavoriteFolder(
            id: id, ownerMID: ownerMID, title: title, favState: nextFavState, mediaCount: nextMediaCount,
            cover: cover, intro: intro, attr: attr, state: state, ctime: ctime, mtime: mtime)
    }
}

nonisolated private func firstNonBlankDynamicText(_ values: [String?]) -> String? {
    values.compactMap { $0?.removingHTMLTags().trimmedNil }.first
}

nonisolated private func joinedDynamicText(_ values: [String?], separator: String = "") -> String? {
    values.compactMap { $0?.removingHTMLTags().trimmedNil }.joined(separator: separator).emptyToNil
}

nonisolated private func extractLooseBVID(_ text: String?) -> String? {
    guard let text, let regex = BiliModelCompiledRegex.looseBVIDRegex,
        let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let range = Range(match.range, in: text)
    else { return nil }
    return String(text[range])
}

nonisolated struct BiliMention: Hashable, Sendable {
    let text: String
    let mid: Int?
    let url: String?
    init?(text: String?, mid: Int? = nil, url: String? = nil) {
        guard let raw = text?.removingHTMLTags().trimmedNil?.trimmingCharacters(in: CharacterSet(charactersIn: "：:")),
            !raw.isEmpty
        else { return nil }
        self.text = raw.hasPrefix("@") ? raw : "@\(raw)"
        self.mid = mid ?? Self.userMID(in: url)
        self.url = url?.trimmedNil
    }
    var name: String { text.hasPrefix("@") ? String(text.dropFirst()) : text }
    var destinationURL: URL? {
        if let mid, mid > 0 {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "space.bilibili.com"
            components.path = "/\(mid)"
            if !name.isEmpty { components.queryItems = [URLQueryItem(name: "name", value: name)] }
            return components.url
        }
        guard let normalized = url?.normalizedBiliURL() else { return nil }
        if let mid = Self.userMID(in: normalized), mid > 0 { return URL(string: "https://space.bilibili.com/\(mid)") }
        return URL(string: normalized)
    }
    static func userMID(in rawURL: String?) -> Int? {
        guard let normalized = rawURL?.trimmedNil?.normalizedBiliURL() else { return nil }
        if let components = URLComponents(string: normalized) {
            if let queryMID = components.queryItems?.first(where: {
                ["mid", "uid", "vmid"].contains($0.name.lowercased())
            })?.value.flatMap(Int.init) { return queryMID }
            let host = components.host?.lowercased()
            if host == "space.bilibili.com" || host == "space" {
                return components.path.split(separator: "/").compactMap { Int($0) }.first
            }
        }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        for regex in BiliModelCompiledRegex.spaceMIDRegexes {
            if let match = regex.firstMatch(in: normalized, range: range),
                let matchRange = Range(match.range(at: 1), in: normalized), let mid = Int(normalized[matchRange])
            { return mid }
        }
        return nil
    }
}

nonisolated enum BiliMentionExtractor {
    static func commentMentions(raw: DynamicJSONValue?, message _: String?, jumpURLs: DynamicJSONValue?)
        -> [BiliMention]
    { unique(mentions(in: raw, context: .commentRoot) + mentions(in: jumpURLs, context: .jumpURLs)) }
    static func richTextMention(object: [String: DynamicJSONValue], type: String?, text: String?) -> BiliMention? {
        guard type?.uppercased().contains("AT") == true else { return nil }
        let url = object.firstText("jump_url", "jumpUrl", "url", "uri", "link")
        let mid = object.firstInt("rid", "mid", "uid", "user_id", "user_mid", "vmid") ?? BiliMention.userMID(in: url)
        let mentionText = firstNonBlankDynamicText([text, object.firstText("orig_text", "text", "name", "uname")])
        return BiliMention(text: mentionText, mid: mid, url: url)
    }
    private enum Context { case commentRoot, jumpURLs, memberList, nested }
    private static func mentions(in value: DynamicJSONValue?, context: Context) -> [BiliMention] {
        guard let value else { return [] }
        switch value {
        case .array(let values):
            return unique(values.flatMap { mentions(in: $0, context: context == .jumpURLs ? .jumpURLs : .memberList) })
        case .object(let object):
            var result = ["at_name_to_mid", "atNameToMid", "at_name_to_mid_map", "atNameToMidMap"].flatMap { key -> [BiliMention] in
                guard case .object(let map)? = object[key] else { return [] }
                return map.compactMap { BiliMention(text: $0.key, mid: $0.value.intValueForDynamicParsing) }
            }
            for (key, child) in object where key.trimmedNil?.hasPrefix("@") == true {
                let url = firstNavigationalText(in: child)
                let mid = firstMID(in: child) ?? BiliMention.userMID(in: url)
                if let mention = BiliMention(text: key, mid: mid, url: url) { result.append(mention) }
            }
            if context == .memberList, let mention = mentionObject(object) { result.append(mention) }
            for key in ["members", "member", "at_members", "atMembers", "users", "user", "jump_url", "jump_urls",
                "jumpURL", "jumpURLs"] {
                guard let child = object[key] else { continue }
                result.append(contentsOf: mentions(in: child, context: key.lowercased().contains("jump") ? .jumpURLs : .memberList))
            }
            if context == .jumpURLs || context == .nested {
                for child in object.values { result.append(contentsOf: mentions(in: child, context: .nested)) }
            }
            return unique(result)
        case .string, .number, .bool, .null: return []
        }
    }
    private static func mentionObject(_ object: [String: DynamicJSONValue]) -> BiliMention? {
        let url = object.firstText("jump_url", "jumpUrl", "space_url", "spaceUrl", "url", "uri", "link")
        let mid = object.firstInt("mid", "uid", "user_id", "user_mid", "vmid", "rid") ?? BiliMention.userMID(in: url)
        let text = object.firstText("uname", "name", "nickname", "text", "orig_text")
        guard mid != nil || text?.hasPrefix("@") == true || BiliMention.userMID(in: url) != nil else { return nil }
        return BiliMention(text: text, mid: mid, url: url)
    }
    private static func firstMID(in value: DynamicJSONValue) -> Int? {
        switch value {
        case .object(let object):
            object.firstInt("mid", "uid", "user_id", "user_mid", "vmid", "rid")
                ?? BiliMention.userMID(in: firstNavigationalText(in: value))
        case .array(let values): values.lazy.compactMap(firstMID).first
        case .string(let s), .number(let s): BiliMention.userMID(in: s)
        case .bool, .null: nil
        }
    }
    private static func firstNavigationalText(in value: DynamicJSONValue) -> String? {
        switch value {
        case .string(let s), .number(let s): s
        case .array(let values): values.lazy.compactMap(firstNavigationalText).first
        case .object(let object):
            object.firstText(
                "jump_url", "jumpUrl", "space_url", "spaceUrl", "url", "uri", "link", "native_url", "raw_url")
                ?? object.values.lazy.compactMap(firstNavigationalText).first
        case .bool, .null: nil
        }
    }
    private static func unique(_ mentions: [BiliMention]) -> [BiliMention] {
        var seen = Set<String>()
        return mentions.filter { seen.insert("\($0.text)|\($0.mid.map(String.init) ?? "")|\($0.url ?? "")").inserted }
    }
}

nonisolated enum DynamicTextSegment: Hashable {
    case text(String)
    case emoji(text: String, url: String?)
    case link(title: String, url: String)
    case mention(text: String, mid: Int?, url: String?)
    var displayText: String {
        switch self {
        case .text(let text), .emoji(let text, _), .mention(let text, _, _): text
        case .link: "查看链接"
        }
    }
    static func displayText(from segments: [DynamicTextSegment]) -> String? {
        firstNonBlankDynamicText([segments.map(\.displayText).joined()])
    }
}

nonisolated private func firstNonEmptyDynamicSegments(_ values: [[DynamicTextSegment]]) -> [DynamicTextSegment] {
    guard let segments = values.first(where: { DynamicTextSegment.displayText(from: $0)?.isEmpty == false }) else {
        return []
    }
    return normalizedDynamicSegments(segments)
}

nonisolated private func normalizedDynamicSegments(_ segments: [DynamicTextSegment]) -> [DynamicTextSegment] {
    var result = [DynamicTextSegment]()
    for segment in segments {
        switch segment {
        case .text(let value) where !value.isEmpty:
            if case .text(let previous) = result.last {
                result[result.count - 1] = .text(previous + value)
            } else { result.append(.text(value)) }
        case .emoji(let text, let url) where !text.isEmpty: result.append(.emoji(text: text, url: url))
        case .link(let title, let url) where !url.isEmpty:
            result.append(.link(title: title.isEmpty ? "查看链接" : title, url: url))
        case .mention(let text, let mid, let url) where !text.isEmpty:
            result.append(.mention(text: text, mid: mid, url: url))
        default: break
        }
    }
    while case .text(let value)? = result.first {
        if let trimmed = value.trimmedNil {
            result[0] = .text(trimmed)
            break
        }
        result.removeFirst()
    }
    while case .text(let value)? = result.last {
        if let trimmed = value.trimmedNil {
            result[result.count - 1] = .text(trimmed)
            break
        }
        result.removeLast()
    }
    return result
}

nonisolated private func dynamicPlainTextSegments(_ text: String?) -> [DynamicTextSegment] {
    guard let text, !text.isEmpty else { return [] }
    let normalizedText = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    guard normalizedText.contains("//"), let regex = BiliModelCompiledRegex.dynamicPlainTextURLRegex else {
        return [.text(normalizedText)]
    }
    let matches = regex.matches(
        in: normalizedText, range: NSRange(normalizedText.startIndex..<normalizedText.endIndex, in: normalizedText))
    guard !matches.isEmpty else { return [.text(normalizedText)] }
    var result = [DynamicTextSegment]()
    var cursor = normalizedText.startIndex
    let punctuation = CharacterSet(charactersIn: ".,，。!！?？;；:：、)]}）】》\"'")
    for match in matches {
        guard let range = Range(match.range, in: normalizedText), range.lowerBound >= cursor else { continue }
        if range.lowerBound > cursor { result.append(.text(String(normalizedText[cursor..<range.lowerBound]))) }
        let rawURL = String(normalizedText[range])
        var urlPart = rawURL
        var trailing = ""
        while let last = urlPart.last, let scalar = String(last).unicodeScalars.first, punctuation.contains(scalar) {
            trailing.insert(last, at: trailing.startIndex)
            urlPart.removeLast()
        }
        if let url = normalizedOpenDynamicURL(urlPart) {
            result.append(.link(title: "查看链接", url: url))
        } else { result.append(.text(rawURL)) }
        if !trailing.isEmpty { result.append(.text(trailing)) }
        cursor = range.upperBound
    }
    if cursor < normalizedText.endIndex { result.append(.text(String(normalizedText[cursor...]))) }
    return normalizedDynamicSegments(result)
}

nonisolated private func normalizedOpenDynamicURL(_ raw: String?) -> String? {
    guard let normalized = raw?.trimmedNil?.normalizedBiliURL(),
        let components = URLComponents(string: normalized), let scheme = components.scheme?.lowercased(),
        (scheme == "http" || scheme == "https"), components.host?.isEmpty == false
    else { return nil }
    return normalized
}

nonisolated private func shouldRenderDynamicLinkNode(type: String?, url: String?) -> Bool {
    let upper = (type ?? "").uppercased()
    if ["AT", "TOPIC", "EMOJI"].contains(where: upper.contains) { return false }
    if ["WEB", "LINK", "URL", "ARTICLE", "GOODS", "VOTE", "LOTTERY"].contains(where: upper.contains) { return true }
    return normalizedOpenDynamicURL(url) != nil
}

nonisolated private func uniqueDynamicImages(_ groups: [[DynamicImageItem]]) -> [DynamicImageItem] {
    var seen = Set<String>()
    return groups.flatMap { $0 }.filter { item in
        let key = item.normalizedURL ?? item.url
        return !key.isEmpty && seen.insert(key).inserted
    }
}

nonisolated struct PinnedDynamicLinkTargets: Equatable, Sendable {
    let dynamicIDs: [String]
    let shortURLs: [URL]
    var hasAnyCandidate: Bool { !dynamicIDs.isEmpty || !shortURLs.isEmpty }
}

enum BiliContentFilter {
    nonisolated static let goodsURLPrefix = "https://gaoneng.bilibili.com/tetris"
    nonisolated static let dynamicAdKeywords = ["领券", "满减", "美团", "清仓", "热卖", "闪购", "神券", "手淘", "淘宝", "推广", "下单", "转转",
        "按摩仪", "拼多多", "优惠券", "百亿补贴", "长按复制", "全网最低", "券后价格", "手机京东", "长按copy", "长按Fu制", "全网zui低"]
    private nonisolated static let pinnedLotteryDrawCountRegex = try? NSRegularExpression(
        pattern: #"(?:抽\s*(?:取|选|送)?|揪)\s*[0-9一二三四五六七八九十两俩几]+\s*(?:位|名|个|份|人)"#,
        options: [.caseInsensitive])
    private nonisolated static let pinnedLotteryActionContextRegex = try? NSRegularExpression(
        pattern: #"(?:转发|评论|关注|点赞|三连|预约|点击).{0,12}(?:抽|开奖|中奖)"#,
        options: [.caseInsensitive])
    private nonisolated static let strictPinnedLotteryActionRegex = try? NSRegularExpression(
        pattern: #"(?:评论区?|动态|转发|关注|三连|预约|点赞).{0,14}(?:抽奖|开奖|中奖)"#,
        options: [.caseInsensitive])
    private nonisolated static let strictPinnedLotteryResultRegex = try? NSRegularExpression(
        pattern: #"(?:开奖|中奖).{0,12}(?:动态|评论|私信|公布|抽)"#,
        options: [.caseInsensitive])
    private nonisolated static let dynamicIDLinkRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:t\.bilibili\.com/|m\.bilibili\.com/dynamic/|(?:www\.)?bilibili\.com/opus/|bilibili://(?:opus/detail|following/detail|dynamic)/)(\d{6,})"#)
    private nonisolated static let shortBiliLinkRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:https?:)?//(?:b23\.tv|bili2233\.cn|bili22\.cn|bili23\.cn|bili33\.cn)/[0-9A-Za-z_-]+"#)
    private nonisolated static let goodsSubstringBytes = Array("goods".utf8)
    private nonisolated static let mallSubstringBytes = Array("mall".utf8)
    private nonisolated static let lotterySubstringBytes = Array("lottery".utf8)
    private nonisolated static let biliSubstringBytes = Array("bili".utf8)
    private nonisolated static let goodsWithGoodsKeywordBytes: [[UInt8]] = [
        "additional_type_goods", "desc_type_goods", "goods_cm_control", "goods_item_id", "goods_prefetched_cache",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsWithMallKeywordBytes: [[UInt8]] = [
        "mall.bilibili.com", "b23.tv/mall", "bilibili.com/mall",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsOtherASCIIBytes: [[UInt8]] = [
        "gaoneng.bilibili.com/tetris", "small_shop",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsCJKBytes: [[UInt8]] = ["会员购", "小黄车"].map { Array($0.utf8) }
    private nonisolated static let lotteryASCIIBytes: [[UInt8]] = [
        "rich_text_node_type_lottery", "richtext_node_type_lottery", "additional_type_lottery",
        "additional_type_upower_lottery", "upower_lottery", "lottery_svr", "/lottery/", "lottery_id=",
        "bilibili://lottery", "gift_lottery", "dynamic_lottery",
    ].map { Array($0.utf8) }
    private nonisolated static let jiangUTF8Bytes = Array("奖".utf8)
    private nonisolated static let chouUTF8Bytes = Array("抽".utf8)
    private nonisolated static let jiuUTF8Bytes = Array("揪".utf8)
    private nonisolated static let yuYueYouLiUTF8Bytes = Array("预约有礼".utf8)
    private nonisolated static let lotteryMetadataJiangCJKBytes: [[UInt8]] = [
        "互动抽奖", "预约抽奖", "充电抽奖", "抽奖动态", "中奖名单", "抽奖结果", "转发抽奖", "评论抽奖", "评论区抽奖", "动态抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let pinnedLotteryLinkContextCJKBytes: [[UInt8]] = [
        "抽奖", "开奖", "中奖", "奖品", "抽一位", "抽个", "转发抽", "评论抽", "关注抽", "三连抽", "预约抽", "大抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let strictPinnedLotteryCJKBytes: [[UInt8]] = [
        "参与抽奖", "抽奖活动", "已开奖", "来抽奖", "去抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsAdditionalTypeBytes = Array("additional_type_goods".utf8)
    private nonisolated static let lotteryAdditionalTypeBytes = Array("additional_type_lottery".utf8)
    private nonisolated static let upowerLotteryAdditionalTypeBytes = Array("additional_type_upower_lottery".utf8)
    private nonisolated static let goodsKeyBytes: [[UInt8]] = [
        "goods", "commodity", "commerce", "shop", "mall",
    ].map { Array($0.utf8) }
    private nonisolated static let dynamicAdCandidateDrawBytes = Array("dynamic_type_draw".utf8)
    private nonisolated static let dynamicAdCandidateWordBytes = Array("dynamic_type_word".utf8)
    private nonisolated static let dynamicAdCandidateArticleBytes = Array("dynamic_type_article".utf8)
    private nonisolated static let pureCJKDynamicAdBytes: [[UInt8]] = [
        "领券", "满减", "美团", "清仓", "热卖", "闪购", "神券", "手淘", "淘宝", "推广",
        "下单", "转转", "按摩仪", "拼多多", "优惠券", "百亿补贴", "长按复制", "全网最低", "券后价格", "手机京东",
    ].map { Array($0.utf8) }
    private nonisolated static let mixedDynamicAdKeywords = ["长按copy", "长按Fu制", "全网zui低"]
    private nonisolated static let mixedDynamicAdPrefixBytes: [[UInt8]] = ["长按", "全网"].map { Array($0.utf8) }
    private nonisolated static let pureCJKDynamicAdBuckets: [[[UInt8]]] = {
        var buckets = Array(repeating: [[UInt8]](), count: 64)
        for pattern in pureCJKDynamicAdBytes { buckets[Int(pattern[1] & 0x3F)].append(pattern) }
        return buckets
    }()
    private nonisolated static let mixedDynamicAdPrefixBuckets: [[[UInt8]]] = {
        var buckets = Array(repeating: [[UInt8]](), count: 64)
        for pattern in mixedDynamicAdPrefixBytes { buckets[Int(pattern[1] & 0x3F)].append(pattern) }
        return buckets
    }()

    @inline(__always) private nonisolated static func foldASCII(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte + 32) : byte
    }
    @inline(__always) private nonisolated static func withUTF8Bytes(
        _ text: String, _ body: (UnsafeBufferPointer<UInt8>) -> Bool
    ) -> Bool {
        if let result = text.utf8.withContiguousStorageIfAvailable(body) { return result }
        var copy = text
        copy.makeContiguousUTF8()
        return copy.utf8.withContiguousStorageIfAvailable(body) ?? false
    }
    private nonisolated static func equalsASCIIFolded(_ buf: UnsafeBufferPointer<UInt8>, _ lowerNeedle: [UInt8]) -> Bool {
        let count = lowerNeedle.count
        guard buf.count == count else { return false }
        for i in 0..<count where foldASCII(buf[i]) != lowerNeedle[i] { return false }
        return true
    }
    private nonisolated static func containsASCIIFolded(
        _ buf: UnsafeBufferPointer<UInt8>, _ lowerNeedle: [UInt8]
    ) -> Bool {
        let needleCount = lowerNeedle.count
        guard needleCount > 0, buf.count >= needleCount else { return false }
        let first = lowerNeedle[0]
        let limit = buf.count - needleCount
        var i = 0
        while i <= limit {
            if foldASCII(buf[i]) == first {
                var j = 1
                while j < needleCount, foldASCII(buf[i + j]) == lowerNeedle[j] { j += 1 }
                if j == needleCount { return true }
            }
            i += 1
        }
        return false
    }
    private nonisolated static func containsExactUTF8(_ buf: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0, buf.count >= needleCount else { return false }
        let first = needle[0]
        let limit = buf.count - needleCount
        var i = 0
        while i <= limit {
            if buf[i] == first {
                var j = 1
                while j < needleCount, buf[i + j] == needle[j] { j += 1 }
                if j == needleCount { return true }
            }
            i += 1
        }
        return false
    }
    @inline(__always) private nonisolated static func matchesBytesAt(
        _ buf: UnsafeBufferPointer<UInt8>, index: Int, pattern: [UInt8]
    ) -> Bool {
        let len = pattern.count
        guard index + len <= buf.count else { return false }
        for offset in 0..<len where buf[index + offset] != pattern[offset] { return false }
        return true
    }
    private nonisolated static func scanScriptFlags(
        _ buf: UnsafeBufferPointer<UInt8>
    ) -> (hasASCIIAlpha: Bool, hasNonASCII: Bool) {
        var hasASCIIAlpha = false
        var hasNonASCII = false
        for byte in buf {
            if byte >= 0x80 {
                hasNonASCII = true
                if hasASCIIAlpha { return (true, true) }
            } else if (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) {
                hasASCIIAlpha = true
                if hasNonASCII { return (true, true) }
            }
        }
        return (hasASCIIAlpha, hasNonASCII)
    }
    private nonisolated static func containsSlash(_ buf: UnsafeBufferPointer<UInt8>) -> Bool {
        for byte in buf where byte == 0x2F { return true }
        return false
    }
    private nonisolated static func containsDoubleSlash(_ buf: UnsafeBufferPointer<UInt8>) -> Bool {
        guard buf.count >= 2 else { return false }
        var prev: UInt8 = 0
        for byte in buf {
            if byte == 0x2F && prev == 0x2F { return true }
            prev = byte
        }
        return false
    }

    nonisolated static func isGoodsDynamicAdditionalType(_ type: String?) -> Bool {
        guard let type, type.utf8.count >= goodsAdditionalTypeBytes.count else { return false }
        return withUTF8Bytes(type) { containsASCIIFolded($0, goodsAdditionalTypeBytes) }
    }
    nonisolated static func isLotteryDynamicAdditionalType(_ type: String?) -> Bool {
        guard let type, type.utf8.count >= lotteryAdditionalTypeBytes.count else { return false }
        return withUTF8Bytes(type) {
            containsASCIIFolded($0, lotteryAdditionalTypeBytes)
                || containsASCIIFolded($0, upowerLotteryAdditionalTypeBytes)
        }
    }
    nonisolated static func isGoodsKey(_ key: String) -> Bool {
        guard key.utf8.count >= 4 else { return false }
        return withUTF8Bytes(key) { buf in
            for pattern in goodsKeyBytes where containsASCIIFolded(buf, pattern) { return true }
            return false
        }
    }
    nonisolated static func isLotteryKey(_ key: String) -> Bool {
        guard key.utf8.count >= lotterySubstringBytes.count else { return false }
        return withUTF8Bytes(key) { containsASCIIFolded($0, lotterySubstringBytes) }
    }
    nonisolated static func isGoodsText(_ text: String) -> Bool {
        guard text.utf8.count >= 9 else { return false } // min pattern length: "会员购"/"小黄车" = 9 UTF-8 bytes, "small_shop" = 10
        return withUTF8Bytes(text) { buf in
            let flags = scanScriptFlags(buf)
            if flags.hasASCIIAlpha {
                if containsASCIIFolded(buf, goodsSubstringBytes) {
                    for pattern in goodsWithGoodsKeywordBytes where containsASCIIFolded(buf, pattern) { return true }
                }
                if containsASCIIFolded(buf, mallSubstringBytes) {
                    for pattern in goodsWithMallKeywordBytes where containsASCIIFolded(buf, pattern) { return true }
                }
                for pattern in goodsOtherASCIIBytes where containsASCIIFolded(buf, pattern) { return true }
            }
            if flags.hasNonASCII {
                for pattern in goodsCJKBytes where containsExactUTF8(buf, pattern) { return true }
            }
            return false
        }
    }
    nonisolated static func isLotteryMetadataText(_ text: String) -> Bool {
        guard text.utf8.count >= 9 else { return false } // min pattern length: "/lottery/" = 9 bytes, CJK 4-char = 12 bytes
        return withUTF8Bytes(text) { buf in
            let flags = scanScriptFlags(buf)
            if flags.hasASCIIAlpha, containsASCIIFolded(buf, lotterySubstringBytes) {
                for pattern in lotteryASCIIBytes where containsASCIIFolded(buf, pattern) { return true }
            }
            if flags.hasNonASCII {
                if containsExactUTF8(buf, jiangUTF8Bytes) {
                    for pattern in lotteryMetadataJiangCJKBytes where containsExactUTF8(buf, pattern) { return true }
                }
                if containsExactUTF8(buf, yuYueYouLiUTF8Bytes) { return true }
            }
            return false
        }
    }
    nonisolated static func isPinnedLotteryLinkContextText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if isLotteryMetadataText(text) { return true }
        let matchedOrNeedsRegex: (matched: Bool, needsRegex: Bool) = {
            var matched = false
            var needsRegex = false
            _ = withUTF8Bytes(text) { buf in
                let hasChou = containsExactUTF8(buf, chouUTF8Bytes)
                let hasJiang = containsExactUTF8(buf, jiangUTF8Bytes)
                if hasChou || hasJiang {
                    for pattern in pinnedLotteryLinkContextCJKBytes where containsExactUTF8(buf, pattern) {
                        matched = true
                        return true
                    }
                    needsRegex = true
                    return false
                }
                if containsExactUTF8(buf, jiuUTF8Bytes) {
                    needsRegex = true
                }
                return false
            }
            return (matched, needsRegex)
        }()
        if matchedOrNeedsRegex.matched { return true }
        guard matchedOrNeedsRegex.needsRegex else { return false }
        return matchesRegex(pinnedLotteryDrawCountRegex, in: text)
            || matchesRegex(pinnedLotteryActionContextRegex, in: text)
    }
    nonisolated static func isStrictPinnedLotteryText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if isLotteryMetadataText(text) { return true }
        let matchedOrNeedsRegex: (matched: Bool, needsRegex: Bool) = {
            var matched = false
            var needsRegex = false
            _ = withUTF8Bytes(text) { buf in
                let hasJiang = containsExactUTF8(buf, jiangUTF8Bytes)
                if hasJiang {
                    for pattern in strictPinnedLotteryCJKBytes where containsExactUTF8(buf, pattern) {
                        matched = true
                        return true
                    }
                    needsRegex = true
                    return false
                }
                if containsExactUTF8(buf, chouUTF8Bytes) || containsExactUTF8(buf, jiuUTF8Bytes) {
                    needsRegex = true
                }
                return false
            }
            return (matched, needsRegex)
        }()
        if matchedOrNeedsRegex.matched { return true }
        guard matchedOrNeedsRegex.needsRegex else { return false }
        return matchesRegex(pinnedLotteryDrawCountRegex, in: text)
            || matchesRegex(strictPinnedLotteryActionRegex, in: text)
            || matchesRegex(strictPinnedLotteryResultRegex, in: text)
    }
    nonisolated static func extractDynamicIDs(from text: String) -> [String] {
        guard let regex = dynamicIDLinkRegex, text.utf8.count >= 20 else { return [] }
        let mayContainLink = withUTF8Bytes(text) { containsSlash($0) && containsASCIIFolded($0, biliSubstringBytes) }
        guard mayContainLink else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var ids: [String] = []
        for match in regex.matches(in: text, range: range) {
            guard match.numberOfRanges > 1, let captureRange = Range(match.range(at: 1), in: text) else { continue }
            let id = String(text[captureRange])
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }
    nonisolated static func extractDynamicLinkTargets(from content: CommentContent?) -> PinnedDynamicLinkTargets {
        guard let content else { return PinnedDynamicLinkTargets(dynamicIDs: [], shortURLs: []) }
        var rawStrings: [String] = []
        if let message = content.message?.trimmedNil { rawStrings.append(message) }
        collectJSONStrings(in: content.jumpURLs, into: &rawStrings)
        var seenIDs = Set<String>()
        var dynamicIDs: [String] = []
        var seenShortURLs = Set<String>()
        var shortURLs: [URL] = []
        for text in rawStrings {
            for id in extractDynamicIDs(from: text) where seenIDs.insert(id).inserted {
                dynamicIDs.append(id)
            }
            if let regex = shortBiliLinkRegex, text.utf8.count >= 10,
                withUTF8Bytes(text, containsDoubleSlash)
            {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in regex.matches(in: text, range: range) {
                    guard let matchRange = Range(match.range, in: text) else { continue }
                    let raw = String(text[matchRange])
                    let normalized = raw.hasPrefix("//") ? "https:\(raw)" : raw
                    if let url = URL(string: normalized), seenShortURLs.insert(url.absoluteString).inserted {
                        shortURLs.append(url)
                    }
                }
            }
        }
        return PinnedDynamicLinkTargets(dynamicIDs: dynamicIDs, shortURLs: shortURLs)
    }
    nonisolated static func jumpURLTitles(in value: DynamicJSONValue?) -> [String] {
        var titles: [String] = []
        collectJumpURLTitles(in: value, into: &titles)
        return titles
    }
    private nonisolated static func matchesRegex(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }
    private nonisolated static func collectJSONStrings(in value: DynamicJSONValue?, into result: inout [String]) {
        guard let value else { return }
        switch value {
        case .string(let s), .number(let s):
            if let trimmed = s.trimmedNil { result.append(trimmed) }
        case .array(let values):
            for child in values { collectJSONStrings(in: child, into: &result) }
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return }
            for (key, child) in object {
                if let trimmedKey = key.trimmedNil { result.append(trimmedKey) }
                collectJSONStrings(in: child, into: &result)
            }
        case .bool, .null:
            break
        }
    }
    private nonisolated static func collectJumpURLTitles(in value: DynamicJSONValue?, into titles: inout [String]) {
        guard let value else { return }
        switch value {
        case .array(let values):
            for child in values { collectJumpURLTitles(in: child, into: &titles) }
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return }
            for key in ["title", "orig_text"] {
                if let text = object[key]?.textValueForDynamicParsing?.trimmedNil { titles.append(text) }
            }
            for child in object.values { collectJumpURLTitles(in: child, into: &titles) }
        case .string, .number, .bool, .null:
            break
        }
    }
    nonisolated static func isDynamicAdCandidateType(_ type: String?) -> Bool {
        guard let type else { return false }
        let len = type.utf8.count
        guard len == 17 || len == 20 else { return false }
        return withUTF8Bytes(type) { buf in
            if len == 17 {
                return equalsASCIIFolded(buf, dynamicAdCandidateDrawBytes)
                    || equalsASCIIFolded(buf, dynamicAdCandidateWordBytes)
            }
            return equalsASCIIFolded(buf, dynamicAdCandidateArticleBytes)
        }
    }
    nonisolated static func isDynamicAdText(_ text: String?) -> Bool {
        guard let text, text.utf8.count >= 6 else { return false }
        var needsMixedCheck = false
        let matchedPureCJK = withUTF8Bytes(text) { buf in
            let count = buf.count
            guard count >= 6 else { return false }
            let limit = count - 5
            var i = 0
            while i < limit {
                let b0 = buf[i]
                if b0 >= 0xE4 && b0 <= 0xE9 {
                    let slot = Int(buf[i + 1] & 0x3F)
                    let candidates = pureCJKDynamicAdBuckets[slot]
                    if !candidates.isEmpty {
                        for pattern in candidates where matchesBytesAt(buf, index: i, pattern: pattern) {
                            return true
                        }
                    }
                    if !needsMixedCheck {
                        let prefixCandidates = mixedDynamicAdPrefixBuckets[slot]
                        if !prefixCandidates.isEmpty {
                            for prefix in prefixCandidates where matchesBytesAt(buf, index: i, pattern: prefix) {
                                needsMixedCheck = true
                                break
                            }
                        }
                    }
                    i += 3
                } else if b0 < 0x80 {
                    i += 1
                } else if b0 < 0xE0 {
                    i += 2
                } else if b0 < 0xF0 {
                    i += 3
                } else {
                    i += 4
                }
            }
            return false
        }
        if matchedPureCJK { return true }
        guard needsMixedCheck else { return false }
        return mixedDynamicAdKeywords.contains { text.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) != nil }
    }
}

nonisolated struct BiliCommentFilterPolicy: Equatable, Sendable {
    let blocksGoodsComments, blocksPinnedLotteryComments, blocksAtOnlyComments: Bool
    let blockedAtMentionLimit: Int
    let blockedKeywords: [String]
    let blockedAuthorMIDs: Set<Int64>
    init(blocksGoodsComments: Bool = true, blocksPinnedLotteryComments: Bool = false,
        blocksAtOnlyComments: Bool = false, blockedAtMentionLimit: Int = 0,
        blockedKeywords: [String] = [], blockedAuthorMIDs: Set<Int64> = []) {
        self.blocksGoodsComments = blocksGoodsComments
        self.blocksPinnedLotteryComments = blocksPinnedLotteryComments
        self.blocksAtOnlyComments = blocksAtOnlyComments
        self.blockedAtMentionLimit = max(0, blockedAtMentionLimit)
        self.blockedKeywords = blockedKeywords.compactMap(\.trimmedNil)
        self.blockedAuthorMIDs = blockedAuthorMIDs
    }
    func shouldHide(_ comment: Comment) -> Bool {
        if let mid = comment.member?.mid?.trimmedNil.flatMap(Int64.init),
            blockedAuthorMIDs.contains(mid) { return true }
        if blocksGoodsComments, comment.containsGoodsPromotion { return true }
        if blocksPinnedLotteryComments, comment.containsPinnedLotteryDynamic { return true }
        if blocksAtOnlyComments, Self.isAtOnlyComment(comment) { return true }
        if blockedAtMentionLimit > 0, (comment.content?.mentions.count ?? 0) >= blockedAtMentionLimit { return true }
        if !blockedKeywords.isEmpty, let message = comment.content?.message, !message.isEmpty,
            Self.matchesBlockedKeywords(blockedKeywords, in: message)
        { return true }
        return false
    }
    func filter(_ comments: [Comment]) -> [Comment] {
        comments.compactMap { comment in
            guard !shouldHide(comment) else { return nil }
            guard let nested = comment.replies, !nested.isEmpty else { return comment }
            let filteredNested = nested.filter { !shouldHide($0) }
            guard filteredNested.count != nested.count else { return comment }
            return comment.withReplies(filteredNested)
        }
    }
    private static let regexCacheLock = NSLock()
    private nonisolated(unsafe) static var compiledRegexCache: [String: NSRegularExpression?] = [:]
    private static func cachedRegex(forPattern pattern: String) -> NSRegularExpression? {
        regexCacheLock.withLock {
            if let cached = compiledRegexCache[pattern] { return cached }
            let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            if compiledRegexCache.count >= 128 { compiledRegexCache.removeAll(keepingCapacity: true) }
            compiledRegexCache[pattern] = compiled
            return compiled
        }
    }
    static func matchesBlockedKeywords(_ keywords: [String], in message: String) -> Bool {
        var cachedSearchRange: NSRange?
        for keyword in keywords {
            if keyword.count >= 2, keyword.hasPrefix("/"), keyword.hasSuffix("/") {
                let pattern = String(keyword.dropFirst().dropLast())
                if !pattern.isEmpty, let regex = cachedRegex(forPattern: pattern) {
                    let searchRange = cachedSearchRange ?? {
                        let range = NSRange(message.startIndex..<message.endIndex, in: message)
                        cachedSearchRange = range
                        return range
                    }()
                    if regex.firstMatch(in: message, range: searchRange) != nil { return true }
                }
            }
            if message.range(of: keyword, options: [.caseInsensitive, .widthInsensitive]) != nil { return true }
        }
        return false
    }
    static func isAtOnlyComment(_ comment: Comment) -> Bool {
        guard let content = comment.content, !content.mentions.isEmpty, content.emotes.isEmpty,
            content.pictures.isEmpty, let message = content.message, !message.isEmpty
        else { return false }
        let mentionNames = Set(content.mentions.compactMap { m -> String? in
            guard let trimmed = m.text.trimmedNil else { return nil }
            return trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        })
        guard !mentionNames.isEmpty else { return false }
        var index = message.startIndex
        if let rootID = comment.rootID, let parentID = comment.parentID, rootID != parentID {
            guard let colonIndex = message.firstIndex(of: ":") else { return false }
            index = message.index(after: colonIndex)
        }
        var hasAtToken = false
        while index < message.endIndex {
            let ch = message[index]
            if ch == " " || ch == "\n" || ch == "\r" || ch == "\t" {
                index = message.index(after: index)
                continue
            }
            guard ch == "@" else { return false }
            index = message.index(after: index)
            let nameStart = index
            while index < message.endIndex, !" @\n\r\t".contains(message[index]) {
                index = message.index(after: index)
            }
            guard index > nameStart, mentionNames.contains(String(message[nameStart..<index])) else { return false }
            hasAtToken = true
        }
        return hasAtToken
    }
}

nonisolated private struct DynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }
    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

nonisolated enum DynamicJSONValue: Codable, Hashable, Sendable {
    case string(String), number(String), bool(Bool), array([DynamicJSONValue]), object([String: DynamicJSONValue]), null
    private static let textLookupKeys = ["text", "orig_text", "raw_text", "content", "summary", "desc", "title"]
    private static let majorFallbackKeys = ["common", "article", "pgc", "courses", "music", "medialist", "ugc_season"]
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() {
                self = .null
                return
            }
            if let value = try? single.decode(String.self) {
                self = .string(value)
                return
            }
            if let object = try? decoder.container(keyedBy: DynamicCodingKey.self) {
                let keys = object.allKeys
                var values = [String: DynamicJSONValue](minimumCapacity: keys.count)
                for key in keys {
                    values[key.stringValue] = try? object.decode(DynamicJSONValue.self, forKey: key)
                }
                self = .object(values)
                return
            }
            if let value = try? single.decode(Int.self) {
                self = .number(String(value))
                return
            }
            if var array = try? decoder.unkeyedContainer() {
                var values = [DynamicJSONValue]()
                if let count = array.count { values.reserveCapacity(count) }
                while !array.isAtEnd {
                    if let value = try? array.decode(DynamicJSONValue.self) {
                        values.append(value)
                    } else { _ = try? array.decode(DynamicDiscardedValue.self) }
                }
                self = .array(values)
                return
            }
            if let value = try? single.decode(Bool.self) {
                self = .bool(value)
                return
            }
            if let value = try? single.decode(Double.self) {
                self = .number(BiliFormatters.fixedDecimal(value, fractionDigits: 3))
                return
            }
            self = .null
            return
        }
        if let object = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            let keys = object.allKeys
            var values = [String: DynamicJSONValue](minimumCapacity: keys.count)
            for key in keys {
                values[key.stringValue] = try? object.decode(DynamicJSONValue.self, forKey: key)
            }
            self = .object(values)
            return
        }
        if var array = try? decoder.unkeyedContainer() {
            var values = [DynamicJSONValue]()
            if let count = array.count { values.reserveCapacity(count) }
            while !array.isAtEnd {
                if let value = try? array.decode(DynamicJSONValue.self) {
                    values.append(value)
                } else { _ = try? array.decode(DynamicDiscardedValue.self) }
            }
            self = .array(values)
            return
        }
        self = .null
    }
    func encode(to encoder: Encoder) throws {
        switch self {
        case .string(let value), .number(let value):
            var c = encoder.singleValueContainer()
            try c.encode(value)
        case .bool(let value):
            var c = encoder.singleValueContainer()
            try c.encode(value)
        case .array(let values):
            var c = encoder.unkeyedContainer()
            for value in values { try c.encode(value) }
        case .object(let object):
            var c = encoder.container(keyedBy: DynamicCodingKey.self)
            for (key, value) in object {
                if let codingKey = DynamicCodingKey(stringValue: key) { try c.encode(value, forKey: codingKey) }
            }
        case .null:
            var c = encoder.singleValueContainer()
            try c.encodeNil()
        }
    }
    var textValue: String? {
        switch self {
        case .string(let value), .number(let value): value
        case .bool, .array, .object, .null: nil
        }
    }
    var dynamicDisplayText: String? {
        switch self {
        case .string(let value), .number(let value): value
        case .array(let values): joinedDynamicText(values.map(\.dynamicDisplayText))
        case .object(let object):
            object["rich_text_nodes"]?.richTextNodesDisplayText
                ?? firstNonBlankDynamicText(Self.textLookupKeys.map { object[$0]?.dynamicDisplayText })
        case .bool, .null: nil
        }
    }
    var dynamicTextSegments: [DynamicTextSegment] {
        switch self {
        case .string(let value), .number(let value): return dynamicPlainTextSegments(value)
        case .array(let values): return normalizedDynamicSegments(values.flatMap(\.dynamicTextSegments))
        case .object(let object):
            if let richText = object["rich_text_nodes"]?.richTextNodesSegments, !richText.isEmpty { return richText }
            return firstNonEmptyDynamicSegments(Self.textLookupKeys.map { object[$0]?.dynamicTextSegments ?? [] })
        case .bool, .null: return []
        }
    }
    var richTextNodesDisplayText: String? { DynamicTextSegment.displayText(from: richTextNodesSegments) }
    var richTextNodesSegments: [DynamicTextSegment] {
        switch self {
        case .array(let values): normalizedDynamicSegments(values.flatMap(\.richTextNodeSegments))
        case .object: richTextNodeSegments
        case .string(let value), .number(let value): dynamicPlainTextSegments(value)
        case .bool, .null: []
        }
    }
    var richTextNodeSegments: [DynamicTextSegment] {
        switch self {
        case .object(let object):
            let type = object["type"]?.textValue
            let emojiObj = object["emoji"]?.objectValue
            let text = firstNonBlankDynamicText([object.firstText("text", "orig_text", "raw_text"), emojiObj?["text"]?.textValue])
            let emojiText = firstNonBlankDynamicText([emojiObj?["text"]?.textValue, object["emoji"]?.textValue, text])
            let emojiURL = firstNonBlankDynamicText([
                emojiObj?.firstText("icon_url", "url", "gif_url", "image_url", "img_url", "webp_url"),
                object.firstText("icon_url", "emoji_url"), ])?.normalizedBiliURL()
            if emojiObj != nil || (type ?? "").uppercased().contains("EMOJI"), let emojiText, !emojiText.isEmpty {
                return [.emoji(text: emojiText, url: emojiURL)]
            }
            if let mention = BiliMentionExtractor.richTextMention(object: object, type: type, text: text) {
                return [.mention(text: mention.text, mid: mention.mid, url: mention.url)]
            }
            let linkCandidate = object.firstText("jump_url", "url", "uri", "link")
            if shouldRenderDynamicLinkNode(type: type, url: linkCandidate),
                let url = normalizedOpenDynamicURL(linkCandidate ?? text)
            { return [.link(title: "查看链接", url: url)] }
            return dynamicPlainTextSegments(text)
        case .string(let value), .number(let value): return dynamicPlainTextSegments(value)
        case .array, .bool, .null: return []
        }
    }
    var dynamicImageItems: [DynamicImageItem] {
        switch self {
        case .array(let values): return values.flatMap(\.dynamicImageItems)
        case .object(let object):
            let head = imageItem(from: object).map { [[$0]] } ?? []
            return uniqueDynamicImages(head + ["pics", "images", "items", "covers"].map { object[$0]?.dynamicImageItems ?? [] })
        case .string, .number, .bool, .null: return []
        }
    }
    var dynamicMajorFallbackDisplayText: String? {
        switch self {
        case .object(let object): firstNonBlankDynamicText(
            Self.majorFallbackKeys.map { object[$0]?.dynamicDisplayText })
        case .array(let values): firstNonBlankDynamicText(values.map(\.dynamicMajorFallbackDisplayText))
        case .string, .number, .bool, .null: nil
        }
    }
    var dynamicMajorFallbackTextSegments: [DynamicTextSegment] {
        switch self {
        case .object(let object): firstNonEmptyDynamicSegments(
            Self.majorFallbackKeys.map { object[$0]?.dynamicTextSegments ?? [] })
        case .array(let values): firstNonEmptyDynamicSegments(values.map(\.dynamicMajorFallbackTextSegments))
        case .string, .number, .bool, .null: []
        }
    }
    var dynamicMajorFallbackImageItems: [DynamicImageItem] {
        switch self {
        case .object(let object): uniqueDynamicImages(Self.majorFallbackKeys.map { object[$0]?.dynamicImageItems
            ?? [] })
        case .array(let values): uniqueDynamicImages(values.map(\.dynamicMajorFallbackImageItems))
        case .string, .number, .bool, .null: []
        }
    }
    var dynamicMajorFallbackArchive: DynamicArchive? {
        switch self {
        case .object(let object):
            for key in ["common", "ugc_season", "medialist", "archive", "video"] {
                if let archive = object[key]?.dynamicVideoArchiveCandidate { return archive }
            }
            return dynamicVideoArchiveCandidate
        case .array(let values): return values.lazy.compactMap(\.dynamicMajorFallbackArchive).first
        case .string, .number, .bool, .null: return nil
        }
    }
    var dynamicMajorFallbackLive: DynamicLive? {
        switch self {
        case .object(let object):
            for key in ["live", "live_rcmd", "common", "additional"] {
                if let value = object[key], let data = try? JSONEncoder.bili.encode(value),
                    let live = try? JSONDecoder.bili.decode(DynamicLive.self, from: data), live.hasLiveIdentity
                { return live }
            }
            return nil
        case .array(let values): return values.lazy.compactMap(\.dynamicMajorFallbackLive).first
        case .string, .number, .bool, .null: return nil
        }
    }
    var containsGoodsMetadata: Bool {
        switch self {
        case .string(let value), .number(let value): return BiliContentFilter.isGoodsText(value)
        case .bool, .null: return false
        case .array(let values): return values.contains(where: \.containsGoodsMetadata)
        case .object(let object):
            return object.contains { key, value in
                (BiliContentFilter.isGoodsKey(key) && !value.isEmptyMetadataValue)
                    || BiliContentFilter.isGoodsText(key) || value.containsGoodsMetadata
            }
        }
    }
    var containsLotteryMetadata: Bool {
        switch self {
        case .string(let value), .number(let value): return BiliContentFilter.isLotteryMetadataText(value)
        case .bool, .null: return false
        case .array(let values): return values.contains(where: \.containsLotteryMetadata)
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return false }
            return object.contains { key, value in
                (BiliContentFilter.isLotteryKey(key) && value.isTruthyLotteryMetadataValue)
                    || BiliContentFilter.isLotteryMetadataText(key) || value.containsLotteryMetadata
            }
        }
    }
    var accountVideoEntries: [AccountVideoEntry] {
        switch self {
        case .array(let values): return values.compactMap(\.accountVideoEntry)
        case .object(let object):
            for key in ["list", "medias", "items", "archives"] {
                let entries = object[key]?.accountVideoEntries ?? []
                if !entries.isEmpty { return entries }
            }
            return accountVideoEntry.map { [$0] } ?? []
        case .string, .number, .bool, .null: return []
        }
    }
    var intValueForDynamicParsing: Int? { intValue }
    var textValueForDynamicParsing: String? { textValue }
    var objectValueForDynamicParsing: [String: DynamicJSONValue]? { objectValue }
    private var dynamicVideoArchiveCandidate: DynamicArchive? {
        objectValue.flatMap(DynamicArchive.init(fallbackObject:))
    }
    private var accountVideoEntry: AccountVideoEntry? {
        guard case .object(let object) = self else { return nil }
        let history = object["history"]?.objectValue
        let upper = object["upper"]?.objectValue
        let ownerObject = object["owner"]?.objectValue
        let statObject = object.firstObject("stat", "cnt_info")
        let routeURL = object.firstText("uri", "url", "link")
        let isPGCHistory = history?["business"]?.textValue?.lowercased().contains("pgc") == true
        let routePGCEpisodeID = Self.pgcID(from: routeURL, prefix: "ep")
        let rawPGCEpisodeID = Self.positiveID(history?.firstInt("epid", "ep_id") ?? object.firstInt("epid", "ep_id"))
            ?? (isPGCHistory ? Self.positiveID(history?["oid"]?.intValue) : nil)
        let isPGC = routePGCEpisodeID != nil || rawPGCEpisodeID != nil || isPGCHistory
            || routeURL?.contains("/bangumi/play/") == true
        let pgcEpisodeID = isPGC ? (routePGCEpisodeID ?? rawPGCEpisodeID) : nil
        let pgcSeasonID = isPGC ? (Self.positiveID(object["season_id"]?.intValue ?? history?["season_id"]?.intValue)
                ?? Self.pgcID(from: routeURL, prefix: "ss")) : nil
        let routeBVID = firstNonBlankDynamicText([
            object["bvid"]?.textValue, history?["bvid"]?.textValue, object["bvid_str"]?.textValue,
        ]) ?? extractLooseBVID(routeURL)
        guard let bvid = (routeBVID ?? pgcEpisodeID.map { "ep\($0)" } ?? pgcSeasonID.map { "ss\($0)" })?.emptyToNil else {
            return nil
        }
        let aid = object["aid"]?.intValue ?? history?["aid"]?.intValue
            ?? (!isPGC ? (object.firstInt("id", "rid") ?? history?["oid"]?.intValue) : nil)
        let title = object.firstText("title", "long_title", "name") ?? "未命名视频"
        let pic = object.firstText("pic", "cover", "cover_url", "thumbnail")?.normalizedBiliURL()
        let duration = object["duration"]?.intValue
        let cid =
            object["cid"]?.intValue ?? object["ugc"]?.objectValue?["first_cid"]?.intValue
            ?? history?["cid"]?.intValue
        let ownerMID = upper?["mid"]?.intValue ?? ownerObject?["mid"]?.intValue ?? object.firstInt("author_mid", "mid")
        let ownerName = firstNonBlankDynamicText([
            upper?["name"]?.textValue, ownerObject?["name"]?.textValue,
            object.firstText("author_name", "author", "owner_name"), ])
        let ownerFace = firstNonBlankDynamicText([
            upper?["face"]?.textValue, ownerObject?["face"]?.textValue, object.firstText("author_face", "owner_face"),
        ])?.normalizedBiliURL()
        let owner = (ownerMID != nil || ownerName != nil || ownerFace != nil)
            ? VideoOwner(mid: ownerMID ?? 0, name: ownerName ?? "", face: ownerFace) : nil
        let stat = VideoStat(view: statObject?.firstInt("play", "view"), danmaku: statObject?["danmaku"]?.intValue,
            reply: statObject?["reply"]?.intValue, like: statObject?["like"]?.intValue,
            coin: statObject?["coin"]?.intValue, favorite: statObject?.firstInt("collect", "favorite"))
        let timestamp = ["view_at", "fav_time", "add_at", "mtime", "ctime"].lazy.compactMap { object[$0]?.doubleValue }.first
        let playbackTime = object["progress"]?.doubleValue.map { $0 < 0 ? TimeInterval(duration ?? 0) : TimeInterval($0) }
        let historyBusiness = history?["business"]?.textValue?.trimmedNil
        let historyOID = Self.positiveID(history?["oid"]?.intValue)
        let historyBadge = object.firstText("badge", "tag_name")?.trimmedNil
        let historyRawKID = object.firstText("kid") ?? history?["kid"]?.textValue
        let prefersPGCPlaceholder = isPGC || VideoItem.matchesPGCHistoryHint(badge: historyBadge, ownerName: ownerName)
        return AccountVideoEntry(
            bvid: bvid, aid: aid, title: title, pic: pic, duration: duration, owner: owner, stat: stat, cid: cid,
            savedAt: timestamp.map { Date(timeIntervalSince1970: $0) } ?? Date(), playbackTime: playbackTime,
            playbackDuration: duration.map(TimeInterval.init), pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID,
            prefersPGCPlaceholder: prefersPGCPlaceholder, historyBusiness: historyBusiness, historyOID: historyOID,
            historyBadge: historyBadge, historyRawKID: historyRawKID)
    }
    private func imageItem(from object: [String: DynamicJSONValue]) -> DynamicImageItem? {
        guard let url = object.firstText("src", "url", "img_src", "raw_url", "image_url", "cover", "cover_url", "pic",
            "thumb", "thumbnail", "gif_url", "gifUrl", "animated_url", "animatedUrl")?.emptyToNil
        else { return nil }
        let livePhotoValue = object["live_photo"] ?? object["livePhoto"]
        let isExplicitLive = dynamicTruthy(object["is_live_photo"]) || dynamicTruthy(object["isLivePhoto"])
        let livePhotoFlag = isExplicitLive ? "live-photo"
            : (livePhotoValue.map { dynamicTruthy($0) ? "live-photo" : $0.textValue } ?? nil)
        let livePhotoObjectURL = livePhotoValue?.objectValue?.firstText(
            "video_url", "video_src", "live_video_url", "liveVideoUrl", "videoUrl", "url", "src")
        return DynamicImageItem(
            url: url, width: object.firstInt("width", "img_width", "image_width", "w"),
            height: object.firstInt("height", "img_height", "image_height", "h"),
            size: ["size", "img_size", "image_size"].lazy.compactMap { object[$0]?.doubleValue }.first,
            mediaType: firstNonBlankDynamicText([
                object.firstText("media_type", "mediaType", "mime_type", "mimeType", "image_type", "imageType",
                    "img_type", "picture_type", "type", "format"),
                livePhotoFlag, ]),
            isLivePhoto: isExplicitLive || dynamicTruthy(livePhotoValue), liveVideoURL: firstNonBlankDynamicText([
                object.firstText("live_video_url", "liveVideoUrl", "video_url", "videoUrl", "video_src", "videoSrc",
                    "live_url", "liveUrl"),
                livePhotoObjectURL, ]),
            isAnimatedGIF: dynamicTruthy(object["is_gif"]) || dynamicTruthy(object["isGif"]),
            animatedImageURL: object.firstText("gif_url", "gifUrl", "animated_url", "animatedUrl"))
    }
    private func dynamicTruthy(_ value: DynamicJSONValue?) -> Bool {
        switch value {
        case .bool(let flag): return flag
        case .number(let s), .string(let s):
            return ["1", "true", "yes", "on", "live", "live-photo", "livephoto"].contains(s.trimmedNil?.lowercased() ?? "")
        default: return false
        }
    }
    private var intValue: Int? {
        switch self {
        case .number(let s), .string(let s): Int(s)
        case .bool(let flag): flag ? 1 : 0
        case .array, .object, .null: nil
        }
    }
    private var doubleValue: Double? {
        switch self {
        case .number(let s), .string(let s): Double(s)
        case .bool, .array, .object, .null: nil
        }
    }
    private var objectValue: [String: DynamicJSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }
    private var isEmptyMetadataValue: Bool {
        switch self {
        case .null: true
        case .string(let s), .number(let s): s.trimmedNil == nil
        case .bool: false
        case .array(let values): values.isEmpty
        case .object(let object): object.isEmpty
        }
    }
    private var isTruthyLotteryMetadataValue: Bool {
        switch self {
        case .null:
            return false
        case .bool(let v):
            return v
        case .number(let s):
            return (Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        case .string(let s):
            guard let trimmed = s.trimmedNil?.lowercased() else { return false }
            return !["0", "false", "no", "null", "none"].contains(trimmed)
        case .array(let values):
            return !values.isEmpty
        case .object(let object):
            return !object.isEmpty
        }
    }
    private static func pgcID(from text: String?, prefix: String) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        var searchStart = text.startIndex
        while let prefixRange = text.range(of: prefix, range: searchStart..<text.endIndex) {
            var cursor = prefixRange.upperBound
            if cursor < text.endIndex, text[cursor] == "/" { cursor = text.index(after: cursor) }
            let digitStart = cursor
            while cursor < text.endIndex, text[cursor].isASCII, text[cursor].isNumber {
                cursor = text.index(after: cursor)
            }
            if cursor > digitStart, let parsed = positiveID(Int(text[digitStart..<cursor])) { return parsed }
            searchStart = prefixRange.upperBound
        }
        return nil
    }
    private static func positiveID(_ value: Int?) -> Int? { (value ?? 0) > 0 ? value : nil }
}

nonisolated private struct DynamicDiscardedValue: Decodable {}

nonisolated struct DynamicFeedData: Decodable, Hashable {
    let items: [DynamicFeedItem]?
    let hasMore: Bool?
    let offset: String?
    enum CodingKeys: String, CodingKey { case items, offset, hasMore = "has_more" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.opt(.items)
        hasMore = c.lossyBool(.hasMore)
        offset = c.lossyStr(.offset)
    }
}

nonisolated struct DynamicDetailData: Decodable, Hashable { let item: DynamicFeedItem? }

nonisolated struct DynamicPortalData: Decodable, Hashable {
    let liveUsers: DynamicPortalLiveUsers?
    let upList: DynamicPortalUpList?
    enum CodingKeys: String, CodingKey { case liveUsers = "live_users", upList = "up_list" }
}

nonisolated struct DynamicPortalLiveUsers: Decodable, Hashable {
    let count: Int?
    let items: [DynamicPortalLiveUser]
    enum CodingKeys: String, CodingKey { case count, items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        items = try c.opt(.items) ?? []
    }
}

nonisolated struct DynamicPortalUpList: Decodable, Hashable {
    let items: [DynamicPortalUpItem]
    let hasMore: Bool?
    let offset: String?
    enum CodingKeys: String, CodingKey { case items, offset, hasMore = "has_more" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.opt(.items) ?? []
        hasMore = c.lossyBool(.hasMore)
        offset = c.lossyStr(.offset)
    }
}

nonisolated struct DynamicPortalUpItem: Decodable, Hashable {
    let mid: Int
    let uname: String
    let face: String?
    let hasUpdate: Bool?
    enum CodingKeys: String, CodingKey { case mid, uname, name, face, hasUpdate = "has_update" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        uname = c.lossyStr(.uname, .name) ?? ""
        face = c.lossyStr(.face)?.normalizedBiliURL()
        hasUpdate = c.lossyBool(.hasUpdate)
    }
    var owner: VideoOwner { VideoOwner(mid: mid, name: uname, face: face) }
}

nonisolated struct DynamicPortalLiveUser: Decodable, Hashable {
    let mid: Int
    let uname: String
    let face: String?
    let roomID: Int?
    let title: String?
    enum CodingKeys: String, CodingKey {
        case mid, uname, name, face, title, roomID = "room_id", roomIDAlt = "roomid", roomIDCamel = "roomId"
        case jumpURL = "jump_url"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        uname = c.lossyStr(.uname, .name) ?? ""
        face = c.lossyStr(.face)?.normalizedBiliURL()
        title = c.lossyStr(.title)
        roomID = c.lossyInt(.roomID, .roomIDAlt, .roomIDCamel)
            ?? c.lossyStr(.jumpURL).flatMap(Self.firstPositiveInteger(in:))
    }
    private static func firstPositiveInteger(in text: String) -> Int? {
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if text[cursor].isASCII, text[cursor].isNumber {
                let start = cursor
                while cursor < text.endIndex, text[cursor].isASCII, text[cursor].isNumber {
                    cursor = text.index(after: cursor)
                }
                if let parsed = Int(text[start..<cursor]) { return parsed }
            } else {
                cursor = text.index(after: cursor)
            }
        }
        return nil
    }
    var owner: VideoOwner { VideoOwner(mid: mid, name: uname, face: face) }
    var liveRoom: LiveRoom? {
        guard let roomID, roomID > 0 else { return nil }
        return LiveRoom(roomID: roomID, title: title?.trimmedNil ?? uname, uname: uname, uid: mid > 0 ? mid : nil,
            face: face, cover: nil, keyframe: nil, online: nil, areaName: nil, parentAreaName: nil, liveStatus: 1)
    }
}

nonisolated protocol DynamicModularCard {
    var type: String? { get }
    var modules: DynamicModules? { get }
}

nonisolated extension DynamicModularCard {
    var author: DynamicAuthor? { modules?.moduleAuthor }
    var displayText: String? {
        firstNonBlankDynamicText([modules?.moduleDynamic?.desc?.displayText,
            modules?.moduleDynamic?.major?.displayText])
    }
    var textSegments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([modules?.moduleDynamic?.desc?.segments ?? [],
            modules?.moduleDynamic?.major?.segments ?? []])
    }
    var pgc: DynamicPGC? {
        (type == "DYNAMIC_TYPE_PGC" || type == "DYNAMIC_TYPE_PGC_UNION") ? modules?.moduleDynamic?.major?.pgc : nil
    }
    var archive: DynamicArchive? { modules?.moduleDynamic?.major?.resolvedArchive }
    var live: DynamicLive? { modules?.moduleDynamic?.major?.live }
    var paidContent: DynamicPaidContent? { modules?.moduleDynamic?.paidContent }
    var imageItems: [DynamicImageItem] {
        uniqueDynamicImages([modules?.moduleDynamic?.major?.imageItems ?? [],
            modules?.moduleDynamic?.desc?.imageItems ?? []])
    }
    fileprivate var keywordFilterTextSources: [String] {
        [
            displayText, DynamicTextSegment.displayText(from: textSegments), archive?.title, archive?.desc,
            live?.displayTitle, paidContent?.title, paidContent?.subtitle,
        ].compactMap { $0?.trimmedNil }
    }
}

nonisolated struct DynamicFeedItem: Identifiable, Decodable, Hashable, DynamicModularCard {
    nonisolated var id: String { idStr }
    let idStr: String
    let type: String?
    let basic: DynamicBasic?
    let modules: DynamicModules?
    let original: DynamicOriginalItem?
    var isForward: Bool { type == "DYNAMIC_TYPE_FORWARD" }
    var containsGoodsPromotion: Bool {
        modules?.moduleDynamic?.containsGoodsPromotion == true || original?.containsGoodsPromotion == true
    }
    var containsLotteryPromotion: Bool {
        modules?.moduleDynamic?.containsLotteryPromotion == true || original?.containsLotteryPromotion == true
    }
    var containsDynamicAdPromotion: Bool {
        (BiliContentFilter.isDynamicAdCandidateType(type) && modules?.moduleDynamic?.containsDynamicAdPromotion == true)
            || original?.containsDynamicAdPromotion == true
    }
    var isChargingVideo: Bool {
        func hasChargingSignal(paid: DynamicPaidContent?, archive: DynamicArchive?, pubAction: String?, tag: String?
        ) -> Bool {
            if let paid, paid.isChargeExclusive, !paid.isChargeArticleLike, paid.kind != .article,
                paid.kind != .course {
                return true
            }
            return archive?.isChargingExclusive == true
                || VideoItem.isChargingBadgeText(pubAction) || VideoItem.isChargingBadgeText(tag)
        }
        return hasChargingSignal(
            paid: paidContent, archive: archive, pubAction: author?.pubAction, tag: modules?.moduleTag?.content)
            || hasChargingSignal(paid: original?.paidContent, archive: original?.archive,
                pubAction: original?.author?.pubAction, tag: original?.modules?.moduleTag?.content)
    }
    var replyCount: Int? {
        modules?.moduleStat?.comment?.count ?? modules?.moduleStat?.reply?.count ?? modules?.moduleStat?.comments?.count
    }
    var repostCount: Int? { modules?.moduleStat?.forward?.count ?? modules?.moduleStat?.repost?.count }
    var likeCount: Int? { modules?.moduleStat?.like?.count }
    var isLiked: Bool { modules?.moduleStat?.like?.status == true }
    var commentOID: String? { firstNonBlankDynamicText([basic?.commentIDStr, basic?.ridStr, idStr]) }
    var commentType: Int? { basic?.commentType }
    var contentDiagnosticSummary: String {
        let majorKeys = modules?.moduleDynamic?.major?.diagnosticKeys.joined(separator: ",") ?? "-"
        let additional = modules?.moduleDynamic?.additional
        let additionalKeys = additional?.diagnosticKeys.joined(separator: ",") ?? "-"
        return "id=\(idStr) type=\(type ?? "-") major=[\(majorKeys)] additionalType=\(additional?.type ?? "-") additional=[\(additionalKeys)] originalType=\(original?.type ?? "-")"
    }
    enum CodingKeys: String, CodingKey {
        case type, basic, modules, idStr = "id_str", idValue = "id", original = "orig"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idStr = c.lossyStr(.idStr, .idValue) ?? UUID().uuidString
        type = try c.opt(.type)
        basic = c.soft(.basic)
        modules = try c.opt(.modules)
        original = c.soft(.original)
    }
    func matchesBlockedDynamicKeywords(_ keywords: [String]) -> Bool {
        let normalizedKeywords = keywords.compactMap(\.trimmedNil)
        guard !normalizedKeywords.isEmpty else { return false }
        let searchText = (keywordFilterTextSources + (original?.keywordFilterTextSources ?? [])).joined(separator: "\n")
        guard !searchText.isEmpty else { return false }
        return normalizedKeywords.contains {
            searchText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        }
    }
}

nonisolated struct DynamicBasic: Decodable, Hashable {
    let commentIDStr: String?
    let commentType: Int?
    let ridStr: String?
    enum CodingKeys: String, CodingKey {
        case commentIDStr = "comment_id_str", commentType = "comment_type", ridStr = "rid_str"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commentIDStr = c.lossyStr(.commentIDStr)
        commentType = c.lossyInt(.commentType)
        ridStr = c.lossyStr(.ridStr)
    }
}

nonisolated struct DynamicOriginalItem: Identifiable, Decodable, Hashable, DynamicModularCard {
    var id: String { idStr }
    let idStr: String
    let type: String?
    let modules: DynamicModules?
    let visible: Bool?
    var hasDisplayableContent: Bool {
        displayText?.isEmpty == false || DynamicTextSegment.displayText(from: textSegments)?.isEmpty == false
            || archive != nil || live != nil || paidContent != nil || !imageItems.isEmpty
    }
    var containsGoodsPromotion: Bool { modules?.moduleDynamic?.containsGoodsPromotion == true }
    var containsLotteryPromotion: Bool { modules?.moduleDynamic?.containsLotteryPromotion == true }
    var containsDynamicAdPromotion: Bool {
        BiliContentFilter.isDynamicAdCandidateType(type) && modules?.moduleDynamic?.containsDynamicAdPromotion == true
    }
    enum CodingKeys: String, CodingKey { case type, modules, visible, idStr = "id_str", idValue = "id" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idStr = c.lossyStr(.idStr, .idValue) ?? UUID().uuidString
        type = try c.opt(.type)
        modules = try c.opt(.modules)
        visible = c.lossyBool(.visible)
    }
}

nonisolated struct DynamicModules: Decodable, Hashable {
    let moduleAuthor: DynamicAuthor?
    let moduleDynamic: DynamicModuleDynamic?
    let moduleStat: DynamicModuleStat?
    let moduleTag: RecommendFeedReason?
    enum CodingKeys: String, CodingKey {
        case moduleAuthor = "module_author", moduleDynamic = "module_dynamic", moduleStat = "module_stat"
        case moduleTag = "module_tag"
    }
}

nonisolated struct DynamicAuthor: Decodable, Hashable {
    let mid: Int?
    let name, face, pubTime: String?
    let pubTS: Int?
    let pubAction: String?
    enum CodingKeys: String, CodingKey {
        case mid, name, face, pubTime = "pub_time", pubTS = "pub_ts", pubAction = "pub_action"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid)
        name = try c.opt(.name)
        face = try c.opt(.face)
        pubTime = try c.opt(.pubTime)
        pubTS = c.lossyInt(.pubTS)
        pubAction = try c.opt(.pubAction)
    }
    var owner: VideoOwner { VideoOwner(mid: mid ?? 0, name: name ?? "", face: face) }
}

nonisolated struct DynamicModuleDynamic: Decodable, Hashable {
    let desc: DynamicText?
    let major: DynamicMajor?
    let additional: DynamicAdditional?
    enum CodingKeys: String, CodingKey { case desc, major, additional }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desc = c.soft(.desc)
        major = c.soft(.major)
        additional = c.soft(.additional)
    }
    var paidContent: DynamicPaidContent? { major?.paidContent ?? additional?.paidContent }
    var containsGoodsPromotion: Bool {
        additional?.containsGoodsPromotion == true || desc?.containsGoodsPromotion == true
            || major?.containsGoodsPromotion == true
    }
    var containsLotteryPromotion: Bool {
        additional?.containsLotteryPromotion == true || desc?.containsLotteryMetadata == true
            || major?.containsLotteryMetadata == true
    }
    var containsDynamicAdPromotion: Bool {
        desc?.containsDynamicAdPromotion == true || major?.containsDynamicAdPromotion == true
    }
}

nonisolated struct DynamicText: Decodable, Hashable {
    let text: String?
    let segments: [DynamicTextSegment]
    let imageItems: [DynamicImageItem]
    let containsGoodsPromotion: Bool
    let containsLotteryMetadata: Bool
    var displayText: String? { firstNonBlankDynamicText([DynamicTextSegment.displayText(from: segments), text]) }
    init(from decoder: Decoder) throws {
        let raw = try DynamicJSONValue(from: decoder)
        text = raw.dynamicDisplayText
        segments = raw.dynamicTextSegments
        imageItems = raw.dynamicImageItems
        containsGoodsPromotion = raw.containsGoodsMetadata
        containsLotteryMetadata = raw.containsLotteryMetadata
    }
    var containsDynamicAdPromotion: Bool { BiliContentFilter.isDynamicAdText(displayText) }
}

nonisolated struct DynamicAdditional: Decodable, Hashable {
    let type: String?
    let raw: DynamicJSONValue
    enum CodingKeys: String, CodingKey { case type }
    init(from decoder: Decoder) throws {
        raw = try DynamicJSONValue(from: decoder)
        type = try decoder.container(keyedBy: CodingKeys.self).lossyStr(.type)
    }
    var containsGoodsPromotion: Bool {
        BiliContentFilter.isGoodsDynamicAdditionalType(type) || raw.containsGoodsMetadata
    }
    var containsLotteryPromotion: Bool {
        BiliContentFilter.isLotteryDynamicAdditionalType(type) || raw.containsLotteryMetadata
    }
    var paidContent: DynamicPaidContent? { DynamicPaidContent(raw: raw, sourceKey: type, preferredKind: nil) }
    var diagnosticKeys: [String] { raw.objectValueForDynamicParsing?.keys.sorted() ?? [] }
}

nonisolated struct DynamicMajor: Decodable, Hashable {
    let article: DynamicArticle?
    let pgc: DynamicPGC?
    let archive: DynamicArchive?
    let opus: DynamicOpus?
    let draw: DynamicDraw?
    let live: DynamicLive?
    let paidContent: DynamicPaidContent?
    private let fallbackArchive: DynamicArchive?
    let fallbackDisplayText: String?
    let fallbackSegments: [DynamicTextSegment]
    let fallbackImageItems: [DynamicImageItem]
    let diagnosticKeys: [String]
    let containsLotteryMetadata: Bool
    var resolvedArchive: DynamicArchive? {
        (archive?.bvid?.isEmpty == false) ? archive : (fallbackArchive ?? archive)
    }
    var displayText: String? { firstNonBlankDynamicText([draw?.displayText, opus?.displayText, fallbackDisplayText]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([draw?.segments ?? [], opus?.segments ?? [], fallbackSegments])
    }
    var imageItems: [DynamicImageItem] {
        uniqueDynamicImages([draw?.items ?? [], opus?.pics ?? [], fallbackImageItems])
    }
    var containsGoodsPromotion: Bool { draw?.containsGoodsPromotion == true || opus?.containsGoodsPromotion == true }
    var containsDynamicAdPromotion: Bool {
        draw?.containsDynamicAdPromotion == true || opus?.containsDynamicAdPromotion == true
            || BiliContentFilter.isDynamicAdText(fallbackDisplayText)
            || BiliContentFilter.isDynamicAdText(DynamicTextSegment.displayText(from: fallbackSegments))
    }
    enum CodingKeys: String, CodingKey { case archive, opus, draw, live, pgc, common, liveRcmd = "live_rcmd" }
    init(from decoder: Decoder) throws {
        let raw = try DynamicJSONValue(from: decoder)
        article = DynamicArticle(raw: raw.objectValueForDynamicParsing?["article"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pgc = c.soft(.pgc)
        archive = c.soft(.archive)
        opus = c.soft(.opus)
        draw = c.soft(.draw)
        live = c.soft(.live, .liveRcmd, .common) ?? raw.dynamicMajorFallbackLive
        paidContent = DynamicPaidContent(raw: raw, sourceKey: nil, preferredKind: nil)
        fallbackArchive = raw.dynamicMajorFallbackArchive
        fallbackDisplayText = raw.dynamicMajorFallbackDisplayText
        fallbackSegments = raw.dynamicMajorFallbackTextSegments
        fallbackImageItems = raw.dynamicMajorFallbackImageItems
        diagnosticKeys = raw.objectValueForDynamicParsing?.keys.sorted() ?? []
        containsLotteryMetadata = raw.containsLotteryMetadata
    }
}

nonisolated struct DynamicPaidContent: Hashable {
    enum Kind: String, Hashable { case video, article, course, collection, unknown }
    let kind: Kind
    let title: String
    let subtitle, cover, jumpURL, bvid: String?
    let aid, cvid: Int?
    let badgeText: String
    let isChargeExclusive, isLocked: Bool
    init?(raw: DynamicJSONValue, sourceKey: String?, preferredKind: Kind?) {
        guard case .object(let rootObject) = raw else { return nil }
        let rootType = rootObject["type"]?.textValueForDynamicParsing
        for candidate in Self.candidateObjects(from: rootObject, sourceKey: sourceKey) {
            if let content = Self.content(
                from: candidate.object, sourceKey: candidate.key, rootType: rootType, preferredKind: preferredKind) {
                self = content
                return
            }
        }
        return nil
    }
    private init(kind: Kind, title: String, subtitle: String?, cover: String?, jumpURL: String?, bvid: String?,
        aid: Int?, cvid: Int?, badgeText: String, isChargeExclusive: Bool, isLocked: Bool) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.jumpURL = jumpURL
        self.bvid = bvid
        self.aid = aid
        self.cvid = cvid
        self.badgeText = badgeText
        self.isChargeExclusive = isChargeExclusive
        self.isLocked = isLocked
    }
    var normalizedCoverURL: String? { cover?.normalizedBiliURL() }
    var normalizedJumpURL: URL? {
        if let jumpURL, let url = URL(string: jumpURL.normalizedBiliURL()) { return url }
        if let bvid, !bvid.isEmpty { return URL(string: "https://www.bilibili.com/video/\(bvid)") }
        return (cvid ?? 0) > 0 ? URL(string: "https://www.bilibili.com/read/cv\(cvid!)") : nil
    }
    var isChargeArticleLike: Bool {
        guard isChargeExclusive else { return false }
        if kind == .article || cvid != nil { return true }
        let corpus = [title, subtitle, badgeText].compactMap { $0?.trimmedNil }.joined(separator: " ").lowercased()
        return corpus.contains("专栏") || corpus.contains("article")
    }
    func chargePageURL(author: DynamicAuthor?) -> URL? {
        if let mid = author?.mid, mid > 0 { return URL(string: "https://www.bilibili.com/h5/upower/index?mid=\(mid)") }
        guard let url = normalizedJumpURL, url.absoluteString.lowercased().contains("upower") else { return nil }
        return url
    }
    func asVideoItem(author: DynamicAuthor?) -> VideoItem? {
        guard kind == .video, let bvid, !bvid.isEmpty else { return nil }
        return VideoItem(bvid: bvid, aid: aid, title: title, pic: normalizedCoverURL, desc: subtitle, duration: nil,
            pubdate: author?.pubTS, owner: author?.owner, stat: nil, cid: nil, pages: nil, dimension: nil,
            isChargingExclusive: isChargeExclusive)
    }
    private static func candidateObjects(from root: [String: DynamicJSONValue], sourceKey: String?) -> [(
        key: String, object: [String: DynamicJSONValue]
    )] {
        var result = [(key: String, object: [String: DynamicJSONValue])]()
        var seenKeys = Set<String>()
        func append(_ key: String, value: DynamicJSONValue?) {
            guard let value else { return }
            switch value {
            case .object(let object):
                guard seenKeys.insert("\(key)#\(object.keys.sorted().joined(separator: ","))").inserted else { return }
                result.append((key, object))
                for nestedKey in ["content", "card", "item", "resource", "source", "sketch", "desc", "badge", "button",
                    "cover_info"] {
                    if let nested = object[nestedKey]?.objectValueForDynamicParsing {
                        append("\(key).\(nestedKey)", value: .object(nested))
                    }
                }
            case .array(let values):
                for (index, item) in values.enumerated() { append("\(key).\(index)", value: item) }
            case .string(let text):
                if Self.looksLikeJSONContainer(text), let data = text.data(using: .utf8),
                    let decoded = try? JSONDecoder.bili.decode(DynamicJSONValue.self, from: data)
                { append(key, value: decoded) }
            case .number, .bool, .null: return
            }
        }
        if let sourceKey { append(sourceKey, value: .object(root)) }
        for key in [
            "upower_common", "upower_lottery", "charge", "paid", "blocked", "common", "article", "courses", "course",
            "pgc", "ugc_season", "medialist", "subscription", "subscription_new", "archive", "video",
        ] { append(key, value: root[key]) }
        append("root", value: .object(root))
        return result
    }
    private static func looksLikeJSONContainer(_ text: String) -> Bool {
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte == 0x7B || byte == 0x5B  // '{' or '['
        }
        return false
    }
    private static func content(from object: [String: DynamicJSONValue], sourceKey: String, rootType: String?,
        preferredKind: Kind?) -> DynamicPaidContent? {
        let objectType = object["type"]?.textValueForDynamicParsing
        let objectSubtype = object["sub_type"]?.textValueForDynamicParsing
        let chargeSignalCorpus = [
            sourceKey, rootType, objectType, objectSubtype,
            object["badge_text"]?.dynamicDisplayText, object["type_name"]?.dynamicDisplayText,
            object["hint_message"]?.dynamicDisplayText,
            object["badge"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText,
            object["badge"]?.objectValueForDynamicParsing?["title"]?.dynamicDisplayText,
            object["button"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText,
        ].compactMap { $0?.trimmedNil }
        let lowerSource = "\(sourceKey) \(rootType ?? "") \(objectType ?? "") \(objectSubtype ?? "")".lowercased()
        let isChargeExclusive = hasTruthyChargeFlag(in: object) || chargeSignalCorpus.contains(where: isChargeMarker)
        guard isChargeExclusive else { return nil }
        let kind = preferredKind ?? inferredKind(source: lowerSource, object: object)
        let jumpURLText = normalizedJumpURLString(
            object.firstText("jump_url", "jumpUrl", "url", "uri", "link", "web_url", "schema"))
        let bvid = firstNonBlankDynamicText([object.firstText("bvid", "bvid_str"), extractLooseBVID(jumpURLText)])
        let cvid = object.firstInt("cvid", "cv_id") ?? Self.cvid(from: jumpURLText)
            ?? (kind == .article ? object.firstInt("id", "rid") : nil)
        let resolvedKind: Kind = (kind == .unknown && bvid != nil) ? .video
            : ((kind == .unknown && cvid != nil) ? .article : kind)
        let title = object.firstDisplayText(
            "title", "name", "long_title", "headline", "desc", "summary", "content", "message", "hint_message")
            ?? defaultLabel(kind: resolvedKind, isChargeExclusive: true, fallbackSuffix: "内容")
        guard title.trimmedNil != nil else { return nil }
        let subtitle = firstNonBlankDynamicText([
            object.firstDisplayText("sub_title", "subtitle"),
            object["desc"]?.dynamicDisplayText == title ? nil : object["desc"]?.dynamicDisplayText,
            object["summary"]?.dynamicDisplayText == title ? nil : object["summary"]?.dynamicDisplayText,
            object["hint_message"]?.dynamicDisplayText == title ? nil : object["hint_message"]?.dynamicDisplayText, ])
        let badgeCandidate = firstNonBlankDynamicText([
            object.firstDisplayText("badge_text", "type_name", "label", "tag"),
            object["badge"]?.objectValueForDynamicParsing?.firstDisplayText("text", "title"),
            object["button"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText, ])
        let badge = (badgeCandidate.map(isChargeMarker) == true ? badgeCandidate : nil)
            ?? defaultLabel(kind: resolvedKind, isChargeExclusive: true, fallbackSuffix: "")
        let isLocked = lowerSource.contains("blocked") || chargeSignalCorpus.contains { text in
            let lower = text.lowercased()
            return ["不可见", "暂不可见", "需充电", "解锁", "locked"].contains(where: lower.contains)
        }
        return DynamicPaidContent(
            kind: resolvedKind, title: title, subtitle: subtitle, cover: firstImageURL(from: object),
            jumpURL: jumpURLText, bvid: bvid, aid: object.firstInt("aid", "id", "rid"), cvid: cvid,
            badgeText: badge, isChargeExclusive: true, isLocked: isLocked)
    }
    private static func inferredKind(source: String, object: [String: DynamicJSONValue]) -> Kind {
        if source.contains("article") || source.contains("read") || cvid(from: source) != nil { return .article }
        if source.contains("course") { return .course }
        if ["pgc", "season", "medialist", "subscription"].contains(where: source.contains) { return .collection }
        if ["archive", "video", "ugc"].contains(where: source.contains) || object["bvid"] != nil || object["bvid_str"] != nil {
            return .video
        }
        return (object["cvid"] != nil || object["cv_id"] != nil) ? .article : .unknown
    }
    private static func hasTruthyChargeFlag(in object: [String: DynamicJSONValue]) -> Bool {
        [
            "is_upower_exclusive", "is_upower_play", "is_charge", "is_charged",
            "need_charge", "need_pay", "is_paid", "pay_only", "locked",
        ].contains { key in
            switch object[key] {
            case .bool(let v): v
            case .number(let v): v != "0"
            case .string(let v): ["1", "true", "yes"].contains(v.trimmedNil?.lowercased() ?? "")
            default: false
            }
        }
    }
    private static func isChargeMarker(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["upower", "charge", "paid", "exclusive", "充电", "付费", "专属"].contains(where: lower.contains)
    }
    private static func firstImageURL(from object: [String: DynamicJSONValue]) -> String? {
        for key in ["cover", "cover_url", "pic", "image", "image_url", "img_src", "thumbnail", "thumb", "bg_img",
            "background", "poster"] {
            if let value = object[key] {
                if let normalized = value.textValueForDynamicParsing?.trimmedNil?.normalizedBiliURL(),
                    normalized.hasPrefix("http://") || normalized.hasPrefix("https://")
                { return normalized }
                if let nested = value.objectValueForDynamicParsing, let url = firstImageURL(from: nested) { return url }
            }
        }
        for key in ["covers", "pics", "images", "items"] {
            if let url = object[key]?.dynamicImageItems.first?.normalizedURL { return url }
        }
        for key in ["cover_info", "image", "pic", "content", "card", "item", "resource"] {
            if let nested = object[key]?.objectValueForDynamicParsing,
                let url = firstImageURL(from: nested) { return url }
        }
        return nil
    }
    private static func defaultLabel(kind: Kind, isChargeExclusive: Bool, fallbackSuffix: String) -> String {
        if isChargeExclusive {
            switch kind {
            case .video: return "充电视频"
            case .article: return "充电专栏"
            case .course: return "充电课程"
            case .collection, .unknown: return "充电专属\(fallbackSuffix)"
            }
        }
        switch kind {
        case .video: return "视频"
        case .article: return "专栏"
        case .course: return "课程"
        case .collection: return "合集"
        case .unknown: return "动态内容"
        }
    }
    private static func normalizedJumpURLString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmedNil else { return nil }
        if let bvid = extractLooseBVID(trimmed) { return "https://www.bilibili.com/video/\(bvid)" }
        if let cvid = cvid(from: trimmed) { return "https://www.bilibili.com/read/cv\(cvid)" }
        let normalized = trimmed.normalizedBiliURL()
        return (normalized.hasPrefix("http://") || normalized.hasPrefix("https://")) ? normalized : nil
    }
    private static func cvid(from text: String?) -> Int? {
        guard let text else { return nil }
        let fullRange = NSRange(text.startIndex..., in: text)
        for regex in BiliModelCompiledRegex.cvidRegexes {
            if let match = regex.firstMatch(in: text, range: fullRange), match.numberOfRanges >= 2,
                let range = Range(match.range(at: 1), in: text), let value = Int(text[range])
            { return value }
        }
        return nil
    }
}

nonisolated struct DynamicLive: Decodable, Hashable {
    let title, cover: String?
    let roomID, uid: Int?
    let link: String?
    let online: Int?
    let areaName, watchedText: String?
    let liveStatus: Int?
    let badgeText: String?
    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self),
            Self.looksLikeJSONContainer(value), let data = value.data(using: .utf8),
            let decoded = try? JSONDecoder.bili.decode(DynamicLive.self, from: data) {
            self = decoded
            return
        }
        let rawObject = try DynamicJSONValue(from: decoder).objectValueForDynamicParsing ?? [:]
        let embeddedObject = Self.embeddedContentObject(from: rawObject) ?? [:]
        let object = rawObject.merging(embeddedObject) { current, _ in current }
        let source = embeddedObject["live_play_info"]?.objectValueForDynamicParsing
            ?? rawObject["live_play_info"]?.objectValueForDynamicParsing
            ?? object["live_play_info"]?.objectValueForDynamicParsing ?? object
        let watchedShow = source["watched_show"]?.objectValueForDynamicParsing
        let pendants = source["pendants"]?.objectValueForDynamicParsing ?? object["pendants"]?.objectValueForDynamicParsing
        title = firstNonBlankDynamicText([source["title"]?.textValue, object.firstText("title", "desc")])
        cover = Self.firstImageURL(from: [source, object, embeddedObject, rawObject])
        let linkValue = firstNonBlankDynamicText([
            source.firstText("link", "jump_url", "url"), object.firstText("link", "jump_url"), ])?.normalizedBiliURL()
        roomID = source.firstInt("room_id", "roomid") ?? Self.roomID(from: linkValue) ?? object.firstInt("room_id", "roomid")
        uid = source["uid"]?.intValueForDynamicParsing ?? object["uid"]?.intValueForDynamicParsing
        link = linkValue
        online = source.firstInt("online", "watched_show") ?? watchedShow?.firstInt("num", "watched_num")
        areaName = firstNonBlankDynamicText([source.firstText("area_name", "area"), object["area_name"]?.textValue])
        watchedText = firstNonBlankDynamicText([
            watchedShow?.firstText("text_large", "text_small", "text", "watched_show_text"),
            source["watched_show"]?.textValue, ])
        liveStatus = source.firstInt("live_status", "status") ?? object["live_status"]?.intValueForDynamicParsing
        badgeText = firstNonBlankDynamicText([
            source["badge_text"]?.textValue, object["badge_text"]?.textValue,
            pendants?.values.compactMap(\.objectValueForDynamicParsing).compactMap { $0.firstText("text", "content", "name") }.first,
        ])
    }
    private static func roomID(from link: String?) -> Int? {
        guard let link, !link.isEmpty else { return nil }
        if let components = URLComponents(string: link) {
            for key in ["room_id", "roomid"] {
                if let roomID = components.queryItems?.first(where: { $0.name == key })?.value.flatMap(Int.init) {
                    return roomID
                }
            }
            if let roomID = components.path.split(separator: "/").reversed().compactMap({ Int($0) }).first {
                return roomID
            }
        }
        var searchStart = link.startIndex
        while let hostRange = link.range(of: "live.bilibili.com/", range: searchStart..<link.endIndex) {
            var rest = link[hostRange.upperBound...]
            if rest.hasPrefix("h5/") { rest = rest.dropFirst(3) }
            var digitsEnd = rest.startIndex
            while digitsEnd < rest.endIndex, rest[digitsEnd].isASCII, rest[digitsEnd].isNumber {
                digitsEnd = rest.index(after: digitsEnd)
            }
            if digitsEnd > rest.startIndex, let roomID = Int(rest[..<digitsEnd]) {
                return roomID
            }
            searchStart = hostRange.upperBound
        }
        return nil
    }
    private static func embeddedContentObject(from object: [String: DynamicJSONValue]) -> [String: DynamicJSONValue]? {
        for key in ["content", "card", "live_play_info"] {
            guard let value = object[key] else { continue }
            if let nested = value.objectValueForDynamicParsing { return nested }
            if let text = value.textValueForDynamicParsing, looksLikeJSONContainer(text),
                let data = text.data(using: .utf8),
                let nested = (try? JSONDecoder.bili.decode(DynamicJSONValue.self,
                    from: data))?.objectValueForDynamicParsing
            { return nested }
        }
        return nil
    }
    private static func looksLikeJSONContainer(_ text: String) -> Bool {
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte == 0x7B || byte == 0x5B  // '{' or '['
        }
        return false
    }
    private static func firstImageURL(from objects: [[String: DynamicJSONValue]]) -> String? {
        let keys = ["cover", "cover_url", "keyframe", "live_cover", "room_cover", "user_cover", "system_cover", "pic",
            "image", "image_url", "img_src", "thumbnail", "thumb"]
        for object in objects {
            for key in keys { if let url = imageURL(from: object[key]) { return url } }
        }
        for object in objects {
            for key in ["cover_info", "image", "pic", "room_info", "live_play_info"] {
                if let nested = object[key]?.objectValueForDynamicParsing, let url = firstImageURL(from: [nested]) {
                    return url
                }
            }
        }
        return nil
    }
    private static func imageURL(from value: DynamicJSONValue?) -> String? {
        if let normalized = value?.textValueForDynamicParsing?.trimmedNil?.normalizedBiliURL(),
            normalized.hasPrefix("https://") || normalized.hasPrefix("http://"), let url = URL(string: normalized),
            normalized.contains("hdslb.com") || normalized.contains("biliimg.com")
                || ["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(url.pathExtension.lowercased())
        { return normalized }
        return value?.objectValueForDynamicParsing.flatMap { firstImageURL(from: [$0]) }
    }
    var normalizedCoverURL: String? { cover?.normalizedBiliURL() }
    var normalizedLinkURL: URL? { link?.emptyToNil.flatMap { URL(string: $0.normalizedBiliURL()) } }
    var displayTitle: String { title?.trimmedNil != nil ? title! : "直播中" }
    var statusText: String { badgeText?.emptyToNil ?? ((liveStatus == 1 || liveStatus == nil) ? "直播中" : "直播") }
    var viewerText: String? {
        if let watched = watchedText?.emptyToNil { return watched }
        return (online ?? 0) > 0 ? "\(BiliFormatters.compactCount(online!)) 人看过" : nil
    }
    var hasLiveIdentity: Bool {
        roomID != nil || uid != nil || normalizedLinkURL != nil || normalizedCoverURL != nil || title?.trimmedNil != nil
    }
    func asLiveRoom(author: DynamicAuthor?) -> LiveRoom? {
        let parsedRoomID = roomID ?? Self.roomID(from: link)
        let anchorUID = uid ?? author?.mid
        guard (parsedRoomID ?? 0) > 0 || (anchorUID ?? 0) > 0 else { return nil }
        return LiveRoom(roomID: parsedRoomID ?? 0, title: displayTitle, uname: author?.name ?? "Unknown",
            uid: anchorUID, face: author?.face, cover: cover, keyframe: cover, online: online, areaName: areaName,
            parentAreaName: nil, liveStatus: liveStatus)
    }
}

nonisolated struct DynamicOpus: Decodable, Hashable {
    let opusID, jumpURL, title: String?
    let summary, content, desc: DynamicText?
    let pics: [DynamicImageItem]?
    enum CodingKeys: String, CodingKey {
        case title, summary, content, desc, pics, images, items, opusID = "opus_id", jumpURL = "jump_url"
    }
    var displayText: String? { firstNonBlankDynamicText([summary?.displayText, content?.displayText, desc?.displayText,
        title]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([
            summary?.segments ?? [], content?.segments ?? [], desc?.segments ?? [], dynamicPlainTextSegments(title),
        ])
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opusID = c.lossyStr(.opusID)
        jumpURL = c.lossyStr(.jumpURL)
        title = c.lossyStr(.title)
        summary = c.soft(.summary)
        content = c.soft(.content)
        desc = c.soft(.desc)
        pics = c.soft(.pics, .images, .items)
    }
    var containsGoodsPromotion: Bool {
        summary?.containsGoodsPromotion == true || content?.containsGoodsPromotion == true
            || desc?.containsGoodsPromotion == true
    }
    var containsDynamicAdPromotion: Bool {
        summary?.containsDynamicAdPromotion == true || content?.containsDynamicAdPromotion == true
            || desc?.containsDynamicAdPromotion == true || BiliContentFilter.isDynamicAdText(title)
    }
}

nonisolated struct DynamicDraw: Decodable, Hashable {
    let items: [DynamicImageItem]?
    let title: String?
    let summary, desc: DynamicText?
    var displayText: String? { firstNonBlankDynamicText([summary?.displayText, desc?.displayText, title]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([summary?.segments ?? [], desc?.segments ?? [], dynamicPlainTextSegments(title)])
    }
    enum CodingKeys: String, CodingKey { case items, title, summary, desc, pics, images }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.soft(.items, .pics, .images)
        title = c.lossyStr(.title)
        summary = c.soft(.summary)
        desc = c.soft(.desc)
    }
    var containsGoodsPromotion: Bool { summary?.containsGoodsPromotion == true || desc?.containsGoodsPromotion == true }
    var containsDynamicAdPromotion: Bool {
        summary?.containsDynamicAdPromotion == true || desc?.containsDynamicAdPromotion == true
            || BiliContentFilter.isDynamicAdText(title)
    }
}

nonisolated struct DynamicImageItem: Decodable, Hashable, Sendable {
    var originalPixelSize: CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
    let url: String
    let width, height: Int?
    let size: Double?
    let mediaType: String?
    let isLivePhotoFlag: Bool
    let liveVideoURL: String?
    let isAnimatedGIFFlag: Bool
    let animatedImageURL: String?
    enum CodingKeys: String, CodingKey {
        case src, url, width, height, size, type, format, mediaType = "media_type", mimeType = "mime_type"
        case imageType = "image_type", imgType = "img_type", pictureType = "picture_type", livePhoto = "live_photo"
        case livePhotoCamel = "livePhoto", isLivePhoto = "is_live_photo", isLivePhotoCamel = "isLivePhoto"
        case liveVideoURL = "live_video_url", liveVideoURLCamel = "liveVideoUrl", videoURL = "video_url"
        case videoURLCamel = "videoUrl", videoSrc = "video_src", videoSrcCamel = "videoSrc", gifURL = "gif_url"
        case gifURLCamel = "gifUrl", animatedURL = "animated_url", animatedURLCamel = "animatedUrl", isGIF = "is_gif"
        case isGIFCamel = "isGif", imgSrc = "img_src", imgWidth = "img_width", imgHeight = "img_height"
        case imgSize = "img_size", rawURL = "raw_url", imageURL = "image_url", imageWidth = "image_width"
        case imageHeight = "image_height", originalWidth = "orig_width", originalHeight = "orig_height"
        case widthShort = "w", heightShort = "h"
    }
    init(url: String, width: Int?, height: Int?, size: Double?, mediaType: String? = nil, isLivePhoto: Bool = false,
        liveVideoURL: String? = nil, isAnimatedGIF: Bool = false, animatedImageURL: String? = nil) {
        self.url = url
        self.width = width
        self.height = height
        self.size = size
        self.mediaType = mediaType
        self.isLivePhotoFlag = isLivePhoto
        self.liveVideoURL = liveVideoURL
        self.isAnimatedGIFFlag = isAnimatedGIF
        self.animatedImageURL = animatedImageURL
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.lossyStr(.src, .url, .imgSrc, .rawURL, .imageURL) ?? ""
        width = c.lossyInt(.width, .imgWidth, .imageWidth, .originalWidth, .widthShort)
        height = c.lossyInt(.height, .imgHeight, .imageHeight, .originalHeight, .heightShort)
        size = c.soft(.size, .imgSize) ?? c.lossyStr(.size).flatMap(Double.init)
            ?? c.lossyStr(.imgSize).flatMap(Double.init)
        let decodedMediaType = ([.mediaType, .mimeType, .imageType, .imgType, .pictureType, .type,
            .format] as [CodingKeys])
            .compactMap { c.lossyStr($0)?.trimmedNil }.first
        let livePhotoValue: DynamicJSONValue? = c.soft(.livePhoto, .livePhotoCamel)
        let isLivePhoto = c.lossyBool(.isLivePhoto) == true || c.lossyBool(.isLivePhotoCamel) == true
        let isGIF = c.lossyBool(.isGIF) == true || c.lossyBool(.isGIFCamel) == true
        animatedImageURL = c.lossyStr(.gifURL, .gifURLCamel, .animatedURL, .animatedURLCamel)
        let liveObject = livePhotoValue?.objectValueForDynamicParsing
        let hasLivePhotoObject = liveObject?.isEmpty == false
        liveVideoURL = c.lossyStr(.liveVideoURL, .liveVideoURLCamel, .videoURL, .videoURLCamel, .videoSrc,
            .videoSrcCamel)
            ?? liveObject?.firstText("video_url", "video_src", "live_video_url", "liveVideoUrl", "videoUrl", "url", "src")
        let liveFlag = c.lossyStr(.livePhoto, .livePhotoCamel)
        let liveFlagValue = c.lossyBool(.livePhoto, .livePhotoCamel) == true
        mediaType = decodedMediaType ?? liveFlag ?? ((isLivePhoto || liveFlagValue || hasLivePhotoObject) ? "live-photo" : nil)
        isLivePhotoFlag = isLivePhoto || liveFlagValue || hasLivePhotoObject || liveVideoURL != nil
        isAnimatedGIFFlag = isGIF || animatedImageURL != nil
    }
    var normalizedURL: String? { url.trimmedNil?.normalizedBiliURL().emptyToNil }
    var aspectRatio: Double {
        if let width, let height, width > 0, height > 0 { return Double(width) / Double(height) }
        return normalizedURL?.biliImageURLAspectRatio ?? 1
    }
    var normalizedLiveVideoURL: String? { liveVideoURL?.trimmedNil?.normalizedBiliURL().emptyToNil }
    var normalizedAnimatedImageURL: String? { animatedImageURL?.trimmedNil?.normalizedBiliURL().emptyToNil }
    var isLongImage: Bool {
        let text = (mediaType ?? "").lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        return text.contains("long") || text.contains("长图") || aspectRatio < 0.62
    }
    var isAnimatedGIF: Bool {
        let raw = "\(mediaType ?? "") \(normalizedAnimatedImageURL ?? "") \(normalizedURL ?? url)".lowercased()
        let text = raw.removingPercentEncoding ?? raw
        return isAnimatedGIFFlag || text.contains("gif") || text.contains("image/gif")
    }
    var isLiveImage: Bool {
        let text = (mediaType ?? "").lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
        return isLivePhotoFlag || text.contains("live") || text.contains("实况") || normalizedLiveVideoURL != nil
    }
    var mediaBadgeText: String? { isLiveImage ? "LIVE" : (isAnimatedGIF ? "GIF" : nil) }
}

nonisolated struct DynamicModuleStat: Decodable, Hashable {
    let like, reply, comment, comments, repost, forward: DynamicStatItem?
}

nonisolated struct DynamicStatItem: Decodable, Hashable {
    let count: Int?
    let status: Bool?
    enum CodingKeys: String, CodingKey { case count, status, text, countText = "count_text", countStr = "count_str" }
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let value = try? single.decode(Int.self) {
                count = value
                status = nil
                return
            }
            if let value = try? single.decode(String.self), let parsed = Self.parseCount(value) {
                count = parsed
                status = nil
                return
            }
            if let value = try? single.decode(Bool.self) {
                count = nil
                status = value
                return
            }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
            ?? ([.countText, .countStr,
                .text] as [CodingKeys]).lazy.compactMap { Self.parseCount(c.lossyStr($0)) }.first
        status = c.lossyBool(.status)
    }
    private static func parseCount(_ value: String?) -> Int? {
        guard let text = value?.trimmedNil?.replacingOccurrences(of: ",", with: "") else { return nil }
        if let value = Int(text) { return value }
        for (suffix, multiplier) in [("亿", 100_000_000.0), ("万", 10_000.0)] where text.hasSuffix(suffix) {
            if let number = Double(text.dropLast(suffix.count)) { return Int(number * multiplier) }
        }
        return nil
    }
}

nonisolated struct DynamicArchive: Decodable, Hashable {
    let aid: Int?
    let bvid, title, cover, desc, durationText: String?
    let duration: Int?
    let stat: DynamicArchiveStat?
    let isChargingExclusive: Bool
    enum CodingKeys: String, CodingKey {
        case aid, bvid, title, cover, desc, stat, duration, length, badge, type, durationText, coverRightText
        case badgeText = "badge_text", isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isChargeVideo = "is_charge_video", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
        case durationTextSnake = "duration_text", durationStr = "duration_str", durationString = "duration_string"
        case durationSecond = "duration_second", durationSeconds = "duration_seconds", durationTime = "duration_time"
        case durationMS = "duration_ms", durationMillis = "duration_millis", coverRightTextSnake = "cover_right_text"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aid = c.lossyInt(.aid)
        bvid = try c.opt(.bvid)
        title = try c.opt(.title)
        cover = try c.opt(.cover)
        desc = try c.opt(.desc)
        durationText = firstNonBlankDynamicText(
            ([
                .durationTextSnake, .durationText, .durationStr, .durationString,
                .length, .coverRightTextSnake, .coverRightText, .duration,
            ] as [CodingKeys]).map { c.lossyStr($0) })
        duration = Self.durationSeconds(text: durationText,
            seconds: c.lossyInt(.duration, .durationSecond, .durationSeconds, .durationTime),
            milliseconds: c.lossyInt(.durationMS, .durationMillis))
        stat = try c.opt(.stat)
        let badgeStr = (c.soft(.badge) as RecommendFeedReason?)?.content ?? c.lossyStr(.badge, .badgeText)
        isChargingExclusive = c.anyTruthy(.isUpowerExclusive, .isUpowerPlay, .isChargeVideo, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0
            || c.lossyInt(.type) == 2 || VideoItem.isChargingBadgeText(badgeStr)
    }
    init?(fallbackObject object: [String: DynamicJSONValue]) {
        let jumpURL = object.firstText("jump_url", "url", "uri", "link", "jumpUrl")
        guard let bvid = firstNonBlankDynamicText([object.firstText("bvid", "bvid_str"), extractLooseBVID(jumpURL)])?.emptyToNil
        else { return nil }
        let durationText = object.firstText("duration_text", "durationText", "duration_str", "duration_string",
            "length", "cover_right_text", "coverRightText", "duration")
        self.aid = object.firstInt("aid", "id", "rid")
        self.bvid = bvid
        self.title = object.firstText("title", "long_title", "name", "desc")
        self.cover = object.firstText("cover", "cover_url", "pic", "image_url", "thumbnail", "thumb")?.normalizedBiliURL()
        self.desc = object["desc"]?.textValueForDynamicParsing
        self.durationText = durationText
        self.duration = Self.durationSeconds(text: durationText,
            seconds: object.firstInt("duration", "duration_second", "duration_seconds", "duration_time"),
            milliseconds: object.firstInt("duration_ms", "duration_millis"))
        self.stat = DynamicArchiveStat(fallbackObject: object.firstObject("stat", "cnt_info"))
        let badgeStr = firstNonBlankDynamicText([
            object["badge"]?.objectValueForDynamicParsing?["text"]?.textValue,
            object.firstText("badge", "badge_text"), ])
        let flagKeys = ["is_upower_exclusive", "is_upower_play", "is_charge_video", "charging_pay", "elec_arc_type"]
        self.isChargingExclusive = flagKeys.contains { (object[$0]?.intValueForDynamicParsing ?? 0) > 0 }
            || object["type"]?.intValueForDynamicParsing == 2 || VideoItem.isChargingBadgeText(badgeStr)
    }
    func asVideoItem(author: DynamicAuthor?) -> VideoItem? {
        guard let bvid, !bvid.isEmpty else { return nil }
        return VideoItem(
            bvid: bvid, aid: aid, title: title ?? "视频", pic: cover?.normalizedBiliURL(), desc: desc, duration: duration,
            pubdate: author?.pubTS, owner: author?.owner, stat: VideoStat(
                view: stat?.play, danmaku: stat?.danmaku, reply: stat?.reply, like: stat?.like, coin: stat?.coin,
                favorite: stat?.favorite),
            cid: nil, pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
    }
    nonisolated private static func durationSeconds(text: String?, seconds: Int?, milliseconds: Int?) -> Int? {
        if let parsed = text.flatMap(durationSeconds) { return parsed }
        if let normalized = normalizedSeconds(seconds) { return normalized }
        return (milliseconds ?? 0) > 0 ? max(milliseconds! / 1000, 1) : nil
    }
    nonisolated private static func durationSeconds(_ value: String) -> Int? {
        guard let trimmed = value.trimmedNil, trimmed != "--:--" else { return nil }
        if let seconds = Int(trimmed), let normalized = normalizedSeconds(seconds) { return normalized }
        let normalizedText = trimmed.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: " ", with: "")
        if let colon = parseColonDurationSeconds(normalizedText), colon > 0 { return colon }
        guard let regex = BiliModelCompiledRegex.chineseDurationRegex,
            let match = regex.firstMatch(in: normalizedText, range: NSRange(normalizedText.startIndex...,
                in: normalizedText)),
            match.range.length > 0
        else { return nil }
        func part(_ index: Int) -> Int {
            guard match.range(at: index).location != NSNotFound,
                let range = Range(match.range(at: index), in: normalizedText)
            else { return 0 }
            return Int(normalizedText[range]) ?? 0
        }
        let total = part(1) * 3600 + part(2) * 60 + part(3)
        return total > 0 ? total : nil
    }
    nonisolated private static func normalizedSeconds(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value > 100_000 ? max(value / 1000, 1) : value
    }
}

nonisolated struct DynamicArchiveStat: Decodable, Hashable {
    let play, danmaku, reply, like, coin, favorite: Int?
    enum CodingKeys: String, CodingKey { case play, danmaku, reply, like, coin, favorite }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        play = VideoStat.parseCoverCount(c.lossyStr(.play))
        danmaku = VideoStat.parseCoverCount(c.lossyStr(.danmaku))
        reply = c.lossyInt(.reply)
        like = c.lossyInt(.like)
        coin = c.lossyInt(.coin)
        favorite = c.lossyInt(.favorite)
    }
    init?(fallbackObject object: [String: DynamicJSONValue]?) {
        guard let object else { return nil }
        play = object.firstInt("play", "view", "view_count")
            ?? VideoStat.parseCoverCount(object["play"]?.textValueForDynamicParsing)
        danmaku = VideoStat.parseCoverCount(object["danmaku"]?.textValueForDynamicParsing)
        reply = object.firstInt("reply", "comment")
        like = object["like"]?.intValueForDynamicParsing
        coin = object["coin"]?.intValueForDynamicParsing
        favorite = object.firstInt("favorite", "collect")
    }
}

nonisolated private enum BiliImageCacheIdentityMemo {
    private static let limit = 4_096
    private static let cacheLock = OSAllocatedUnfairLock(initialState: [String: String]())
    static func value(for key: String, compute: () -> String) -> String {
        if let cached = cacheLock.withLock({ $0[key] }) { return cached }
        let computed = compute()
        cacheLock.withLock { storage in
            if storage.count >= limit { storage.removeAll(keepingCapacity: true) }
            storage[key] = computed
        }
        return computed
    }
}

nonisolated private enum BiliModelCompiledRegex {
    static let spaceMIDRegexes: [NSRegularExpression] = [
        #"(?i)space\.bilibili\.com/(\d+)"#, #"(?i)bilibili://space/(\d+)"#, #"(?i)(?:^|[?&])(?:mid|uid|vmid)=(\d+)"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    static let dynamicPlainTextURLRegex = try? NSRegularExpression(pattern: #"(?i)(?:https?:)?//[^\s<>"']+"#)
    static let looseBVIDRegex = try? NSRegularExpression(pattern: #"BV[A-Za-z0-9]{10,}"#)
    static let cvidRegexes: [NSRegularExpression] = [#"cv(\d+)"#, #"read/(?:mobile/)?(\d+)"#].compactMap {
        try? NSRegularExpression(pattern: $0, options: .caseInsensitive)
    }
    static let chineseDurationRegex = try? NSRegularExpression(
        pattern: #"(?:(\d+)(?:小时|时|h))?(?:(\d+)(?:分钟|分|m))?(?:(\d+)(?:秒|s))?"#)
    static let fit0eWebpSuffixRegex = try? NSRegularExpression(pattern: #"@\d+w_\d+h_0e\.webp$"#)
    static let atWidthResizeRegex = try? NSRegularExpression(pattern: #"@\d+w"#)
    static let aspectRatioCandidateRegexes: [NSRegularExpression] = [
        #"(?i)@(\d{2,5})w_(\d{2,5})h"#, #"(?i)[@_/?&](?:w|width)[_=/:-]?(\d{2,5}).{0,18}(?:h|height)[_=/:-]?(\d{2,5})"#,
        #"(?i)[@_/?&](?:h|height)[_=/:-]?(\d{2,5}).{0,18}(?:w|width)[_=/:-]?(\d{2,5})"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    static let pixelBucketWidthRegex = try? NSRegularExpression(pattern: #"(\d{2,5})w"#)
    static let pixelBucketHeightRegex = try? NSRegularExpression(pattern: #"(\d{2,5})h"#)
    static let htmlTagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)
}

nonisolated enum RemoteImageSizeQuantizer {
    static let pointQuantum: CGFloat = 16
    static func quantizedPoints(_ points: CGFloat, quantum: CGFloat = pointQuantum) -> CGFloat {
        let safeQuantum = Swift.max(quantum, 1)
        return ceil(Swift.max(points, 1) / safeQuantum) * safeQuantum
    }
    static func quantizedSize(_ size: CGSize, quantum: CGFloat = pointQuantum) -> CGSize {
        CGSize(width: quantizedPoints(size.width, quantum: quantum), height: quantizedPoints(size.height, quantum: quantum))
    }
    static func quantizedPixelLength(
        points: CGFloat, scale: CGFloat, minimum: Int = 96, maximum: Int, quantum: CGFloat = pointQuantum
    ) -> Int {
        let quantizedPt = quantizedPoints(points, quantum: quantum)
        let scaledPixels = Int(ceil(quantizedPt * Swift.max(scale, 1)))
        return Swift.min(Swift.max(((scaledPixels + 15) / 16) * 16, minimum), maximum)
    }
}

nonisolated extension String {
    var emptyToNil: String? { isEmpty ? nil : self }
    @inline(__always) internal static func isWhitespaceOrNewlineScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x80 { return v == 0x20 || (v >= 0x09 && v <= 0x0D) }
        switch v {
        case 0x0085, 0x00A0, 0x1680, 0x2000...0x200B, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }
    var trimmedNil: String? {
        guard !isEmpty else { return nil }
        let utf8View = self.utf8
        let firstByte = utf8View[utf8View.startIndex]
        let lastByte = utf8View[utf8View.index(before: utf8View.endIndex)]
        if firstByte >= 0x21 && firstByte <= 0x7E && lastByte >= 0x21 && lastByte <= 0x7E {
            return self
        }
        let scalars = self.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, Self.isWhitespaceOrNewlineScalar(scalars[start]) {
            start = scalars.index(after: start)
        }
        guard start < end else { return nil }
        while end > start {
            let prev = scalars.index(before: end)
            if Self.isWhitespaceOrNewlineScalar(scalars[prev]) {
                end = prev
            } else {
                break
            }
        }
        if start == scalars.startIndex && end == scalars.endIndex { return self }
        return String(scalars[start..<end])
    }
    func normalizedBiliURL() -> String {
        if hasPrefix("//") { return "https:" + self }
        if hasPrefix("http://") {
            let rest = dropFirst(7)
            if !rest.contains("http://") { return "https://" + rest }
            return replacingOccurrences(of: "http://", with: "https://")
        }
        return self
    }
    func biliCoverThumbnailURL(width: Int = 672, height: Int = 378) -> String {
        let normalized = normalizedBiliURL()
        guard normalized.contains("hdslb.com") else { return normalized }
        let size = RemoteImageQualityPreference.effectiveThumbnailSize(width: width, height: height)
        return normalized.biliResizeSuffixURL(dimensions: "\(size.width)w_\(size.height)h")
    }
    func biliCoverThumbnailURL(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> String {
        biliCoverThumbnailURL(
            width: Self.biliThumbnailPixelLength(size.width, scale: scale, maximum: maximumPixelLength),
            height: Self.biliThumbnailPixelLength(size.height, scale: scale, maximum: maximumPixelLength))
    }
    func biliAvatarThumbnailURL(size: Int = 96) -> String {
        let normalized = normalizedBiliURL()
        guard normalized.contains("hdslb.com") else { return normalized }
        let pixelSize = max(48, size)
        return normalized.biliResizeSuffixURL(dimensions: "\(pixelSize)w_\(pixelSize)h")
    }
    func biliImageThumbnailURL(maxSide: Int = 1080) -> String {
        let normalized = normalizedBiliURL()
        guard normalized.contains("hdslb.com") else { return normalized }
        let pixelSize = min(RemoteImageQualityPreference.effectiveMaximumPixelLength(maxSide), 4096)
        return normalized.biliResizeSuffixURL(dimensions: "\(pixelSize)w")
    }
    func biliImageOriginalURL() -> String {
        let normalized = normalizedBiliURL()
        return normalized.contains("hdslb.com") ? normalized.biliImageBaseURL() : normalized
    }
    func biliImageThumbnailURL(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> String {
        biliImageThumbnailURL(
            maxSide: Self.biliThumbnailMaxPixelSide(fitting: size, scale: scale,
                maximumPixelLength: maximumPixelLength))
    }
    func biliImageCacheIdentityURLString() -> String {
        BiliImageCacheIdentityMemo.value(for: self) {
            let normalized = normalizedBiliURL()
            guard normalized.contains("hdslb.com") else { return normalized }
            let base = normalized.biliImageCanonicalIdentityBaseURL()
            let hasImageView2 = normalized.contains("imageView2")
            if let atIndex = normalized.firstIndex(of: "@") {
                let parsed = Self.parseAtResizeSuffix(in: normalized, atIndex: atIndex)
                if parsed.isFit0eWebp {
                    return "\(base)#fit\(normalized[atIndex...])"
                }
                if !hasImageView2 {
                    guard parsed.hasAtWidthSuffix else { return base }
                    let bucketSuffix = parsed.pixelBucket.map { "#src-\($0)" } ?? ""
                    if let ratio = parsed.aspectRatio {
                        return "\(base)#crop-\(Int((ratio * 100).rounded()))\(bucketSuffix)"
                    }
                    return "\(base)#fit\(bucketSuffix)"
                }
            }
            guard hasImageView2 else { return base }
            let sourcePixelBucket = normalized.biliImageURLPixelBucket.map { "#src-\($0)" } ?? ""
            if let ratio = normalized.biliImageURLAspectRatio {
                return "\(base)#crop-\(Int((ratio * 100).rounded()))\(sourcePixelBucket)"
            }
            return "\(base)#fit\(sourcePixelBucket)"
        }
    }
    func biliResizeWebPFallbackURLString() -> String? {
        guard contains("hdslb.com"), contains("@"), hasSuffix(".avif") else { return nil }
        return String(dropLast(5)) + ".webp"
    }
    static func biliThumbnailMaxPixelSide(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> Int {
        Swift.max(biliThumbnailPixelLength(size.width, scale: scale, maximum: maximumPixelLength),
            biliThumbnailPixelLength(size.height, scale: scale, maximum: maximumPixelLength))
    }
    private struct ParsedAtResizeSuffix {
        var hasAtWidthSuffix = false
        var isFit0eWebp = false
        var width: Int?
        var height: Int?
        var aspectRatio: Double?
        var pixelBucket: Int?
    }
    private static func parseAtResizeSuffix(in text: String, atIndex: String.Index) -> ParsedAtResizeSuffix {
        var result = ParsedAtResizeSuffix()
        let utf8 = text.utf8
        let afterAt = utf8.index(after: atIndex)
        guard afterAt < utf8.endIndex else { return result }

        @inline(__always) func parseDigits(
            from start: String.UTF8View.Index, limit: String.UTF8View.Index
        ) -> (value: Int, count: Int, next: String.UTF8View.Index) {
            var idx = start
            var value = 0
            var digits = 0
            while idx < limit {
                let b = utf8[idx]
                if b >= 0x30 && b <= 0x39 {
                    if digits < 9 { value = value * 10 + Int(b - 0x30) }
                    digits += 1
                    utf8.formIndex(after: &idx)
                } else {
                    break
                }
            }
            return (value, digits, idx)
        }

        // Check leading @<digits>w[_<digits>h[_0e.webp]]
        let firstNum = parseDigits(from: afterAt, limit: utf8.endIndex)
        if firstNum.count >= 1, firstNum.next < utf8.endIndex {
            let unitByte = utf8[firstNum.next]
            if unitByte == 0x77 || unitByte == 0x57 {  // 'w' or 'W'
                if unitByte == 0x77 { result.hasAtWidthSuffix = true }
                if firstNum.count >= 2 && firstNum.count <= 5 && firstNum.value > 0 {
                    result.width = firstNum.value
                }
                let afterW = utf8.index(after: firstNum.next)
                if afterW < utf8.endIndex && utf8[afterW] == 0x5F {  // '_'
                    let secondStart = utf8.index(after: afterW)
                    let secondNum = parseDigits(from: secondStart, limit: utf8.endIndex)
                    if secondNum.count >= 1, secondNum.next < utf8.endIndex {
                        let secondUnit = utf8[secondNum.next]
                        if secondUnit == 0x68 || secondUnit == 0x48 {  // 'h' or 'H'
                            if secondNum.count >= 2 && secondNum.count <= 5 && secondNum.value > 0 {
                                result.height = secondNum.value
                                if let w = result.width {
                                    let ratio = Double(w) / Double(secondNum.value)
                                    if ratio >= 0.05 && ratio <= 20 { result.aspectRatio = ratio }
                                }
                            }
                            if unitByte == 0x77 && secondUnit == 0x68 {
                                let afterH = utf8.index(after: secondNum.next)
                                if text[afterH...] == "_0e.webp" { result.isFit0eWebp = true }
                            }
                        }
                    }
                }
            }
        }

        // Scan remaining tokens in suffix for any (\d{2,5})w / (\d{2,5})h if still missing
        if result.width == nil || result.height == nil {
            var cursor = afterAt
            while cursor < utf8.endIndex {
                let b = utf8[cursor]
                if b == 0x3F || b == 0x23 { break }  // '?' or '#'
                if b >= 0x30 && b <= 0x39 {
                    let parsed = parseDigits(from: cursor, limit: utf8.endIndex)
                    if parsed.count >= 2 && parsed.count <= 5 && parsed.value > 0 && parsed.next < utf8.endIndex {
                        let u = utf8[parsed.next]
                        if u == 0x77 && result.width == nil {
                            result.width = parsed.value
                        } else if u == 0x68 && result.height == nil {
                            result.height = parsed.value
                        }
                        cursor = utf8.index(after: parsed.next)
                        continue
                    }
                    cursor = parsed.next
                    continue
                }
                utf8.formIndex(after: &cursor)
            }
        }

        let maxSide = Swift.max(result.width ?? 0, result.height ?? 0)
        if maxSide > 0 { result.pixelBucket = ((maxSide + 159) / 160) * 160 }
        return result
    }
    var biliImageURLAspectRatio: Double? {
        let normalized = normalizedBiliURL()
        if let atIndex = normalized.firstIndex(of: "@") {
            let parsed = Self.parseAtResizeSuffix(in: normalized, atIndex: atIndex)
            if let ratio = parsed.aspectRatio { return ratio }
        }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        for (index, regex) in BiliModelCompiledRegex.aspectRatioCandidateRegexes.enumerated() {
            guard let match = regex.firstMatch(in: normalized, range: range), match.numberOfRanges >= 3,
                let firstRange = Range(match.range(at: 1), in: normalized),
                let secondRange = Range(match.range(at: 2), in: normalized),
                let first = Double(normalized[firstRange]), let second = Double(normalized[secondRange]),
                first > 0, second > 0
            else { continue }
            let ratio = index == 0 ? first / second : second / first
            if ratio >= 0.05, ratio <= 20 { return ratio }
        }
        return nil
    }
    var biliImageURLPixelBucket: Int? {
        let normalized = normalizedBiliURL()
        var maxSide = 0
        if let atIndex = normalized.firstIndex(of: "@") {
            let parsed = Self.parseAtResizeSuffix(in: normalized, atIndex: atIndex)
            if let w = parsed.width, w > maxSide { maxSide = w }
            if let h = parsed.height, h > maxSide { maxSide = h }
        }
        if normalized.range(of: "/w/", options: .caseInsensitive) != nil
            || normalized.range(of: "/h/", options: .caseInsensitive) != nil
        {
            let pieces = normalized.split(separator: "/")
            for index in pieces.indices {
                let piece = pieces[index]
                let isDimensionKey =
                    piece.utf8.count == 1
                    && (piece.utf8.first == 0x77 || piece.utf8.first == 0x57 || piece.utf8.first == 0x68
                        || piece.utf8.first == 0x48)
                let nextIndex = pieces.index(after: index)
                if isDimensionKey, nextIndex < pieces.endIndex,
                    let value = Int(pieces[nextIndex]), value > maxSide
                {
                    maxSide = value
                }
            }
        }
        guard maxSide > 0 else { return nil }
        return ((maxSide + 159) / 160) * 160
    }
    private func biliResizeSuffixURL(dimensions: String) -> String {
        let base = biliImageBaseURL()
        let qualitySuffix = RemoteImageClarityPreset.stored().quality.map { "_\($0)q" } ?? ""
        let formatExtension = Self.asciiHasGIFSuffix(base) ? "webp" : "avif"
        return "\(base)@\(dimensions)\(qualitySuffix).\(formatExtension)"
    }
    @inline(__always) private static func asciiHasGIFSuffix(_ text: String) -> Bool {
        let utf8 = text.utf8
        guard utf8.count >= 4 else { return false }
        let i3 = utf8.index(before: utf8.endIndex)
        let i2 = utf8.index(before: i3)
        let i1 = utf8.index(before: i2)
        let i0 = utf8.index(before: i1)
        let b0 = utf8[i0], b1 = utf8[i1], b2 = utf8[i2], b3 = utf8[i3]
        return b0 == 0x2E
            && (b1 == 0x67 || b1 == 0x47)
            && (b2 == 0x69 || b2 == 0x49)
            && (b3 == 0x66 || b3 == 0x46)
    }
    private static func biliThumbnailPixelLength(_ points: CGFloat, scale: CGFloat, minimum: Int = 96, maximum: Int)
        -> Int {
        RemoteImageSizeQuantizer.quantizedPixelLength(
            points: points, scale: scale, minimum: minimum, maximum: maximum)
    }
    private func biliImageBaseURL() -> String {
        let queryBound = firstIndex(of: "?") ?? endIndex
        let slice = self[..<queryBound]
        let lastSlash = slice.lastIndex(of: "/") ?? slice.startIndex
        if let suffixStart = slice[lastSlash...].firstIndex(of: "@") {
            return String(slice[..<suffixStart])
        }
        return queryBound == endIndex ? self : String(slice)
    }
    private func biliImageCanonicalIdentityBaseURL() -> String {
        let base = biliImageBaseURL()
        if base.hasPrefix("https://i1.hdslb.com/") {
            return "https://i0.hdslb.com/" + base.dropFirst("https://i1.hdslb.com/".count)
        }
        if base.hasPrefix("https://i2.hdslb.com/") {
            return "https://i0.hdslb.com/" + base.dropFirst("https://i2.hdslb.com/".count)
        }
        return base
    }
    func removingHTMLTags() -> String {
        guard contains("<") else { return self }
        var output = ""
        output.reserveCapacity(utf8.count)
        var cursor = startIndex
        var didStrip = false
        while cursor < endIndex {
            guard let open = self[cursor...].firstIndex(of: "<") else {
                if !didStrip { return self }
                output.append(contentsOf: self[cursor...])
                return output
            }
            let afterOpen = index(after: open)
            if afterOpen < endIndex, let close = self[afterOpen...].firstIndex(of: ">") {
                if close > afterOpen {
                    output.append(contentsOf: self[cursor..<open])
                    cursor = index(after: close)
                    didStrip = true
                    continue
                }
                output.append(contentsOf: self[cursor...close])
                cursor = index(after: close)
            } else {
                if !didStrip { return self }
                output.append(contentsOf: self[cursor...])
                return output
            }
        }
        return didStrip ? output : self
    }
}

extension KeyedDecodingContainer {
    nonisolated func req<T: Decodable>(_ key: Key) throws -> T { try decode(T.self, forKey: key) }
    nonisolated func opt<T: Decodable>(_ key: Key) throws -> T? { try decodeIfPresent(T.self, forKey: key) }
    nonisolated func firstOpt<T: Decodable>(_ keys: Key...) throws -> T? {
        for key in keys { if let value = try decodeIfPresent(T.self, forKey: key) { return value } }
        return nil
    }
    nonisolated func soft<T: Decodable>(_ keys: Key...) -> T? {
        for key in keys { if let value = try? decodeIfPresent(T.self, forKey: key) { return value } }
        return nil
    }
    nonisolated func lossyInt(_ keys: Key...) -> Int? {
        for key in keys { if let value = decodeLossyIntIfPresent(forKey: key) { return value } }
        return nil
    }
    nonisolated func lossyDouble(_ keys: Key...) -> Double? {
        for key in keys {
            if let v = try? decodeIfPresent(Double.self, forKey: key) { return v }
            if let v = try? decodeIfPresent(Int.self, forKey: key) { return Double(v) }
            if let v = (try? decodeIfPresent(String.self, forKey: key)).flatMap(Double.init) { return v }
        }
        return nil
    }
    nonisolated func lossyStr(_ keys: Key...) -> String? {
        for key in keys {
            if let v = try? decodeIfPresent(String.self, forKey: key) { return v }
            if let v = try? decodeIfPresent(Int.self, forKey: key) { return String(v) }
            if let v = try? decodeIfPresent(Double.self, forKey: key) {
                return BiliFormatters.fixedDecimal(v, fractionDigits: 3)
            }
        }
        return nil
    }
    nonisolated func lossyBool(_ keys: Key...) -> Bool? {
        for key in keys {
            if let v = try? decodeIfPresent(Bool.self, forKey: key) { return v }
            if let v = try? decodeIfPresent(Int.self, forKey: key) { return v != 0 }
            switch (try? decodeIfPresent(String.self, forKey: key))?.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: continue
            }
        }
        return nil
    }
    nonisolated func anyTruthy(_ keys: Key...) -> Bool {
        keys.contains { key in
            if (try? decodeIfPresent(Bool.self, forKey: key)) == true { return true }
            if (decodeLossyIntIfPresent(forKey: key) ?? 0) > 0 { return true }
            return ["true", "1", "yes"].contains((try? decodeIfPresent(String.self, forKey: key))?.trimmedNil?.lowercased() ?? "")
        }
    }
    nonisolated func decodeLossyIntIfPresent(forKey key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return Int(v) }
        return (try? decodeIfPresent(String.self, forKey: key)).flatMap(Int.init)
    }
}

nonisolated extension Dictionary where Key == String, Value == DynamicJSONValue {
    func firstText(_ keys: String...) -> String? { firstNonBlankDynamicText(keys.map { self[$0]?.textValue }) }
    func firstDisplayText(_ keys: String...) -> String? {
        firstNonBlankDynamicText(keys.map { self[$0]?.dynamicDisplayText })
    }
    func firstInt(_ keys: String...) -> Int? {
        for key in keys { if let value = self[key]?.intValueForDynamicParsing { return value } }
        return nil
    }
    func firstObject(_ keys: String...) -> [String: DynamicJSONValue]? {
        for key in keys { if let value = self[key]?.objectValueForDynamicParsing { return value } }
        return nil
    }
}

nonisolated struct SearchLiveRoomItem: Identifiable, Decodable, Hashable, Sendable {
    let roomID, uid: Int
    let uname: String
    let uface: String?
    let title: String
    let cover, userCover: String?
    let online: Int?
    let cateName: String?
    let liveStatus: Int?
    var id: Int { roomID }
    enum CodingKeys: String, CodingKey {
        case uid, uname, uface, title, cover, online, roomID = "roomid", userCover = "user_cover"
        case cateName = "cate_name", liveStatus = "live_status"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = c.soft(.roomID) ?? 0
        uid = c.soft(.uid) ?? 0
        uname = (c.soft(.uname) as String?)?.removingHTMLTags() ?? ""
        uface = c.soft(.uface)
        title = (c.soft(.title) as String?)?.removingHTMLTags() ?? ""
        cover = c.soft(.cover)
        userCover = c.soft(.userCover)
        online = c.soft(.online)
        cateName = (c.soft(.cateName) as String?)?.removingHTMLTags()
        liveStatus = c.soft(.liveStatus)
    }
    var resolvedCoverURL: URL? {
        [userCover, cover, uface].compactMap { $0?.emptyToNil }.first.flatMap { URL(string: $0.normalizedBiliURL()) }
    }
    func asLiveRoom() -> LiveRoom {
        LiveRoom(roomID: roomID, title: title, uname: uname, uid: uid, face: uface, cover: userCover ?? cover ?? "",
            keyframe: nil, online: online, areaName: cateName, parentAreaName: nil, liveStatus: liveStatus ?? 1)
    }
}
