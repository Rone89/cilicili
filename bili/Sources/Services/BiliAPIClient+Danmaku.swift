import Foundation

nonisolated struct DanmakuRequestContext: Sendable {
    let commentURL: URL
    let apiURL: URL
    let guestModeCookieHeader: String?
}

nonisolated struct DanmakuXMLParseContext: Sendable {
    let cid: Int
    let maxItems: Int

    init(cid: Int, maxItems: Int = 6_000) {
        self.cid = cid
        self.maxItems = maxItems
    }
}

nonisolated struct DanmakuSegmentParseContext: Sendable {
    let cid: Int
    let segmentIndex: Int
    let maxItems: Int

    init(cid: Int, segmentIndex: Int, maxItems: Int = 6_000) {
        self.cid = cid
        self.segmentIndex = segmentIndex
        self.maxItems = maxItems
    }
}

nonisolated struct DanmakuSegmentFetchResult: Sendable {
    let items: [DanmakuItem]
    let isClosedByOwner: Bool
}

nonisolated struct DanmakuPostRequest: Equatable, Sendable {
    let cid: Int
    let bvid: String
    let message: String
    let progressMilliseconds: Int
    let mode: DanmakuSendMode
    let fontSize: DanmakuSendFontSize
    let colorRGB: UInt32
    let isVIPColorful: Bool
    let isUploaderBadge: Bool

    init(
        cid: Int,
        bvid: String,
        message: String,
        progressMilliseconds: Int,
        mode: DanmakuSendMode = .scroll,
        fontSize: DanmakuSendFontSize = .standard,
        colorRGB: UInt32 = DanmakuSendStylePreference.defaultColorRGB,
        isVIPColorful: Bool = false,
        isUploaderBadge: Bool = false
    ) {
        self.cid = cid
        self.bvid = bvid
        self.message = message
        self.progressMilliseconds = max(0, progressMilliseconds)
        self.mode = mode
        self.fontSize = fontSize
        self.colorRGB = colorRGB & 0xFF_FF_FF
        self.isVIPColorful = isVIPColorful
        self.isUploaderBadge = isUploaderBadge
    }

    /// 按 B 站 `/x/v2/dm/post` 契约构造表单字段（携带微秒级 `rnd` 可将发送冷却由 90s 降至 5s）。
    func formFields(csrf: String, rndMicroseconds: Int64) -> [String: String] {
        var fields: [String: String] = [
            "type": "1",
            "oid": String(cid),
            "msg": message,
            "mode": String(mode.rawValue),
            "bvid": bvid,
            "progress": String(max(0, progressMilliseconds)),
            "color": String(isVIPColorful ? DanmakuSendStylePreference.defaultColorRGB : (colorRGB & 0xFF_FF_FF)),
            "fontsize": String(fontSize.rawValue),
            "pool": "0",
            "rnd": String(rndMicroseconds),
            "csrf": csrf,
        ]
        if isVIPColorful {
            fields["colorful"] = String(DanmakuItem.vipGradualColorType)
        }
        if isUploaderBadge {
            fields["checkbox_type"] = "4"
        }
        return fields
    }
}

nonisolated struct DanmakuPostResponse: Decodable, Equatable, Sendable {
    let dmid: Int64?
    let dmidStr: String?

    private enum CodingKeys: String, CodingKey {
        case dmid
        case dmidStr = "dmid_str"
    }

    init(dmid: Int64?, dmidStr: String? = nil) {
        self.dmid = dmid
        self.dmidStr = dmidStr
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intVal = try? container.decodeIfPresent(Int64.self, forKey: .dmid) {
            dmid = intVal
        } else if let strVal = try? container.decodeIfPresent(String.self, forKey: .dmid),
                  let parsed = Int64(strVal) {
            dmid = parsed
        } else {
            dmid = nil
        }
        dmidStr = try? container.decodeIfPresent(String.self, forKey: .dmidStr)
    }

    var resolvedIdentifier: String {
        if let dmidStr, !dmidStr.isEmpty {
            return dmidStr
        }
        if let dmid, dmid > 0 {
            return String(dmid)
        }
        return UUID().uuidString
    }
}

extension BiliAPIClient {
    nonisolated static func parseDanmakuXML(
        _ data: Data,
        context: DanmakuXMLParseContext
    ) async throws -> [DanmakuItem] {
        try await Task.detached(priority: .userInitiated) {
            try DanmakuXMLParser(cid: context.cid, maxItems: context.maxItems).parse(data: data)
        }.value
    }

