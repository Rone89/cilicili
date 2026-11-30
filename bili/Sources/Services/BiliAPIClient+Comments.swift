import Foundation
import QuartzCore

struct DynamicCommentImage: Encodable, Equatable, Sendable {
    let imageURL: String
    let width: Int
    let height: Int
    let size: Int

    enum CodingKeys: String, CodingKey {
        case imageURL = "img_src"
        case width = "img_width"
        case height = "img_height"
        case size = "img_size"
    }
}

private nonisolated struct DynamicCommentImageUploadPayload: Decodable, Sendable {
    let imageURL: String?
    let width: Int?
    let height: Int?
    let size: Int?

    enum CodingKeys: String, CodingKey {
        case imageURL = "image_url"
        case width = "image_width"
        case height = "image_height"
        case size = "img_size"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imageURL = try container.decodeIfPresent(String.self, forKey: .imageURL)
        width = container.decodeLossyIntIfPresent(forKey: .width)
        height = container.decodeLossyIntIfPresent(forKey: .height)
        size = container.decodeLossyDoubleIfPresent(forKey: .size).map(Int.init)
    }
}

nonisolated struct CommentEmotePackageModel: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let iconURL: String?
    let type: Int
    let emoteSizeTier: Int
    let emotes: [BiliInlineEmote]

    var isTextEmotePackage: Bool { type == 4 }
    var isLargeEmotePackage: Bool { !isTextEmotePackage && emoteSizeTier >= 2 }
}

private nonisolated struct CommentSubmissionPayload: Decodable, Sendable {
    let reply: Comment?
    let rpid: Int?

    enum CodingKeys: String, CodingKey {
        case reply, rpid
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reply = try? container.decodeIfPresent(Comment.self, forKey: .reply)
        rpid = container.decodeLossyIntIfPresent(forKey: .rpid)
    }
}

private nonisolated struct CommentEmoteMetaPayload: Decodable, Sendable {
    let size: Int?

    enum CodingKeys: String, CodingKey {
        case size
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        size = container.decodeLossyIntIfPresent(forKey: .size)
    }
}

private nonisolated struct CommentEmotePanelPayload: Decodable, Sendable {
    let packages: [CommentEmotePackage]?
}

private nonisolated struct CommentEmotePackage: Decodable, Sendable {
    let id: Int?
    let text: String?
    let url: String?
    let type: Int?
    let meta: CommentEmoteMetaPayload?
    let emotes: [DynamicCommentPanelEmote]?

    enum CodingKeys: String, CodingKey {
        case id, text, url, type, meta
        case emotes = "emote"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.decodeLossyIntIfPresent(forKey: .id)
        text = container.decodeLossyStringIfPresent(forKey: .text)
        url = container.decodeLossyStringIfPresent(forKey: .url)
        type = container.decodeLossyIntIfPresent(forKey: .type)
        meta = try? container.decodeIfPresent(CommentEmoteMetaPayload.self, forKey: .meta)
        emotes = try? container.decodeIfPresent([DynamicCommentPanelEmote].self, forKey: .emotes)
    }
}

private nonisolated struct DynamicCommentPanelEmote: Decodable, Sendable {
    let text: String?
    let url: String?
    let width: Double?
    let height: Double?
    let meta: CommentEmoteMetaPayload?

    enum CodingKeys: String, CodingKey {
        case text, url, width, height, meta
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = container.decodeLossyStringIfPresent(forKey: .text)
        url = container.decodeLossyStringIfPresent(forKey: .url)
        width = container.decodeLossyDoubleIfPresent(forKey: .width)
        height = container.decodeLossyDoubleIfPresent(forKey: .height)
        meta = try? container.decodeIfPresent(CommentEmoteMetaPayload.self, forKey: .meta)
    }
}

