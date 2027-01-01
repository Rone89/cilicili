import Foundation

nonisolated struct QRCodeLoginInfo: Decodable, Hashable {
    let url, qrcodeKey: String
    enum CodingKeys: String, CodingKey { case url, qrcodeKey = "qrcode_key" }
}

nonisolated struct QRCodeLoginPollData: Decodable, Hashable {
    let url, refreshToken: String?
    let timestamp: Int?
    let code: Int
    let message: String?
    enum CodingKeys: String, CodingKey { case url, timestamp, code, message, refreshToken = "refresh_token" }
    var status: QRCodeLoginPollStatus {
        switch code {
        case 0: .confirmed
        case 86038: .expired
        case 86090: .waitingForConfirm
        case 86101: .waitingForScan
        default: .unknown(code)
        }
    }
}

struct QRCodeLoginPollResult {
    let data: QRCodeLoginPollData
    let cookies: [HTTPCookie]
}

nonisolated struct AppQRCodeLoginAuthInfo: Decodable, Hashable, Sendable {
    let authCode, url: String
    enum CodingKeys: String, CodingKey { case authCode = "auth_code", url }
    var qrCodeInfo: QRCodeLoginInfo { QRCodeLoginInfo(url: url, qrcodeKey: authCode) }
}

nonisolated struct AppQRCodeLoginPollData: Decodable, Hashable, Sendable {
    let accessToken, refreshToken: String?
    let expiresIn: Int?
    let tokenInfo: AppLoginTokenInfo?
    let cookieInfo: AppLoginCookieInfo?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
        case tokenInfo = "token_info", cookieInfo = "cookie_info"
    }
    var resolvedAccessKey: String? { [accessToken, tokenInfo?.accessToken].compactMap { $0?.trimmedNil }.first }
    var resolvedRefreshToken: String? { [refreshToken, tokenInfo?.refreshToken].compactMap { $0?.trimmedNil }.first }
    var resolvedExpiresIn: Int? { [expiresIn, tokenInfo?.expiresIn].compactMap { $0 }.first { $0 > 0 } }
    var loginCookieValues: [String: String] {
        var values = cookieInfo?.cookieValues ?? [:]
        if let accessKey = resolvedAccessKey { values["access_key"] = accessKey }
        if let refreshToken = resolvedRefreshToken { values["refresh_token"] = refreshToken }
        if let expiresIn = resolvedExpiresIn { values["access_key_expires_in"] = String(expiresIn) }
        return values
    }
}

nonisolated struct AppLoginTokenInfo: Decodable, Hashable, Sendable {
    let accessToken, refreshToken: String?
    let expiresIn: Int?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
    }
}

nonisolated struct AppOAuthInfoData: Decodable, Hashable, Sendable {
    let mid: Int?
    let accessToken: String?
    let expiresIn: Int?
    enum CodingKeys: String, CodingKey {
        case mid, accessToken = "access_token", expiresIn = "expires_in"
    }
}

nonisolated struct AppTokenRefreshResponseData: Decodable, Hashable, Sendable {
    let status: Int?
    let tokenInfo: AppLoginTokenInfo?
    let cookieInfo: AppLoginCookieInfo?
    enum CodingKeys: String, CodingKey {
        case status, tokenInfo = "token_info", cookieInfo = "cookie_info"
    }
}

nonisolated struct AppLoginCookieInfo: Decodable, Hashable, Sendable {
    let cookies: [AppLoginCookie]?
    var cookieValues: [String: String] {
        (cookies ?? []).reduce(into: [:]) { result, cookie in
            if !cookie.name.isEmpty, !cookie.value.isEmpty { result[cookie.name] = cookie.value }
        }
    }
}

nonisolated struct AppLoginCookie: Decodable, Hashable, Sendable {
    let name, value: String
}

nonisolated struct AppQRCodeLoginPollResult: Sendable {
    let status: QRCodeLoginPollStatus
    let message: String?
    let loginData: AppQRCodeLoginPollData?
}

nonisolated struct AppSMSCodeInfo: Decodable, Hashable, Sendable {
    let captchaKey, recaptchaURL: String?
    enum CodingKeys: String, CodingKey { case captchaKey = "captcha_key", recaptchaURL = "recaptcha_url" }
}

