import Foundation

nonisolated struct MusicDetailRoute: Hashable, Sendable {
    let musicID: String
    var initialTitle: String? = nil

    var navigationTitle: String {
        let trimmed = initialTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "音乐详情" : trimmed
    }

    var canonicalWebURL: URL {
        var components = URLComponents(string: "https://music.bilibili.com/h5/music-detail")!
        components.queryItems = [URLQueryItem(name: "music_id", value: musicID)]
        return components.url!
    }
}

nonisolated struct MusicArtist: Identifiable, Hashable, Sendable {
    let mid: Int64
    let name: String
    let face: String?
    let identity: String?
    var id: String { "\(mid):\(name)" }
}

nonisolated struct MusicHeatPoint: Hashable, Sendable {
    let date: Int64
    let heat: Int64
}

nonisolated struct MusicCommentMeta: Hashable, Sendable {
    let oid: Int64
    let pageType: Int
    let count: Int
}

nonisolated struct MusicDetailInfo: Hashable, Sendable {
    let musicID: String
    let title: String
    let originArtist: String?
    let album: String?
    let musicSource: String?
    let publishDate: String?
    let mvAID: Int64?
    let mvBVID: String?
    let mvCID: Int64?
    let mvCover: String?
    var isWished: Bool
    var wishCount: Int64
    let listenPV: Int64
    let useCount: Int64
    let lastHeat: Int64
    let achievements: [String]
    let artists: [MusicArtist]
    let heatSeries: [MusicHeatPoint]
    let comment: MusicCommentMeta?
}

nonisolated struct MusicRecommendVideo: Identifiable, Hashable, Sendable {
    let bvid: String
    let cid: Int64?
    let title: String
    let cover: String
    let upName: String
    let playCount: Int64
    let danmakuCount: Int64
    let durationSeconds: Int
    let labels: [String]
    var id: String { bvid }

    func toVideoItem() -> VideoItem {
        let trimmedCover = cover.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUP = upName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeCID: Int? = cid.flatMap { $0 > 0 ? Int(clamping: $0) : nil }
        return VideoItem(
            bvid: bvid,
            aid: nil,
            title: title,
            pic: trimmedCover.isEmpty ? nil : trimmedCover.normalizedBiliURL(),
            desc: nil,
            duration: durationSeconds > 0 ? durationSeconds : nil,
            pubdate: nil,
            owner: trimmedUP.isEmpty ? nil : VideoOwner(mid: 0, name: trimmedUP, face: nil),
            stat: VideoStat(
                view: Int(clamping: playCount),
                danmaku: Int(clamping: danmakuCount),
                reply: nil,
                like: nil,
                coin: nil,
                favorite: nil,
                share: nil
            ),
            cid: safeCID,
            pages: nil,
            dimension: nil
        )
    }
}

// MARK: - Tolerant Response DTOs

private nonisolated struct MusicDiscardedValue: Decodable {
    init(from decoder: Decoder) throws {}
}

