import Foundation

nonisolated protocol DailyPicksAPIClientProtocol: Sendable {
    func fetchDailyPicksHistorySignals(maxPages: Int, pageSize: Int) async throws -> [DailyPicksSignalEntry]
    func fetchDailyPicksFavoriteSignals(limit: Int) async throws -> [DailyPicksSignalEntry]
    func fetchDailyPicksWatchLaterSignals() async throws -> [DailyPicksSignalEntry]
    func fetchDailyPicksFollowingSignals() async throws -> [DailyPicksSignalEntry]
    func fetchDailyPicksPopularCandidates(pages: Int) async throws -> [DailyPicksCandidate]
    func fetchDailyPicksRankingCandidates(regionID: Int, limit: Int) async throws -> [DailyPicksCandidate]
    func fetchDailyPicksWeeklyMustWatchCandidates() async throws -> [DailyPicksCandidate]
    func fetchDailyPicksRecommendCandidates(limit: Int) async throws -> [DailyPicksCandidate]
    func fetchDailyPicksRelatedCandidates(seedBVID: String, limit: Int) async throws -> [DailyPicksCandidate]
    func fetchDailyPicksFollowingVideoCandidates(limit: Int) async throws -> [DailyPicksCandidate]
    func fetchDailyPicksVideoTags(aid: Int?, bvid: String?) async throws -> [String]
    func addDailyPickToWatchLater(aid: Int) async throws
}

nonisolated private struct DailyPicksRawVideoDTO: Decodable, Sendable {
    let bvid: String
    let aid: Int?
    let tid: Int?
    let tname: String?
    let title: String
    let pic: String?
    let desc: String?
    let duration: Int?
    let pubdate: Int?
    let cid: Int?
    let owner: VideoOwner?
    let stat: VideoStat?
    let isChargingExclusive: Bool

    enum CodingKeys: String, CodingKey {
        case bvid, aid, id, tid, tname, title, pic, desc, duration, pubdate, cid, owner, stat
        case tidV2 = "tid_v2", tnameV2 = "tname_v2"
        case isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isUpowerPreview = "is_upower_preview", isChargeVideo = "is_charge_video"
        case isChargingArc = "is_charging_arc", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = try c.decodeIfPresent(String.self, forKey: .bvid)?.trimmedNil ?? ""
        aid = c.lossyInt(.aid, .id)
        let primaryTID = c.lossyInt(.tid)
        tid = (primaryTID ?? 0) > 0 ? primaryTID : c.lossyInt(.tidV2)
        let rawTName = try c.decodeIfPresent(String.self, forKey: .tname)?.trimmedNil
        let rawTNameV2 = try c.decodeIfPresent(String.self, forKey: .tnameV2)?.trimmedNil
        tname = rawTName ?? rawTNameV2
        title = (try c.decodeIfPresent(String.self, forKey: .title) ?? "").removingHTMLTags()
        pic = try c.decodeIfPresent(String.self, forKey: .pic)?.normalizedBiliURL()
        desc = try c.decodeIfPresent(String.self, forKey: .desc)
        duration = c.lossyInt(.duration)
        pubdate = c.lossyInt(.pubdate)
        cid = c.lossyInt(.cid)
        owner = try c.decodeIfPresent(VideoOwner.self, forKey: .owner)
        stat = try c.decodeIfPresent(VideoStat.self, forKey: .stat)
        isChargingExclusive =
            c.anyTruthy(
                .isUpowerExclusive, .isUpowerPlay, .isUpowerPreview, .isChargeVideo, .isChargingArc, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0
    }

    func toCandidate(
        source: DailyPicksSourceKind,
        rankPosition: Int? = nil,
        weeklyIssueTitle: String? = nil
    ) -> DailyPicksCandidate? {
        guard !bvid.isEmpty, !title.isEmpty else { return nil }
        let videoItem = VideoItem(
            bvid: bvid, aid: aid, title: title, pic: pic, desc: desc, duration: duration, pubdate: pubdate,
            owner: owner, stat: stat, cid: cid, pages: nil, dimension: nil,
            isChargingExclusive: isChargingExclusive)
        return DailyPicksCandidate(
            video: DailyPicksStoredVideo(video: videoItem),
            tid: tid,
            tname: tname,
            sources: [source],
            rankPosition: rankPosition,
            weeklyIssueTitle: weeklyIssueTitle)
    }
}

nonisolated private struct DailyPicksVideoListPayload: Decodable, Sendable {
    let list: [DailyPicksRawVideoDTO]
    enum CodingKeys: String, CodingKey { case list, item }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try c.decodeIfPresent([DailyPicksRawVideoDTO].self, forKey: .list) {
            self.list = list
        } else {
            self.list = try c.decodeIfPresent([DailyPicksRawVideoDTO].self, forKey: .item) ?? []
        }
    }
}