nonisolated struct AppLoginWebKeyData: Decodable, Hashable, Sendable {
    let hash: String?
    let key: String
}

enum QRCodeLoginPollStatus: Equatable {
    case waitingForScan, waitingForConfirm, confirmed, expired, unknown(Int)
}

nonisolated struct NavUserInfo: Decodable, Sendable {
    let isLogin: Bool?
    let face, uname: String?
    let mid: Int?
    let wbiImg: WBIImage?
    let vipStatus: Int?
    var isVIP: Bool { vipStatus == 1 }
    init(isLogin: Bool?, face: String?, uname: String?, mid: Int?, wbiImg: WBIImage?, vipStatus: Int? = nil) {
        self.isLogin = isLogin
        self.face = face
        self.uname = uname
        self.mid = mid
        self.wbiImg = wbiImg
        self.vipStatus = vipStatus
    }
    enum CodingKeys: String, CodingKey { case face, uname, mid, isLogin, vipStatus, wbiImg = "wbi_img" }
}

nonisolated struct WBIImage: Decodable, Sendable {
    let imgURL, subURL: String
    enum CodingKeys: String, CodingKey { case imgURL = "img_url", subURL = "sub_url" }
}

nonisolated struct PgcSeasonRoute: Hashable, Identifiable {
    let seasonID, episodeID: Int?
    let title: String
    let cover: String?
    var id: String { "season:\(seasonID ?? 0):episode:\(episodeID ?? 0)" }
    var episodeSeedVideo: VideoItem? {
        guard let episodeID, episodeID > 0 else { return nil }
        return VideoItem(
            bvid: "ep\(episodeID)", aid: nil, title: title, pic: cover, desc: nil, duration: nil, pubdate: nil,
            owner: nil, stat: nil, cid: nil, pages: nil, dimension: nil, pgcSeasonID: seasonID, pgcEpisodeID: episodeID)
    }
    init(seasonID: Int, title: String, cover: String?) {
        self.seasonID = seasonID
        self.episodeID = nil
        self.title = title
        self.cover = cover?.normalizedBiliURL()
    }
    init(episodeID: Int, seasonID: Int?, title: String, cover: String?) {
        self.episodeID = episodeID
        self.seasonID = seasonID
        self.title = title
        self.cover = cover?.normalizedBiliURL()
    }
    init?(media: SearchMediaItem) {
        guard let seasonID = media.seasonID else { return nil }
        self.init(seasonID: seasonID, title: media.title, cover: media.cover)
    }
    func playbackEpisode(in season: PgcSeasonInfo) -> PgcEpisode? {
        guard let episodeID else { return season.preferredPlaybackEpisode }
        return ([season.episodes] + season.sections.map(\.episodes)).joined().first {
            ($0.epID ?? $0.idValue) == episodeID && $0.videoItem(in: season) != nil
        }
    }
}

enum PgcEpisodePlaybackError: LocalizedError {
    case unavailable
    var errorDescription: String? { "该分集不可播放或已失效" }
}

