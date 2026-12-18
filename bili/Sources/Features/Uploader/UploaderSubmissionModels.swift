import Foundation

nonisolated enum UploaderSpaceCollectionKind: String, Hashable, Sendable, Codable {
    case season
    case series
}

nonisolated struct UploaderSpaceCollection: Identifiable, Hashable, Sendable {
    let kind: UploaderSpaceCollectionKind
    let collectionID: Int
    let name: String
    let description: String?
    let coverURL: String?
    let totalCount: Int
    let updatedAt: Int?

    var id: String { "\(kind.rawValue)-\(collectionID)" }
    var kindBadgeTitle: String { kind == .season ? "合集" : "系列" }
}

nonisolated enum UploaderCollectionSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst

    var id: String { rawValue }
    var title: String { self == .newestFirst ? "默认排序" : "倒序查看" }
    var seasonSortReverseQueryValue: String { self == .oldestFirst ? "true" : "false" }
    var seriesSortQueryValue: String { self == .oldestFirst ? "asc" : "desc" }
}

nonisolated enum UploaderSubmissionCategory: Identifiable, Hashable, Sendable {
    case allVideos
    case charging
    case opus
    case season(UploaderSpaceCollection)
    case series(UploaderSpaceCollection)

    var id: String {
        switch self {
        case .allVideos: "videos"
        case .charging: "charging"
        case .opus: "opus"
        case .season(let collection), .series(let collection): collection.id
        }
    }

    var title: String {
        switch self {
        case .allVideos: "视频"
        case .charging: "充电专属"
        case .opus: "图文"
        case .season(let collection), .series(let collection): collection.name
        }
    }

    var systemImage: String? {
        switch self {
        case .allVideos: nil
        case .charging: "bolt.fill"
        case .opus: "doc.richtext"
        case .season, .series: nil
        }
    }

    var collection: UploaderSpaceCollection? {
        switch self {
        case .season(let collection), .series(let collection): collection
        case .allVideos, .charging, .opus: nil
        }
    }

    var supportsVideoOrder: Bool {
        switch self {
        case .allVideos, .charging: true
        case .opus, .season, .series: false
        }
    }

    var supportsCollectionSort: Bool {
        switch self {
        case .season, .series: true
        case .allVideos, .charging, .opus: false
        }
    }
}

nonisolated struct UploaderSpaceOpusItem: Identifiable, Hashable, Sendable {
    let opusID: String
    let title: String
    let summary: String?
    let coverURL: String?
    let previewImageURLs: [String]
    let publishTimeText: String?
    let likeCount: Int?
    let commentCount: Int?
    let jumpURL: String?

    var id: String { opusID }

    func articleRoute(owner: VideoOwner) -> ArticleRoute {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSummary = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = !trimmedTitle.isEmpty ? trimmedTitle : (!trimmedSummary.isEmpty ? trimmedSummary : "图文")
        let normalizedJump = jumpURL?.normalizedBiliURL()
        return ArticleRoute(
            source: .opus(id: opusID),
            title: resolvedTitle,
            coverURL: coverURL.flatMap { URL(string: $0.normalizedBiliURL()) },
            authorName: owner.name.isEmpty ? nil : owner.name,
            authorMID: owner.mid > 0 ? owner.mid : nil,
            authorAvatarURL: owner.face.flatMap { URL(string: $0.normalizedBiliURL()) },
            webURL: normalizedJump.flatMap(URL.init(string:)) ?? URL(string: "https://www.bilibili.com/opus/\(opusID)"),
            dynamicID: opusID,
            initialLikeCount: likeCount)
    }
}

nonisolated struct UploaderSpaceOpusPageResult: Hashable, Sendable {
    let items: [UploaderSpaceOpusItem]
    let hasMore: Bool
    let nextOffset: String?
}

// MARK: - API Response Decoders

