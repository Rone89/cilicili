import Foundation

nonisolated struct LiveRecommendData: Decodable {
    let recommendRoomList: [LiveRoom]?
    enum CodingKeys: String, CodingKey { case recommendRoomList = "recommend_room_list" }
}

nonisolated struct LiveAreaGroup: Identifiable, Decodable, Hashable {
    let id: Int
    let name: String
    let children: [LiveArea]
    enum CodingKeys: String, CodingKey { case id, name, children = "list" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id) ?? 0
        name = try c.opt(.name) ?? "未知"
        children = try c.opt(.children) ?? []
    }
}

nonisolated struct LiveArea: Identifiable, Decodable, Hashable {
    let id, parentID: Int
    let name: String
    let parentName, pic: String?
    enum CodingKeys: String, CodingKey { case id, name, pic, parentID = "parent_id", parentName = "parent_name" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id) ?? 0
        parentID = c.lossyInt(.parentID) ?? 0
        name = try c.opt(.name) ?? "未知"
        parentName = try c.opt(.parentName)
        pic = try c.opt(.pic)
    }
}

nonisolated struct LiveRoom: Identifiable, Hashable {
    var id: Int { roomID }
    let roomID: Int
    let title, uname: String
    let uid: Int?
    let face, cover, keyframe: String?
    let online: Int?
    let areaName, parentAreaName: String?
    let liveStatus: Int?
    var displayCover: String? { coverCandidates.first }
    var coverCandidates: [String] {
        var seen = Set<String>()
        return [keyframe, cover].compactMap { $0?.trimmedNil?.normalizedBiliURL() }.filter { seen.insert($0).inserted }
    }
    var isLive: Bool { liveStatus == nil || liveStatus == 1 }
    var anchorOwner: VideoOwner { VideoOwner(mid: uid ?? 0, name: uname, face: face?.normalizedBiliURL()) }
}

nonisolated extension LiveRoom: Decodable {
    enum CodingKeys: String, CodingKey {
        case title, uname, uid, face, cover, keyframe, online, roomID = "roomid", roomIDAlt = "room_id"
        case liveStatus = "live_status", areaName = "area_v2_name", parentAreaName = "area_v2_parent_name"
        case areaNameAlt = "area_name", parentAreaNameAlt = "parent_area_name"
        case parentAreaNameV2 = "parent_area_v2_name", userCover = "user_cover", roomCover = "room_cover"
        case systemCover = "system_cover"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = c.lossyInt(.roomID, .roomIDAlt) ?? 0
        title = try c.opt(.title) ?? "Untitled"
        uname = try c.opt(.uname) ?? "Unknown"
        uid = c.lossyInt(.uid)
        face = try c.opt(.face)
        cover = try c.firstOpt(.cover, .userCover, .roomCover)
        keyframe = try c.firstOpt(.keyframe, .systemCover)
        online = c.lossyInt(.online)
        liveStatus = c.lossyInt(.liveStatus)
        areaName = try c.firstOpt(.areaName, .areaNameAlt)
        parentAreaName = try c.firstOpt(.parentAreaName, .parentAreaNameV2, .parentAreaNameAlt)
    }
}

nonisolated struct LiveRoomInfo: Decodable, Hashable {
    let roomID: Int
    let uid: Int?
    let title: String
    let userCover, keyframe, description: String?
    let liveStatus, online: Int?
    let areaName, parentAreaName, liveTime: String?
    enum CodingKeys: String, CodingKey {
        case uid, title, keyframe, description, online, roomID = "room_id", userCover = "user_cover"
        case liveStatus = "live_status", areaName = "area_name", parentAreaName = "parent_area_name"
        case liveTime = "live_time"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = c.lossyInt(.roomID) ?? 0
        uid = c.lossyInt(.uid)
        title = try c.opt(.title) ?? "Untitled"
        userCover = try c.opt(.userCover)
        keyframe = try c.opt(.keyframe)
        description = try c.opt(.description)
        liveStatus = c.lossyInt(.liveStatus)
        online = c.lossyInt(.online)
        areaName = try c.opt(.areaName)
        parentAreaName = try c.opt(.parentAreaName)
        liveTime = try c.opt(.liveTime)
    }
    var displayCover: String? { keyframe ?? userCover }
    var isLive: Bool { liveStatus == 1 }
}