nonisolated struct PgcSeasonInfo: Hashable, Sendable {
    let seasonID, mediaID: Int?
    let title, seasonTitle, subtitle, cover, evaluate: String?
    let episodes: [PgcEpisode]
    let sections: [PgcEpisodeSection]
    let rating: PgcRating?
    let stat: PgcSeasonStat?
    let upInfo: PgcUpInfo?
    let userStatus: PgcUserStatus?
    var displayTitle: String {
        seasonTitle?.removingHTMLTags().trimmedNil ?? title?.removingHTMLTags().trimmedNil ?? "番剧"
    }
    var normalizedCover: String? { cover?.normalizedBiliURL() }
    var owner: VideoOwner? {
        upInfo.map { VideoOwner(mid: $0.mid ?? 0, name: $0.name ?? "番剧", face: $0.avatar?.normalizedBiliURL()) }
    }
    var continueWatchingEpisode: PgcEpisode? {
        guard let lastEpID = userStatus?.progress?.lastEpID else { return nil }
        return allPlayableEpisodes.first { $0.epID == lastEpID || $0.idValue == lastEpID }
    }
    var preferredPlaybackEpisode: PgcEpisode? { continueWatchingEpisode ?? allPlayableEpisodes.first }
    var allPlayableEpisodes: [PgcEpisode] {
        var seen = Set<Int>()
        return (episodes + sections.flatMap(\.episodes)).filter {
            $0.videoItem(in: self) != nil && seen.insert($0.id).inserted
        }
    }
    var selectableEpisodes: [PgcEpisode] { episodes.isEmpty ? allPlayableEpisodes : episodes }
    func withFallbackSeasonID(_ fallbackSeasonID: Int) -> PgcSeasonInfo {
        guard seasonID == nil else { return self }
        return PgcSeasonInfo(seasonID: fallbackSeasonID, mediaID: mediaID, title: title, seasonTitle: seasonTitle,
            subtitle: subtitle, cover: cover, evaluate: evaluate, episodes: episodes, sections: sections,
            rating: rating, stat: stat, upInfo: upInfo, userStatus: userStatus)
    }
}

nonisolated extension PgcSeasonInfo: Decodable {
    enum CodingKeys: String, CodingKey {
        case title, subtitle, cover, evaluate, episodes, rating, stat, sections = "section", seasonID = "season_id"
        case mediaID = "media_id", seasonTitle = "season_title", upInfo = "up_info", userStatus = "user_status"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonID = c.lossyInt(.seasonID)
        mediaID = c.lossyInt(.mediaID)
        title = c.lossyStr(.title)
        seasonTitle = c.lossyStr(.seasonTitle)
        subtitle = c.lossyStr(.subtitle)
        cover = c.lossyStr(.cover)
        evaluate = c.lossyStr(.evaluate)
        episodes = try c.opt(.episodes) ?? []
        sections = try c.opt(.sections) ?? []
        rating = try c.opt(.rating)
        stat = try c.opt(.stat)
        upInfo = try c.opt(.upInfo)
        userStatus = try c.opt(.userStatus)
    }
}

nonisolated struct PgcEpisodeSection: Decodable, Hashable, Sendable {
    let episodes: [PgcEpisode]
    enum CodingKeys: String, CodingKey { case episodes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodes = try c.opt(.episodes) ?? []
    }
}

nonisolated struct PgcEpisode: Decodable, Hashable, Identifiable, Sendable {
    let idValue, epID, aid: Int?
    let bvid: String?
    let cid: Int?
    let title, longTitle, showTitle, cover, badge: String?
    let duration, pubTime: Int?
    let dimension: VideoDimension?
    enum CodingKeys: String, CodingKey {
        case aid, bvid, cid, title, cover, badge, duration, dimension, idValue = "id", epID = "ep_id"
        case longTitle = "long_title", showTitle = "show_title", pubTime = "pub_time", releaseDate = "release_date"
    }
    var id: Int { epID ?? idValue ?? cid ?? aid ?? 0 }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idValue = c.lossyInt(.idValue)
        epID = c.lossyInt(.epID)
        aid = c.lossyInt(.aid)
        bvid = c.lossyStr(.bvid)
        cid = c.lossyInt(.cid)
        title = c.lossyStr(.title)
        longTitle = c.lossyStr(.longTitle)
        showTitle = c.lossyStr(.showTitle)
        cover = c.lossyStr(.cover)
        badge = c.lossyStr(.badge)
        duration = c.lossyInt(.duration)
        pubTime = c.lossyInt(.pubTime, .releaseDate)
        dimension = try c.opt(.dimension)
    }
    var displayTitle: String {
        let titleText = title?.removingHTMLTags().trimmedNil
        let longTitleText = longTitle?.removingHTMLTags().trimmedNil
        if let titleText, let longTitleText { return "\(titleText) \(longTitleText)" }
        return longTitleText ?? showTitle?.removingHTMLTags().trimmedNil ?? titleText ?? "分集"
    }
    var durationSeconds: Int? {
        guard let duration, duration > 0 else { return nil }
        return duration > 10_000 ? duration / 1000 : duration
    }
    func videoItem(in season: PgcSeasonInfo, recommendReason: String? = nil) -> VideoItem? {
        guard let cid, cid > 0 else { return nil }
        let episodeID = epID ?? idValue
        let seasonID = season.seasonID
        let routeID = bvid?.trimmedNil ?? episodeID.map { "ep\($0)" } ?? "pgc-\(seasonID ?? 0)-\(cid)"
        return VideoItem(bvid: routeID, aid: aid, title: displayTitle,
            pic: cover?.normalizedBiliURL() ?? season.normalizedCover, desc: season.evaluate?.removingHTMLTags(),
            duration: durationSeconds, pubdate: pubTime, owner: season.owner, stat: season.stat?.videoStat, cid: cid,
            pages: [VideoPage(cid: cid, page: 1, part: displayTitle, duration: durationSeconds, dimension: dimension)],
            dimension: dimension, recommendReason: recommendReason, pgcSeasonID: seasonID, pgcEpisodeID: episodeID)
    }
}

