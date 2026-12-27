import Foundation

nonisolated struct DynamicRepostDynamicTarget: Hashable, Sendable {
    let dynamicID: String
    let authorName: String?
    let summary: String
    let kindBadge: String
    let thumbnailURL: URL?
    let shareURL: URL?
    let isAlreadyForward: Bool
    let forwarderName: String?
    let forwarderText: String?
    let commentOID: String?
    let commentType: Int?

    var canComment: Bool {
        guard let oid = commentOID?.trimmingCharacters(in: .whitespacesAndNewlines), !oid.isEmpty,
            let type = commentType, type > 0
        else { return false }
        return true
    }
}

nonisolated struct DynamicRepostVideoTarget: Hashable, Sendable {
    let aid: Int
    let bvid: String?
    let title: String
    let authorName: String?
    let coverURL: URL?
    let shareURL: URL?

    var canComment: Bool { aid > 0 }
}

nonisolated enum BiliRepostTarget: Identifiable, Hashable, Sendable {
    case dynamic(DynamicRepostDynamicTarget)
    case video(DynamicRepostVideoTarget)

    var id: String {
        switch self {
        case .dynamic(let target):
            return "dynamic:\(target.dynamicID)"
        case .video(let target):
            return "video:\(target.aid)"
        }
    }

    var kindBadge: String {
        switch self {
        case .dynamic(let target): return target.kindBadge
        case .video: return "视频投稿"
        }
    }

    var previewAuthorLine: String {
        switch self {
        case .dynamic(let target):
            let name = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? "哔哩哔哩动态" : "@\(name)"
        case .video(let target):
            let name = target.authorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let bvid = target.bvid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty, !bvid.isEmpty { return "@\(name) · \(bvid)" }
            if !name.isEmpty { return "@\(name)" }
            return bvid.isEmpty ? "哔哩哔哩视频" : bvid
        }
    }

    var previewSummary: String {
        switch self {
        case .dynamic(let target): return target.summary
        case .video(let target): return target.title
        }
    }

    var previewThumbnailURL: URL? {
        switch self {
        case .dynamic(let target): return target.thumbnailURL
        case .video(let target): return target.coverURL
        }
    }

    var shareURL: URL? {
        switch self {
        case .dynamic(let target):
            return target.shareURL ?? URL(string: "https://t.bilibili.com/\(target.dynamicID)")
        case .video(let target):
            if let shareURL = target.shareURL { return shareURL }
            if let bvid = target.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty {
                return URL(string: "https://www.bilibili.com/video/\(bvid)")
            }
            return target.aid > 0 ? URL(string: "https://www.bilibili.com/video/av\(target.aid)") : nil
        }
    }

    var refererURLString: String {
        switch self {
        case .dynamic(let target):
            return "https://t.bilibili.com/\(target.dynamicID)"
        case .video(let target):
            if let bvid = target.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty {
                return "https://www.bilibili.com/video/\(bvid)"
            }
            return "https://www.bilibili.com/"
        }
    }

    var canComment: Bool {
        switch self {
        case .dynamic(let target): return target.canComment
        case .video(let target): return target.canComment
        }
    }

    var commentDestination: (oid: String, type: Int)? {
        switch self {
        case .dynamic(let target):
            guard let oid = target.commentOID?.trimmingCharacters(in: .whitespacesAndNewlines), !oid.isEmpty,
                let type = target.commentType, type > 0
            else { return nil }
            return (oid, type)
        case .video(let target):
            guard target.aid > 0 else { return nil }
            return (String(target.aid), 1)
        }
    }

    static func dynamic(from item: DynamicFeedItem) -> BiliRepostTarget {
        let isAlreadyForward = item.isForward || item.original != nil
        let forwarderName = item.author?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let forwarderText = item.displayText?.trimmingCharacters(in: .whitespacesAndNewlines)

        let previewAuthor: String?
        let previewSummary: String
        let kindBadge: String
        let thumbString: String?

        if isAlreadyForward, let orig = item.original {
            previewAuthor = orig.author?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let archive = orig.archive, let title = archive.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                previewSummary = title
                kindBadge = "源视频"
                thumbString = archive.cover
            } else if let pgc = orig.pgc, !pgc.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previewSummary = pgc.title.trimmingCharacters(in: .whitespacesAndNewlines)
                kindBadge = "源番剧"
                thumbString = pgc.cover
            } else if let article = Self.resolvedArticle(
                type: orig.type, idStr: orig.idStr, modules: orig.modules),
                !article.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                previewSummary = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
                kindBadge = "源专栏"
                thumbString = article.cover
            } else if let live = orig.live, let title = live.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                previewSummary = title
                kindBadge = "源直播"
                thumbString = live.cover
            } else {
                let text = orig.displayText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                previewSummary = text.isEmpty ? "原动态内容" : text
                kindBadge = orig.imageItems.isEmpty ? "源动态" : "源图文"
                thumbString = orig.imageItems.first?.url
            }
        } else {
            previewAuthor = forwarderName
            if let archive = item.archive, let title = archive.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                previewSummary = title
                kindBadge = "视频动态"
                thumbString = archive.cover
            } else if let pgc = item.pgc, !pgc.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previewSummary = pgc.title.trimmingCharacters(in: .whitespacesAndNewlines)
                kindBadge = "番剧动态"
                thumbString = pgc.cover
            } else if let article = Self.resolvedArticle(
                type: item.type, idStr: item.idStr, modules: item.modules),
                !article.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                previewSummary = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
                kindBadge = "专栏动态"
                thumbString = article.cover
            } else if let live = item.live, let title = live.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                previewSummary = title
                kindBadge = "直播动态"
                thumbString = live.cover
            } else {
                let text = forwarderText ?? ""
                previewSummary = text.isEmpty ? "动态内容" : text
                kindBadge = item.imageItems.isEmpty ? "动态" : "图文动态"
                thumbString = item.imageItems.first?.url
            }
        }

        let normalizedThumb = thumbString?.normalizedBiliURL()
        let shareURL = URL(string: "https://t.bilibili.com/\(item.idStr)")
        return .dynamic(
            DynamicRepostDynamicTarget(
                dynamicID: item.idStr,
                authorName: previewAuthor,
                summary: previewSummary,
                kindBadge: kindBadge,
                thumbnailURL: normalizedThumb.flatMap(URL.init(string:)),
                shareURL: shareURL,
                isAlreadyForward: isAlreadyForward,
                forwarderName: forwarderName,
                forwarderText: forwarderText,
                commentOID: item.commentOID,
                commentType: item.commentType
            )
        )
    }

    private static func resolvedArticle(
        type: String?,
        idStr: String,
        modules: DynamicModules?
    ) -> DynamicArticle? {
        if let article = modules?.moduleDynamic?.major?.article { return article }
        guard type == "DYNAMIC_TYPE_ARTICLE", let opus = modules?.moduleDynamic?.major?.opus else { return nil }
        return DynamicArticle(opus: opus, dynamicID: idStr)
    }

    static func video(
        aid: Int,
        bvid: String?,
        title: String,
        authorName: String?,
        coverURLString: String?,
        shareURL: URL? = nil
    ) -> BiliRepostTarget? {
        guard aid > 0 else { return nil }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCover = coverURLString?.normalizedBiliURL()
        return .video(
            DynamicRepostVideoTarget(
                aid: aid,
                bvid: bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
                title: trimmedTitle.isEmpty ? "哔哩哔哩视频" : trimmedTitle,
                authorName: authorName?.trimmingCharacters(in: .whitespacesAndNewlines),
                coverURL: normalizedCover.flatMap(URL.init(string:)),
                shareURL: shareURL
            )
        )
    }
}

