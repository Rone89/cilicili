import Foundation

extension BiliAPIClient {
    // MARK: - Topic

    func fetchTopicDetail(topicID: Int64) async throws -> TopicDetailInfo {
        guard topicID > 0 else { throw BiliAPIError.api(code: -1, message: "话题 ID 无效") }
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn,
            authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader
        )
        let payload: TopicTopDetailsResponseData = try await getPayload(
            base: baseURL,
            path: "/x/topic/web/details/top",
            query: ["topic_id": String(topicID), "source": "Web"],
            referer: Self.topicDetailReferer(topicID: topicID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: cookieHeader,
            additionalHeaders: ["Origin": "https://www.bilibili.com"],
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        guard let detail = payload.toTopicDetailInfo(fallbackID: topicID) else {
            throw BiliAPIError.missingPayload
        }
        return detail
    }

    func fetchTopicFeed(
        topicID: Int64,
        sortBy: Int = 0,
        offset: String? = nil,
        pageSize: Int = 20
    ) async throws -> TopicFeedPage {
        guard topicID > 0 else { throw BiliAPIError.api(code: -1, message: "话题 ID 无效") }
        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn,
            authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader
        )
        do {
            return try await requestTopicFeed(
                topicID: topicID,
                sortBy: sortBy,
                offset: offset,
                pageSize: pageSize,
                cookieHeader: cookieHeader
            )
        } catch let error as BiliAPIError {
            guard case .api(let code, _) = error, code == -352 else { throw error }
            await clearWBIKeysForDynamicFeed()
            return try await requestTopicFeed(
                topicID: topicID,
                sortBy: sortBy,
                offset: offset,
                pageSize: pageSize,
                cookieHeader: cookieHeader
            )
        }
    }

    private func requestTopicFeed(
        topicID: Int64,
        sortBy: Int,
        offset: String?,
        pageSize: Int,
        cookieHeader: String
    ) async throws -> TopicFeedPage {
        let clampedPageSize = max(1, min(pageSize, 50))
        var query: [String: String] = [
            "topic_id": String(topicID),
            "sort_by": String(sortBy),
            "page_size": String(clampedPageSize),
            "source": "Web",
            "features": dynamicWebFeatures,
        ]
        if let trimmedOffset = offset?.trimmedNil {
            query["offset"] = trimmedOffset
        }
        let payload: TopicFeedResponseData = try await getPayload(
            base: baseURL,
            path: "/x/polymer/web-dynamic/v1/feed/topic",
            query: query,
            referer: Self.topicDetailReferer(topicID: topicID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: cookieHeader,
            additionalHeaders: ["Origin": "https://www.bilibili.com"],
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return payload.toTopicFeedPage()
    }

    func setTopicFavorite(topicID: Int64, favorited: Bool) async throws {
        guard topicID > 0 else { throw BiliAPIError.api(code: -1, message: "话题 ID 无效") }
        let (csrf, context) = try await requireInteractionCSRF()
        try await postFormOK(
            base: baseURL,
            path: favorited ? "/x/topic/fav/sub/add" : "/x/topic/fav/sub/cancel",
            body: ["topic_id": String(topicID), "csrf": csrf],
            referer: Self.topicDetailReferer(topicID: topicID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: context.cookieHeader,
            retryPolicy: .idempotentMutation
        )
    }

    func setTopicLike(topicID: Int64, upMid: Int64, liked: Bool) async throws {
        guard topicID > 0 else { throw BiliAPIError.api(code: -1, message: "话题 ID 无效") }
        let (csrf, context) = try await requireInteractionCSRF()
        try await postFormOK(
            base: baseURL,
            path: "/x/topic/like",
            body: [
                "action": liked ? "like" : "cancel_like",
                "up_mid": String(upMid),
                "topic_id": String(topicID),
                "csrf": csrf,
                "business": "topic",
            ],
            referer: Self.topicDetailReferer(topicID: topicID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: context.cookieHeader,
            retryPolicy: .idempotentMutation
        )
    }

    private nonisolated static func topicDetailReferer(topicID: Int64) -> String {
        "https://www.bilibili.com/v/topic/detail/?topic_id=\(topicID)"
    }
}