nonisolated struct PgcRating: Decodable, Hashable, Sendable {
    let score: Double?
    var displayScore: String? { score.map { BiliFormatters.fixedDecimal($0, fractionDigits: 1) } }
}

nonisolated struct PgcSeasonStat: Decodable, Hashable, Sendable {
    let views, reply, likes, coins, favorite: Int?
    var videoStat: VideoStat { VideoStat(view: views, reply: reply, like: likes, coin: coins, favorite: favorite) }
}

nonisolated struct PgcUpInfo: Decodable, Hashable, Sendable {
    let mid: Int?
    let name, avatar: String?
    enum CodingKeys: String, CodingKey { case mid, avatar, name = "uname" }
}

nonisolated struct PgcUserStatus: Decodable, Hashable, Sendable {
    let progress: PgcUserProgress?
}

nonisolated struct PgcUserProgress: Decodable, Hashable, Sendable {
    let lastEpID: Int?
    enum CodingKeys: String, CodingKey { case lastEpID = "last_ep_id" }
}

nonisolated struct PgcPlayURLResult: Decodable, Sendable {
    let videoInfo: PlayURLData?
    enum CodingKeys: String, CodingKey { case videoInfo = "video_info" }
}

nonisolated struct DynamicPGC: Decodable, Hashable, Sendable {
    let title: String
    let cover: String?
    let episodeID, seasonID: Int?
    let jumpURL: URL?
    let badgeText, durationText, playText, danmakuText: String?
    init(from decoder: Decoder) throws {
        guard let object = try DynamicJSONValue(from: decoder).objectValueForDynamicParsing, !object.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Empty PGC media"))
        }
        func text(_ value: DynamicJSONValue?) -> String? { value?.textValueForDynamicParsing?.trimmedNil }
        func positiveID(_ value: DynamicJSONValue?) -> Int? {
            guard let raw = text(value), let id = Int(raw), id > 0 else { return nil }
            return id
        }
        title = text(object["title"])?.removingHTMLTags() ?? "番剧更新"
        cover = text(object["cover"])?.normalizedBiliURL()
        jumpURL = text(object["jump_url"]).flatMap { URL(string: $0.normalizedBiliURL()) }.flatMap { url in
            ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host != nil ? url : nil
        }
        episodeID = positiveID(object["epid"]) ?? Self.routeID(in: jumpURL, prefix: "ep")
        seasonID = positiveID(object["season_id"]) ?? Self.routeID(in: jumpURL, prefix: "ss")
        badgeText = text(object["badge"]?.objectValueForDynamicParsing?["text"])
        durationText = text(object["duration_text"])
        let stat = object["stat"]?.objectValueForDynamicParsing
        playText = text(stat?["play"])
        danmakuText = text(stat?["danmaku"])
        guard text(object["title"]) != nil || cover != nil || episodeID != nil || seasonID != nil || jumpURL != nil else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Missing PGC content"))
        }
    }
    var playbackRoute: PgcSeasonRoute? {
        if let episodeID { return PgcSeasonRoute(episodeID: episodeID, seasonID: seasonID, title: title, cover: cover) }
        return seasonID.map { PgcSeasonRoute(seasonID: $0, title: title, cover: cover) }
    }
    private static func routeID(in url: URL?, prefix: String) -> Int? {
        guard let url, let host = url.host?.lowercased(), host == "bilibili.com" || host.hasSuffix(".bilibili.com")
        else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == 3, parts[0] == "bangumi", parts[1] == "play", parts[2].hasPrefix(prefix) else { return nil }
        let digits = parts[2].dropFirst(prefix.count)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let id = Int(digits), id > 0 else {
            return nil
        }
        return id
    }
    func bodyImages(from images: [DynamicImageItem]) -> [DynamicImageItem] {
        images.filter { image in
            guard let url = image.normalizedURL else { return false }
            return url.biliImageOriginalURL() != cover?.biliImageOriginalURL()
        }
    }
}