private extension KeyedDecodingContainer {
    nonisolated func musicLossyInt64(_ key: Key) -> Int64? {
        if let v = try? decodeIfPresent(Int64.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return Int64(v) }
        if let v = try? decodeIfPresent(Double.self, forKey: key),
            v.isFinite, v >= Double(Int64.min), v < Double(Int64.max) {
            return Int64(v)
        }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    nonisolated func musicLossyArray<T: Decodable>(_ key: Key) -> [T] {
        guard var array = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var result: [T] = []
        while !array.isAtEnd {
            let indexBefore = array.currentIndex
            if (try? array.decodeNil()) == true {
                if array.currentIndex == indexBefore { break }
                continue
            }
            if let value = try? array.decode(T.self) {
                result.append(value)
            } else if (try? array.decode(MusicDiscardedValue.self)) == nil {
                break
            }
            if array.currentIndex == indexBefore { break }
        }
        return result
    }
}

nonisolated struct MusicDetailResponseData: Decodable, Sendable {
    nonisolated struct ArtistDTO: Decodable, Sendable {
        let mid: Int64?
        let name: String?
        let face: String?
        let identity: String?

        enum CodingKeys: String, CodingKey {
            case mid, name, face, identity
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mid = c.musicLossyInt64(.mid)
            name = c.lossyStr(.name)
            face = c.lossyStr(.face)
            identity = c.lossyStr(.identity)
        }
    }

    nonisolated struct HeatPointDTO: Decodable, Sendable {
        let date: Int64?
        let heat: Int64?

        enum CodingKeys: String, CodingKey {
            case date, heat
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = c.musicLossyInt64(.date)
            heat = c.musicLossyInt64(.heat)
        }
    }

    nonisolated struct HotSongHeatDTO: Decodable, Sendable {
        let lastHeat: Int64?
        let songHeat: [HeatPointDTO]

        enum CodingKeys: String, CodingKey {
            case lastHeat = "last_heat"
            case songHeat = "song_heat"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lastHeat = c.musicLossyInt64(.lastHeat)
            songHeat = c.musicLossyArray(.songHeat)
        }
    }

    nonisolated struct MusicCommentDTO: Decodable, Sendable {
        let nums: Int64?
        let oid: Int64?
        let pageType: Int?

        enum CodingKeys: String, CodingKey {
            case nums, oid
            case pageType = "page_type"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            nums = c.musicLossyInt64(.nums)
            oid = c.musicLossyInt64(.oid)
            pageType = c.lossyInt(.pageType)
        }
    }

    let musicTitle: String?
    let originArtist: String?
    let originArtistList: String?
    let musicSource: String?
    let album: String?
    let musicPublish: String?
    let mvAID: Int64?
    let mvCID: Int64?
    let mvBVID: String?
    let mvCover: String?
    let wishListen: Bool?
    let wishCount: Int64?
    let listenPV: Int64?
    let musicRelation: Int64?
    let achievement: [String]
    let musicRank: String?
    let recreationRank: String?
    let artistsList: [ArtistDTO]
    let hotSongHeat: HotSongHeatDTO?
    let musicComment: MusicCommentDTO?

    enum CodingKeys: String, CodingKey {
        case musicTitle = "music_title"
        case originArtist = "origin_artist"
        case originArtistList = "origin_artist_list"
        case musicSource = "music_source"
        case album
        case musicPublish = "music_publish"
        case mvAID = "mv_aid"
        case mvCID = "mv_cid"
        case mvBVID = "mv_bvid"
        case mvCover = "mv_cover"
        case wishListen = "wish_listen"
        case wishCount = "wish_count"
        case listenPV = "listen_pv"
        case musicRelation = "music_relation"
        case achievement
        case musicRank = "music_rank"
        case recreationRank = "recreation_rank"
        case artistsList = "artists_list"
        case hotSongHeat = "hot_song_heat"
        case musicComment = "music_comment"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        musicTitle = c.lossyStr(.musicTitle)
        originArtist = c.lossyStr(.originArtist)
        originArtistList = c.lossyStr(.originArtistList)
        musicSource = c.lossyStr(.musicSource)
        album = c.lossyStr(.album)
        musicPublish = c.lossyStr(.musicPublish)
        mvAID = c.musicLossyInt64(.mvAID)
        mvCID = c.musicLossyInt64(.mvCID)
        mvBVID = c.lossyStr(.mvBVID)
        mvCover = c.lossyStr(.mvCover)
        wishListen = c.lossyBool(.wishListen)
        wishCount = c.musicLossyInt64(.wishCount)
        listenPV = c.musicLossyInt64(.listenPV)
        musicRelation = c.musicLossyInt64(.musicRelation)
        achievement = c.musicLossyArray(.achievement)
        musicRank = c.lossyStr(.musicRank)
        recreationRank = c.lossyStr(.recreationRank)
        artistsList = c.musicLossyArray(.artistsList)
        hotSongHeat = c.soft(.hotSongHeat)
        musicComment = c.soft(.musicComment)
    }

    func toMusicDetailInfo(musicID: String) -> MusicDetailInfo {
        let resolvedMusicID = musicID.trimmingCharacters(in: .whitespacesAndNewlines)

        var seenAchievements = Set<String>()
        var mergedAchievements: [String] = []
        let rawAchievements = achievement + [musicRank ?? "", recreationRank ?? ""]
        for entry in rawAchievements {
            guard let trimmed = entry.trimmedNil, seenAchievements.insert(trimmed).inserted else { continue }
            mergedAchievements.append(trimmed)
        }

        let resolvedArtists: [MusicArtist] = artistsList.compactMap { dto in
            let mid = max(0, dto.mid ?? 0)
            let name = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard mid > 0 || !name.isEmpty else { return nil }
            return MusicArtist(
                mid: mid,
                name: name,
                face: dto.face?.trimmedNil?.normalizedBiliURL(),
                identity: dto.identity?.trimmedNil
            )
        }

        let resolvedHeatSeries: [MusicHeatPoint] = (hotSongHeat?.songHeat ?? [])
            .compactMap { dto in
                guard let date = dto.date, let heat = dto.heat else { return nil }
                return MusicHeatPoint(date: date, heat: max(0, heat))
            }
            .sorted { $0.date < $1.date }

        let resolvedComment: MusicCommentMeta? = musicComment.flatMap { dto in
            guard let oid = dto.oid, oid > 0 else { return nil }
            let rawType = dto.pageType ?? 0
            let pageType = rawType > 0 ? rawType : 47
            return MusicCommentMeta(
                oid: oid,
                pageType: pageType,
                count: Int(clamping: max(0, dto.nums ?? 0))
            )
        }

        return MusicDetailInfo(
            musicID: resolvedMusicID,
            title: musicTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            originArtist: originArtist?.trimmedNil ?? originArtistList?.trimmedNil,
            album: album?.trimmedNil,
            musicSource: musicSource?.trimmedNil,
            publishDate: musicPublish?.trimmedNil,
            mvAID: mvAID.flatMap { $0 > 0 ? $0 : nil },
            mvBVID: mvBVID?.trimmedNil,
            mvCID: mvCID.flatMap { $0 > 0 ? $0 : nil },
            mvCover: mvCover?.trimmedNil?.normalizedBiliURL(),
            isWished: wishListen ?? false,
            wishCount: max(0, wishCount ?? 0),
            listenPV: max(0, listenPV ?? 0),
            useCount: max(0, musicRelation ?? 0),
            lastHeat: max(0, hotSongHeat?.lastHeat ?? 0),
            achievements: mergedAchievements,
            artists: resolvedArtists,
            heatSeries: resolvedHeatSeries,
            comment: resolvedComment
        )
    }
}

nonisolated struct MusicRecommendListResponseData: Decodable, Sendable {
    nonisolated struct LabelDTO: Decodable, Sendable {
        let name: String?

        enum CodingKeys: String, CodingKey {
            case name
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.lossyStr(.name)
        }
    }

    nonisolated struct ItemDTO: Decodable, Sendable {
        let bvid: String?
        let cid: Int64?
        let cover: String?
        let title: String?
        let upNickName: String?
        let play: Int64?
        let danmu: Int64?
        let duration: Int?
        let labelList: [LabelDTO]

        enum CodingKeys: String, CodingKey {
            case bvid, cid, cover, title, play, danmu, duration
            case upNickName = "up_nick_name"
            case labelList = "label_list"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            bvid = c.lossyStr(.bvid)
            cid = c.musicLossyInt64(.cid)
            cover = c.lossyStr(.cover)
            title = c.lossyStr(.title)
            upNickName = c.lossyStr(.upNickName)
            play = c.musicLossyInt64(.play)
            danmu = c.musicLossyInt64(.danmu)
            duration = c.lossyInt(.duration)
            labelList = c.musicLossyArray(.labelList)
        }
    }

    let list: [ItemDTO]

    enum CodingKeys: String, CodingKey {
        case list
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = c.musicLossyArray(.list)
    }

    func toRecommendVideos() -> [MusicRecommendVideo] {
        var seenBVIDs = Set<String>()
        var result: [MusicRecommendVideo] = []
        result.reserveCapacity(list.count)

        for item in list {
            guard let bvid = item.bvid?.trimmedNil, seenBVIDs.insert(bvid).inserted else { continue }
            var seenLabels = Set<String>()
            var labels: [String] = []
            for label in item.labelList {
                guard let name = label.name?.trimmedNil, seenLabels.insert(name).inserted else { continue }
                labels.append(name)
            }
            result.append(
                MusicRecommendVideo(
                    bvid: bvid,
                    cid: item.cid.flatMap { $0 > 0 ? $0 : nil },
                    title: item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    cover: item.cover?.trimmedNil?.normalizedBiliURL() ?? "",
                    upName: item.upNickName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    playCount: max(0, item.play ?? 0),
                    danmakuCount: max(0, item.danmu ?? 0),
                    durationSeconds: max(0, item.duration ?? 0),
                    labels: labels
                )
            )
        }

        return result
    }
}
