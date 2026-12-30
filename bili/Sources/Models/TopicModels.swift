import Foundation

nonisolated struct TopicDetailRoute: Hashable, Sendable {
    let topicID: Int64
    var initialTitle: String? = nil

    var navigationTitle: String {
        let trimmed = initialTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "话题" : trimmed
    }

    var canonicalWebURL: URL {
        URL(string: "https://m.bilibili.com/topic-detail?topic_id=\(topicID)")!
    }
}

nonisolated struct TopicCreator: Hashable, Sendable {
    let uid: Int64
    let name: String
    let face: String?
}

nonisolated struct TopicDetailInfo: Hashable, Sendable {
    let id: Int64
    let name: String
    let description: String
    let viewCount: Int64
    let discussCount: Int64
    let favCount: Int64
    let likeCount: Int64
    var isFaved: Bool
    var isLiked: Bool
    let creator: TopicCreator?
}

nonisolated struct TopicSortOption: Identifiable, Hashable, Sendable {
    let sortBy: Int
    let sortName: String
    var id: Int { sortBy }
}

nonisolated struct TopicFeedPage: Sendable {
    let items: [DynamicFeedItem]
    let offset: String
    let hasMore: Bool
    let sortOptions: [TopicSortOption]
    let activeSortBy: Int?
}

// MARK: - Tolerant Response DTOs

private nonisolated struct TopicDiscardedValue: Decodable {}