nonisolated struct LiveRoomSummary: Decodable, Hashable {
    let roomID: Int
    let liveStatus: Int?
    let title, cover: String?
    let online: Int?
    let link: String?
    enum CodingKeys: String, CodingKey {
        case title, cover, online, link, roomID = "roomid", roomIDAlt = "room_id", liveStatus
        case liveStatusAlt = "live_status"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = c.lossyInt(.roomID, .roomIDAlt) ?? 0
        liveStatus = c.lossyInt(.liveStatus, .liveStatusAlt)
        title = try c.opt(.title)
        cover = try c.opt(.cover)
        online = c.lossyInt(.online)
        link = try c.opt(.link)
    }
}

nonisolated struct LivePlayInfoData: Decodable {
    let playurlInfo: LivePlayURLInfo?
    enum CodingKeys: String, CodingKey { case playurlInfo = "playurl_info" }
    var playableURLCandidates: [LiveStreamURLCandidate] {
        playurlInfo?.playurl?.stream?.playableURLCandidates(preferHLS: true) ?? []
    }
    var availableQualities: [LiveStreamQuality] {
        let described = playurlInfo?.playurl?.qualityDescriptions ?? []
        let accepted = playurlInfo?.playurl?.stream?.acceptedQualities ?? []
        return LiveStreamQuality.merged(described + accepted)
    }
}

nonisolated struct LiveRoomPlayURLData: Decodable {
    let durl: [LiveRoomPlayURLItem]?
    var firstURL: URL? { playableURLCandidates.first?.url }
    var playableURLCandidates: [LiveStreamURLCandidate] {
        (durl ?? []).compactMap { item in
            URL(string: item.url.normalizedBiliURL()).map {
                LiveStreamURLCandidate(url: $0, protocolName: "legacy", formatName: $0.liveStreamFormatHint,
                    codecName: nil, currentQN: nil, qualityTitle: nil, source: "legacy")
            }
        }
    }
}

nonisolated struct LiveRoomPlayURLItem: Decodable { let url: String }

nonisolated struct LiveStreamURLCandidate: Equatable, Hashable {
    let url: URL
    let protocolName, formatName, codecName: String?
    let currentQN: Int?
    let qualityTitle: String?
    let source: String
    var isLikelyHLS: Bool {
        protocolName?.localizedCaseInsensitiveContains("hls") == true
            || formatName?.localizedCaseInsensitiveContains("fmp4") == true
            || formatName?.localizedCaseInsensitiveContains("ts") == true || url.isLikelyHLSManifest
    }
}

nonisolated struct LiveStreamFetchResult: Equatable, Hashable {
    let candidates: [LiveStreamURLCandidate]
    let qualities: [LiveStreamQuality]
    var playableQualities: [LiveStreamQuality] {
        let derived = candidates.compactMap { c -> LiveStreamQuality? in
            guard let qn = c.currentQN, qn > 0 else { return nil }
            return LiveStreamQuality(qn: qn, description: c.qualityTitle)
        }
        return LiveStreamQuality.merged(qualities + derived)
    }
}

nonisolated struct LiveStreamQuality: Identifiable, Equatable, Hashable {
    static let defaultPreferredQN = 400
    static let defaultCellularPreferredQN = 250
    static let supportedQualities = [10000, 400, 250, 150, 80]
    let qn: Int
    let description: String?
    var id: Int { qn }
    var title: String { description?.emptyToNil ?? Self.defaultTitle(for: qn) }
    static func defaultTitle(for qn: Int) -> String {
        [10000: "原画", 400: "蓝光", 250: "超清", 150: "高清", 80: "流畅"][qn] ?? "清晰度 \(qn)"
    }
    static func preferenceTitle(for qn: Int?) -> String {
        guard let qn else { return "自动（最高画质）" }
        return defaultTitle(for: qn)
    }
    static func merged(_ values: [LiveStreamQuality]) -> [LiveStreamQuality] {
        var seen = Set<Int>()
        return values.filter { $0.qn > 0 }.sorted { $0.qn > $1.qn }.filter { seen.insert($0.qn).inserted }
    }
}

nonisolated extension LiveStreamQuality: Decodable {
    enum CodingKeys: String, CodingKey { case qn, description = "desc", descriptionAlt = "description" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        qn = c.lossyInt(.qn) ?? 0
        description = c.lossyStr(.description, .descriptionAlt)
    }
}

nonisolated struct LiveAnchorInfoData: Decodable, Hashable {
    let info: LiveAnchorProfile?
    let relationInfo: LiveAnchorRelationInfo?
    enum CodingKeys: String, CodingKey { case info, relationInfo = "relation_info" }
}

