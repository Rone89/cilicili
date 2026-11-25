import Foundation

enum VideoPlaybackOrder: String, CaseIterable, Identifiable, Sendable {
    case pause
    case listOrder
    case singleCycle
    case listCycle
    case autoPlayRelated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pause:
            return "播完暂停"
        case .listOrder:
            return "顺序播放"
        case .singleCycle:
            return "单个循环"
        case .listCycle:
            return "列表循环"
        case .autoPlayRelated:
            return "自动连播"
        }
    }

    var subtitle: String {
        switch self {
        case .pause:
            return "当前视频播完后停在结尾"
        case .listOrder:
            return "依次播放分 P、合集或番剧下一集，到末尾停止"
        case .singleCycle:
            return "当前分 P 或视频播完后从头重复播放"
        case .listCycle:
            return "播完当前列表后从第一集循环，单视频则循环当前"
        case .autoPlayRelated:
            return "依次播完分 P 与合集后，自动连播相关推荐视频"
        }
    }

    var systemImage: String {
        switch self {
        case .pause:
            return "pause.circle"
        case .listOrder:
            return "list.number"
        case .singleCycle:
            return "repeat.1"
        case .listCycle:
            return "repeat"
        case .autoPlayRelated:
            return "play.square.stack"
        }
    }
}

enum VideoPlaybackCompletionAction: Equatable {
    case pause
    case replayCurrent
    case selectPage(VideoPage)
    case selectUgcSeasonEpisode(VideoItem)
    case selectPgcEpisode(VideoItem)
    case selectRelatedVideo(VideoItem)
}

enum VideoPlaybackCompletionResolver {
    static func resolve(
        order: VideoPlaybackOrder,
        detail: VideoItem,
        selectedCID: Int?,
        pgcSeasonInfo: PgcSeasonInfo?,
        relatedVideos: [VideoItem],
        visitedRelatedKeys: Set<String> = []
    ) -> VideoPlaybackCompletionAction {
        switch order {
        case .pause:
            return .pause
        case .singleCycle:
            return .replayCurrent
        case .listOrder, .listCycle, .autoPlayRelated:
            break
        }

        if detail.isPGCEpisode {
            return resolvePgcEpisode(
                order: order,
                detail: detail,
                selectedCID: selectedCID,
                pgcSeasonInfo: pgcSeasonInfo
            )
        }

        return resolveUgcVideo(
            order: order,
            detail: detail,
            selectedCID: selectedCID,
            relatedVideos: relatedVideos,
            visitedRelatedKeys: visitedRelatedKeys
        )
    }

    private static func resolvePgcEpisode(
        order: VideoPlaybackOrder,
        detail: VideoItem,
        selectedCID: Int?,
        pgcSeasonInfo: PgcSeasonInfo?
    ) -> VideoPlaybackCompletionAction {
        guard let season = pgcSeasonInfo else {
            return order == .listCycle ? .replayCurrent : .pause
        }
        let playableEpisodes = season.allPlayableEpisodes
        guard !playableEpisodes.isEmpty else {
            return order == .listCycle ? .replayCurrent : .pause
        }

        let effectiveCID = selectedCID ?? detail.cid
        let currentEpisodeID = detail.pgcEpisodeID
        let currentIndex = playableEpisodes.firstIndex(where: { episode in
            if let currentEpisodeID,
               episode.epID == currentEpisodeID || episode.idValue == currentEpisodeID {
                return true
            }
            if let effectiveCID, let episodeCID = episode.cid, episodeCID == effectiveCID {
                return true
            }
            if let episodeBVID = episode.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
               !episodeBVID.isEmpty,
               episodeBVID.caseInsensitiveCompare(detail.bvid) == .orderedSame {
                return true
            }
            return false
        })

        guard let currentIndex else {
            return order == .listCycle ? .replayCurrent : .pause
        }

        let nextIndex = currentIndex + 1
        if playableEpisodes.indices.contains(nextIndex),
           let nextVideo = playableEpisodes[nextIndex].videoItem(in: season) {
            return .selectPgcEpisode(nextVideo)
        }

        // PGC 番剧末尾不连播相关推荐，与 PiliPlus 一致；仅列表循环回到首集。
        guard order == .listCycle else { return .pause }
        if playableEpisodes.count == 1 {
            return .replayCurrent
        }
        if let firstVideo = playableEpisodes.first?.videoItem(in: season) {
            if VideoListenQueueBuilder.representsSameVideo(firstVideo, detail) {
                return .replayCurrent
            }
            return .selectPgcEpisode(firstVideo)
        }
        return .replayCurrent
    }