nonisolated enum UploaderSpaceSection: String, CaseIterable, Identifiable {
    case home, dynamics, videos, favorites, bangumi
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "主页"
        case .dynamics: "动态"
        case .videos: "投稿"
        case .favorites: "收藏"
        case .bangumi: "追番"
        }
    }
}

nonisolated struct UploaderSpaceRequestIdentity: Hashable, Sendable {
    let accountMID: Int?
    let credentialVersion: Int
    let isLoggedIn, isPurposeEnabled, guestModeEnabled: Bool
    init(_ snapshot: BiliAPIClient.RequestSnapshot) {
        accountMID = snapshot.currentUserMID
        credentialVersion = snapshot.playbackCredentialVersion
        isLoggedIn = snapshot.isLoggedIn
        isPurposeEnabled = snapshot.isAccountPurposeEnabled
        guestModeEnabled = snapshot.guestModeEnabled
    }
    func ownsSpace(mid: Int) -> Bool {
        isLoggedIn && isPurposeEnabled && !guestModeEnabled && accountMID == mid && mid > 0
    }
}

private nonisolated struct UploaderSpaceImagesPayload: Decodable, Sendable {
    let imgURL, nightImgURL: String?
    enum CodingKeys: String, CodingKey { case imgURL = "imgUrl", nightImgURL = "night_imgurl" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imgURL = c.lossyStr(.imgURL)
        nightImgURL = c.lossyStr(.nightImgURL)
    }
}

private nonisolated struct UploaderSpaceTabItemPayload: Decodable, Sendable {
    let param: String?
    enum CodingKeys: String, CodingKey { case param }
    init(from decoder: Decoder) throws {
        param = (try? decoder.container(keyedBy: CodingKeys.self))?.lossyStr(.param)
    }
}

private nonisolated struct UploaderSpaceCardExtraPayload: Decodable, Sendable {
    struct Relation: Decodable, Sendable {
        let isFollow: Int?
        enum CodingKeys: String, CodingKey { case isFollow = "is_follow" }
        init(from decoder: Decoder) throws {
            isFollow = (try? decoder.container(keyedBy: CodingKeys.self))?.lossyInt(.isFollow)
        }
    }
    struct LevelInfo: Decodable, Sendable {
        let currentLevel: Int?
        enum CodingKeys: String, CodingKey { case currentLevel = "current_level" }
        init(from decoder: Decoder) throws {
            currentLevel = (try? decoder.container(keyedBy: CodingKeys.self))?.lossyInt(.currentLevel)
        }
    }
    struct VIP: Decodable, Sendable {
        struct Label: Decodable, Sendable {
            let text: String?
            enum CodingKeys: String, CodingKey { case text }
            init(from decoder: Decoder) throws {
                text = (try? decoder.container(keyedBy: CodingKeys.self))?.lossyStr(.text)
            }
        }
        let status: Int?
        let label: Label?
        enum CodingKeys: String, CodingKey { case status, label }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            status = c.lossyInt(.status)
            label = c.soft(.label)
        }
    }
    struct OfficialVerify: Decodable, Sendable {
        let type: Int?
        let desc: String?
        enum CodingKeys: String, CodingKey { case type, desc }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.lossyInt(.type)
            desc = c.lossyStr(.desc)
        }
    }
    struct SpaceTag: Decodable, Sendable {
        let type, title: String?
        enum CodingKeys: String, CodingKey { case type, title }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.lossyStr(.type)
            title = c.lossyStr(.title)
        }
    }
    let relation: Relation?
    let levelInfo: LevelInfo?
    let vip: VIP?
    let officialVerify: OfficialVerify?
    let spaceTag: [SpaceTag]?
    enum CodingKeys: String, CodingKey {
        case relation, vip, levelInfo = "level_info", officialVerify = "official_verify", spaceTag = "space_tag"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        relation = c.soft(.relation)
        levelInfo = c.soft(.levelInfo)
        vip = c.soft(.vip)
        officialVerify = c.soft(.officialVerify)
        spaceTag = c.soft(.spaceTag)
    }
}