nonisolated struct UploaderSpaceSeasonsSeriesResponse: Decodable {
    let collections: [UploaderSpaceCollection]

    private enum CodingKeys: String, CodingKey {
        case itemsLists = "items_lists"
        case seasonsList = "seasons_list"
        case seriesList = "series_list"
    }

    private struct ListsContainer: Decodable {
        let seasonsList: [CollectionEntry]?
        let seriesList: [CollectionEntry]?

        enum CodingKeys: String, CodingKey {
            case seasonsList = "seasons_list"
            case seriesList = "series_list"
        }
    }

    private struct CollectionEntry: Decodable {
        let meta: CollectionMeta?
    }

    private struct CollectionMeta: Decodable {
        let seasonID: Int?
        let seriesID: Int?
        let name: String?
        let description: String?
        let cover: String?
        let total: Int?
        let updatedAt: Int?

        enum CodingKeys: String, CodingKey {
            case seasonID = "season_id"
            case seriesID = "series_id"
            case name, description, cover, total, ptime, mtime
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            seasonID = c.lossyInt(.seasonID)
            seriesID = c.lossyInt(.seriesID)
            name = c.lossyStr(.name)
            description = c.lossyStr(.description)
            cover = c.lossyStr(.cover)
            total = c.lossyInt(.total)
            updatedAt = c.lossyInt(.ptime, .mtime)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lists = try? c.decodeIfPresent(ListsContainer.self, forKey: .itemsLists)
        let seasons = lists?.seasonsList ?? (try? c.decodeIfPresent([CollectionEntry].self, forKey: .seasonsList)) ?? []
        let series = lists?.seriesList ?? (try? c.decodeIfPresent([CollectionEntry].self, forKey: .seriesList)) ?? []

        var seen = Set<String>()
        var parsed: [UploaderSpaceCollection] = []

        for entry in seasons {
            guard let meta = entry.meta,
                let id = meta.seasonID, id > 0,
                let rawName = meta.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                !rawName.isEmpty
            else { continue }
            let trimmedDesc = meta.description?.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = UploaderSpaceCollection(
                kind: .season,
                collectionID: id,
                name: rawName,
                description: trimmedDesc?.isEmpty == false ? trimmedDesc : nil,
                coverURL: meta.cover?.normalizedBiliURL(),
                totalCount: max(meta.total ?? 0, 0),
                updatedAt: meta.updatedAt)
            if seen.insert(model.id).inserted {
                parsed.append(model)
            }
        }

        for entry in series {
            guard let meta = entry.meta,
                let id = meta.seriesID, id > 0,
                let rawName = meta.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                !rawName.isEmpty
            else { continue }
            let trimmedDesc = meta.description?.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = UploaderSpaceCollection(
                kind: .series,
                collectionID: id,
                name: rawName,
                description: trimmedDesc?.isEmpty == false ? trimmedDesc : nil,
                coverURL: meta.cover?.normalizedBiliURL(),
                totalCount: max(meta.total ?? 0, 0),
                updatedAt: meta.updatedAt)
            if seen.insert(model.id).inserted {
                parsed.append(model)
            }
        }

        collections = parsed
    }
}

nonisolated struct UploaderSpaceCollectionArchivesResponse: Decodable {
    let archives: [ArchiveEntry]
    let total: Int?

    private enum CodingKeys: String, CodingKey {
        case archives, page
    }

    private struct PageInfo: Decodable {
        let total: Int?
        enum CodingKeys: String, CodingKey { case total }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            total = c.lossyInt(.total)
        }
    }

    nonisolated struct ArchiveEntry: Decodable {
        let aid: Int?
        let bvid: String
        let title: String
        let pic: String?
        let duration: Int?
        let pubdate: Int?
        let view: Int?
        let danmaku: Int?
        let isChargingExclusive: Bool

        private enum CodingKeys: String, CodingKey {
            case aid, bvid, title, pic, duration, pubdate, ctime, stat, view, badge
            case ugcPay = "ugc_pay"
            case isChargingArc = "is_charging_arc"
            case isUpowerExclusive = "is_upower_exclusive"
            case isUpowerPlay = "is_upower_play"
            case isChargeVideo = "is_charge_video"
            case chargingPay = "charging_pay"
            case elecArcType = "elec_arc_type"
        }

        private struct StatBox: Decodable {
            let view: Int?
            let danmaku: Int?
            enum CodingKeys: String, CodingKey { case view, danmaku }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                view = c.lossyInt(.view)
                danmaku = c.lossyInt(.danmaku)
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            aid = c.lossyInt(.aid)
            bvid = c.lossyStr(.bvid) ?? ""
            title = c.lossyStr(.title) ?? "Untitled"
            pic = c.lossyStr(.pic)
            duration = c.lossyInt(.duration)
            pubdate = c.lossyInt(.pubdate, .ctime)
            let statBox = try? c.decodeIfPresent(StatBox.self, forKey: .stat)
            view = statBox?.view ?? c.lossyInt(.view)
            danmaku = statBox?.danmaku
            let badgeText = c.lossyStr(.badge)
            isChargingExclusive =
                c.anyTruthy(.isChargingArc, .isUpowerExclusive, .isUpowerPlay, .isChargeVideo, .chargingPay)
                || (c.lossyInt(.elecArcType) ?? 0) > 0
                || VideoItem.isChargingBadgeText(badgeText)
        }

        func asVideoItem(defaultMID: Int, authorName: String) -> VideoItem? {
            let resolvedBVID: String
            if !bvid.isEmpty {
                resolvedBVID = BiliVideoID.canonicalPlayableID(bvid)
            } else if let aid, aid > 0 {
                resolvedBVID = BiliVideoID.avToBV(aid) ?? "av\(aid)"
            } else {
                return nil
            }
            return VideoItem(
                bvid: resolvedBVID,
                aid: aid,
                title: title,
                pic: pic?.normalizedBiliURL(),
                desc: nil,
                duration: duration,
                pubdate: pubdate,
                owner: VideoOwner(mid: defaultMID, name: authorName, face: nil),
                stat: VideoStat(view: view, danmaku: danmaku, reply: nil, like: nil, coin: nil, favorite: nil),
                cid: nil,
                pages: nil,
                dimension: nil,
                isChargingExclusive: isChargingExclusive)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        archives = (try? c.decodeIfPresent([ArchiveEntry].self, forKey: .archives)) ?? []
        total = (try? c.decodeIfPresent(PageInfo.self, forKey: .page))?.total
    }

    func asVideoPageResult(
        defaultMID: Int,
        authorName: String,
        page: Int,
        pageSize: Int
    ) -> UploaderVideoPageResult {
        let videos = archives.compactMap { $0.asVideoItem(defaultMID: defaultMID, authorName: authorName) }
        let hasMore = total.map { page * pageSize < $0 } ?? (videos.count >= pageSize)
        return UploaderVideoPageResult(videos: videos, totalCount: total, hasMore: hasMore, nextCursor: nil)
    }
}

nonisolated struct UploaderSpaceOpusFeedResponse: Decodable {
    let items: [UploaderSpaceOpusItem]
    let hasMore: Bool
    let offset: String?

    private enum CodingKeys: String, CodingKey {
        case items
        case hasMore = "has_more"
        case offset
    }

    private struct RawOpusItem: Decodable {
        let opusID: String?
        let title: String?
        let content: String?
        let coverURL: String?
        let previewURLs: [String]
        let pubTime: String?
        let likeCount: Int?
        let commentCount: Int?
        let jumpURL: String?

        private enum CodingKeys: String, CodingKey {
            case opusID = "opus_id"
            case idStr = "id_str"
            case title, content, summary, cover, pics, stat
            case pubTime = "pub_time"
            case jumpURL = "jump_url"
        }

        private struct MediaBox: Decodable {
            let url: String?
            enum CodingKeys: String, CodingKey { case url, src }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                url = c.lossyStr(.url, .src)
            }
        }

        private struct StatBox: Decodable {
            let like: Int?
            let comment: Int?
            enum CodingKeys: String, CodingKey { case like, comment }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                like = c.lossyInt(.like)
                comment = c.lossyInt(.comment)
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            opusID = c.lossyStr(.opusID, .idStr)
            title = c.lossyStr(.title)
            content = c.lossyStr(.content, .summary)
            if let coverBox = try? c.decodeIfPresent(MediaBox.self, forKey: .cover) {
                coverURL = coverBox.url?.normalizedBiliURL()
            } else {
                coverURL = c.lossyStr(.cover)?.normalizedBiliURL()
            }
            let picBoxes = (try? c.decodeIfPresent([MediaBox].self, forKey: .pics)) ?? []
            var urls = picBoxes.compactMap { $0.url?.normalizedBiliURL() }
            if urls.isEmpty, let coverURL, !coverURL.isEmpty {
                urls = [coverURL]
            }
            previewURLs = urls
            pubTime = c.lossyStr(.pubTime)
            let stat = try? c.decodeIfPresent(StatBox.self, forKey: .stat)
            likeCount = stat?.like
            commentCount = stat?.comment
            jumpURL = c.lossyStr(.jumpURL)?.normalizedBiliURL()
        }

        func asItem() -> UploaderSpaceOpusItem? {
            guard let rawID = opusID?.trimmingCharacters(in: .whitespacesAndNewlines), !rawID.isEmpty else {
                return nil
            }
            let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cleanedSummary = content?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSummary = (cleanedSummary?.isEmpty == false && cleanedSummary != cleanedTitle) ? cleanedSummary : nil
            return UploaderSpaceOpusItem(
                opusID: rawID,
                title: cleanedTitle,
                summary: resolvedSummary,
                coverURL: coverURL ?? previewURLs.first,
                previewImageURLs: previewURLs,
                publishTimeText: pubTime?.trimmingCharacters(in: .whitespacesAndNewlines),
                likeCount: likeCount,
                commentCount: commentCount,
                jumpURL: jumpURL)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawItems = (try? c.decodeIfPresent([RawOpusItem].self, forKey: .items)) ?? []
        var seen = Set<String>()
        items = rawItems.compactMap { $0.asItem() }.filter { seen.insert($0.id).inserted }
        hasMore = c.lossyBool(.hasMore) ?? false
        let rawOffset = c.lossyStr(.offset)?.trimmingCharacters(in: .whitespacesAndNewlines)
        offset = rawOffset?.isEmpty == false ? rawOffset : nil
    }

    func asPageResult() -> UploaderSpaceOpusPageResult {
        UploaderSpaceOpusPageResult(
            items: items,
            hasMore: hasMore && offset != nil && !items.isEmpty,
            nextOffset: hasMore ? offset : nil)
    }
}