    private static func resolveUgcVideo(
        order: VideoPlaybackOrder,
        detail: VideoItem,
        selectedCID: Int?,
        relatedVideos: [VideoItem],
        visitedRelatedKeys: Set<String>
    ) -> VideoPlaybackCompletionAction {
        let pages = detail.pages ?? []
        let effectiveCID = selectedCID ?? detail.cid ?? pages.first?.cid

        // 1. 优先推进当前视频的多分 P
        if pages.count > 1,
           let effectiveCID,
           let currentPageIndex = pages.firstIndex(where: { $0.cid == effectiveCID }) {
            let nextPageIndex = currentPageIndex + 1
            if pages.indices.contains(nextPageIndex) {
                return .selectPage(pages[nextPageIndex])
            }
        }

        // 2. 分 P 播完（或单 P 视频）后推进合集剧集
        if let season = detail.ugcSeason {
            let seasonVideos = (season.sections ?? [])
                .flatMap { $0.episodes ?? [] }
                .compactMap { $0.videoItem(in: season) }

            if !seasonVideos.isEmpty,
               let currentEpisodeIndex = seasonVideos.firstIndex(where: {
                   VideoListenQueueBuilder.representsSameVideo($0, detail)
               }) {
                let nextEpisodeIndex = currentEpisodeIndex + 1
                if seasonVideos.indices.contains(nextEpisodeIndex) {
                    return .selectUgcSeasonEpisode(seasonVideos[nextEpisodeIndex])
                }

                // 合集已到末尾
                if order == .listCycle {
                    if seasonVideos.count == 1 {
                        if pages.count > 1,
                           let firstPage = pages.first,
                           firstPage.cid != effectiveCID {
                            return .selectPage(firstPage)
                        }
                        return .replayCurrent
                    }
                    return .selectUgcSeasonEpisode(seasonVideos[0])
                }

                if order == .autoPlayRelated {
                    return nextRelatedAction(
                        detail: detail,
                        relatedVideos: relatedVideos,
                        visitedRelatedKeys: visitedRelatedKeys
                    )
                }
                return .pause
            }
        }

        // 3. 无合集（独立多分 P 或单视频）
        switch order {
        case .listCycle:
            if pages.count > 1,
               let firstPage = pages.first,
               firstPage.cid != effectiveCID {
                return .selectPage(firstPage)
            }
            return .replayCurrent
        case .autoPlayRelated:
            return nextRelatedAction(
                detail: detail,
                relatedVideos: relatedVideos,
                visitedRelatedKeys: visitedRelatedKeys
            )
        case .listOrder, .pause, .singleCycle:
            return .pause
        }
    }

    private static func nextRelatedAction(
        detail: VideoItem,
        relatedVideos: [VideoItem],
        visitedRelatedKeys: Set<String>
    ) -> VideoPlaybackCompletionAction {
        guard let candidate = relatedVideos.first(where: { video in
            let key = VideoListenQueueBuilder.contentKey(for: video)
            guard !key.isEmpty else { return false }
            guard !VideoListenQueueBuilder.representsSameVideo(video, detail) else { return false }
            return !visitedRelatedKeys.contains(key)
        }) else {
            return .pause
        }
        return .selectRelatedVideo(candidate)
    }
}
