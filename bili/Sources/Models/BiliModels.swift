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

nonisolated struct VideoItem: Identifiable, Decodable, Hashable, Sendable {
    nonisolated var id: String { bvid }
    let bvid: String
    let aid: Int?
    let title: String
    let pic, desc: String?
    let duration, pubdate: Int?
    let owner: VideoOwner?
    let staff: [VideoStaffMember]?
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
        case bvid, aid, title, pic, desc, duration, pubdate, owner, staff, stat, cid, pages, dimension, historyResumeTime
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
        staff = try c.opt(.staff)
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
        contentNotice: String? = nil, prefersPGCPlaceholder: Bool = false, staff: [VideoStaffMember]? = nil) {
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
        self.staff = staff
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
        let mergedDescription = fullDetail.desc != nil ? fullDetail.desc : desc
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
            prefersPGCPlaceholder: fullDetail.prefersPGCPlaceholder,
            staff: fullDetail.staff ?? staff)
    }
    nonisolated var effectiveStaffMembers: [VideoStaffMember] {
        guard let staff, staff.count >= 2 else { return [] }
        var seen = Set<Int>()
        let unique = staff.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
        return unique.count >= 2 ? unique : []
    }
    nonisolated var isCoAuthored: Bool { effectiveStaffMembers.count >= 2 }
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
    nonisolated func updatingInteractionCounts(
        likeDelta: Int = 0, coinDelta: Int = 0, favoriteDelta: Int = 0, shareDelta: Int = 0
    ) -> VideoItem {
        guard likeDelta != 0 || coinDelta != 0 || favoriteDelta != 0 || shareDelta != 0, let stat else { return self }
        let updatedStat = stat.updatingInteractionCounts(
            likeDelta: likeDelta, coinDelta: coinDelta, favoriteDelta: favoriteDelta, shareDelta: shareDelta)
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
            prefersPGCPlaceholder: prefersPGCPlaceholder, staff: staff)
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

nonisolated enum VideoTagKind: String, Hashable, Sendable {
    case common
    case topic
    case bgm
}

nonisolated struct VideoTag: Identifiable, Hashable, Sendable, Decodable {
    let tagID: Int64?
    let tagName: String
    let tagType: String?
    let musicID: String?
    let jumpURL: String?

    enum CodingKeys: String, CodingKey {
        case tagID = "tag_id"
        case tagName = "tag_name"
        case tagType = "tag_type"
        case musicID = "music_id"
        case jumpURL = "jump_url"
    }

    private static func normalizedMusicID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmedNil, trimmed != "0" else { return nil }
        return trimmed
    }

    init(
        tagID: Int64? = nil,
        tagName: String,
        tagType: String? = nil,
        musicID: String? = nil,
        jumpURL: String? = nil
    ) {
        self.tagID = tagID
        self.tagName = tagName
        self.tagType = tagType
        self.musicID = Self.normalizedMusicID(musicID)
        self.jumpURL = jumpURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? c.decodeIfPresent(Int64.self, forKey: .tagID) {
            tagID = value
        } else if let text = (try? c.decodeIfPresent(String.self, forKey: .tagID))?.trimmedNil,
            let parsed = Int64(text)
        {
            tagID = parsed
        } else {
            tagID = nil
        }
        tagName = c.lossyStr(.tagName) ?? ""
        tagType = c.lossyStr(.tagType)?.trimmedNil
        musicID = Self.normalizedMusicID(c.lossyStr(.musicID))
        jumpURL = c.lossyStr(.jumpURL)?.trimmedNil
    }

    var id: String {
        let normalizedName = tagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let tagID, tagID > 0 {
            return "\(tagID)-\(normalizedName)"
        }
        return "name-\(normalizedName)"
    }

    var kind: VideoTagKind {
        switch tagType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "bgm": .bgm
        case "topic": .topic
        default: .common
        }
    }

    var displayTitle: String {
        let trimmedName = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind == .bgm, trimmedName.hasPrefix("发现") else { return trimmedName }
        let stripped = String(trimmedName.dropFirst("发现".count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? trimmedName : stripped
    }

    var copyableTitle: String { displayTitle }

    var safeJumpHTTPURL: URL? {
        guard let raw = jumpURL?.trimmedNil else { return nil }
        let candidate = raw.hasPrefix("//") ? "https:" + raw : raw
        guard let components = URLComponents(string: candidate),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host?.trimmedNil,
            !host.isEmpty,
            let url = components.url,
            let urlScheme = url.scheme?.lowercased(),
            urlScheme == "http" || urlScheme == "https",
            let urlHost = url.host?.trimmedNil,
            !urlHost.isEmpty
        else { return nil }
        return url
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

nonisolated struct VideoStaffMember: Identifiable, Hashable, Sendable {
    let mid: Int
    let title: String
    let name: String
    let face: String?
    let follower: Int?

    var id: Int { mid }

    var owner: VideoOwner {
        VideoOwner(mid: mid, name: name, face: face?.normalizedBiliURL())
    }

    init(mid: Int, title: String, name: String, face: String?, follower: Int? = nil) {
        self.mid = mid
        self.title = title
        self.name = name
        self.face = face?.normalizedBiliURL()
        self.follower = follower
    }

    func displayRole(isPrimary: Bool) -> String {
        if let trimmed = title.trimmedNil { return trimmed }
        return isPrimary ? "UP主" : "参演"
    }
}

nonisolated extension VideoStaffMember: Decodable {
    enum CodingKeys: String, CodingKey { case mid, title, name, face, avatar, faceURL = "face_url", follower }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        title = try c.opt(.title) ?? ""
        name = try c.opt(.name) ?? "Unknown"
        let rawFace: String? = try c.firstOpt(.face, .avatar, .faceURL)
        face = rawFace?.normalizedBiliURL()
        follower = c.lossyInt(.follower)
    }
}

nonisolated struct VideoStat: Decodable, Hashable, Sendable {
    let view, danmaku, reply, like, coin, favorite, share: Int?
    init(
        view: Int?, danmaku: Int? = nil, reply: Int?, like: Int?, coin: Int?, favorite: Int?, share: Int? = nil
    ) {
        self.view = view
        self.danmaku = danmaku
        self.reply = reply
        self.like = like
        self.coin = coin
        self.favorite = favorite
        self.share = share
    }
    private enum CodingKeys: String, CodingKey { case view, danmaku, reply, like, coin, favorite, share }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        view = try c.opt(.view)
        danmaku = Self.parseCoverCount(c.lossyStr(.danmaku))
        reply = try c.opt(.reply)
        like = try c.opt(.like)
        coin = try c.opt(.coin)
        favorite = try c.opt(.favorite)
        share = try c.opt(.share)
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
    func updatingInteractionCounts(
        likeDelta: Int = 0, coinDelta: Int = 0, favoriteDelta: Int = 0, shareDelta: Int = 0
    ) -> VideoStat {
        VideoStat(
            view: view,
            danmaku: danmaku,
            reply: reply,
            like: like.map { max(0, $0 + likeDelta) },
            coin: coin.map { max(0, $0 + coinDelta) },
            favorite: favorite.map { max(0, $0 + favoriteDelta) },
            share: share.map { max(0, $0 + shareDelta) } ?? (shareDelta > 0 ? shareDelta : nil))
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

nonisolated struct UploaderViewerRelation: Decodable, Hashable, Sendable {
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

nonisolated func parseColonDurationSeconds(_ value: String?) -> Int? {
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

nonisolated struct EmptyBiliPayload: Decodable, Sendable {}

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

nonisolated enum BiliModelCompiledRegex {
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
