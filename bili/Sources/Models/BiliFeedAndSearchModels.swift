import Foundation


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

nonisolated enum RecommendationFeedbackSoftFilterTarget: Equatable, Sendable {
    case uploader(mid: Int64, name: String?)
    case region(rid: Int, name: String?)
}

nonisolated struct HomeRecommendationFeedbackMetadata: Codable, Hashable, Sendable {
    let goto: String
    let targetID: Int
    let threePointV2: [RecommendationThreePoint]
    let upMID: Int?
    let rid: Int?
    let tagID: Int?
    let regionName: String?
    init(
        goto: String, targetID: Int, threePointV2: [RecommendationThreePoint],
        upMID: Int? = nil, rid: Int? = nil, tagID: Int? = nil, regionName: String? = nil
    ) {
        self.goto = goto
        self.targetID = targetID
        self.threePointV2 = threePointV2
        self.upMID = upMID
        self.rid = rid
        self.tagID = tagID
        self.regionName = regionName
    }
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
        filtered(videos, blockedMIDs: blockedMIDs, softHiddenUPMIDs: [], softHiddenRegionIDs: [])
    }
    static func filtered(
        _ videos: [VideoItem], blockedMIDs: Set<Int64>, softHiddenUPMIDs: Set<Int64>, softHiddenRegionIDs: Set<Int>
    ) -> [VideoItem] {
        guard !blockedMIDs.isEmpty || !softHiddenUPMIDs.isEmpty || !softHiddenRegionIDs.isEmpty else { return videos }
        return videos.filter { video in
            if let mid = resolvedUploaderMID(for: video) {
                if blockedMIDs.contains(mid) || softHiddenUPMIDs.contains(mid) { return false }
            }
            if !softHiddenRegionIDs.isEmpty, let rid = video.recommendationFeedback?.rid, rid > 0,
                softHiddenRegionIDs.contains(rid)
            {
                return false
            }
            return true
        }
    }
    static func resolvedUploaderMID(for video: VideoItem) -> Int64? {
        if let mid = video.owner?.mid, mid > 0 { return Int64(mid) }
        if let mid = video.recommendationFeedback?.upMID, mid > 0 { return Int64(mid) }
        return nil
    }
    static func softFilterTarget(
        for reason: RecommendationFeedbackReason, video: VideoItem, metadata: HomeRecommendationFeedbackMetadata
    ) -> RecommendationFeedbackSoftFilterTarget? {
        guard let rawName = reason.name?.trimmingCharacters(in: .whitespacesAndNewlines), !rawName.isEmpty else {
            return nil
        }
        let lower = rawName.lowercased()
        let isUploaderReason =
            lower.hasPrefix("up主:") || lower.hasPrefix("up主：") || lower.contains("不想看该up")
            || lower.contains("不想看此up") || lower.contains("不想看这个up")
        if isUploaderReason {
            let mid = Int64(metadata.upMID ?? video.owner?.mid ?? 0)
            guard mid > 0 else { return nil }
            let name = video.owner?.name.trimmedNil ?? suffixAfterColon(in: rawName)
            return .uploader(mid: mid, name: name)
        }
        let isRegionReason =
            rawName.hasPrefix("分区:") || rawName.hasPrefix("分区：") || rawName.hasPrefix("频道:")
            || rawName.hasPrefix("频道：") || rawName.contains("不想看该分区") || rawName.contains("不想看此分区")
        if isRegionReason {
            guard let rid = metadata.rid, rid > 0 else { return nil }
            let name = metadata.regionName?.trimmedNil ?? suffixAfterColon(in: rawName)
            return .region(rid: rid, name: name)
        }
        return nil
    }
    private static func suffixAfterColon(in value: String) -> String? {
        guard let colon = value.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        return String(value[value.index(after: colon)...]).trimmedNil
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
    let staff: [VideoStaffMember]?
    let hasAdInfo: Bool
    let canPlay: Int?
    let isCooperation: Bool
    let isChargingExclusive: Bool
    nonisolated var resolvedCardKind: String { goto ?? cardGoto ?? "-" }
    nonisolated var isVideoCard: Bool {
        if hasAdInfo { return false }
        if let canPlay, canPlay != 1 { return false }
        if let cardGoto, cardGoto == "ad_av" || cardGoto == "ad_web_s" { return false }
        let target = goto ?? cardGoto
        return target == nil || target == "av" || target == "video"
    }
    enum CodingKeys: String, CodingKey {
        case aid, bvid, cid, title, pic, cover, uri, param, goto, idx, duration, pubdate, ctime, owner, args, desc
        case stat, dimension, badge, staff, rights, threePointV2 = "three_point_v2", idValue = "id"
        case cardGoto = "card_goto", isCooperation = "is_cooperation", adInfo = "ad_info", canPlay = "can_play"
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
        staff = try c.opt(.staff)
        if c.contains(.adInfo) {
            hasAdInfo = (try? c.decodeNil(forKey: .adInfo)) == false
        } else {
            hasAdInfo = false
        }
        canPlay = c.lossyInt(.canPlay)
        let rights: StoryFeedRights? = c.soft(.rights)
        isCooperation = (rights?.isCooperation == true) || (c.lossyBool(.isCooperation) == true)
            || ((staff?.count ?? 0) >= 2)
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
            let resolvedUPMID = mergedOwner.flatMap { $0.mid > 0 ? $0.mid : nil }
                ?? args?.upID.flatMap { $0 > 0 ? $0 : nil }
            let resolvedRID = args?.rid.flatMap { $0 > 0 ? $0 : nil }
            let resolvedTagID = args?.tid.flatMap { $0 > 0 ? $0 : nil }
            let resolvedRegionName = args?.rname?.trimmedNil
            return HomeRecommendationFeedbackMetadata(
                goto: target, targetID: id, threePointV2: points,
                upMID: resolvedUPMID, rid: resolvedRID, tagID: resolvedTagID, regionName: resolvedRegionName)
        }()
        let reason = [
            recommendReason?.content, bottomRecommendReason?.content, topRecommendReason?.content,
            recommendReasonStyle?.content, bottomRecommendReasonStyle?.content, topRecommendReasonStyle?.content,
        ].compactMap { $0?.trimmedNil }.first { $0 != "已关注" && $0 != "新关注" }
        let resolvedStaff: [VideoStaffMember]?
        if let staff, !staff.isEmpty {
            resolvedStaff = staff
        } else if isCooperation {
            resolvedStaff = nil
        } else {
            resolvedStaff = []
        }
        return VideoItem(bvid: resolvedBVID, aid: idValue ?? aid, title: title,
            pic: (pic ?? cover)?.normalizedBiliURL(), desc: nil, duration: duration, pubdate: pubdate,
            owner: mergedOwner, stat: stat, cid: cid, pages: nil, dimension: dimension, recommendReason: reason,
            recommendationFeedback: feedback, isChargingExclusive: isChargingExclusive, staff: resolvedStaff)
    }
}