nonisolated private struct DailyPicksWeeklyListPayload: Decodable, Sendable {
    struct Issue: Decodable, Sendable {
        let number: Int
        let subject: String?
        let name: String?
        enum CodingKeys: String, CodingKey { case number, subject, name }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            number = c.lossyInt(.number) ?? 0
            subject = try c.decodeIfPresent(String.self, forKey: .subject)
            name = try c.decodeIfPresent(String.self, forKey: .name)
        }
    }
    let list: [Issue]
    enum CodingKeys: String, CodingKey { case list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = try c.decodeIfPresent([Issue].self, forKey: .list) ?? []
    }
}

nonisolated private struct DailyPicksWeeklyOnePayload: Decodable, Sendable {
    let subject: String?
    let list: [DailyPicksRawVideoDTO]
    enum CodingKeys: String, CodingKey { case subject, list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subject = try c.decodeIfPresent(String.self, forKey: .subject)
        list = try c.decodeIfPresent([DailyPicksRawVideoDTO].self, forKey: .list) ?? []
    }
}

nonisolated private struct DailyPicksWatchLaterPayload: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let bvid: String?
        let aid: Int?
        let title: String
        let tid: Int?
        let tname: String?
        let duration: Int?
        let addAt: Int?
        let owner: VideoOwner?

        enum CodingKeys: String, CodingKey {
            case bvid, aid, title, tid, tname, duration, owner
            case addAt = "add_at", tnameV2 = "tname_v2"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            bvid = try c.decodeIfPresent(String.self, forKey: .bvid)?.trimmedNil
            aid = c.lossyInt(.aid)
            title = (try c.decodeIfPresent(String.self, forKey: .title) ?? "").removingHTMLTags()
            tid = c.lossyInt(.tid)
            let rawTName = try c.decodeIfPresent(String.self, forKey: .tname)?.trimmedNil
            let rawTNameV2 = try c.decodeIfPresent(String.self, forKey: .tnameV2)?.trimmedNil
            tname = rawTName ?? rawTNameV2
            duration = c.lossyInt(.duration)
            addAt = c.lossyInt(.addAt)
            owner = try c.decodeIfPresent(VideoOwner.self, forKey: .owner)
        }
    }

    let list: [Item]
    enum CodingKeys: String, CodingKey { case list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = try c.decodeIfPresent([Item].self, forKey: .list) ?? []
    }
}

nonisolated private struct DailyPicksVideoTagDTO: Decodable, Sendable {
    let tagName: String?
    enum CodingKeys: String, CodingKey { case tagName = "tag_name" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decodeIfPresent(String.self, forKey: .tagName)?.trimmedNil
    }
}

nonisolated private struct DailyPicksHistoryResponsePayload: Decodable, Sendable {
    struct Cursor: Decodable, Sendable {
        let max: Int
        let viewAt: Int
        enum CodingKeys: String, CodingKey { case max, viewAt = "view_at" }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            max = c.lossyInt(.max) ?? 0
            viewAt = c.lossyInt(.viewAt) ?? 0
        }
    }

    struct Item: Decodable, Sendable {
        struct Meta: Decodable, Sendable {
            let oid: Int?
            let bvid: String?
            let business: String?
            enum CodingKeys: String, CodingKey { case oid, bvid, business }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                oid = c.lossyInt(.oid)
                bvid = try c.decodeIfPresent(String.self, forKey: .bvid)?.trimmedNil
                business = try c.decodeIfPresent(String.self, forKey: .business)
            }
        }
        let title: String
        let authorMID: Int?
        let authorName: String?
        let tagName: String?
        let viewAt: Int
        let progress: Int?
        let duration: Int?
        let history: Meta?

        enum CodingKeys: String, CodingKey {
            case title, progress, duration, history
            case authorMID = "author_mid", authorName = "author_name", tagName = "tag_name", viewAt = "view_at"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            authorMID = c.lossyInt(.authorMID)
            authorName = try c.decodeIfPresent(String.self, forKey: .authorName)?.trimmedNil
            tagName = try c.decodeIfPresent(String.self, forKey: .tagName)?.trimmedNil
            viewAt = c.lossyInt(.viewAt) ?? 0
            progress = c.lossyInt(.progress)
            duration = c.lossyInt(.duration)
            history = try c.decodeIfPresent(Meta.self, forKey: .history)
        }
    }

    let cursor: Cursor?
    let list: [Item]

    enum CodingKeys: String, CodingKey { case cursor, list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try c.decodeIfPresent(Cursor.self, forKey: .cursor)
        list = try c.decodeIfPresent([Item].self, forKey: .list) ?? []
    }
}