private extension KeyedDecodingContainer {
    nonisolated func topicLossyInt64(_ key: Key) -> Int64? {
        if let v = try? decodeIfPresent(Int64.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return Int64(v) }
        if let v = try? decodeIfPresent(Double.self, forKey: key), v.isFinite { return Int64(v) }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

nonisolated struct TopicTopDetailsResponseData: Decodable, Sendable {
    nonisolated struct TopDetails: Decodable, Sendable {
        let topicItem: TopicItemDTO?
        let topicCreator: TopicCreatorDTO?

        enum CodingKeys: String, CodingKey {
            case topicItem = "topic_item"
            case topicCreator = "topic_creator"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            topicItem = c.soft(.topicItem)
            topicCreator = c.soft(.topicCreator)
        }
    }

    nonisolated struct TopicItemDTO: Decodable, Sendable {
        let id: Int64?
        let name: String?
        let description: String?
        let view: Int64?
        let discuss: Int64?
        let fav: Int64?
        let like: Int64?
        let isFav: Bool?
        let isLike: Bool?

        enum CodingKeys: String, CodingKey {
            case id, name, description, view, discuss, fav, like
            case isFav = "is_fav"
            case isLike = "is_like"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.topicLossyInt64(.id)
            name = c.lossyStr(.name)
            description = c.lossyStr(.description)
            view = c.topicLossyInt64(.view)
            discuss = c.topicLossyInt64(.discuss)
            fav = c.topicLossyInt64(.fav)
            like = c.topicLossyInt64(.like)
            isFav = c.lossyBool(.isFav)
            isLike = c.lossyBool(.isLike)
        }
    }

    nonisolated struct TopicCreatorDTO: Decodable, Sendable {
        let uid: Int64?
        let name: String?
        let face: String?

        enum CodingKeys: String, CodingKey {
            case uid, name, face
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uid = c.topicLossyInt64(.uid)
            name = c.lossyStr(.name)
            face = c.lossyStr(.face)
        }
    }

    let topDetails: TopDetails?
    let topicItem: TopicItemDTO?
    let topicCreator: TopicCreatorDTO?

    enum CodingKeys: String, CodingKey {
        case topDetails = "top_details"
        case topicItem = "topic_item"
        case topicCreator = "topic_creator"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        topDetails = c.soft(.topDetails)
        topicItem = c.soft(.topicItem)
        topicCreator = c.soft(.topicCreator)
    }

    func toTopicDetailInfo(fallbackID: Int64) -> TopicDetailInfo? {
        guard let item = topDetails?.topicItem ?? topicItem else { return nil }
        let resolvedID = (item.id ?? 0) > 0 ? (item.id ?? fallbackID) : fallbackID
        guard resolvedID > 0 else { return nil }

        let creatorDTO = topDetails?.topicCreator ?? topicCreator
        let creator: TopicCreator? = creatorDTO.flatMap { dto in
            let uid = dto.uid ?? 0
            let trimmedName = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard uid > 0 || !trimmedName.isEmpty else { return nil }
            let face = dto.face?.trimmedNil?.normalizedBiliURL()
            return TopicCreator(uid: max(0, uid), name: trimmedName, face: face)
        }

        return TopicDetailInfo(
            id: resolvedID,
            name: item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            description: item.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            viewCount: max(0, item.view ?? 0),
            discussCount: max(0, item.discuss ?? 0),
            favCount: max(0, item.fav ?? 0),
            likeCount: max(0, item.like ?? 0),
            isFaved: item.isFav ?? false,
            isLiked: item.isLike ?? false,
            creator: creator
        )
    }
}

nonisolated struct TopicFeedResponseData: Decodable, Sendable {
    nonisolated struct SortOptionDTO: Decodable, Sendable {
        let sortBy: Int?
        let sortName: String?

        enum CodingKeys: String, CodingKey {
            case sortBy = "sort_by"
            case sortName = "sort_name"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sortBy = c.lossyInt(.sortBy)
            sortName = c.lossyStr(.sortName)
        }
    }

    nonisolated struct SortConfigDTO: Decodable, Sendable {
        let allSortBy: [SortOptionDTO]
        let showSortBy: Int?

        enum CodingKeys: String, CodingKey {
            case allSortBy = "all_sort_by"
            case showSortBy = "show_sort_by"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            showSortBy = c.lossyInt(.showSortBy)
            if var array = try? c.nestedUnkeyedContainer(forKey: .allSortBy) {
                var parsed = [SortOptionDTO]()
                while !array.isAtEnd {
                    if let option = try? array.decode(SortOptionDTO.self) {
                        parsed.append(option)
                    } else {
                        _ = try? array.decode(TopicDiscardedValue.self)
                    }
                }
                allSortBy = parsed
            } else {
                allSortBy = []
            }
        }
    }

    nonisolated struct CardItemDTO: Decodable, Sendable {
        let dynamicCardItem: DynamicFeedItem?

        enum CodingKeys: String, CodingKey {
            case dynamicCardItem = "dynamic_card_item"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            dynamicCardItem = try? c.decodeIfPresent(DynamicFeedItem.self, forKey: .dynamicCardItem)
        }
    }

    nonisolated struct TopicCardListDTO: Decodable, Sendable {
        let hasMore: Bool?
        let offset: String?
        let sortConfig: SortConfigDTO?
        let items: [CardItemDTO]

        enum CodingKeys: String, CodingKey {
            case hasMore = "has_more"
            case offset
            case sortConfig = "topic_sort_by_conf"
            case items
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            hasMore = c.lossyBool(.hasMore)
            offset = c.lossyStr(.offset)
            sortConfig = c.soft(.sortConfig)
            if var array = try? c.nestedUnkeyedContainer(forKey: .items) {
                var parsed = [CardItemDTO]()
                if let count = array.count { parsed.reserveCapacity(count) }
                while !array.isAtEnd {
                    if let item = try? array.decode(CardItemDTO.self) {
                        parsed.append(item)
                    } else {
                        _ = try? array.decode(TopicDiscardedValue.self)
                    }
                }
                items = parsed
            } else {
                items = []
            }
        }
    }

    let topicCardList: TopicCardListDTO?

    enum CodingKeys: String, CodingKey {
        case topicCardList = "topic_card_list"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        topicCardList = c.soft(.topicCardList)
    }

    func toTopicFeedPage() -> TopicFeedPage {
        let list = topicCardList
        var seenSortBy = Set<Int>()
        let sortOptions: [TopicSortOption] = (list?.sortConfig?.allSortBy ?? []).compactMap { option in
            guard let sortBy = option.sortBy,
                let name = option.sortName?.trimmingCharacters(in: .whitespacesAndNewlines),
                !name.isEmpty,
                seenSortBy.insert(sortBy).inserted
            else { return nil }
            return TopicSortOption(sortBy: sortBy, sortName: name)
        }
        return TopicFeedPage(
            items: list?.items.compactMap(\.dynamicCardItem) ?? [],
            offset: list?.offset ?? "",
            hasMore: list?.hasMore ?? false,
            sortOptions: sortOptions,
            activeSortBy: list?.sortConfig?.showSortBy
        )
    }
}