nonisolated struct LiveAnchorProfile: Decodable, Hashable {
    let uid: Int?
    let uname, face, gender: String?
    enum CodingKeys: String, CodingKey { case uid, uname, face, gender }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = c.lossyInt(.uid)
        uname = try c.opt(.uname)
        face = try c.opt(.face)
        gender = try c.opt(.gender)
    }
}

nonisolated struct LiveAnchorRelationInfo: Decodable, Hashable {
    let attention: Int?
    enum CodingKeys: String, CodingKey { case attention }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        attention = c.lossyInt(.attention)
    }
}

nonisolated struct FollowedLiveRoomsData: Decodable {
    let roomList: [LiveRoom]
    let totalPages, liveCount: Int?
    enum CodingKeys: String, CodingKey {
        case list, totalPage, rooms = "room_list", totalPageAlt = "total_page", liveCount = "live_count"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomList = try c.firstOpt(.list, .rooms) ?? []
        totalPages = c.lossyInt(.totalPage, .totalPageAlt)
        liveCount = c.lossyInt(.liveCount)
    }
}

nonisolated struct LiveDanmakuConnectionInfoData: Decodable, Sendable {
    let token: String?
    let hostList: [LiveDanmakuHost]
    enum CodingKeys: String, CodingKey { case token, hostList = "host_list" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.lossyStr(.token)
        hostList = try c.opt(.hostList) ?? []
    }
}

nonisolated struct LiveDanmakuHistoryData: Decodable, Sendable {
    let admin, room: [LiveDanmakuHistoryMessage]
    enum CodingKeys: String, CodingKey { case admin, room }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        admin = try c.opt(.admin) ?? []
        room = try c.opt(.room) ?? []
    }
    var chronologicalMessages: [LiveDanmakuHistoryMessage] {
        (admin + room).filter { $0.text.trimmedNil != nil }.sorted { ($0.timeline ?? "") < ($1.timeline ?? "") }
    }
}

nonisolated struct LiveDanmakuHistoryMessage: Decodable, Hashable, Sendable {
    let text: String
    let nickname, timeline: String?
    enum CodingKeys: String, CodingKey {
        case text, nickname, uname, username, name, timeline, userName = "user_name"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.lossyStr(.text) ?? ""
        nickname = ([.nickname, .uname, .userName, .username, .name] as [CodingKeys])
            .compactMap { c.lossyStr($0)?.trimmedNil }.first
        timeline = c.lossyStr(.timeline)
    }
}

nonisolated struct LiveDanmakuHost: Decodable, Hashable, Sendable {
    let host: String
    let port, wssPort, wsPort: Int?
    enum CodingKeys: String, CodingKey { case host, port, wssPort = "wss_port", wsPort = "ws_port" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = c.lossyStr(.host) ?? ""
        port = c.lossyInt(.port)
        wssPort = c.lossyInt(.wssPort)
        wsPort = c.lossyInt(.wsPort)
    }
    var webSocketURL: URL? {
        guard let trimmedHost = host.trimmedNil else { return nil }
        return URL(string: "wss://\(trimmedHost):\(wssPort ?? port ?? wsPort ?? 443)/sub")
    }
}

nonisolated struct LivePlayURLInfo: Decodable { let playurl: LivePlayURL? }

nonisolated struct LivePlayURL: Decodable {
    let stream: [LiveStream]?
    let qualityDescriptions: [LiveStreamQuality]?
    enum CodingKeys: String, CodingKey { case stream, qualityDescriptions = "g_qn_desc" }
}

nonisolated struct LiveStream: Decodable {
    let protocolName: String?
    let format: [LiveStreamFormat]?
    enum CodingKeys: String, CodingKey { case format, protocolName = "protocol_name" }
}

nonisolated extension Array where Element == LiveStream {
    fileprivate var acceptedQualities: [LiveStreamQuality] {
        LiveStreamQuality.merged(flatMap { ($0.format ?? []).flatMap { ($0.codec
            ?? []).flatMap(\.acceptedQualities) } })
    }
    fileprivate func playableURLCandidates(preferHLS: Bool) -> [LiveStreamURLCandidate] {
        var seen = Set<String>()
        return flatMap { stream in
            (stream.format ?? []).flatMap { format in
                (format.codec ?? []).flatMap {
                    $0.playableURLCandidates(protocolName: stream.protocolName, formatName: format.formatName, source: "v2")
                }
            }
        }.filter { candidate in
            guard candidate.url.scheme == "https" || candidate.url.scheme == "http" else { return false }
            return !preferHLS || candidate.isLikelyHLS || candidate.url.isLikelyAVPlayerFile
        }.sorted { $0.livePlaybackPriorityScore < $1.livePlaybackPriorityScore }
            .filter { seen.insert($0.url.absoluteString).inserted }
    }
}