extension BiliAPIClient: DailyPicksAPIClientProtocol {
    func fetchDailyPicksHistorySignals(maxPages: Int = 3, pageSize: Int = 30) async throws -> [DailyPicksSignalEntry] {
        let context = await accountLibraryRequestContext(purpose: .historyRead)
        guard context.isLoggedIn else { return [] }

        var signals: [DailyPicksSignalEntry] = []
        var cursorMax = 0
        var cursorViewAt = 0

        for _ in 0..<max(1, maxPages) {
            try Task.checkCancellation()
            let response: BiliResponse<DailyPicksHistoryResponsePayload> = try await get(
                base: baseURL,
                path: "/x/web-interface/history/cursor",
                query: [
                    "type": "archive",
                    "ps": String(pageSize),
                    "max": String(cursorMax),
                    "view_at": String(cursorViewAt),
                ],
                userAgent: Self.webUserAgent,
                cookieHeader: context.cookieHeader,
                responseCachePolicy: .brief)
            try response.checkCode()
            guard let payload = response.payload, !payload.list.isEmpty else { break }

            for item in payload.list {
                let business = item.history?.business?.lowercased() ?? "archive"
                guard business == "archive" || business.isEmpty else { continue }
                let completion: Double? = {
                    guard let progress = item.progress, let duration = item.duration, duration > 0 else { return nil }
                    if progress < 0 { return 1.0 }
                    return min(max(Double(progress) / Double(duration), 0), 1)
                }()
                let timestamp =
                    item.viewAt > 0 ? Date(timeIntervalSince1970: TimeInterval(item.viewAt)) : Date()
                signals.append(
                    DailyPicksSignalEntry(
                        bvid: item.history?.bvid,
                        aid: item.history?.oid,
                        title: item.title,
                        ownerMID: item.authorMID,
                        ownerName: item.authorName,
                        tid: nil,
                        tname: item.tagName,
                        duration: item.duration,
                        timestamp: timestamp,
                        completionRatio: completion,
                        kind: .history))
            }

            let nextMax = payload.cursor?.max ?? 0
            let nextViewAt = payload.cursor?.viewAt ?? 0
            guard nextViewAt > 0, (nextMax != cursorMax || nextViewAt != cursorViewAt) else { break }
            cursorMax = nextMax
            cursorViewAt = nextViewAt
        }
        return signals
    }

    func fetchDailyPicksFavoriteSignals(limit: Int = 40) async throws -> [DailyPicksSignalEntry] {
        let entries = try await fetchAccountFavorites(page: 1, pageSize: max(10, limit))
        return entries.map { entry in
            DailyPicksSignalEntry(
                bvid: entry.bvid,
                aid: entry.aid,
                title: entry.title,
                ownerMID: entry.owner?.mid,
                ownerName: entry.owner?.name,
                tid: nil,
                tname: nil,
                duration: entry.duration,
                timestamp: entry.savedAt,
                completionRatio: nil,
                kind: .favorite)
        }
    }

    func fetchDailyPicksWatchLaterSignals() async throws -> [DailyPicksSignalEntry] {
        let context = await accountLibraryRequestContext(purpose: .historyRead)
        guard context.isLoggedIn else { return [] }
        let response: BiliResponse<DailyPicksWatchLaterPayload> = try await get(
            base: baseURL,
            path: "/x/v2/history/toview",
            query: [:],
            userAgent: Self.webUserAgent,
            cookieHeader: context.cookieHeader,
            responseCachePolicy: .brief)
        try response.checkCode()
        let items = response.payload?.list ?? []
        if !items.isEmpty {
            return items.prefix(35).map { item in
                let savedAt =
                    (item.addAt ?? 0) > 0 ? Date(timeIntervalSince1970: TimeInterval(item.addAt!)) : Date()
                return DailyPicksSignalEntry(
                    bvid: item.bvid,
                    aid: item.aid,
                    title: item.title,
                    ownerMID: item.owner?.mid,
                    ownerName: item.owner?.name,
                    tid: item.tid,
                    tname: item.tname,
                    duration: item.duration,
                    timestamp: savedAt,
                    completionRatio: nil,
                    kind: .watchLater)
            }
        }
        let entries = try await fetchAccountWatchLater()
        return entries.prefix(30).map { entry in
            DailyPicksSignalEntry(
                bvid: entry.bvid,
                aid: entry.aid,
                title: entry.title,
                ownerMID: entry.owner?.mid,
                ownerName: entry.owner?.name,
                tid: nil,
                tname: nil,
                duration: entry.duration,
                timestamp: entry.savedAt,
                completionRatio: nil,
                kind: .watchLater)
        }
    }