nonisolated struct RecommendFeedItemArgs: Decodable, Hashable, Sendable {
    let upID, rid, tid: Int?
    let upName, upFace, rname, tname: String?
    enum CodingKeys: String, CodingKey {
        case mid, uid, uname, name, author, face, avatar, rid, rname, tid, tname
        case upID = "up_id", upMID = "up_mid", upName = "up_name", upFace = "up_face", tagID = "tag_id"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upID = c.lossyInt(.upID, .upMID, .mid, .uid)
        rid = c.lossyInt(.rid)
        tid = c.lossyInt(.tid, .tagID)
        upName = c.lossyStr(.upName, .uname, .name, .author)
        upFace = c.lossyStr(.upFace, .face, .avatar)
        rname = c.lossyStr(.rname)
        tname = c.lossyStr(.tname)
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

nonisolated struct StoryFeedRights: Decodable, Hashable, Sendable {
    let isCooperation: Bool?
    enum CodingKeys: String, CodingKey { case isCooperation = "is_cooperation" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isCooperation = c.lossyBool(.isCooperation)
    }
}

nonisolated struct StoryFeedItem: Decodable, Hashable, Sendable {
    let bvid, param, goto, cardGoto, title, cover, desc: String?
    let duration, pubdate, idx, displayID: Int?
    let owner: VideoOwner?
    let staff: [VideoStaffMember]?
    let stat: VideoStat?
    let dimension: VideoDimension?
    let playerArgs: StoryFeedPlayerArgs?
    let hasAdInfo: Bool
    let isCooperation: Bool
    let isChargingExclusive: Bool

    enum CodingKeys: String, CodingKey {
        case bvid, param, goto, title, cover, desc, duration, pubdate, idx, owner, staff, rights, stat, dimension
        case cardGoto = "card_goto", displayID = "display_id", playerArgs = "player_args", adInfo = "ad_info"
        case isCooperation = "is_cooperation"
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
        staff = try c.opt(.staff)
        stat = try c.opt(.stat)
        dimension = try c.opt(.dimension)
        playerArgs = try c.opt(.playerArgs)
        if c.contains(.adInfo) {
            hasAdInfo = (try? c.decodeNil(forKey: .adInfo)) == false
        } else {
            hasAdInfo = false
        }
        let rights: StoryFeedRights? = c.soft(.rights)
        isCooperation = (rights?.isCooperation == true) || (c.lossyBool(.isCooperation) == true)
            || ((staff?.count ?? 0) >= 2)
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
            let title = title?.trimmedNil, !title.isEmpty
        else { return nil }
        let bvid = BiliVideoID.canonicalPlayableID(rawBVID)
        let resolvedAID = playerArgs?.aid ?? param.flatMap { Int($0) }
        let resolvedStaff: [VideoStaffMember]?
        if let staff, !staff.isEmpty {
            resolvedStaff = staff
        } else if isCooperation {
            resolvedStaff = nil
        } else {
            resolvedStaff = []
        }
        return VideoItem(
            bvid: bvid, aid: resolvedAID, title: title, pic: cover?.trimmedNil?.normalizedBiliURL(),
            desc: desc?.trimmedNil, duration: duration, pubdate: pubdate, owner: owner, stat: stat,
            cid: playerArgs?.cid, pages: nil, dimension: dimension, isChargingExclusive: isChargingExclusive,
            staff: resolvedStaff)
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

nonisolated struct VideoInteractionState: Hashable, Sendable {
    var isLiked = false
    var coinCount = 0
    var isFavorited = false
    var isFollowing = false
    var staffFollowingByMID: [Int: Bool] = [:]
    var isCoined: Bool { coinCount > 0 }
    func isFollowing(mid: Int, primaryOwnerMID: Int?) -> Bool {
        if let explicit = staffFollowingByMID[mid] { return explicit }
        if let primaryOwnerMID, primaryOwnerMID == mid { return isFollowing }
        return false
    }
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