extension BiliAPIClient {
    @discardableResult
    func addDynamicComment(
        oid: String,
        type: Int,
        message: String,
        root: Int? = nil,
        parent: Int? = nil,
        pictures: [DynamicCommentImage]? = nil,
        atNameToMid: [String: Int]? = nil,
        syncToDynamic: Bool = false
    ) async throws -> Comment? {
        let normalizedOID = oid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedOID.isEmpty,
              type > 0,
              !normalizedMessage.isEmpty,
              root.map({ $0 > 0 }) ?? true,
              parent.map({ $0 > 0 }) ?? true,
              (root == nil) == (parent == nil)
        else {
            throw BiliAPIError.missingPayload
        }
        let interactionContext = await interactionRequestContext()
        guard interactionContext.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let csrf = interactionContext.csrfToken, !csrf.isEmpty else {
            throw BiliAPIError.missingCSRF
        }
        var body = [
            "oid": normalizedOID,
            "type": String(type),
            "message": normalizedMessage,
            "plat": "1",
            "csrf": csrf,
        ]
        if let root, let parent {
            body["root"] = String(root)
            body["parent"] = String(parent)
        }
        if let atNameToMid, !atNameToMid.isEmpty {
            let validEntries = atNameToMid.filter { !$0.key.isEmpty && $0.value > 0 }
            if !validEntries.isEmpty {
                body["at_name_to_mid"] = String(
                    decoding: try JSONEncoder().encode(validEntries),
                    as: UTF8.self
                )
            }
        }
        if let pictures, !pictures.isEmpty {
            body["pictures"] = String(
                decoding: try JSONEncoder().encode(pictures),
                as: UTF8.self
            )
        }
        if syncToDynamic {
            body["sync_to_dynamic"] = "1"
        }
        let response: BiliResponse<CommentSubmissionPayload> = try await postForm(
            base: baseURL,
            path: "/x/v2/reply/add",
            body: body,
            referer: "https://t.bilibili.com/",
            cookieHeader: interactionContext.cookieHeader,
            retryPolicy: .api
        )
        guard response.code == 0 else {
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        return response.payload?.reply
    }

    func uploadDynamicCommentImage(_ imageData: Data) async throws -> DynamicCommentImage {
        let csrf = try await requireCSRF()
        let response: BiliResponse<DynamicCommentImageUploadPayload> = try await postMultipart(
            base: baseURL,
            path: "/x/dynamic/feed/draw/upload_bfs",
            fields: [
                "biz": "new_dyn",
                "category": "daily",
                "csrf": csrf
            ],
            fileField: "file_up",
            fileName: "comment.jpg",
            mimeType: "image/jpeg",
            fileData: imageData,
            referer: "https://t.bilibili.com/"
        )
        guard response.code == 0,
              let payload = response.payload,
              let imageURL = payload.imageURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !imageURL.isEmpty,
              let width = payload.width,
              let height = payload.height
        else {
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        return DynamicCommentImage(
            imageURL: imageURL.normalizedBiliURL(),
            width: width,
            height: height,
            size: payload.size ?? imageData.count
        )
    }

    func fetchCommentEmotePackages() async throws -> [CommentEmotePackageModel] {
        let response: BiliResponse<CommentEmotePanelPayload> = try await get(
            base: baseURL,
            path: "/x/emote/user/panel/web",
            query: [
                "business": "reply",
                "web_location": "333.1245"
            ],
            referer: "https://www.bilibili.com/",
            responseCachePolicy: .long
        )
        guard response.code == 0 else {
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        var seenPackageIDs = Set<Int>()
        return (response.payload?.packages ?? []).enumerated().compactMap { index, package in
            let packageType = package.type ?? 1
            let isTextPackage = packageType == 4
            var seenTokens = Set<String>()
            let emotes = (package.emotes ?? []).compactMap { emote -> BiliInlineEmote? in
                guard let text = emote.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty,
                      seenTokens.insert(text).inserted
                else { return nil }
                let url = emote.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard isTextPackage || !url.isEmpty else { return nil }
                return BiliInlineEmote(
                    token: text,
                    url: url,
                    width: emote.width,
                    height: emote.height
                )
            }
            guard !emotes.isEmpty else { return nil }
            let rawID = package.id ?? (index + 1)
            let resolvedID = seenPackageIDs.insert(rawID).inserted ? rawID : (10_000 + index)
            let title = package.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "表情"
            let iconURL = package.url?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sizeTier = package.meta?.size
                ?? package.emotes?.first?.meta?.size
                ?? 1
            return CommentEmotePackageModel(
                id: resolvedID,
                title: title.isEmpty ? "表情" : title,
                iconURL: iconURL?.isEmpty == false ? iconURL?.normalizedBiliURL() : nil,
                type: packageType,
                emoteSizeTier: max(1, sizeTier),
                emotes: emotes
            )
        }
    }

    func fetchCommentEmotes() async throws -> [BiliInlineEmote] {
        try await fetchCommentEmotePackages()
            .filter { !$0.isTextEmotePackage }
            .flatMap(\.emotes)
    }

    func setCommentLike(
        oid: String,
        type: Int,
        rpid: Int,
        liked: Bool,
        referer: String = "https://www.bilibili.com"
    ) async throws {
        let normalizedOID = oid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedOID.isEmpty, type > 0, rpid > 0 else {
            throw BiliAPIError.missingPayload
        }
        let context = await interactionRequestContext()
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let csrf = context.csrfToken, !csrf.isEmpty else { throw BiliAPIError.missingCSRF }
        let response: BiliResponse<EmptyBiliPayload> = try await postForm(
            base: baseURL,
            path: "/x/v2/reply/action",
            body: [
                "oid": normalizedOID,
                "type": String(type),
                "rpid": String(rpid),
                "action": liked ? "1" : "0",
                "csrf": csrf,
            ],
            referer: referer,
            cookieHeader: context.cookieHeader,
            retryPolicy: .idempotentMutation
        )
        guard response.code == 0 else {
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
    }

    func setCommentDislike(
        oid: String,
        type: Int,
        rpid: Int,
        disliked: Bool,
        referer: String = "https://www.bilibili.com"
    ) async throws {
        try await postCommentMutation(
            path: "/x/v2/reply/hate",
            oid: oid,
            type: type,
            rpid: rpid,
            extraBody: ["action": disliked ? "1" : "0"],
            referer: referer,
            retryPolicy: .idempotentMutation
        )
    }

    func deleteComment(
        oid: String,
        type: Int,
        rpid: Int,
        referer: String = "https://www.bilibili.com"
    ) async throws {
        try await postCommentMutation(
            path: "/x/v2/reply/del",
            oid: oid,
            type: type,
            rpid: rpid,
            extraBody: [:],
            referer: referer,
            retryPolicy: .api
        )
    }

    func setCommentPinned(
        oid: String,
        type: Int,
        rpid: Int,
        pinned: Bool,
        referer: String = "https://www.bilibili.com"
    ) async throws {
        try await postCommentMutation(
            path: "/x/v2/reply/top",
            oid: oid,
            type: type,
            rpid: rpid,
            extraBody: ["action": pinned ? "1" : "0"],
            referer: referer,
            retryPolicy: .idempotentMutation
        )
    }

    func reportComment(
        oid: String,
        type: Int,
        rpid: Int,
        reasonType: Int,
        reasonDesc: String? = nil,
        addToBlacklist: Bool = true,
        referer: String = "https://www.bilibili.com"
    ) async throws {
        var extraBody: [String: String] = [
            "reason": String(reasonType),
            "add_blacklist": addToBlacklist ? "true" : "false",
            "gaia_source": "main_h5",
            "platform": "android",
            "scene": "main",
        ]
        if let reasonDesc {
            let trimmed = reasonDesc.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                extraBody["content"] = trimmed
            }
        }
        try await postCommentMutation(
            path: "/x/v2/reply/report",
            oid: oid,
            type: type,
            rpid: rpid,
            extraBody: extraBody,
            referer: referer,
            retryPolicy: .api
        )
    }

    func translateComment(
        oid: String,
        type: Int,
        rpid: Int
    ) async throws -> CommentContent {
        let normalizedOID = oid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let numericOID = Int(normalizedOID), numericOID > 0, type > 0, rpid > 0 else {
            throw BiliAPIError.missingPayload
        }
        let translated = try await translateCommentsViaGrpc(
            oid: numericOID,
            type: type,
            rpids: [rpid]
        )
        guard let content = translated[rpid] else {
            throw BiliAPIError.missingPayload
        }
        return content
    }

    private func postCommentMutation(
        path: String,
        oid: String,
        type: Int,
        rpid: Int,
        extraBody: [String: String],
        referer: String,
        retryPolicy: BiliNetworkRetryPolicy
    ) async throws {
        let normalizedOID = oid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedOID.isEmpty, type > 0, rpid > 0 else {
            throw BiliAPIError.missingPayload
        }
        let context = await interactionRequestContext()
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let csrf = context.csrfToken, !csrf.isEmpty else { throw BiliAPIError.missingCSRF }
        var body = [
            "oid": normalizedOID,
            "type": String(type),
            "rpid": String(rpid),
            "csrf": csrf,
        ]
        for (key, value) in extraBody {
            body[key] = value
        }
        let response: BiliResponse<EmptyBiliPayload> = try await postForm(
            base: baseURL,
            path: path,
            body: body,
            referer: referer,
            cookieHeader: context.cookieHeader,
            retryPolicy: retryPolicy
        )
        guard response.code == 0 else {
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
    }

    func fetchComments(
        aid: Int,
        cursor: String = "",
        sort: CommentSort = .hot,
        cookieHeader: String? = nil
    ) async throws -> CommentPage {
        try await fetchComments(
            oid: String(aid),
            type: 1,
            cursor: cursor,
            sort: sort,
            cookieHeader: cookieHeader
        )
    }

    func fetchComments(
        oid: String,
        type: Int,
        cursor: String = "",
        sort: CommentSort = .hot,
        cookieHeader: String? = nil
    ) async throws
        -> CommentPage
    {
        // 优先走 PiliPlus 同款 gRPC 通道：网页 /x/v2/reply/main 对短时连续翻页
        // 风控严格（-352 高发），App 侧 MainList 不受该限流约束。Release 同样
        // 启用；仅 UI 测试夹具（拦网页接口）时跳过。gRPC 失败先原样重试一次，
        // 仍失败才回退网页接口——避免一次抖动就落到受限通道上。
        let startedAt = CACurrentMediaTime()
        #if DEBUG
        let skipsGrpcChannel = UITestVideoDetailNetworkFixture.isEnabled
        #else
        let skipsGrpcChannel = false
        #endif
        let isPagination = !cursor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !skipsGrpcChannel,
           cookieHeader == nil,
           let oidNumber = Int(oid),
           oidNumber > 0,
           await canUseCommentsGrpcChannel() {
            var lastGrpcError: Error?
            for attempt in 0..<2 {
                do {
                    let page = try await fetchCommentsViaGrpc(
                        oid: oidNumber,
                        type: type,
                        cursor: cursor,
                        sort: sort
                    )
                    Self.logCommentChannel(
                        oid: oid,
                        message: "commentSource=grpc items=\(page.replies?.count ?? 0)"
                            + " cursor=\(cursor.isEmpty ? "-" : "set")"
                            + " attempt=\(attempt + 1)"
                            + " ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))"
                    )
                    return page
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastGrpcError = error
                    Self.logCommentChannel(
                        oid: oid,
                        message: "commentSource=grpcFailed attempt=\(attempt + 1)"
                            + " reason=\(Self.commentChannelReason(error))"
                            + " cursor=\(cursor.isEmpty ? "-" : "set")"
                    )
                    if attempt == 0 {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        if Task.isCancelled { throw CancellationError() }
                    }
                }
            }
            // 分页失败不回退网页接口：网页通道对连续翻页风控更严，回退只会
            // 制造“连环失败”。对齐 PiliPlus/PiliPod：失败静默，等下一次触发
            // 自然重试。首屏仍回退，保证弱网/游客场景至少能看到评论。
            if isPagination, let lastGrpcError {
                throw lastGrpcError
            }
        }
        let mode = sort == .hot ? "3" : "2"
        let pagination = try Self.commentPaginationString(offset: cursor)
        let resolvedCookieHeader = await resolvedCommentCookieHeader(cookieHeader)
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL,
            path: "/x/v2/reply/main",
            query: [
                "oid": oid,
                "type": String(type),
                "mode": mode,
                "plat": "1",
                "pagination_str": pagination,
            ],
            cookieHeader: resolvedCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData,
            priority: isPagination ? URLSessionTask.defaultPriority : URLSessionTask.highPriority
        )
        if response.code != 0 {
            Self.logCommentChannel(
                oid: oid,
                message: "commentSource=webFailed code=\(response.code)"
                    + " ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))"
            )
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        let page = response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
        Self.logCommentChannel(
            oid: oid,
            message: "commentSource=web items=\(page.replies?.count ?? 0)"
                + " cursor=\(cursor.isEmpty ? "-" : "set")"
                + " ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))"
        )
        return page
    }

    /// 评论通道诊断（Devicectl 可读的持久日志）：用于核对实际走的通道与失败原因。
    private static func logCommentChannel(oid: String, message: String) {
        PlayerMetricsLog.record(.manifestStage, metricsID: "comments-\(oid)", message: message)
    }

    private static func commentChannelReason(_ error: Error) -> String {
        let text = error.localizedDescription
            .replacingOccurrences(of: " ", with: "_")
        return text.count <= 60 ? text : String(text.prefix(60))
    }

    private static func commentPaginationString(offset: String) throws -> String {
        let data = try JSONEncoder().encode(CommentPaginationRequest(offset: offset))
        return String(decoding: data, as: UTF8.self)
    }

    func fetchCommentReplies(
        aid: Int,
        root: Int,
        page: Int = 1,
        sort: CommentSort? = nil,
        cookieHeader: String? = nil,
        offset: String? = nil,
        rpid: Int? = nil
    ) async throws -> CommentPage {
        try await fetchCommentReplies(
            oid: String(aid),
            type: 1,
            root: root,
            page: page,
            sort: sort,
            cookieHeader: cookieHeader,
            offset: offset,
            rpid: rpid
        )
    }

    func fetchCommentReplies(
        oid: String,
        type: Int,
        root: Int,
        page: Int = 1,
        sort: CommentSort? = nil,
        cookieHeader: String? = nil,
        offset: String? = nil,
        rpid: Int? = nil
    ) async throws -> CommentPage {
        #if DEBUG
        let skipsGrpcChannel = UITestVideoDetailNetworkFixture.isEnabled
        #else
        let skipsGrpcChannel = false
        #endif
        let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesOffsetPagination = normalizedOffset.map { !$0.isEmpty } ?? false
        let shouldAttemptGrpc = !skipsGrpcChannel
            && cookieHeader == nil
            && (usesOffsetPagination || rpid != nil || page == 1)

        if shouldAttemptGrpc,
           let oidNumber = Int(oid),
           oidNumber > 0,
           await canUseCommentsGrpcChannel() {
            do {
                return try await fetchCommentRepliesViaGrpc(
                    oid: oidNumber,
                    type: type,
                    root: root,
                    rpid: rpid,
                    sort: sort,
                    offset: normalizedOffset
                )
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if usesOffsetPagination {
                    throw error
                }
            }
        }

        var query = [
            "oid": oid,
            "type": String(type),
            "root": String(root),
            "pn": String(page),
            "ps": "20",
        ]
        switch sort {
        case .time:
            query["sort"] = "1"
        case .hot:
            query["sort"] = "2"
        case nil:
            break
        }
        let resolvedCookieHeader = await resolvedCommentCookieHeader(cookieHeader)
        // Reply sheets are visible work; keep their response decoding at utility QoS.
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL,
            path: "/x/v2/reply/reply",
            query: query,
            cookieHeader: resolvedCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData,
            priority: URLSessionTask.defaultPriority
        )
        guard response.code == 0 else { throw BiliAPIError.api(code: response.code, message: response.displayMessage) }
        return response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
    }

    func fetchCommentDialog(
        aid: Int,
        root: Int,
        dialog: Int,
        size: Int = 20,
        cookieHeader: String? = nil,
        offset: String? = nil
    ) async throws -> CommentPage {
        try await fetchCommentDialog(
            oid: String(aid),
            type: 1,
            root: root,
            dialog: dialog,
            size: size,
            cookieHeader: cookieHeader,
            offset: offset
        )
    }

    func fetchCommentDialog(
        oid: String,
        type: Int,
        root: Int,
        dialog: Int,
        size: Int = 20,
        cookieHeader: String? = nil,
        offset: String? = nil
    ) async throws -> CommentPage {
        #if DEBUG
        let skipsGrpcChannel = UITestVideoDetailNetworkFixture.isEnabled
        #else
        let skipsGrpcChannel = false
        #endif
        let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesOffsetPagination = normalizedOffset.map { !$0.isEmpty } ?? false
        if !skipsGrpcChannel,
           cookieHeader == nil,
           let oidNumber = Int(oid),
           oidNumber > 0,
           await canUseCommentsGrpcChannel() {
            do {
                return try await fetchCommentDialogViaGrpc(
                    oid: oidNumber,
                    type: type,
                    root: root,
                    dialog: dialog,
                    size: size,
                    offset: normalizedOffset
                )
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if usesOffsetPagination {
                    throw error
                }
            }
        }

        let resolvedCookieHeader = await resolvedCommentCookieHeader(cookieHeader)
        // Match the foreground reply list instead of scheduling background decoding.
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL,
            path: "/x/v2/reply/dialog/cursor",
            query: [
                "oid": oid,
                "type": String(type),
                "root": String(root),
                "dialog": String(dialog),
                "size": String(size),
            ],
            cookieHeader: resolvedCookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData,
            priority: URLSessionTask.defaultPriority
        )
        guard response.code == 0 else { throw BiliAPIError.api(code: response.code, message: response.displayMessage) }
        return response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
    }

    func fetchFoldedComments(
        oid: String,
        type: Int,
        foldCard: CommentFoldCard
    ) async throws -> CommentPage {
        guard let oidNumber = Int(oid), oidNumber > 0 else {
            throw BiliAPIError.missingPayload
        }
        return try await fetchFoldedCommentsViaGrpc(
            oid: oidNumber,
            type: type,
            foldCard: foldCard
        )
    }

    private func resolvedCommentCookieHeader(_ cookieHeader: String?) async -> String {
        if let cookieHeader {
            return cookieHeader
        }
        return await interactionRequestContext().cookieHeader
    }
}

nonisolated enum CommentSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case hot
    case time

    var id: Self { self }

    var title: String {
        switch self {
        case .hot:
            return "最热"
        case .time:
            return "最新"
        }
    }

    var shortSortLabel: String {
        switch self {
        case .hot:
            return "热度"
        case .time:
            return "时间"
        }
    }

    var menuItemTitle: String {
        switch self {
        case .hot:
            return "按热度排序"
        case .time:
            return "按时间排序"
        }
    }

    var symbolName: String {
        switch self {
        case .hot:
            return "flame"
        case .time:
            return "clock"
        }
    }

    var toggled: CommentSort {
        switch self {
        case .hot:
            return .time
        case .time:
            return .hot
        }
    }
}

nonisolated private struct CommentPaginationRequest: Encodable {
    let offset: String
}
