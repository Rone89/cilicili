import Foundation

extension BiliAPIClient {
    // MARK: - BGM Music

    func fetchMusicDetail(musicID: String) async throws -> MusicDetailInfo {
        let trimmedID = musicID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw BiliAPIError.api(code: -1, message: "音乐 ID 无效") }

        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn,
            authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader
        )

        do {
            return try await requestMusicDetail(musicID: trimmedID, cookieHeader: cookieHeader)
        } catch let error as BiliAPIError {
            guard case .api(let code, _) = error, code == -352 else { throw error }
            await clearWBIKeysForDynamicFeed()
            return try await requestMusicDetail(musicID: trimmedID, cookieHeader: cookieHeader)
        }
    }

    private func requestMusicDetail(musicID: String, cookieHeader: String) async throws -> MusicDetailInfo {
        let query = try await signedWBIQuery([
            "music_id": musicID,
            "relation_from": "bgm_page",
        ])
        let payload: MusicDetailResponseData = try await getPayload(
            base: baseURL,
            path: "/x/copyright-music-publicity/bgm/detail",
            query: query,
            referer: Self.musicDetailReferer(musicID: musicID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: cookieHeader,
            additionalHeaders: ["Origin": "https://music.bilibili.com"],
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        return payload.toMusicDetailInfo(musicID: musicID)
    }

    func fetchMusicRecommendVideos(musicID: String) async throws -> [MusicRecommendVideo] {
        let trimmedID = musicID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw BiliAPIError.api(code: -1, message: "音乐 ID 无效") }

        let context = await dynamicFeedRequestContext()
        let cookieHeader = Self.uploaderDynamicCookieHeader(
            isLoggedIn: context.isLoggedIn,
            authenticatedCookieHeader: context.cookieHeader,
            anonymousCookieHeader: context.anonymousCookieHeader
        )

        let response: BiliResponse<MusicRecommendListResponseData> = try await get(
            base: baseURL,
            path: "/x/copyright-music-publicity/bgm/recommend_list",
            query: ["music_id": trimmedID],
            referer: Self.musicDetailReferer(musicID: trimmedID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: cookieHeader,
            additionalHeaders: ["Origin": "https://music.bilibili.com"],
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        try response.checkCode()
        return response.payload?.toRecommendVideos() ?? []
    }

    func setMusicWish(musicID: String, wished: Bool) async throws {
        let trimmedID = musicID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw BiliAPIError.api(code: -1, message: "音乐 ID 无效") }

        let (csrf, context) = try await requireInteractionCSRF()
        try await postFormOK(
            base: baseURL,
            path: "/x/copyright-music-publicity/bgm/wish/update",
            body: [
                "music_id": trimmedID,
                "state": wished ? "1" : "2",
                "csrf": csrf,
            ],
            referer: Self.musicDetailReferer(musicID: trimmedID),
            userAgent: dynamicUploaderWebUserAgent,
            cookieHeader: context.cookieHeader,
            retryPolicy: .idempotentMutation
        )
    }

    private nonisolated static func musicDetailReferer(musicID: String) -> String {
        var components = URLComponents(string: "https://music.bilibili.com/h5/music-detail")!
        components.queryItems = [URLQueryItem(name: "music_id", value: musicID)]
        return components.url?.absoluteString ?? "https://music.bilibili.com/h5/music-detail?music_id=\(musicID)"
    }
}
