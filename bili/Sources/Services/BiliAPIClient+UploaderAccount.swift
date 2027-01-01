import CryptoKit
import Foundation
import OSLog
import Security

private let accountPassportURL = URL(string: "https://passport.bilibili.com")!

nonisolated struct AccountHistoryCursor: Equatable {
    let max, viewAt: Int
}

nonisolated struct AccountVideoEntryPage {
    let entries: [AccountVideoEntry]
    let hasMore: Bool
    let nextHistoryCursor: AccountHistoryCursor?
}

nonisolated struct LibraryManagementContext: Sendable {
    let purpose: BiliAccountPurpose
    let snapshot: BiliAPIClient.RequestSnapshot
}

extension BiliAPIClient {
    // MARK: - Uploader Content & Profile
    func fetchUploaderVideoPage(mid: Int, page: Int = 1, cursor: UploaderVideoPageCursor? = nil,
        order: UploaderVideoOrder = .pubdate) async throws -> UploaderVideoPageResult {
        do { return try await fetchUploaderWebVideoPage(mid: mid, page: page, order: order) } catch {
            Self.uploaderLogger.error(
                "webArchive failed mid=\(mid, privacy: .public) page=\(page, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return try await fetchUploaderAppArchivePage(mid: mid, cursor: cursor, order: order)
        }
    }
    private func fetchUploaderWebVideoPage(mid: Int, page: Int = 1, order: UploaderVideoOrder) async throws
        -> UploaderVideoPageResult {
        let keys = try await fetchWBIKeys()
        let signed = WBISigner.sign(
            [
                "mid": String(mid), "pn": String(page), "ps": "30", "tid": "0", "keyword": "", "order": order.rawValue,
                "platform": "web", "web_location": "333.1387", "order_avoided": "true", "dm_img_list": "[]",
                "dm_img_str": Self.randomAlphaNumeric(length: 16),
                "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
                "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#, ], keys: keys)
        let response: BiliResponse<UploaderVideoData> = try await get(
            base: baseURL, path: "/x/space/wbi/arc/search", query: signed, referer: "https://space.bilibili.com/\(mid)",
            userAgent: Self.webUserAgent, cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader,
            additionalHeaders: ["Origin": "https://space.bilibili.com"], cachePolicy: .useProtocolCachePolicy,
            responseCachePolicy: .short)
        try response.checkCode()
        let videos =
            response.payload?.list?.vlist?.filter { !$0.bvid.isEmpty }.map { $0.asVideoItem(defaultMID: mid) } ?? []
        let totalCount = response.payload?.page?.count
        let hasMore = totalCount.map { page * 30 < $0 } ?? (videos.count >= 30)
        let cursor = videos.last?.aid.map { UploaderVideoPageCursor(aid: String($0), next: nil) }
        return UploaderVideoPageResult(
            videos: videos, totalCount: totalCount, hasMore: hasMore, nextCursor: hasMore ? cursor : nil)
    }
    private func fetchUploaderAppArchivePage(mid: Int, cursor: UploaderVideoPageCursor? = nil,
        order: UploaderVideoOrder) async throws -> UploaderVideoPageResult {
        let profile = BiliAppSigner.Profile.androidLogin
        let publicCookieHeader = await uploaderProfileRequestContext().anonymousCookieHeader
        var fields = ["build": profile.build, "version": profile.appVersion, "c_locale": "zh_CN",
            "channel": profile.channel, "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
            "statistics": profile.statistics, "vmid": String(mid), "ps": "20", "qn": "80", "order": order.rawValue]
        if let aid = cursor?.aid, !aid.isEmpty { fields["aid"] = aid }
        if let next = cursor?.next { fields["next"] = String(next) }
        let additionalHeaders = Self.uploaderAppHeaders(cookieHeader: publicCookieHeader, profile: profile)
        do {
            return try await requestUploaderAppArchivePage(
                mid: mid, query: BiliAppSigner.sign(fields, profile: profile), profile: profile,
                cookieHeader: publicCookieHeader, additionalHeaders: additionalHeaders)
        } catch {
            Self.uploaderLogger.error(
                "appArchive signed failed mid=\(mid, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
            return try await requestUploaderAppArchivePage(mid: mid, query: fields, profile: profile,
                cookieHeader: publicCookieHeader, additionalHeaders: additionalHeaders)
        }
    }
    private func requestUploaderAppArchivePage(mid: Int, query: [String: String], profile: BiliAppSigner.Profile,
        cookieHeader: String, additionalHeaders: [String: String]) async throws -> UploaderVideoPageResult {
        let payload: UploaderAppArchiveData = try await getPayload(
            base: appURL, path: "/x/v2/space/archive/cursor", query: query,
            referer: "https://space.bilibili.com/\(mid)", userAgent: profile.userAgent, cookieHeader: cookieHeader,
            additionalHeaders: additionalHeaders, cachePolicy: .reloadIgnoringLocalCacheData)
        let videos = payload.item?.compactMap { $0.asVideoItem(defaultMID: mid) } ?? []
        let hasMore = payload.hasNext ?? payload.next.map { $0 != 0 } ?? !videos.isEmpty
        return UploaderVideoPageResult(videos: videos, totalCount: payload.count, hasMore: hasMore,
            nextCursor: hasMore ? payload.pageCursor() : nil)
    }
    func fetchUploaderChargingVideoPage(
        mid: Int,
        page: Int = 1,
        order: UploaderVideoOrder = .pubdate
    ) async throws -> UploaderVideoPageResult {
        let keys = try await fetchWBIKeys()
        let signed = WBISigner.sign(
            [
                "mid": String(mid), "pn": String(page), "ps": "30", "tid": "0", "keyword": "",
                "order": order.rawValue, "special_type": "charging", "platform": "web",
                "web_location": "333.1387", "order_avoided": "true", "dm_img_list": "[]",
                "dm_img_str": Self.randomAlphaNumeric(length: 16),
                "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
                "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#,
            ],
            keys: keys)
        let snapshot = await uploaderProfileRequestContext()
        let usesAccount = snapshot.isLoggedIn
        let cookie = usesAccount ? snapshot.cookieHeader : snapshot.anonymousCookieHeader
        let response: BiliResponse<UploaderVideoData> = try await get(
            base: baseURL, path: "/x/space/wbi/arc/search", query: signed,
            referer: "https://space.bilibili.com/\(mid)/video",
            userAgent: Self.webUserAgent, cookieHeader: cookie,
            additionalHeaders: ["Origin": "https://space.bilibili.com"],
            cachePolicy: .useProtocolCachePolicy,
            responseCachePolicy: .short)
        try response.checkCode()
        let rawVideos =
            response.payload?.list?.vlist?.filter { !$0.bvid.isEmpty }.map { $0.asVideoItem(defaultMID: mid) } ?? []
        let videos = rawVideos.map { item in
            VideoItem(
                bvid: item.bvid, aid: item.aid, title: item.title, pic: item.pic, desc: item.desc,
                duration: item.duration, pubdate: item.pubdate, owner: item.owner, stat: item.stat,
                cid: item.cid, pages: item.pages, dimension: item.dimension, isChargingExclusive: true)
        }
        let totalCount = response.payload?.page?.count
        let hasMore = totalCount.map { page * 30 < $0 } ?? (videos.count >= 30)
        return UploaderVideoPageResult(videos: videos, totalCount: totalCount, hasMore: hasMore, nextCursor: nil)
    }
    func fetchUploaderSeasonsSeriesList(
        mid: Int,
        page: Int = 1,
        pageSize: Int = 20
    ) async throws -> [UploaderSpaceCollection] {
        guard mid > 0 else { return [] }
        let keys = try await fetchWBIKeys()
        let signed = WBISigner.sign(
            [
                "mid": String(mid), "page_num": String(page), "page_size": String(pageSize),
                "web_location": "333.1387",
            ],
            keys: keys)
        let cookie = await uploaderProfileRequestContext().anonymousCookieHeader
        let response: BiliResponse<UploaderSpaceSeasonsSeriesResponse> = try await get(
            base: baseURL, path: "/x/polymer/web-space/seasons_series_list", query: signed,
            referer: "https://space.bilibili.com/\(mid)/lists",
            userAgent: Self.webUserAgent, cookieHeader: cookie,
            additionalHeaders: ["Origin": "https://space.bilibili.com"],
            cachePolicy: .useProtocolCachePolicy,
            responseCachePolicy: .short)
        return try response.unwrap().collections
    }
    func fetchUploaderCollectionArchivePage(
        mid: Int,
        collection: UploaderSpaceCollection,
        authorName: String,
        page: Int = 1,
        pageSize: Int = 30,
        sortOrder: UploaderCollectionSortOrder = .newestFirst
    ) async throws -> UploaderVideoPageResult {
        let cookie = await uploaderProfileRequestContext().anonymousCookieHeader
        let response: BiliResponse<UploaderSpaceCollectionArchivesResponse>
        switch collection.kind {
        case .season:
            let keys = try await fetchWBIKeys()
            let signed = WBISigner.sign(
                [
                    "mid": String(mid),
                    "season_id": String(collection.collectionID),
                    "sort_reverse": sortOrder.seasonSortReverseQueryValue,
                    "page_num": String(page),
                    "page_size": String(pageSize),
                    "web_location": "333.1387",
                ],
                keys: keys)
            response = try await get(
                base: baseURL, path: "/x/polymer/web-space/seasons_archives_list", query: signed,
                referer: "https://space.bilibili.com/\(mid)/lists/\(collection.collectionID)?type=season",
                userAgent: Self.webUserAgent, cookieHeader: cookie,
                additionalHeaders: ["Origin": "https://space.bilibili.com"],
                cachePolicy: .useProtocolCachePolicy,
                responseCachePolicy: .short)
        case .series:
            response = try await get(
                base: baseURL, path: "/x/series/archives",
                query: [
                    "mid": String(mid),
                    "series_id": String(collection.collectionID),
                    "only_normal": "true",
                    "sort": sortOrder.seriesSortQueryValue,
                    "pn": String(page),
                    "ps": String(pageSize),
                ],
                referer: "https://space.bilibili.com/\(mid)/lists/\(collection.collectionID)?type=series",
                userAgent: Self.webUserAgent, cookieHeader: cookie,
                additionalHeaders: ["Origin": "https://space.bilibili.com"],
                cachePolicy: .useProtocolCachePolicy,
                responseCachePolicy: .short)
        }
        return try response.unwrap().asVideoPageResult(
            defaultMID: mid, authorName: authorName, page: page, pageSize: pageSize)
    }
    func fetchUploaderOpusPage(
        mid: Int,
        offset: String? = nil,
        pageSize: Int = 20
    ) async throws -> UploaderSpaceOpusPageResult {
        guard mid > 0 else { return UploaderSpaceOpusPageResult(items: [], hasMore: false, nextOffset: nil) }
        let keys = try await fetchWBIKeys()
        var params: [String: String] = [
            "host_mid": String(mid),
            "page": "1",
            "offset": offset ?? "",
            "type": "all",
            "timezone_offset": "-480",
            "features": "itemOpusStyle,opusBigCover,onlyfansVote",
            "web_location": "333.1387",
        ]
        if pageSize > 0 {
            params["page_size"] = String(pageSize)
        }
        let signed = WBISigner.sign(params, keys: keys)
        let snapshot = await uploaderProfileRequestContext()
        let usesAccount = snapshot.isLoggedIn
        let cookie = usesAccount ? snapshot.cookieHeader : snapshot.anonymousCookieHeader
        let response: BiliResponse<UploaderSpaceOpusFeedResponse> = try await get(
            base: baseURL, path: "/x/polymer/web-dynamic/v1/opus/feed/space", query: signed,
            referer: "https://space.bilibili.com/\(mid)/article",
            userAgent: Self.webUserAgent, cookieHeader: cookie,
            additionalHeaders: ["Origin": "https://space.bilibili.com"],
            cachePolicy: .useProtocolCachePolicy,
            responseCachePolicy: .short)
        return try response.unwrap().asPageResult()
    }
    nonisolated func uploaderProfileTask(for mid: Int) async -> Task<UploaderProfile, Error>? {
        await state.uploaderProfileTask(for: mid)
    }
    nonisolated func setUploaderProfileTask(_ task: Task<UploaderProfile, Error>, for mid: Int) async {
        await state.setUploaderProfileTask(task, for: mid)
    }
    nonisolated func clearUploaderProfileTask(for mid: Int) async { await state.clearUploaderProfileTask(for: mid) }
    func fetchUploaderProfile(mid: Int) async throws -> UploaderProfile {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        if let task = await uploaderProfileTask(for: mid) { return try await task.value }
        let task = Task<UploaderProfile, Error>(priority: .utility) { @MainActor [self] in
            async let cardProfile = uploaderProfileResult("card") { try await fetchUploaderCardProfile(mid: mid) }
            async let appSpaceProfile = uploaderProfileResult("appSpace") {
                try await fetchUploaderAppSpaceProfile(mid: mid)
            }
            async let spaceProfile = uploaderProfileResult("spaceInfo") {
                try await fetchUploaderSpaceProfile(mid: mid)
            }
            async let relationStat = uploaderProfileResult("relationStat") {
                try await fetchUploaderRelationStat(mid: mid)
            }
            async let upStat = uploaderProfileResult("upStat") { try await fetchUploaderUpStat(mid: mid) }
            async let viewerRelation = uploaderProfileResult("viewerRelation") {
                try await fetchUploaderViewerRelation(mid: mid)
            }
            let (card, appSpace, space, relation, up, viewer) = await (
                cardProfile, appSpaceProfile, spaceProfile, relationStat, upStat, viewerRelation)
            let base = card ?? appSpace ?? space
            guard base != nil || relation != nil || up != nil || viewer != nil else {
                throw BiliAPIError.missingPayload
            }
            let profile =
                (base ?? UploaderProfile(card: nil, follower: nil, following: nil, likeNum: nil, archiveCount: nil))
                .merged(with: appSpace).merged(with: space).merged(with: relation?.profilePatch).merged(
                    with: up?.profilePatch).merged(with: viewer?.profilePatch)
            Self.uploaderLogger.info(
                "profileMerged mid=\(mid, privacy: .public) follower=\(profile.follower ?? -1, privacy: .public) followingCount=\(profile.card?.attention ?? -1, privacy: .public) like=\(profile.likeNum ?? -1, privacy: .public) archive=\(profile.archiveCount ?? -1, privacy: .public) following=\(profile.following == true ? "true" : profile.following == false ? "false" : "nil", privacy: .public)"
            )
            return profile
        }
        await setUploaderProfileTask(task, for: mid)
        do {
            let profile = try await task.value
            await clearUploaderProfileTask(for: mid)
            return profile
        } catch {
            await clearUploaderProfileTask(for: mid)
            throw error
        }
    }
    @MainActor func fetchUploaderStatsProfile(mid: Int) async throws -> UploaderProfile {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        async let appSpaceProfile = uploaderProfileResult("statsAppSpace") {
            try await fetchUploaderAppSpaceProfile(mid: mid)
        }
        async let relationStat = uploaderProfileResult("statsRelation") {
            try await fetchUploaderRelationStat(mid: mid)
        }
        async let upStat = uploaderProfileResult("statsUp") { try await fetchUploaderUpStat(mid: mid) }
        async let archiveCount = uploaderProfileResult("statsArchive") {
            guard let count = try await fetchUploaderVideoPage(mid: mid, page: 1).totalCount else {
                throw BiliAPIError.missingPayload
            }
            return count
        }
        async let webInitialProfile = uploaderProfileResult("statsWebInitial") {
            try await fetchUploaderWebInitialProfile(mid: mid)
        }
        let (appSpace, relation, up, archive, webInitial) = await (
            appSpaceProfile, relationStat, upStat, archiveCount, webInitialProfile)
        let profile = UploaderProfile(card: nil, follower: nil, following: nil, likeNum: nil, archiveCount: nil)
            .merged(with: appSpace).merged(with: webInitial).merged(with: relation?.profilePatch)
            .merged(with: up?.profilePatch).merged(
                with: archive.map {
                    UploaderProfile(card: nil, follower: nil, following: nil, likeNum: nil, archiveCount: $0)
                })
        guard profile.hasVisibleStats else { throw BiliAPIError.missingPayload }
        Self.uploaderLogger.info(
            "statsMerged mid=\(mid, privacy: .public) follower=\(profile.visibleFollowerCount ?? -1, privacy: .public) followingCount=\(profile.visibleFollowingCount ?? -1, privacy: .public) like=\(profile.visibleLikeCount ?? -1, privacy: .public) archive=\(profile.visibleArchiveCount ?? -1, privacy: .public)"
        )
        return profile
    }
    private func uploaderProfileResult<T>(_ source: String, operation: () async throws -> T) async -> T? {
        do {
            let value = try await operation()
            Self.uploaderLogger.info("profileSource source=\(source, privacy: .public) status=ok")
            return value
        } catch {
            Self.uploaderLogger.error(
                "profileSource source=\(source, privacy: .public) status=failed error=\(error.localizedDescription, privacy: .public)"
            )
            return nil
        }
    }
    func fetchUploaderName(mid: Int) async throws -> String? { try await fetchUploaderCardProfile(mid: mid).card?.name }
    private func fetchUploaderCardProfile(mid: Int) async throws -> UploaderProfile {
        try await getPayload(
            path: "/x/web-interface/card", query: ["mid": String(mid), "photo": "false"], userAgent: Self.webUserAgent,
            cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader, responseCachePolicy: .detail)
    }
    private func fetchUploaderAppSpaceProfile(mid: Int) async throws -> UploaderProfile {
        let profile = BiliAppSigner.Profile.androidLogin
        let snapshot = await uploaderProfileRequestContext()
        let fields = ["build": profile.build, "version": profile.appVersion, "c_locale": "zh_CN",
            "channel": profile.channel, "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
            "statistics": profile.statistics, "vmid": String(mid)]
        let headerContext = Self.uploaderAppHeaders(cookieHeader: snapshot.anonymousCookieHeader, profile: profile)
        do {
            let signedProfile = try await requestUploaderAppSpaceProfile(
                mid: mid, query: BiliAppSigner.sign(fields, profile: profile), profile: profile,
                cookieHeader: snapshot.anonymousCookieHeader, additionalHeaders: headerContext)
            if signedProfile.hasProfileContent { return signedProfile }
        } catch {
            Self.uploaderLogger.error(
                "appSpace signed failed mid=\(mid, privacy: .public) error=\(error.localizedDescription, privacy: .public)"
            )
        }
        return try await requestUploaderAppSpaceProfile(mid: mid, query: fields, profile: profile,
            cookieHeader: snapshot.anonymousCookieHeader, additionalHeaders: headerContext)
    }
    private func requestUploaderAppSpaceProfile(mid: Int, query: [String: String], profile: BiliAppSigner.Profile,
        cookieHeader: String, additionalHeaders: [String: String]) async throws -> UploaderProfile {
        let result: UploaderProfile = try await getPayload(
            base: appURL, path: "/x/v2/space", query: query, referer: "https://space.bilibili.com/\(mid)",
            userAgent: profile.userAgent, cookieHeader: cookieHeader, additionalHeaders: additionalHeaders,
            cachePolicy: .reloadIgnoringLocalCacheData)
        guard result.hasProfileContent else { throw BiliAPIError.missingPayload }
        return result
    }
    private func fetchUploaderSpaceProfile(mid: Int) async throws -> UploaderProfile {
        let keys = try await fetchWBIKeys(priority: URLSessionTask.defaultPriority)
        let signed = WBISigner.sign(
            [
                "mid": String(mid), "token": "", "platform": "web", "web_location": "1550101", "dm_img_list": "[]",
                "dm_img_str": Self.randomAlphaNumeric(length: 16),
                "dm_cover_img_str": Self.randomAlphaNumeric(length: 32),
                "dm_img_inter": #"{"ds":[],"wh":[0,0,0],"of":[0,0,0]}"#, ], keys: keys)
        return try await getPayload(
            path: "/x/space/wbi/acc/info", query: signed, referer: "https://space.bilibili.com/\(mid)/dynamic",
            userAgent: Self.webUserAgent, cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader,
            additionalHeaders: ["Origin": "https://space.bilibili.com"], responseCachePolicy: .detail)
    }
    private func fetchUploaderWebInitialProfile(mid: Int) async throws -> UploaderProfile {
        guard let spaceURL = URL(string: "https://space.bilibili.com") else { throw BiliAPIError.invalidURL }
        let request = try await makeRequest(
            base: spaceURL, path: "/\(mid)", query: [:], referer: "https://space.bilibili.com/\(mid)",
            userAgent: Self.webUserAgent, cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, _) = try await data(for: request, priority: URLSessionTask.defaultPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        guard
            let html = String(data: data, encoding: .utf8), let jsonData = Self.extractMarkedJSONObject(from: html,
                markers: ["window.__INITIAL_STATE__=", "window.__INITIAL_STATE__ =", "__INITIAL_STATE__="])
        else { throw BiliAPIError.missingPayload }
        let initialState = try await Self.decode(
            DynamicJSONValue.self, from: jsonData, priority: URLSessionTask.defaultPriority)
        guard let profile = Self.uploaderProfile(fromInitialState: initialState, targetMID: mid),
            profile.hasVisibleStats
        else { throw BiliAPIError.missingPayload }
        return profile
    }
    private func fetchUploaderRelationStat(mid: Int) async throws -> UploaderRelationStat {
        try await getPayload(
            path: "/x/relation/stat", query: ["vmid": String(mid)], referer: "https://space.bilibili.com/\(mid)",
            userAgent: Self.webUserAgent, cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
    }
    private func fetchUploaderUpStat(mid: Int) async throws -> UploaderUpStat {
        try await getPayload(
            path: "/x/space/upstat", query: ["mid": String(mid)], referer: "https://space.bilibili.com/\(mid)",
            userAgent: Self.webUserAgent, cookieHeader: await uploaderProfileRequestContext().anonymousCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
    }
    func fetchUploaderViewerRelation(mid: Int) async throws -> UploaderViewerRelation {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        let snapshot = await uploaderProfileRequestContext()
        if snapshot.isLoggedIn, !snapshot.cookieHeader.isEmpty {
            do {
                return try await getPayload(path: "/x/relation", query: ["fid": String(mid)],
                    referer: "https://space.bilibili.com/\(mid)", userAgent: Self.webUserAgent,
                    cookieHeader: snapshot.cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
            } catch { if snapshot.appAccessKey?.isEmpty != false { throw error } }
        }
        if let accessKey = snapshot.appAccessKey, !accessKey.isEmpty {
            let profile = BiliAppSigner.Profile.androidLogin
            let query = BiliAppSigner.sign(
                [
                    "access_key": accessKey, "build": profile.build, "c_locale": "zh_CN", "channel": profile.channel,
                    "fid": String(mid), "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
                    "statistics": profile.statistics, ], profile: profile)
            return try await getPayload(
                path: "/x/relation", query: query, referer: "https://space.bilibili.com/\(mid)",
                userAgent: profile.userAgent, cookieHeader: snapshot.cookieHeader,
                additionalHeaders: Self.uploaderAppHeaders(cookieHeader: snapshot.cookieHeader, profile: profile),
                cachePolicy: .reloadIgnoringLocalCacheData)
        }
        throw BiliAPIError.missingSESSDATA
    }
    func fetchUploaderViewerRelations(mids: [Int]) async throws -> [Int: Bool] {
        var seen = Set<Int>()
        let validMIDs = mids.filter { $0 > 0 && seen.insert($0).inserted }
        guard !validMIDs.isEmpty else { return [:] }
        let snapshot = await uploaderProfileRequestContext()
        let fids = validMIDs.map(String.init).joined(separator: ",")
        let refererMID = validMIDs[0]
        if snapshot.isLoggedIn, !snapshot.cookieHeader.isEmpty {
            do {
                let raw: [String: UploaderViewerRelation] = try await getPayload(
                    path: "/x/relation/relations",
                    query: ["fids": fids],
                    referer: "https://space.bilibili.com/\(refererMID)",
                    userAgent: Self.webUserAgent,
                    cookieHeader: snapshot.cookieHeader,
                    cachePolicy: .reloadIgnoringLocalCacheData)
                var resolved: [Int: Bool] = Dictionary(uniqueKeysWithValues: validMIDs.map { ($0, false) })
                for (key, relation) in raw {
                    if let mid = Int(key), mid > 0 {
                        resolved[mid] = relation.following == true
                    }
                }
                return resolved
            } catch {
                if snapshot.appAccessKey?.isEmpty != false { throw error }
            }
        }
        if let accessKey = snapshot.appAccessKey, !accessKey.isEmpty {
            let profile = BiliAppSigner.Profile.androidLogin
            let query = BiliAppSigner.sign(
                [
                    "access_key": accessKey, "build": profile.build, "c_locale": "zh_CN", "channel": profile.channel,
                    "fids": fids, "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
                    "statistics": profile.statistics,
                ], profile: profile)
            let raw: [String: UploaderViewerRelation] = try await getPayload(
                path: "/x/relation/relations",
                query: query,
                referer: "https://space.bilibili.com/\(refererMID)",
                userAgent: profile.userAgent,
                cookieHeader: snapshot.cookieHeader,
                additionalHeaders: Self.uploaderAppHeaders(cookieHeader: snapshot.cookieHeader, profile: profile),
                cachePolicy: .reloadIgnoringLocalCacheData)
            var resolved: [Int: Bool] = Dictionary(uniqueKeysWithValues: validMIDs.map { ($0, false) })
            for (key, relation) in raw {
                if let mid = Int(key), mid > 0 {
                    resolved[mid] = relation.following == true
                }
            }
            return resolved
        }
        throw BiliAPIError.missingSESSDATA
    }
    private struct UploaderInitialStats {
        var mid: Int?
        var name, face, sign: String?
        var fans, attention, likeNum, archiveCount: Int?
        var hasAnyValue: Bool {
            mid != nil || name?.isEmpty == false || face?.isEmpty == false || sign?.isEmpty == false
                || hasVisibleStats
        }
        var hasVisibleStats: Bool { fans != nil || attention != nil || likeNum != nil || archiveCount != nil }
    }
    private static func uploaderProfile(fromInitialState value: DynamicJSONValue, targetMID: Int) -> UploaderProfile? {
        var stats = UploaderInitialStats()
        collectUploaderInitialStats(value, targetMID: targetMID, into: &stats)
        guard stats.hasVisibleStats else { return nil }
        let card: UploaderCard? = stats.hasAnyValue ? UploaderCard(
                mid: stats.mid ?? targetMID, name: stats.name, face: stats.face?.normalizedBiliURL(), sign: stats.sign,
                fans: stats.fans, attention: stats.attention, likes: UploaderLikes(likeNum: stats.likeNum)) : nil
        return UploaderProfile(
            card: card, follower: stats.fans, following: nil, likeNum: stats.likeNum, archiveCount: stats.archiveCount)
    }
    private static func collectUploaderInitialStats(_ value: DynamicJSONValue, targetMID: Int,
        into stats: inout UploaderInitialStats) {
        switch value {
        case .array(let values):
            for item in values { collectUploaderInitialStats(item, targetMID: targetMID, into: &stats) }
        case .object(let object):
            if let cardObject = object["card"]?.objectValueForDynamicParsing {
                absorbUploaderInitialCardObject(cardObject, targetMID: targetMID, into: &stats)
            }
            absorbUploaderInitialCardObject(object, targetMID: targetMID, into: &stats)
            if let archiveObject = object["archive"]?.objectValueForDynamicParsing {
                stats.archiveCount =
                    stats.archiveCount ?? firstStrictInt(archiveObject, keys: ["count", "archive_count"])
                    ?? arrayCount(archiveObject["item"]) ?? arrayCount(archiveObject["items"])
            }
            for item in object.values { collectUploaderInitialStats(item, targetMID: targetMID, into: &stats) }
        case .string, .number, .bool, .null: break
        }
    }
    private static func absorbUploaderInitialCardObject(
        _ object: [String: DynamicJSONValue], targetMID: Int, into stats: inout UploaderInitialStats) {
        let objectMID = firstStrictInt(object, keys: ["mid", "vmid", "uid"])
        guard objectMID == nil || objectMID == targetMID else { return }
        let fans = firstStrictInt(object, keys: ["fans", "follower"])
        let attention = firstStrictInt(object, keys: ["attention", "friend", "following"])
        let likeNum = firstStrictInt(object, keys: ["like_num"])
            ?? object["likes"]?.objectValueForDynamicParsing.flatMap {
                firstStrictInt($0, keys: ["like_num", "count", "likes"])
            } ?? firstStrictInt(object, keys: ["likes"])
        let hasProfileFields = fans != nil || attention != nil || likeNum != nil
            || object["name"]?.textValueForDynamicParsing?.isEmpty == false
            || object["face"]?.textValueForDynamicParsing?.isEmpty == false
            || object["sign"]?.textValueForDynamicParsing?.isEmpty == false
        guard hasProfileFields else { return }
        stats.mid = stats.mid ?? objectMID
        stats.name = stats.name ?? object["name"]?.textValueForDynamicParsing
        stats.face = stats.face ?? object["face"]?.textValueForDynamicParsing
        stats.sign = stats.sign ?? object["sign"]?.textValueForDynamicParsing
        stats.fans = stats.fans ?? fans
        stats.attention = stats.attention ?? attention
        stats.likeNum = stats.likeNum ?? likeNum
    }
    private static func firstStrictInt(_ object: [String: DynamicJSONValue], keys: [String]) -> Int? {
        for key in keys {
            if case .number(let raw)? = object[key], let v = Int(raw) ?? Double(raw).map(Int.init) { return v }
            if case .string(let raw)? = object[key], let v = Int(raw) ?? Double(raw).map(Int.init) { return v }
        }
        return nil
    }
    private static func arrayCount(_ value: DynamicJSONValue?) -> Int? {
        if case .array(let values)? = value { return values.count }
        return nil
    }
    // MARK: - Uploader Space
    func fetchSpaceViewerRelation(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderViewerRelation {
        try Task.checkCancellation()
        let current = await MainActor.run { UploaderSpaceRequestIdentity(self.requestSnapshot()) }
        let identity = UploaderSpaceRequestIdentity(snapshot)
        guard mid > 0, identity == current, identity.isLoggedIn, identity.isPurposeEnabled, !identity.guestModeEnabled
        else { throw BiliAPIError.missingSESSDATA }
        let relation: UploaderViewerRelation = try await getPayload(
            path: "/x/relation", query: ["fid": String(mid)], referer: "https://space.bilibili.com/\(mid)",
            userAgent: Self.webUserAgent, cookieHeader: snapshot.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
        guard relation.following != nil else { throw BiliAPIError.missingPayload }
        return relation
    }
    private func validateOwnSpaceRequest(mid: Int, snapshot: RequestSnapshot) async throws {
        try Task.checkCancellation()
        let identity = UploaderSpaceRequestIdentity(snapshot)
        let current = await MainActor.run { UploaderSpaceRequestIdentity(self.requestSnapshot()) }
        guard identity.ownsSpace(mid: mid), identity == current else {
            throw BiliAPIError.api(code: -101, message: "账号已变更，请重新打开个人空间")
        }
    }
    func fetchOwnSpaceFavoritePreview(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderSpaceFavoriteGroup {
        try await validateOwnSpaceRequest(mid: mid, snapshot: snapshot)
        return try await fetchSpaceFavoriteFolders(mid: mid, snapshot: snapshot)
    }
    private func spaceLibraryCookie(mid: Int, snapshot: RequestSnapshot) async throws -> String {
        try Task.checkCancellation()
        let current = await MainActor.run { UploaderSpaceRequestIdentity(self.requestSnapshot()) }
        guard mid > 0, UploaderSpaceRequestIdentity(snapshot) == current else { throw BiliAPIError.missingPayload }
        return snapshot.isLoggedIn && snapshot.allowsUploaderCredentials
            ? snapshot.cookieHeader : snapshot.anonymousCookieHeader
    }
    func fetchSpaceFavoriteFolders(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderSpaceFavoriteGroup {
        let cookie = try await spaceLibraryCookie(mid: mid, snapshot: snapshot)
        let response: BiliResponse<UploaderSpaceFavoriteList> = try await get(
            base: baseURL, path: "/x/v3/fav/folder/created/list-all", query: ["up_mid": String(mid), "type": "2"],
            referer: "https://space.bilibili.com/\(mid)/favlist", userAgent: Self.webUserAgent, cookieHeader: cookie,
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        guard let folders = response.payload?.list, folders.allSatisfy({ $0.id > 0 }) else {
            throw BiliAPIError.missingPayload
        }
        return UploaderSpaceFavoriteGroup(folders: folders)
    }
    func fetchOwnSpaceBangumiPreview(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderSpaceVideoGroup {
        let payload = try await fetchOwnSpaceBangumiPage(mid: mid, snapshot: snapshot, page: 1, pageSize: 3)
        return UploaderSpaceVideoGroup(count: payload.total, items: payload.list)
    }
    func fetchOwnSpaceBangumiPage(mid: Int, snapshot: RequestSnapshot, page: Int, pageSize: Int = 20) async throws
        -> UploaderSpaceBangumiList {
        try await validateOwnSpaceRequest(mid: mid, snapshot: snapshot)
        return try await fetchSpaceBangumiPage(mid: mid, snapshot: snapshot, page: page, pageSize: pageSize)
    }
    func fetchSpaceBangumiPage(mid: Int, snapshot: RequestSnapshot, page: Int, pageSize: Int = 20) async throws
        -> UploaderSpaceBangumiList {
        let cookie = try await spaceLibraryCookie(mid: mid, snapshot: snapshot)
        let page = max(page, 1)
        let payload: UploaderSpaceBangumiList = try await getPayload(
            path: "/x/space/bangumi/follow/list",
            query: ["vmid": String(mid), "type": "1", "pn": String(page), "ps": String(min(max(pageSize, 1), 30))],
            referer: "https://space.bilibili.com/\(mid)/bangumi", userAgent: Self.webUserAgent, cookieHeader: cookie,
            cachePolicy: .reloadIgnoringLocalCacheData)
        guard payload.list.allSatisfy({ $0.seasonID != nil }),
            page > 1 || !payload.list.isEmpty || (payload.total ?? 0) == 0
        else { throw BiliAPIError.missingPayload }
        return payload
    }
    func fetchUploaderSpaceProfileFallback(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderProfile {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        return try await getPayload(
            path: "/x/web-interface/card", query: ["mid": String(mid), "photo": "false"], userAgent: Self.webUserAgent,
            cookieHeader: snapshot.anonymousCookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
    }
    func fetchUploaderSpaceOverview(mid: Int, snapshot: RequestSnapshot) async throws -> UploaderSpaceOverview {
        guard mid > 0 else { throw BiliAPIError.api(code: -1, message: "UP 主 UID 无效") }
        let profile = BiliAppSigner.Profile.androidLogin
        var fields = ["build": profile.build, "version": profile.appVersion, "c_locale": "zh_CN", "s_locale": "zh_CN",
            "channel": profile.channel, "mobi_app": profile.mobiApp, "platform": profile.platform,
            "statistics": profile.statistics, "vmid": String(mid)]
        let usesAccount = snapshot.isLoggedIn && snapshot.allowsUploaderCredentials
        if usesAccount, let accessKey = snapshot.appAccessKey, !accessKey.isEmpty { fields["access_key"] = accessKey }
        let cookie = usesAccount ? snapshot.cookieHeader : snapshot.anonymousCookieHeader
        let overview: UploaderSpaceOverview = try await getPayload(
            base: appURL, path: "/x/v2/space", query: BiliAppSigner.sign(fields, profile: profile),
            referer: "https://space.bilibili.com/\(mid)", userAgent: profile.userAgent, cookieHeader: cookie,
            additionalHeaders: Self.uploaderAppHeaders(cookieHeader: cookie, profile: profile),
            cachePolicy: .reloadIgnoringLocalCacheData)
        guard overview.profile.hasProfileContent else { throw BiliAPIError.missingPayload }
        return overview
    }
    // MARK: - Account Auth
    private static let appComponentAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    func generateQRCodeLogin() async throws -> QRCodeLoginInfo {
        try await getPayload(base: accountPassportURL, path: "/x/passport-login/web/qrcode/generate", query: [:],
            referer: "https://passport.bilibili.com/login", userAgent: Self.webUserAgent)
    }
    func generateAppQRCodeLogin() async throws -> QRCodeLoginInfo {
        let profile = BiliAppSigner.Profile.androidTV
        let cookieHeader = await anonymousCookieHeader()
        let headerContext = Self.piliPodStyleAppRecommendHeaders(cookieHeader: cookieHeader, profile: profile)
        var request = try await makeRequest(base: accountPassportURL, path: "/x/passport-tv-login/qrcode/auth_code",
            query: BiliAppSigner.sign(["local_id": "0"], profile: profile), referer: "https://www.bilibili.com",
            userAgent: profile.userAgent, cookieHeader: cookieHeader, additionalHeaders: headerContext.headers,
            cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let response: BiliResponse<AppQRCodeLoginAuthInfo> = try await Self.decode(
            data, priority: URLSessionTask.highPriority)
        return try response.unwrap().qrCodeInfo
    }
    func confirmAppQRCodeLoginWithCurrentSession(authCode: String) async throws {
        let csrf = try await requireCSRF()
        try await postFormOK(base: accountPassportURL, path: "/x/passport-tv-login/h5/qrcode/confirm",
            body: ["auth_code": authCode, "csrf": csrf, "scanning_type": "1"],
            referer: "https://passport.bilibili.com/h5-app/passport/login/scan?auth_code=\(authCode)",
            userAgent: Self.mobileUserAgent)
    }
    func sendAppSMSCode(phone: String, countryCode: String = "86") async throws -> AppSMSCodeInfo {
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.appLoginBuvid()
        let headers = Self.appPassportLoginHeaders(buvid: buvid, profile: profile)
        let now = Date()
        let fields = BiliAppSigner.sign(
            [
                "build": profile.build, "buvid": buvid, "c_locale": "zh_CN", "channel": profile.channel,
                "cid": countryCode, "disable_rcmd": "0", "local_id": buvid,
                "login_session_id": Self.md5Hex("\(buvid)\(Int(now.timeIntervalSince1970 * 1000))"),
                "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
                "statistics": profile.statistics, "tel": phone,
            ], profile: profile, timestamp: Int(now.timeIntervalSince1970))
        let response: BiliResponse<AppSMSCodeInfo> = try await postSignedAppForm(
            path: "/x/passport-login/sms/send", fields: fields, profile: profile,
            additionalHeaders: headers)
        let info = try response.unwrap()
        if let recaptchaURL = info.recaptchaURL, !recaptchaURL.isEmpty {
            throw BiliAPIError.api(code: -105, message: "需要人机验证，请先使用 App 扫码登录。")
        }
        guard info.captchaKey?.isEmpty == false else { throw BiliAPIError.missingPayload }
        return info
    }
    func loginWithAppSMS(phone: String, countryCode: String = "86", code: String, captchaKey: String) async throws
        -> AppQRCodeLoginPollData {
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.appLoginBuvid()
        let headers = Self.appPassportLoginHeaders(buvid: buvid, profile: profile)
        let webKey: AppLoginWebKeyData = try await getPayload(
            base: accountPassportURL, path: "/x/passport-login/web/key", query: [:],
            referer: "https://passport.bilibili.com/login", userAgent: Self.mobileUserAgent,
            cookieHeader: "", cachePolicy: .reloadIgnoringLocalCacheData)
        let encryptedDeviceToken = try Self.rsaEncryptedComponent(
            Self.randomAlphaNumeric(length: 16), publicKeyPEM: webKey.key)
        let deviceID = Self.appLoginDeviceID()
        let fields = BiliAppSigner.sign(
            [
                "bili_local_id": deviceID, "build": profile.build, "buvid": buvid, "c_locale": "zh_CN",
                "captcha_key": captchaKey, "channel": profile.channel, "cid": countryCode, "code": code,
                "device": "phone", "device_id": deviceID, "device_name": "vivo", "device_platform": "Android14vivo",
                "disable_rcmd": "0", "dt": encryptedDeviceToken, "from_pv": "main.my-information.my-login.0.click",
                "from_url": Self.appPercentEncodedComponent("bilibili://user_center/mine"), "local_id": buvid,
                "mobi_app": profile.mobiApp, "platform": profile.platform, "s_locale": "zh_CN",
                "statistics": profile.statistics, "tel": phone, ], profile: profile)
        let response: BiliResponse<AppQRCodeLoginPollData> = try await postSignedAppForm(
            path: "/x/passport-login/login/sms", fields: fields, profile: profile,
            additionalHeaders: headers)
        return try response.unwrap()
    }
    func pollQRCodeLogin(qrcodeKey: String) async throws -> QRCodeLoginPollResult {
        let request = try await makeRequest(
            base: accountPassportURL, path: "/x/passport-login/web/qrcode/poll", query: ["qrcode_key": qrcodeKey],
            referer: "https://passport.bilibili.com/login", userAgent: Self.webUserAgent)
        let (data, response) = try await data(for: request, priority: URLSessionTask.defaultPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let apiResponse: BiliResponse<QRCodeLoginPollData> = try await Self.decode(
            data, priority: URLSessionTask.defaultPriority)
        return QRCodeLoginPollResult(
            data: try apiResponse.unwrap(), cookies: Self.biliCookies(from: response, requestURL: request.url))
    }
    func pollAppQRCodeLogin(authCode: String) async throws -> AppQRCodeLoginPollResult {
        let profile = BiliAppSigner.Profile.androidTV
        let cookieHeader = await anonymousCookieHeader()
        let headerContext = Self.piliPodStyleAppRecommendHeaders(cookieHeader: cookieHeader, profile: profile)
        let fields = BiliAppSigner.sign(["auth_code": authCode, "local_id": "0"], profile: profile)
        var request = try await makeRequest(
            base: accountPassportURL, path: "/x/passport-tv-login/qrcode/poll", query: fields,
            referer: "https://www.bilibili.com", userAgent: profile.userAgent, cookieHeader: cookieHeader,
            additionalHeaders: headerContext.headers, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let (data, _) = try await data(for: request, priority: URLSessionTask.defaultPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let response: BiliResponse<AppQRCodeLoginPollData> = try await Self.decode(
            data, priority: URLSessionTask.defaultPriority)
        let status: QRCodeLoginPollStatus =
            switch response.code {
            case 0: .confirmed
            case 86038: .expired
            case 86090: .waitingForConfirm
            case 86039, 86101: .waitingForScan
            default: .unknown(response.code)
            }
        return AppQRCodeLoginPollResult(status: status, message: response.displayMessage, loginData: response.payload)
    }
    private static let appAccessKeyRefreshWindowSeconds = 5 * 24 * 60 * 60
    func fetchAppOAuthInfo(accessKey: String, mid: Int) async throws -> AppOAuthInfoData {
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.appLoginBuvid()
        let headers = Self.appSignedHeaders(buvid: buvid, profile: profile, mid: String(mid))
        let query = BiliAppSigner.sign(["access_key": accessKey], profile: profile)
        let response: BiliResponse<AppOAuthInfoData> = try await getAppSigned(
            base: accountPassportURL, path: "/x/passport-login/oauth2/info", query: query,
            userAgent: profile.userAgent, additionalHeaders: headers,
            cachePolicy: .reloadIgnoringLocalCacheData)
        return try response.unwrap()
    }
    func refreshAppAccessToken(accessKey: String, refreshToken: String, mid: Int) async throws
        -> AppTokenRefreshResponseData
    {
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.appLoginBuvid()
        let headers = Self.appSignedHeaders(buvid: buvid, profile: profile, mid: String(mid))
        let query = BiliAppSigner.sign(
            ["access_key": accessKey, "refresh_token": refreshToken], profile: profile)
        let response: BiliResponse<AppTokenRefreshResponseData> = try await postAppSignedForm(
            base: accountPassportURL, path: "/x/passport-login/oauth2/refresh_token", query: query,
            userAgent: profile.userAgent, additionalHeaders: headers)
        return try response.unwrap()
    }
    func confirmAppTokenRefresh(accessKey: String, refreshToken: String, mid: Int, session: String) async throws {
        let profile = BiliAppSigner.Profile.androidHD
        let buvid = Self.appLoginBuvid()
        let headers = Self.appSignedHeaders(buvid: buvid, profile: profile, mid: String(mid))
        let query = BiliAppSigner.sign(
            [
                "access_key": accessKey, "refresh_token": refreshToken,
                "mid": String(mid), "session": session,
            ], profile: profile)
        let response: BiliResponse<EmptyBiliPayload> = try await postAppSignedForm(
            base: accountPassportURL, path: "/x/passport-login/confirm/refresh", query: query,
            userAgent: profile.userAgent, additionalHeaders: headers)
        try response.checkCode()
    }
    func ensureAppAccessKeyFreshIfNeeded(now: Date = Date()) async {
        let taskID = UUID()
        let (task, isOwner) = await state.joinOrStartAppTokenRefreshTask(id: taskID) { [self] in
            Task(priority: .utility) {
                await self.performAppAccessKeyFreshCheck(now: now)
            }
        }
        await task.value
        if isOwner { await state.finishAppTokenRefreshTask(id: taskID) }
    }
    private func performAppAccessKeyFreshCheck(now: Date) async {
        let candidateMIDs = await MainActor.run { () -> [Int] in
            var result = [Int]()
            if let mainMID = sessionStore.mainAccountMID { result.append(mainMID) }
            if libraryStore.multiAccountEnabled, let rcmdMID = sessionStore.recommendAccountMID,
                !result.contains(rcmdMID)
            {
                result.append(rcmdMID)
            }
            return result
        }
        for mid in candidateMIDs {
            await performAppAccessKeyFreshCheck(forAccountMID: mid, now: now)
        }
    }
    private func performAppAccessKeyFreshCheck(forAccountMID targetMID: Int, now: Date) async {
        guard let metadata = await MainActor.run(body: { sessionStore.appTokenMetadata(forAccountMID: targetMID) })
        else { return }
        let nowSeconds = Int(now.timeIntervalSince1970)
        var resolvedExpiresAt = metadata.expiresAt
        var confirmedInvalid = false
        if resolvedExpiresAt == nil {
            do {
                let oauth = try await fetchAppOAuthInfo(accessKey: metadata.accessKey, mid: metadata.mid)
                if let expiresIn = oauth.expiresIn, expiresIn > 0, (oauth.mid ?? metadata.mid) > 0 {
                    let computedExpiresAt = nowSeconds + expiresIn
                    resolvedExpiresAt = computedExpiresAt
                    await MainActor.run {
                        sessionStore.updateAccessKeyExpiresAt(computedExpiresAt, forAccountMID: metadata.mid)
                    }
                } else {
                    confirmedInvalid = true
                }
            } catch let BiliAPIError.api(code, _) where Self.isInvalidAccessKeyAPICode(code) {
                confirmedInvalid = true
            } catch {
                // Transient network or server error: do not invalidate current credentials.
                return
            }
        }
        let needsRefresh =
            confirmedInvalid
            || resolvedExpiresAt.map { ($0 - nowSeconds) < Self.appAccessKeyRefreshWindowSeconds } ?? false
        guard needsRefresh else { return }
        guard let refreshToken = metadata.refreshToken, !refreshToken.isEmpty else {
            if confirmedInvalid || (resolvedExpiresAt.map { $0 <= nowSeconds } ?? false) {
                await MainActor.run {
                    sessionStore.markAccessKeyInvalidated(
                        forAccountMID: metadata.mid, expectedAccessKey: metadata.accessKey)
                }
            }
            return
        }
        do {
            let refreshed = try await refreshAppAccessToken(
                accessKey: metadata.accessKey, refreshToken: refreshToken, mid: metadata.mid)
            guard (refreshed.status ?? 0) == 0,
                let newAccessKey = refreshed.tokenInfo?.accessToken?.trimmedNil,
                var cookieValues = refreshed.cookieInfo?.cookieValues,
                let newSESSDATA = cookieValues["SESSDATA"]?.trimmedNil
            else { return }
            try await confirmAppTokenRefresh(
                accessKey: metadata.accessKey, refreshToken: refreshToken, mid: metadata.mid, session: newSESSDATA)
            cookieValues["b_nut"] = String(nowSeconds)
            let nextExpiresAt = refreshed.tokenInfo?.expiresIn.flatMap { $0 > 0 ? nowSeconds + $0 : nil }
            let nextRefreshToken = refreshed.tokenInfo?.refreshToken?.trimmedNil
            await MainActor.run {
                sessionStore.applyRefreshedAppSession(
                    forAccountMID: metadata.mid, accessKey: newAccessKey, refreshToken: nextRefreshToken,
                    expiresAt: nextExpiresAt, cookies: cookieValues)
            }
        } catch let BiliAPIError.api(code, _) where Self.isInvalidAccessKeyAPICode(code) {
            if confirmedInvalid || (resolvedExpiresAt.map { $0 <= nowSeconds } ?? false) {
                await MainActor.run {
                    sessionStore.markAccessKeyInvalidated(
                        forAccountMID: metadata.mid, expectedAccessKey: metadata.accessKey)
                }
            }
        } catch {
            // Keep existing credentials on transient failure.
        }
    }
    private static func isInvalidAccessKeyAPICode(_ code: Int) -> Bool {
        code == -101 || code == -2 || code == 61000 || code == 61001 || code == 61002
    }
    func fetchNavUser() async throws -> NavUserInfo {
        if let task = await activeNavUserTask() { return try await task.value }
        let task = Task<NavUserInfo, Error>(priority: .utility) { [self] in
            let response: BiliResponse<NavUserInfo> = try await get(
                base: baseURL, path: "/x/web-interface/nav", query: [:])
            if let payload = response.payload { await storeWBIKeysIfPresent(from: payload) }
            return try response.unwrap()
        }
        await storeNavUserTask(task)
        do {
            let info = try await task.value
            await clearStoredNavUserTask()
            return info
        } catch {
            await clearStoredNavUserTask()
            throw error
        }
    }
    func fetchNavUser(cookieHeader: String) async throws -> NavUserInfo {
        let response: BiliResponse<NavUserInfo> = try await get(
            base: baseURL, path: "/x/web-interface/nav", query: [:], cookieHeader: cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        guard let info = response.payload, info.isLogin == true else { throw BiliAPIError.missingSESSDATA }
        return info
    }
    private func postSignedAppForm<T: Decodable & Sendable>(
        path: String, fields: [String: String], profile: BiliAppSigner.Profile,
        additionalHeaders: [String: String]) async throws -> T {
        guard var components = URLComponents(url: accountPassportURL, resolvingAgainstBaseURL: false) else {
            throw BiliAPIError.invalidURL
        }
        components.path = path
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(BiliURLSessionFactory.responseCompressionHeader, forHTTPHeaderField: "Accept-Encoding")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in additionalHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = Self.formBody(from: fields)
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        return try await Self.decode(data, priority: URLSessionTask.highPriority)
    }
    static func appPassportLoginHeaders(buvid: String, profile: BiliAppSigner.Profile) -> [String: String] {
        [
            "buvid": buvid,
            "env": "prod",
            "app-key": profile.mobiApp,
            "user-agent": profile.userAgent,
            "x-bili-trace-id": piliPlusTraceID(),
            "x-bili-aurora-eid": "",
            "x-bili-aurora-zone": "",
            "bili-http-engine": "cronet",
        ]
    }
    static func appSignedHeaders(buvid: String, profile: BiliAppSigner.Profile, mid: String? = nil) -> [String: String] {
        var headers = appPassportLoginHeaders(buvid: buvid, profile: profile)
        headers["x-bili-aurora-zone"] = "sh001"
        if let trimmedMID = mid?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmedMID.isEmpty, trimmedMID != "0"
        {
            headers["x-bili-mid"] = trimmedMID
            let eid = BiliRiskControlIdentity.auroraEid(for: trimmedMID)
            if !eid.isEmpty { headers["x-bili-aurora-eid"] = eid }
        }
        return headers
    }
    static func appLoginBuvid() -> String {
        let key = "BiliAppLoginBuvid"
        if let existing = UserDefaults.standard.string(forKey: key), BiliRiskControlIdentity.isValidAppBuvid(existing) {
            return existing
        }
        let value = BiliRiskControlIdentity.generateAppBuvid()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
    private static func appLoginDeviceID() -> String {
        let key = "BiliAppLoginDeviceID"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty { return existing }
        var bytes = [UInt8](repeating: 0, count: 25)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = Array(UUID().uuidString.utf8.prefix(25))
            while bytes.count < 25 { bytes.append(UInt8.random(in: 0...255)) }
        }
        let checksum = bytes.reduce(0) { ($0 + Int($1)) & 0xff }
        let digest = BiliFormatters.lowercaseHex(Insecure.MD5.hash(data: Data(bytes)))
        let value = digest + BiliFormatters.lowercaseHex([UInt8(checksum)])
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
    private static func rsaEncryptedComponent(_ value: String, publicKeyPEM: String) throws -> String {
        let base64 = publicKeyPEM.replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "").replacingOccurrences(
            of: "-----END PUBLIC KEY-----", with: "").components(separatedBy: .whitespacesAndNewlines).joined()
        guard let keyData = Data(base64Encoded: base64) else { throw BiliAPIError.api(code: -1, message: "登录公钥格式无效") }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic, kSecAttrKeySizeInBits: 1024]
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error) else {
            throw BiliAPIError.api(code: -1, message: error?.takeRetainedValue().localizedDescription ?? "登录公钥解析失败")
        }
        let algorithm = SecKeyAlgorithm.rsaEncryptionPKCS1
        guard SecKeyIsAlgorithmSupported(publicKey, .encrypt, algorithm) else {
            throw BiliAPIError.api(code: -1, message: "当前设备不支持短信登录加密")
        }
        guard
            let encrypted = SecKeyCreateEncryptedData(publicKey, algorithm, Data(value.utf8) as CFData, &error) as Data?
        else {
            throw BiliAPIError.api(code: -1, message: error?.takeRetainedValue().localizedDescription ?? "短信登录加密失败")
        }
        return appPercentEncodedComponent(encrypted.base64EncodedString())
    }
    private static func appPercentEncodedComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: appComponentAllowed) ?? value
    }
    private static func biliCookies(from response: URLResponse, requestURL: URL?) -> [HTTPCookie] {
        var cookies = [HTTPCookie]()
        if let httpResponse = response as? HTTPURLResponse, let requestURL {
            let headers = httpResponse.allHeaderFields.reduce(into: [String: String]()) { result, field in
                result[(field.key.base as? String) ?? String(describing: field.key)] = String(describing: field.value)
            }
            cookies.append(contentsOf: HTTPCookie.cookies(withResponseHeaderFields: headers, for: requestURL))
        }
        if cookies.isEmpty {
            let storageURLs = [
                requestURL, URL(string: "https://passport.bilibili.com"), URL(string: "https://www.bilibili.com"),
                URL(string: "https://api.bilibili.com"),
            ].compactMap { $0 }
            cookies.append(contentsOf: storageURLs.flatMap { HTTPCookieStorage.shared.cookies(for: $0) ?? [] })
        }
        var seen = Set<String>()
        return cookies.filter {
            $0.domain.localizedCaseInsensitiveContains("bilibili.com")
                && seen.insert("\($0.name)|\($0.domain)|\($0.path)").inserted
        }
    }
    // MARK: - Account Library & Management
    func fetchAccountHistory(page: Int = 1, pageSize: Int = 20) async throws -> [AccountVideoEntry] {
        if page <= 1 { return try await fetchAccountHistoryPage(pageSize: pageSize).entries }
        var cursor: AccountHistoryCursor?
        var entries: [AccountVideoEntry] = []
        for _ in 1...page {
            let result = try await fetchAccountHistoryPage(cursor: cursor, pageSize: pageSize)
            entries = result.entries
            cursor = result.nextHistoryCursor
            if !result.hasMore { break }
        }
        return entries
    }
    func fetchAccountHistoryPage(cursor: AccountHistoryCursor? = nil, pageSize: Int = 20) async throws
        -> AccountVideoEntryPage {
        let context = await accountLibraryRequestContext(purpose: .historyRead)
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        let response: BiliResponse<DynamicJSONValue> = try await get(
            base: baseURL, path: "/x/web-interface/history/cursor", query: [
                "type": "archive", "ps": String(pageSize), "max": String(cursor?.max ?? 0),
                "view_at": String(cursor?.viewAt ?? 0), ], cookieHeader: context.cookieHeader)
        try response.checkCode()
        let entries = response.payload?.accountVideoEntries ?? []
        let payloadCursor: AccountHistoryCursor? = response.payload?.objectValueForDynamicParsing?["cursor"]?
            .objectValueForDynamicParsing.flatMap { c in
                guard let max = c["max"]?.intValueForDynamicParsing,
                    let viewAt = (c["view_at"] ?? c["viewAt"])?.intValueForDynamicParsing
                else { return nil }
                return AccountHistoryCursor(max: max, viewAt: viewAt)
            }
        let lastEntryCursor: AccountHistoryCursor? = entries.last.flatMap { last in
            guard let aid = last.aid, aid > 0 else { return nil }
            let viewAt = Int(last.savedAt.timeIntervalSince1970)
            return viewAt > 0 ? AccountHistoryCursor(max: aid, viewAt: viewAt) : nil
        }
        let nextCursor = lastEntryCursor ?? payloadCursor
        let cursorCanAdvance = nextCursor.map { $0 != cursor && $0.viewAt > 0 } ?? false
        return AccountVideoEntryPage(
            entries: entries, hasMore: !entries.isEmpty && cursorCanAdvance, nextHistoryCursor: nextCursor)
    }
    func fetchVideoHistoryProgress(aid: Int) async throws -> VideoHistoryProgress {
        let context = await accountLibraryRequestContext(purpose: .historyRead)
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        return try await getPayload(path: "/x/v2/history", query: ["aid": String(aid), "type": "3"],
            referer: "https://www.bilibili.com/video/av\(aid)", cookieHeader: context.cookieHeader)
    }
    func fetchAccountWatchLater() async throws -> [AccountVideoEntry] {
        let snapshot = requestSnapshot(purpose: .historyRead)
        guard snapshot.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        let response: BiliResponse<DynamicJSONValue> = try await get(
            base: baseURL, path: "/x/v2/history/toview", query: [:], cookieHeader: snapshot.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        let entries = response.payload?.accountVideoEntries ?? []
        let latest = requestSnapshot(purpose: .historyRead)
        if latest.isLoggedIn, latest.currentUserMID == snapshot.currentUserMID,
            latest.playbackCredentialVersion == snapshot.playbackCredentialVersion,
            latest.cookieHeader == snapshot.cookieHeader {
            await MainActor.run {
                libraryStore.updateWatchLaterMembership(entries: entries, accountMID: snapshot.currentUserMID,
                    credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
            }
        }
        return entries
    }
    func fetchAccountFavorites(page: Int = 1, pageSize: Int = 20, knownFolders: [FavoriteFolder]? = nil) async throws
        -> [AccountVideoEntry] {
        let context = await accountLibraryRequestContext(purpose: .interaction)
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        let folders: [FavoriteFolder]
        if let knownFolders {
            folders = knownFolders
        } else {
            guard let userMID = context.currentUserMID, userMID > 0 else { throw BiliAPIError.missingPayload }
            let response: BiliResponse<FavoriteFolderListData> = try await get(
                base: baseURL, path: "/x/v3/fav/folder/created/list-all",
                query: ["up_mid": String(userMID), "type": "2"], cookieHeader: context.cookieHeader)
            try response.checkCode()
            folders = response.payload?.list ?? []
        }
        var entries = [AccountVideoEntry]()
        var seen = Set<String>()
        var lastError: Error?
        for folder in folders where folder.id > 0 && entries.count < pageSize {
            do {
                let response: BiliResponse<DynamicJSONValue> = try await get(
                    base: baseURL, path: "/x/v3/fav/resource/list",
                    query: Self.favoriteResourceListQuery(folderID: folder.id, page: page, pageSize: pageSize),
                    cookieHeader: context.cookieHeader)
                try response.checkCode()
                for entry in response.payload?.accountVideoEntries ?? [] where seen.insert(entry.id).inserted {
                    entries.append(entry)
                    if entries.count >= pageSize { break }
                }
            } catch { lastError = error }
        }
        if entries.isEmpty, let lastError { throw lastError }
        return entries
    }
    func fetchFavoriteFolderVideoPage(folderID: Int, page: Int = 1, pageSize: Int = 20,
        viewerSnapshot: RequestSnapshot? = nil) async throws -> AccountVideoEntryPage {
        let cookieHeader: String
        if let snapshot = viewerSnapshot {
            try Task.checkCancellation()
            let current = await MainActor.run { UploaderSpaceRequestIdentity(self.requestSnapshot()) }
            guard folderID > 0, UploaderSpaceRequestIdentity(snapshot) == current else {
                throw BiliAPIError.missingPayload
            }
            cookieHeader = snapshot.isLoggedIn && snapshot.allowsUploaderCredentials
                ? snapshot.cookieHeader : snapshot.anonymousCookieHeader
        } else {
            let context = await accountLibraryRequestContext(purpose: .interaction)
            guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
            cookieHeader = context.cookieHeader
        }
        let response: BiliResponse<DynamicJSONValue> = try await get(
            base: baseURL, path: "/x/v3/fav/resource/list",
            query: Self.favoriteResourceListQuery(folderID: folderID, page: page, pageSize: pageSize),
            cookieHeader: cookieHeader)
        try response.checkCode()
        if viewerSnapshot != nil {
            guard let payload = response.payload?.objectValueForDynamicParsing else {
                throw BiliAPIError.missingPayload
            }
            switch payload["medias"] {
            case .array: break
            case .null:
                guard payload["info"]?.objectValueForDynamicParsing?["media_count"]?.intValueForDynamicParsing == 0
                else { throw BiliAPIError.missingPayload }
            default: throw BiliAPIError.missingPayload
            }
        }
        let entries = response.payload?.accountVideoEntries ?? []
        return AccountVideoEntryPage(entries: entries,
            hasMore: Self.hasMoreFlag(in: response.payload) ?? (entries.count >= pageSize), nextHistoryCursor: nil)
    }
    private static func favoriteResourceListQuery(folderID: Int, page: Int, pageSize: Int) -> [String: String] {
        ["media_id": String(folderID), "pn": String(page), "ps": String(pageSize), "keyword": "", "order": "mtime",
            "type": "0", "tid": "0", "platform": "web"]
    }
    private static func hasMoreFlag(in payload: DynamicJSONValue?) -> Bool? {
        guard let object = payload?.objectValueForDynamicParsing else { return nil }
        for dict in [object, object["cursor"]?.objectValueForDynamicParsing].compactMap({ $0 }) {
            for key in ["has_more", "hasMore", "more"] {
                if let value = dynamicBool(dict[key]) { return value }
            }
        }
        return nil
    }
    private static func dynamicBool(_ value: DynamicJSONValue?) -> Bool? {
        switch value {
        case .bool(let v)?: return v
        case .number(let raw)?, .string(let raw)?:
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: return nil
            }
        default: return nil
        }
    }
    nonisolated func libraryManagementContext(purpose: BiliAccountPurpose) async throws -> LibraryManagementContext {
        let snapshot = requestSnapshot(purpose: purpose)
        guard snapshot.isLoggedIn, snapshot.currentUserMID != nil else { throw BiliAPIError.missingSESSDATA }
        guard snapshot.csrfToken?.isEmpty == false else { throw BiliAPIError.missingCSRF }
        return LibraryManagementContext(purpose: purpose, snapshot: snapshot)
    }
    nonisolated func isCurrentLibraryContext(_ context: LibraryManagementContext) async -> Bool {
        let current = requestSnapshot(purpose: context.purpose)
        return current.isLoggedIn && current.currentUserMID == context.snapshot.currentUserMID
            && current.playbackCredentialVersion == context.snapshot.playbackCredentialVersion
            && current.cookieHeader == context.snapshot.cookieHeader
    }
    nonisolated func libraryManagementPost(path: String, fields: [String: String], context: LibraryManagementContext,
        onApplied: (@MainActor () -> Void)? = nil) async throws {
        guard await isCurrentLibraryContext(context) else { throw CancellationError() }
        var body = fields
        body["csrf"] = context.snapshot.csrfToken
        try await postFormOK(path: path, body: body, cookieHeader: context.snapshot.cookieHeader)
        guard await isCurrentLibraryContext(context) else { throw CancellationError() }
        await MainActor.run {
            onApplied?()
            libraryStore.recordAccountLibraryChange(purpose: context.purpose)
        }
    }
    nonisolated func changeFavoriteResources(aids: [Int], addFolderID: Int? = nil, removeFolderID: Int? = nil,
        context: LibraryManagementContext) async throws {
        guard context.purpose == .interaction, !aids.isEmpty, aids.allSatisfy({ $0 > 0 }),
            addFolderID != removeFolderID, addFolderID.map({ $0 > 0 }) ?? true, removeFolderID.map({ $0 > 0 }) ?? true
        else { throw BiliAPIError.missingPayload }
        try await libraryManagementPost(
            path: "/x/v3/fav/resource/batch-deal", fields: [
                "resources": aids.map { "\($0):2" }.joined(separator: ","),
                "add_media_ids": addFolderID.map(String.init) ?? "",
                "del_media_ids": removeFolderID.map(String.init) ?? "", ], context: context)
    }
    nonisolated func removeWatchLater(aids: [Int], context: LibraryManagementContext) async throws {
        guard context.purpose == .historyRead, !aids.isEmpty, aids.allSatisfy({ $0 > 0 }) else {
            throw BiliAPIError.missingPayload
        }
        let snapshot = context.snapshot
        let libraryStore = self.libraryStore
        try await libraryManagementPost(path: "/x/v2/history/toview/v2/dels",
            fields: ["resources": aids.map(String.init).joined(separator: ",")], context: context) {
            libraryStore.applyWatchLaterMutation(addedAIDs: [], removedAIDs: aids, accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
        }
    }
    nonisolated func setWatchLater(aid: Int, added: Bool, context: LibraryManagementContext) async throws {
        guard aid > 0 else { throw BiliAPIError.missingPayload }
        guard added else {
            try await removeWatchLater(aids: [aid], context: context)
            return
        }
        let snapshot = context.snapshot
        let libraryStore = self.libraryStore
        try await libraryManagementPost(path: "/x/v2/history/toview/add", fields: ["aid": String(aid)],
            context: context) {
            libraryStore.applyWatchLaterMutation(
                addedAIDs: [aid], removedAIDs: [], accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
        }
    }
    nonisolated func clearWatchLater(context: LibraryManagementContext) async throws {
        let snapshot = context.snapshot
        let libraryStore = self.libraryStore
        try await libraryManagementPost(path: "/x/v2/history/toview/clear", fields: [:], context: context) {
            libraryStore.clearWatchLaterMembership(accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader)
        }
    }
    /// Removes a single entry from cloud Watch History without bumping Watch Later's revision counter.
    nonisolated func deleteHistoryItem(kid: String, context: LibraryManagementContext) async throws {
        let trimmedKID = kid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard context.purpose == .historyRead, !trimmedKID.isEmpty else {
            throw BiliAPIError.missingPayload
        }
        guard await isCurrentLibraryContext(context) else { throw CancellationError() }
        var body = ["kid": trimmedKID]
        body["csrf"] = context.snapshot.csrfToken
        try await postFormOK(
            path: "/x/v2/history/delete",
            body: body,
            referer: "https://www.bilibili.com/account/history",
            cookieHeader: context.snapshot.cookieHeader)
        guard await isCurrentLibraryContext(context) else { throw CancellationError() }
    }
    nonisolated func fetchManagedFavoriteFolder(id: Int, context: LibraryManagementContext) async throws
        -> FavoriteFolder {
        guard await isCurrentLibraryContext(context) else { throw CancellationError() }
        let response: BiliResponse<FavoriteFolder> = try await get(
            base: baseURL, path: "/x/v3/fav/folder/info", query: ["media_id": String(id)],
            cookieHeader: context.snapshot.cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        guard await isCurrentLibraryContext(context), let folder = response.payload else { throw CancellationError() }
        return folder
    }
    nonisolated func saveFavoriteFolder(folder: FavoriteFolder?, title: String, intro: String, isPrivate: Bool,
        context: LibraryManagementContext) async throws {
        if let folder, !folder.canManage(accountMID: context.snapshot.currentUserMID) || folder.isDefaultFolder {
            throw BiliAPIError.api(code: -400, message: "该收藏夹不能编辑")
        }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw BiliAPIError.api(code: -400, message: "请输入收藏夹名称") }
        var fields = ["title": title, "intro": intro, "privacy": isPrivate ? "1" : "0", "cover": folder?.cover ?? ""]
        if let folder { fields["media_id"] = String(folder.id) }
        try await libraryManagementPost(
            path: folder == nil ? "/x/v3/fav/folder/add" : "/x/v3/fav/folder/edit", fields: fields, context: context)
    }
    nonisolated func deleteFavoriteFolder(_ folder: FavoriteFolder, context: LibraryManagementContext) async throws {
        guard folder.canManage(accountMID: context.snapshot.currentUserMID), !folder.isDefaultFolder else {
            throw BiliAPIError.api(code: -400, message: "该收藏夹不能删除")
        }
        try await libraryManagementPost(
            path: "/x/v3/fav/folder/del", fields: ["media_ids": String(folder.id), "platform": "web"], context: context)
    }
    nonisolated func sortFavoriteFolders(ids: [Int], context: LibraryManagementContext) async throws {
        let fields = BiliAppSigner.sign(
            ["sort": ids.map(String.init).joined(separator: ","), "csrf": context.snapshot.csrfToken ?? ""],
            profile: .androidLogin)
        try await libraryManagementPost(path: "/x/v3/fav/folder/sort", fields: fields, context: context)
    }
}