nonisolated struct DynamicCreateContentNode: Encodable, Equatable, Sendable {
    let rawText: String
    let type: Int
    let bizID: String

    enum CodingKeys: String, CodingKey {
        case rawText = "raw_text"
        case type
        case bizID = "biz_id"
    }
}

nonisolated struct DynamicCreateContentBody: Encodable, Equatable, Sendable {
    let contents: [DynamicCreateContentNode]
}

nonisolated struct DynamicCreateDynReqBody: Encodable, Equatable, Sendable {
    let content: DynamicCreateContentBody
    let scene: Int
}

nonisolated struct DynamicCreateWebRepostRevID: Encodable, Equatable, Sendable {
    let dynType: Int
    let rid: Int

    enum CodingKeys: String, CodingKey {
        case dynType = "dyn_type"
        case rid
    }
}

nonisolated struct DynamicCreateWebRepostSrc: Encodable, Equatable, Sendable {
    let dynIDStr: String?
    let revsID: DynamicCreateWebRepostRevID?

    enum CodingKeys: String, CodingKey {
        case dynIDStr = "dyn_id_str"
        case revsID = "revs_id"
    }
}

nonisolated struct DynamicCreateRepostRequestBody: Encodable, Equatable, Sendable {
    let dynReq: DynamicCreateDynReqBody
    let webRepostSrc: DynamicCreateWebRepostSrc

    enum CodingKeys: String, CodingKey {
        case dynReq = "dyn_req"
        case webRepostSrc = "web_repost_src"
    }
}