    func fetchDailyPicksFollowingSignals() async throws -> [DailyPicksSignalEntry] {
        let page = try await fetchDynamicFollowings(page: 1)
        let now = Date()
        return page.list.prefix(50).map { up in
            DailyPicksSignalEntry(
                bvid: nil,
                aid: nil,
                title: up.uname,
                ownerMID: up.mid,
                ownerName: up.uname,
                tid: nil,
                tname: nil,
                duration: nil,
                timestamp: now,
                completionRatio: nil,
                kind: .following)
        }
    }

    func fetchDailyPicksPopularCandidates(pages: Int = 2) async throws -> [DailyPicksCandidate] {
        var results: [DailyPicksCandidate] = []
        for page in 1...max(1, pages) {
            try Task.checkCancellation()
            let response: BiliResponse<DailyPicksVideoListPayload> = try await get(
                base: baseURL,
                path: "/x/web-interface/popular",
                query: ["pn": String(page), "ps": "20"],
                userAgent: Self.webUserAgent,
                responseCachePolicy: .short)
            try response.checkCode()
            let list = response.payload?.list ?? []
            results.append(contentsOf: list.compactMap { $0.toCandidate(source: .popular) })
            if list.isEmpty { break }
        }
        return results
    }

    func fetchDailyPicksRankingCandidates(regionID: Int = 0, limit: Int = 35) async throws -> [DailyPicksCandidate] {
        let baseQuery: [String: String] = ["rid": String(max(0, regionID)), "type": "all"]
        let query = (try? await signedWBIQuery(baseQuery)) ?? baseQuery
        let cookieHeader = await anonymousCookieHeader(purpose: .main)
        let response: BiliResponse<DailyPicksVideoListPayload> = try await get(
            base: baseURL,
            path: "/x/web-interface/ranking/v2",
            query: query,
            referer: "https://www.bilibili.com/v/popular/rank/all",
            userAgent: Self.webUserAgent,
            cookieHeader: cookieHeader,
            responseCachePolicy: .short)
        try response.checkCode()
        let list = response.payload?.list ?? []
        return list.prefix(max(1, limit)).enumerated().compactMap { index, dto in
            dto.toCandidate(source: .ranking(regionID: regionID), rankPosition: index + 1)
        }
    }

    func fetchDailyPicksWeeklyMustWatchCandidates() async throws -> [DailyPicksCandidate] {
        let listResponse: BiliResponse<DailyPicksWeeklyListPayload> = try await get(
            base: baseURL,
            path: "/x/web-interface/popular/series/list",
            query: [:],
            referer: "https://www.bilibili.com/v/popular/weekly",
            userAgent: Self.webUserAgent,
            responseCachePolicy: .long)
        try listResponse.checkCode()
        guard let latest = listResponse.payload?.list.first(where: { $0.number > 0 }) else {
            return []
        }
        let oneResponse: BiliResponse<DailyPicksWeeklyOnePayload> = try await get(
            base: baseURL,
            path: "/x/web-interface/popular/series/one",
            query: ["number": String(latest.number)],
            referer: "https://www.bilibili.com/v/popular/weekly",
            userAgent: Self.webUserAgent,
            responseCachePolicy: .long)
        try oneResponse.checkCode()
        let issueTitle = oneResponse.payload?.subject?.trimmedNil ?? latest.subject?.trimmedNil ?? latest.name?.trimmedNil
        let list = oneResponse.payload?.list ?? []
        return list.compactMap { $0.toCandidate(source: .weekly, weeklyIssueTitle: issueTitle) }
    }

    func fetchDailyPicksRecommendCandidates(limit: Int = 20) async throws -> [DailyPicksCandidate] {
        let context = await homeRecommendRequestContext()
        let baseQuery: [String: String] = [
            "fresh_type": "3",
            "version": "1",
            "ps": String(min(max(limit, 10), 30)),
            "fresh_idx": "1",
            "fresh_idx_1h": "1",
            "homepage_ver": "1",
            "feed_version": "V8",
            "brush": "1",
        ]
        let query = (try? await signedWBIQuery(baseQuery)) ?? baseQuery
        let cookieHeader =
            context.isLoggedIn && !context.guestModeEnabled ? context.cookieHeader : context.anonymousCookieHeader
        let response: BiliResponse<DailyPicksVideoListPayload> = try await get(
            base: baseURL,
            path: "/x/web-interface/wbi/index/top/feed/rcmd",
            query: query,
            referer: "https://www.bilibili.com/",
            userAgent: Self.webUserAgent,
            cookieHeader: cookieHeader,
            responseCachePolicy: .brief)
        try response.checkCode()
        return (response.payload?.list ?? []).compactMap { $0.toCandidate(source: .recommend) }
    }