nonisolated struct UploaderSpaceOverview: Decodable, Hashable, Sendable {
    let profile: UploaderProfile
    let backgroundURL, nightBackgroundURL: String?
    let level: Int?
    let vipLabel, verification, location: String?
    let availableTabIDs: [String]
    let archive, likes, coins: UploaderSpaceVideoGroup?
    let favorites: UploaderSpaceFavoriteGroup?
    let bangumi: UploaderSpaceVideoGroup?
    let favoritesDecodingFailed, bangumiDecodingFailed: Bool
    let privacy: UploaderSpacePrivacy?
    enum CodingKeys: String, CodingKey {
        case archive, season, setting, card, relation, images, tab2
        case likes = "like_archive", coins = "coin_archive", favorites = "favourite2"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProfile = try (try? UploaderProfile(from: decoder)) ?? UploaderProfile(from: c.req(.card))
        let cardExtra: UploaderSpaceCardExtraPayload? = c.soft(.card)
        let rootRelation = c.lossyInt(.relation)
        let isFollow = cardExtra?.relation?.isFollow
        let following: Bool? =
            if rootRelation == -1 || rootRelation == 128 { false }
            else if isFollow == 0 || isFollow == 1 { isFollow == 1 }
            else if let rootRelation, [0, 1, 2, 4, 6].contains(rootRelation) { rootRelation != 0 }
            else { nil }
        profile = UploaderProfile(card: decodedProfile.card, follower: decodedProfile.follower, following: following,
            likeNum: decodedProfile.likeNum, archiveCount: decodedProfile.archiveCount)
        let images: UploaderSpaceImagesPayload? = c.soft(.images)
        backgroundURL = images?.imgURL
        nightBackgroundURL = images?.nightImgURL
        level = cardExtra?.levelInfo?.currentLevel
        vipLabel = cardExtra?.vip?.status == 1 ? cardExtra?.vip?.label?.text : nil
        verification = (cardExtra?.officialVerify?.type ?? -1) >= 0 ? cardExtra?.officialVerify?.desc : nil
        location = cardExtra?.spaceTag?.first(where: { $0.type == "location" })?.title
        let tabs: [UploaderSpaceTabItemPayload]? = c.soft(.tab2)
        availableTabIDs = tabs?.compactMap(\.param) ?? []
        archive = c.soft(.archive)
        likes = c.soft(.likes)
        coins = c.soft(.coins)
        favorites = c.soft(.favorites)
        bangumi = c.soft(.season)
        favoritesDecodingFailed = c.contains(.favorites) && (try? c.decodeNil(forKey: .favorites)) == false
            && favorites == nil
        bangumiDecodingFailed = c.contains(.season) && (try? c.decodeNil(forKey: .season)) == false && bangumi == nil
        privacy = c.soft(.setting)
    }
    var hasPreviewContent: Bool {
        [archive, likes, coins].contains { $0?.items.contains { $0.video(defaultMID: 0) != nil } == true }
            || bangumi?.items.contains { $0.seasonID != nil } == true
            || favorites?.items.contains { $0.folder.id > 0 } == true
    }
}

nonisolated struct UploaderSpaceVideoGroup: Hashable, Sendable {
    let count: Int?
    let items: [UploaderSpaceVideoPreview]
}

nonisolated extension UploaderSpaceVideoGroup: Decodable {
    enum CodingKeys: String, CodingKey { case count, items = "item" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        items = try c.req(.items)
    }
}