nonisolated struct DynamicCreateRepostResponseData: Decodable, Equatable, Sendable {
    let dynIDStr: String?

    enum CodingKeys: String, CodingKey {
        case dynIDStr = "dyn_id_str"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dynIDStr = c.lossyStr(.dynIDStr)
    }
}

nonisolated struct DynamicRepostExecutionResult: Equatable, Sendable {
    let createdDynamicID: String?
    let alsoCommentSucceeded: Bool?
    let alsoCommentErrorMessage: String?

    var toastMessage: String {
        switch alsoCommentSucceeded {
        case .none:
            return "已转发到动态"
        case .some(true):
            return "已转发到动态并发表评论"
        case .some(false):
            return "已转发到动态，但同时评论失败"
        }
    }
}

nonisolated enum DynamicRepostComposerPolicy {
    static let maxCharacterCount = 233
    static let defaultEmptyRepostFallbackText = "转发动态"
    static let dynamicRepostScene = 4
    static let videoRepostScene = 5
    static let videoArchiveDynType = 8

    static func initialPrefillText(for target: BiliRepostTarget) -> String {
        guard case .dynamic(let dyn) = target, dyn.isAlreadyForward else { return "" }
        let name = dyn.forwarderName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = dyn.forwarderText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return "" }
        if text.isEmpty {
            return "// @\(name): "
        }
        return "// @\(name): \(text)"
    }

    static func shouldPlaceCursorAtStart(for prefillText: String) -> Bool {
        !prefillText.isEmpty
    }

    static func normalizedCommentMessage(from rawText: String) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func canEnableAlsoComment(target: BiliRepostTarget, rawText: String) -> Bool {
        target.canComment && normalizedCommentMessage(from: rawText) != nil
    }

    static func isWithinCharacterLimit(_ rawText: String) -> Bool {
        rawText.count <= maxCharacterCount
    }

    static func buildCreateDynRequestBody(
        target: BiliRepostTarget,
        rawText: String
    ) throws -> DynamicCreateRepostRequestBody {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rawText.count <= maxCharacterCount else {
            throw BiliAPIError.api(code: -1, message: "转发文案不能超过 \(maxCharacterCount) 字")
        }
        let resolvedText = trimmed.isEmpty ? defaultEmptyRepostFallbackText : trimmed
        let contentBody = DynamicCreateContentBody(
            contents: [DynamicCreateContentNode(rawText: resolvedText, type: 1, bizID: "")])

        switch target {
        case .dynamic(let dyn):
            let normalizedID = dyn.dynamicID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedID.isEmpty else { throw BiliAPIError.missingPayload }
            return DynamicCreateRepostRequestBody(
                dynReq: DynamicCreateDynReqBody(content: contentBody, scene: dynamicRepostScene),
                webRepostSrc: DynamicCreateWebRepostSrc(dynIDStr: normalizedID, revsID: nil)
            )
        case .video(let video):
            guard video.aid > 0 else { throw BiliAPIError.missingPayload }
            return DynamicCreateRepostRequestBody(
                dynReq: DynamicCreateDynReqBody(content: contentBody, scene: videoRepostScene),
                webRepostSrc: DynamicCreateWebRepostSrc(
                    dynIDStr: nil,
                    revsID: DynamicCreateWebRepostRevID(dynType: videoArchiveDynType, rid: video.aid))
            )
        }
    }

    static func friendlyErrorMessage(code: Int, fallback: String) -> String {
        switch code {
        case -101:
            return "请先登录账号后再转发"
        case -111:
            return "登录态校验失效，请重新登录后再试"
        case 4101131:
            return "转发内容不能为空"
        case 4101147, 4101148:
            return "转发过于频繁，请稍后再试"
        case 4101151, 4101152:
            return "该内容暂不支持转发或已被删除"
        default:
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "转发失败（错误码 \(code)）" : trimmed
        }
    }
}