    func fetchDailyPicksRelatedCandidates(seedBVID: String, limit: Int = 16) async throws -> [DailyPicksCandidate] {
        let context = await videoContentRequestContext()
        let idParam = BiliVideoID.webViewIdentifierQueryItem(for: seedBVID)
        let response: BiliResponse<[DailyPicksRawVideoDTO]> = try await get(
            base: baseURL,
            path: "/x/web-interface/archive/related",
            query: [idParam.key: idParam.value, "pn": "1", "ps": String(min(max(limit, 8), 30))],
            userAgent: Self.webUserAgent,
            cookieHeader: context.guestModeCookieHeader,
            responseCachePolicy: .short)
        try response.checkCode()
        return (response.payload ?? []).prefix(max(1, limit)).compactMap { $0.toCandidate(source: .related) }
    }

    func fetchDailyPicksFollowingVideoCandidates(limit: Int = 18) async throws -> [DailyPicksCandidate] {
        let feed = try await fetchDynamicFeed(offset: nil, kind: .video, bypassCache: false)
        let cutoff = Int(Date().addingTimeInterval(-14 * 86_400).timeIntervalSince1970)
        var results: [DailyPicksCandidate] = []
        for item in feed.items ?? [] {
            guard results.count < max(1, limit) else { break }
            guard let dynamic = item.modules?.moduleDynamic,
                !dynamic.containsGoodsPromotion,
                !dynamic.containsDynamicAdPromotion,
                let archive = dynamic.major?.archive,
                !archive.isChargingExclusive,
                let bvid = archive.bvid?.trimmedNil, !bvid.isEmpty,
                let title = archive.title?.trimmedNil, !title.isEmpty
            else { continue }
            let author = item.modules?.moduleAuthor
            let pubTS = author?.pubTS
            if let pubTS, pubTS > 0, pubTS < cutoff { continue }
            let stat = VideoStat(
                view: archive.stat?.play,
                danmaku: archive.stat?.danmaku,
                reply: archive.stat?.reply ?? item.modules?.moduleStat?.comment?.count ?? item.modules?.moduleStat?.reply?.count,
                like: archive.stat?.like ?? item.modules?.moduleStat?.like?.count,
                coin: archive.stat?.coin,
                favorite: archive.stat?.favorite)
            let video = VideoItem(
                bvid: bvid,
                aid: archive.aid,
                title: title.removingHTMLTags(),
                pic: archive.cover?.normalizedBiliURL(),
                desc: archive.desc,
                duration: archive.duration,
                pubdate: pubTS,
                owner: author?.owner,
                stat: stat,
                cid: nil,
                pages: nil,
                dimension: nil,
                isChargingExclusive: false)
            results.append(
                DailyPicksCandidate(
                    video: DailyPicksStoredVideo(video: video),
                    tid: nil,
                    tname: nil,
                    sources: [.followingFeed],
                    rankPosition: nil,
                    weeklyIssueTitle: nil))
        }
        return results
    }

    func fetchDailyPicksVideoTags(aid: Int?, bvid: String?) async throws -> [String] {
        var query: [String: String] = [:]
        if let aid, aid > 0 {
            query["aid"] = String(aid)
        } else if let bvid = bvid?.trimmedNil, !bvid.isEmpty {
            query["bvid"] = bvid
        } else {
            return []
        }
        let response: BiliResponse<[DailyPicksVideoTagDTO]> = try await get(
            base: baseURL,
            path: "/x/tag/archive/tags",
            query: query,
            referer: "https://www.bilibili.com/",
            userAgent: Self.webUserAgent,
            responseCachePolicy: .long)
        try response.checkCode()
        var seen = Set<String>()
        var tags: [String] = []
        for dto in response.payload ?? [] {
            guard let raw = dto.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
                raw.count >= 2, raw.count <= 14
            else { continue }
            let dedupKey = raw.lowercased()
            if seen.insert(dedupKey).inserted {
                tags.append(raw)
                if tags.count >= 10 { break }
            }
        }
        return tags
    }

    func addDailyPickToWatchLater(aid: Int) async throws {
        let context = try await libraryManagementContext(purpose: .historyRead)
        try await setWatchLater(aid: aid, added: true, context: context)
    }
}