    nonisolated static func parseDanmakuSegment(
        _ data: Data,
        context: DanmakuSegmentParseContext
    ) async throws -> [DanmakuItem] {
        try await parseDanmakuSegmentResult(data, context: context).items
    }

    nonisolated static func parseDanmakuSegmentResult(
        _ data: Data,
        context: DanmakuSegmentParseContext
    ) async throws -> DanmakuSegmentParseResult {
        try await Task.detached(priority: .userInitiated) {
            try DanmakuSegmentProtobufParser(
                cid: context.cid,
                segmentIndex: context.segmentIndex,
                maxItems: context.maxItems
            )
            .parseResult(data: data)
        }.value
    }

    nonisolated static func danmakuPostErrorMessage(code: Int, fallback: String) -> String {
        switch code {
        case -101:
            return "请先登录账号后再发送弹幕"
        case -102:
            return "账号已被封禁，暂无法发送弹幕"
        case -111:
            return "登录校验已失效，请重新登录"
        case -400:
            return "弹幕参数无效"
        case 36_700:
            return "系统繁忙，请稍后再试"
        case 36_701:
            return "弹幕包含敏感词，无法发送"
        case 36_702:
            return "弹幕字数不能超过 100 字"
        case 36_703:
            return "发送弹幕过于频繁，请稍后再试"
        case 36_704:
            return "当前视频已禁止发送弹幕"
        case 36_705:
            return "当前账号等级不足，暂无法发送该类型弹幕"
        case 36_706:
            return "当前账号等级不足，无法发送顶端弹幕"
        case 36_707:
            return "当前账号等级不足，无法发送底端弹幕"
        case 36_708:
            return "当前账号等级不足，无法发送彩色弹幕"
        case 36_714:
            return "弹幕发送时间不合法"
        case 36_715:
            return "当前视频弹幕数量已达上限"
        default:
            return fallback.isEmpty ? "发送弹幕失败（错误码 \(code)）" : fallback
        }
    }

    func danmakuRequestContext() async -> DanmakuRequestContext {
        let snapshot = requestSnapshot()
        return DanmakuRequestContext(
            commentURL: commentURL,
            apiURL: baseURL,
            guestModeCookieHeader: snapshot.guestModeEnabled ? snapshot.anonymousCookieHeader : nil
        )
    }