nonisolated struct LiveStreamFormat: Decodable {
    let formatName: String?
    let codec: [LiveStreamCodec]?
    enum CodingKeys: String, CodingKey { case codec, formatName = "format_name" }
}

nonisolated struct LiveStreamCodec: Decodable {
    let codecName: String?
    let currentQN: Int?
    let acceptQN: [Int]?
    let baseURL: String
    let urlInfo: [LiveStreamURLInfo]?
    enum CodingKeys: String, CodingKey {
        case codecName = "codec_name", currentQN = "current_qn", acceptQN = "accept_qn", baseURL = "base_url"
        case urlInfo = "url_info"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        codecName = try c.opt(.codecName)
        currentQN = c.lossyInt(.currentQN)
        acceptQN = try c.opt(.acceptQN)
        baseURL = try c.opt(.baseURL) ?? ""
        urlInfo = try c.opt(.urlInfo)
    }
    var acceptedQualities: [LiveStreamQuality] {
        let all = (acceptQN ?? []) + [currentQN].compactMap { $0 }
        return LiveStreamQuality.merged(all.map { LiveStreamQuality(qn: $0, description: nil) })
    }
    var playableURLs: [URL] {
        if let urlInfo, !urlInfo.isEmpty {
            return urlInfo.compactMap { Self.makeURL(host: $0.host, baseURL: baseURL, extra: $0.extra) }
        }
        return Self.makeURL(host: "", baseURL: baseURL, extra: nil).map { [$0] } ?? []
    }
    func playableURLCandidates(protocolName: String?, formatName: String?, source: String) -> [LiveStreamURLCandidate] {
        playableURLs.map {
            LiveStreamURLCandidate(url: $0, protocolName: protocolName, formatName: formatName, codecName: codecName,
                currentQN: currentQN, qualityTitle: currentQN.map(LiveStreamQuality.defaultTitle), source: source)
        }
    }
    private static func makeURL(host: String, baseURL: String, extra: String?) -> URL? {
        guard let trimmedBase = baseURL.trimmedNil else { return nil }
        let normalizedHost = (trimmedBase.hasPrefix("http://") || trimmedBase.hasPrefix("https://")) ? ""
            : (host.hasPrefix("//") ? "https:" + host : host)
        var urlString = normalizedHost + trimmedBase
        if let extra, !extra.isEmpty {
            if urlString.hasSuffix("?") || urlString.hasSuffix("&") {
                urlString += String(extra.drop { $0 == "?" || $0 == "&" })
            } else if extra.hasPrefix("?") || extra.hasPrefix("&") {
                urlString += extra
            } else { urlString += urlString.contains("?") ? "&\(extra)" : "?\(extra)" }
        }
        return URL(string: urlString)
    }
}

nonisolated struct LiveStreamURLInfo: Decodable {
    let host: String
    let extra: String?
}

nonisolated extension LiveStreamURLCandidate {
    fileprivate var livePlaybackPriorityScore: Int {
        var score = isLikelyHLS ? 0 : 10_000
        if formatName?.localizedCaseInsensitiveContains("fmp4") == true { score -= 600 }
        if url.isLikelyHLSManifest { score -= 500 }
        if protocolName?.localizedCaseInsensitiveContains("hls") == true { score -= 300 }
        if formatName?.localizedCaseInsensitiveContains("ts") == true { score += 180 }
        let codec = codecName?.lowercased() ?? ""
        if codec.contains("avc") || codec.contains("h264") {
            score -= 240
        } else if codec.contains("hevc") || codec.contains("h265") {
            score += 260
        } else if codec.contains("av1") { score += 420 }
        if let currentQN { score += max(0, currentQN - 400) / 100 }
        return score
    }
}

nonisolated extension URL {
    fileprivate var isLikelyHLSManifest: Bool {
        pathExtension.localizedCaseInsensitiveCompare("m3u8") == .orderedSame
            || absoluteString.range(of: ".m3u8", options: .caseInsensitive) != nil
    }
    fileprivate var isLikelyAVPlayerFile: Bool { ["mp4", "m4v", "mov"].contains(pathExtension.lowercased()) }
    fileprivate var liveStreamFormatHint: String? { isLikelyHLSManifest ? "hls" : pathExtension.trimmedNil }
}