nonisolated struct UploaderSpaceVideoPreview: Decodable, Hashable, Sendable {
    let archive: UploaderAppArchiveItem
    let cardGoto: String?
    let isPGC: Bool
    fileprivate let webSeasonID: Int?
    enum CodingKeys: String, CodingKey { case cardGoto = "goto", isPGC = "is_pgc", webSeasonID = "season_id" }
    init(from decoder: Decoder) throws {
        archive = try UploaderAppArchiveItem(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cardGoto = c.lossyStr(.cardGoto)
        webSeasonID = c.lossyInt(.webSeasonID)
        isPGC = c.lossyBool(.isPGC) == true || webSeasonID != nil
    }
    func video(defaultMID: Int) -> VideoItem? {
        guard !isPGC, cardGoto == nil || cardGoto == "av" || cardGoto == "video" else { return nil }
        return archive.asVideoItem(defaultMID: defaultMID)
    }
    var seasonID: Int? {
        if let webSeasonID { return webSeasonID > 0 ? webSeasonID : nil }
        guard cardGoto == nil || cardGoto == "bangumi" || cardGoto == "pgc" || isPGC,
            let id = archive.param.flatMap(Int.init), id > 0
        else { return nil }
        return id
    }
}

nonisolated struct UploaderSpaceFavoriteGroup: Decodable, Hashable, Sendable {
    let count: Int?
    let items: [UploaderSpaceFavoritePreview]
    enum CodingKeys: String, CodingKey { case count, items = "item" }
    init(folders: [FavoriteFolder]) {
        count = folders.count
        items = folders.map(UploaderSpaceFavoritePreview.init(folder:))
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        items = try c.req(.items)
    }
}

nonisolated struct UploaderSpaceFavoritePreview: Decodable, Hashable, Sendable {
    let folder: FavoriteFolder
    let count: Int?
    let isPublic: Bool?
    enum CodingKeys: String, CodingKey { case count, isPublic = "is_public" }
    init(folder: FavoriteFolder) {
        self.folder = folder
        count = folder.mediaCount
        isPublic = folder.attr.map { ($0 & 1) == 0 }
    }
    init(from decoder: Decoder) throws {
        folder = try FavoriteFolder(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        if let value = c.lossyInt(.isPublic), value == 0 || value == 1 {
            isPublic = value == 0
        } else {
            isPublic = folder.attr.map { ($0 & 1) == 0 }
        }
    }
}

nonisolated struct UploaderSpaceBangumiList: Decodable {
    let total: Int?
    let list: [UploaderSpaceVideoPreview]
    enum CodingKeys: String, CodingKey { case total, list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = c.lossyInt(.total)
        list = try c.req(.list)
        guard list.allSatisfy({ ($0.webSeasonID ?? 0) > 0 }) else {
            throw DecodingError.dataCorruptedError(forKey: .list, in: c, debugDescription: "Missing valid season_id")
        }
    }
}

nonisolated struct UploaderSpaceFavoriteList: Decodable {
    let list: [FavoriteFolder]
    enum CodingKeys: String, CodingKey { case count, list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let count = c.lossyInt(.count)
        if let folders: [FavoriteFolder] = try c.opt(.list), !folders.isEmpty || (count ?? 0) == 0 {
            list = folders
        } else if count == 0, c.contains(.list), try c.decodeNil(forKey: .list) {
            list = []
        } else {
            throw DecodingError.dataCorruptedError(forKey: .list, in: c, debugDescription: "Missing favorite folders")
        }
    }
}

nonisolated struct UploaderSpacePrivacy: Decodable, Hashable, Sendable {
    let favoritesVisible, likesVisible, coinsVisible, bangumiVisible: Bool?
    enum CodingKeys: String, CodingKey {
        case favoritesVisible = "fav_video", likesVisible = "likes_video", coinsVisible = "coins_video"
        case bangumiVisible = "bangumi"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favoritesVisible = c.lossyBool(.favoritesVisible)
        likesVisible = c.lossyBool(.likesVisible)
        coinsVisible = c.lossyBool(.coinsVisible)
        bangumiVisible = c.lossyBool(.bangumiVisible)
    }
}