    func fetchDanmakuData(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request, priority: URLSessionTask.defaultPriority)
    }

    func fetchDanmaku(cid: Int) async throws -> [DanmakuItem] {
        if let cached = await DanmakuResourceCache.shared.danmaku(for: cid, segmentIndex: 0) {
            return cached
        }

        return try await ResourceRequestLimiter.shared.runDanmaku { [self] in
            if let cached = await DanmakuResourceCache.shared.danmaku(for: cid, segmentIndex: 0) {
                return cached
            }

            let context = await danmakuRequestContext()
            var request = try await makeRequest(
                base: context.commentURL,
                path: "/\(cid).xml",
                query: [:],
                referer: "https://www.bilibili.com",
                userAgent: Self.webUserAgent,
                cookieHeader: context.guestModeCookieHeader,
                cachePolicy: .returnCacheDataElseLoad
            )
            request.networkServiceType = .responsiveData
            request.timeoutInterval = 8
            request.setValue("application/xml,text/xml,*/*", forHTTPHeaderField: "Accept")

            let (data, response) = try await fetchDanmakuData(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                (200..<300).contains(httpResponse.statusCode)
            else {
                throw BiliAPIError.emptyData
            }
            guard !data.isEmpty else { throw BiliAPIError.emptyData }

            let items = try await Self.parseDanmakuXML(
                data,
                context: DanmakuXMLParseContext(cid: cid)
            )
            await DanmakuResourceCache.shared.storeDanmaku(items, for: cid, segmentIndex: 0)
            return items
        }
    }

    func fetchDanmakuSegment(cid: Int, segmentIndex: Int) async throws -> [DanmakuItem] {
        try await fetchDanmakuSegmentWithState(cid: cid, segmentIndex: segmentIndex).items
    }

    func fetchDanmakuSegmentWithState(
        cid: Int,
        segmentIndex: Int
    ) async throws -> DanmakuSegmentFetchResult {
        let normalizedSegmentIndex = max(1, segmentIndex)
        if let cached = await DanmakuResourceCache.shared.danmaku(
            for: cid,
            segmentIndex: normalizedSegmentIndex
        ) {
            let isClosed = await DanmakuResourceCache.shared.isDanmakuClosedByOwner(for: cid)
            return DanmakuSegmentFetchResult(items: cached, isClosedByOwner: isClosed)
        }

        return try await ResourceRequestLimiter.shared.runDanmaku { [self] in
            if let cached = await DanmakuResourceCache.shared.danmaku(
                for: cid,
                segmentIndex: normalizedSegmentIndex
            ) {
                let isClosed = await DanmakuResourceCache.shared.isDanmakuClosedByOwner(for: cid)
                return DanmakuSegmentFetchResult(items: cached, isClosedByOwner: isClosed)
            }

            let context = await danmakuRequestContext()
            var request = try await makeRequest(
                base: context.apiURL,
                path: "/x/v2/dm/web/seg.so",
                query: [
                    "type": "1",
                    "oid": String(cid),
                    "segment_index": String(normalizedSegmentIndex),
                ],
                referer: "https://www.bilibili.com",
                userAgent: Self.webUserAgent,
                cookieHeader: context.guestModeCookieHeader,
                cachePolicy: .returnCacheDataElseLoad
            )
            request.networkServiceType = .responsiveData
            request.timeoutInterval = 8
            request.setValue("application/octet-stream,*/*", forHTTPHeaderField: "Accept")

            let (data, response) = try await fetchDanmakuData(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                (200..<300).contains(httpResponse.statusCode)
            else {
                throw BiliAPIError.emptyData
            }

            let parsed = try await Self.parseDanmakuSegmentResult(
                data,
                context: DanmakuSegmentParseContext(
                    cid: cid,
                    segmentIndex: normalizedSegmentIndex
                )
            )
            await DanmakuResourceCache.shared.storeDanmaku(
                parsed.items,
                for: cid,
                segmentIndex: normalizedSegmentIndex
            )
            if parsed.isClosedByOwner {
                await DanmakuResourceCache.shared.storeDanmakuClosedByOwner(true, for: cid)
            }
            return DanmakuSegmentFetchResult(
                items: parsed.items,
                isClosedByOwner: parsed.isClosedByOwner
            )
        }
    }

    func sendVideoDanmaku(_ request: DanmakuPostRequest) async throws -> DanmakuPostResponse {
        let trimmed = request.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BiliAPIError.api(code: -400, message: "请输入弹幕内容")
        }
        guard trimmed.count <= DanmakuSendStylePreference.maxMessageLength else {
            throw BiliAPIError.api(
                code: 36_702,
                message: Self.danmakuPostErrorMessage(code: 36_702, fallback: "")
            )
        }
        guard request.cid > 0, !request.bvid.isEmpty else {
            throw BiliAPIError.missingPayload
        }

        let normalizedRequest = DanmakuPostRequest(
            cid: request.cid,
            bvid: request.bvid,
            message: trimmed,
            progressMilliseconds: request.progressMilliseconds,
            mode: request.mode,
            fontSize: request.fontSize,
            colorRGB: request.colorRGB,
            isVIPColorful: request.isVIPColorful,
            isUploaderBadge: request.isUploaderBadge
        )
        let (csrf, context) = try await requireInteractionCSRFContext()
        let rndMicroseconds = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let body = normalizedRequest.formFields(csrf: csrf, rndMicroseconds: rndMicroseconds)
        let referer = "https://www.bilibili.com/video/\(normalizedRequest.bvid)"

        let response: BiliResponse<DanmakuPostResponse> = try await postForm(
            base: baseURL,
            path: "/x/v2/dm/post",
            body: body,
            referer: referer,
            userAgent: Self.webUserAgent,
            cookieHeader: context.cookieHeader,
            retryPolicy: BiliNetworkRetryPolicy(
                label: "danmakuPost",
                attempts: 1,
                baseDelayNanoseconds: 0,
                maxDelayNanoseconds: 0,
                jitterNanoseconds: 0,
                retryMethods: []
            )
        )
        guard response.code == 0 else {
            throw BiliAPIError.api(
                code: response.code,
                message: Self.danmakuPostErrorMessage(
                    code: response.code,
                    fallback: response.displayMessage ?? ""
                )
            )
        }
        return response.payload ?? DanmakuPostResponse(dmid: nil, dmidStr: nil)
    }
}