nonisolated struct DynamicRemoveRequestBody: Encodable, Equatable, Sendable {
    let dynIDStr: String
    let dynType: Int?
    let ridStr: String?

    enum CodingKeys: String, CodingKey {
        case dynIDStr = "dyn_id_str"
        case dynType = "dyn_type"
        case ridStr = "rid_str"
    }
}

nonisolated enum DynamicDeletionPolicy {
    static func isOwnedByCurrentUser(authorMID: Int?, currentUserMID: Int?, isLoggedIn: Bool) -> Bool {
        guard isLoggedIn, let authorMID, authorMID > 0, let currentUserMID, currentUserMID > 0 else {
            return false
        }
        return authorMID == currentUserMID
    }

    static func resolveDynType(from typeString: String?) -> Int? {
        guard let normalized = typeString?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            !normalized.isEmpty
        else { return nil }
        switch normalized {
        case "DYNAMIC_TYPE_FORWARD": return 1
        case "DYNAMIC_TYPE_DRAW": return 2
        case "DYNAMIC_TYPE_WORD": return 4
        case "DYNAMIC_TYPE_AV": return 8
        case "DYNAMIC_TYPE_ARTICLE": return 64
        case "DYNAMIC_TYPE_MUSIC": return 256
        case "DYNAMIC_TYPE_PGC", "DYNAMIC_TYPE_PGC_UNION": return 512
        case "DYNAMIC_TYPE_COMMON_SQUARE", "DYNAMIC_TYPE_COMMON_VERTICAL": return 2048
        case "DYNAMIC_TYPE_LIVE": return 4200
        case "DYNAMIC_TYPE_LIVE_RCMD": return 4308
        default: return nil
        }
    }

    static func buildRemoveRequestBody(
        dynamicID: String,
        type: String? = nil,
        ridStr: String? = nil
    ) throws -> DynamicRemoveRequestBody {
        let normalizedID = dynamicID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { throw BiliAPIError.missingPayload }
        let normalizedRID = ridStr?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRID = (normalizedRID?.isEmpty == false) ? normalizedRID : normalizedID
        return DynamicRemoveRequestBody(
            dynIDStr: normalizedID,
            dynType: resolveDynType(from: type),
            ridStr: effectiveRID
        )
    }

    static func friendlyDeleteErrorMessage(code: Int, fallback: String) -> String {
        switch code {
        case -101:
            return "请先登录账号后再删除"
        case -111:
            return "登录态校验失效，请重新登录后再试"
        case 4101001:
            return "动态参数异常，请刷新后重试"
        case 4101144:
            return "只能删除自己发布的动态"
        default:
            let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "删除失败（错误码 \(code)）" : trimmed
        }
    }
}

extension Notification.Name {
    nonisolated static let biliDynamicDidDelete = Notification.Name("cc.bili.dynamic.didDelete")
}

nonisolated enum DynamicMutationBroadcast {
    static let dynamicIDUserInfoKey = "dynamicID"

    @MainActor static func postDeleted(dynamicID: String) {
        let normalized = dynamicID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        NotificationCenter.default.post(
            name: .biliDynamicDidDelete,
            object: nil,
            userInfo: [dynamicIDUserInfoKey: normalized]
        )
    }

    static func deletedDynamicID(from notification: Notification) -> String? {
        guard notification.name == .biliDynamicDidDelete,
            let raw = notification.userInfo?[dynamicIDUserInfoKey] as? String
        else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
