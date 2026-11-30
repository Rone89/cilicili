import Foundation

/// 评论分页 gRPC 通道（PiliPlus 同款）。
///
/// 网页版 `/x/v2/reply/main` 对短时连续翻页风控严格（-352 高发）；App 侧
/// `bilibili.main.community.reply.v1.Reply/MainList` 走 gRPC 通道，不受该网页
/// 限流约束。报文按 PiliPlus 生成的 proto 字段号手写编解码（复用听视频功能的
/// `BiliProtoWriter/Reader` 基建），解码结果映射回现有 `CommentPage` 的 JSON
/// 结构，UI 层完全不用改。任何失败由调用方回退网页接口。
nonisolated enum BiliReplyMainListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/MainList"
    static let pageSize = 20

    enum CodecError: LocalizedError {
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                return "评论 gRPC 接口返回了无法识别的数据"
            }
        }
    }

    // MARK: 请求

    /// MainListReq: 1 oid, 2 type, 6 rpid, 9 mode(2=time 3=hot), 10 pagination(FeedPagination)
    static func encodeRequest(
        oid: Int,
        type: Int,
        sort: CommentSort,
        offset: String?,
        rpid: Int? = nil
    ) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        if let rpid, rpid > 0 {
            request.appendVarint(field: 6, value: UInt64(rpid))
        }
        request.appendVarint(field: 9, value: sort == .time ? 2 : 3)
        request.appendMessage(field: 10) { pagination in
            pagination.appendVarint(field: 1, value: UInt64(pageSize))
            let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !normalizedOffset.isEmpty {
                pagination.appendString(field: 2, value: normalizedOffset)
            }
        }
        return request.data
    }

    // MARK: 响应

    /// MainListReply: 1 CursorReply, 2 replies, 3 SubjectControl, 4 upTop,
    /// 5 adminTop, 6 voteTop, 14 topReplies, 20 FeedPaginationReply, 27 MixedCard。
    /// 直接构造 Swift `CommentPage` / `Comment` 值类型，避免中间字典与 JSON 往返开销，
    /// 并完整解析 `Content.urls`（商品标记与跳转链接）、`at_name_to_mid`、`members`、
    /// `Picture` 浮点尺寸与 `SubjectControl`（禁评/提示/总数）。
    static func decodePage(_ data: Data) throws -> CommentPage {
        var reader = BiliProtoReader(data: data)
        var replies: [Comment] = []
        var topReplies: [Comment] = []
        var cursorNext = ""
        var cursorIsEnd = false
        var subjectControl: CommentSubjectControl?
        var nextOffset = ""
        var foldCard: CommentFoldCard?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                (cursorNext, cursorIsEnd) = try decodeCursorReply(reader.readLengthDelimited())
            case (2, .lengthDelimited):
                replies.append(try decodeReply(reader.readLengthDelimited(), forcedPinned: false))
            case (3, .lengthDelimited):
                subjectControl = try decodeSubjectControl(reader.readLengthDelimited())
            case (4, .lengthDelimited),
                 (5, .lengthDelimited),
                 (6, .lengthDelimited),
                 (14, .lengthDelimited):
                topReplies.append(try decodeReply(reader.readLengthDelimited(), forcedPinned: true))
            case (20, .lengthDelimited):
                nextOffset = try decodeFeedPaginationReplyOffset(reader.readLengthDelimited())
            case (27, .lengthDelimited):
                if foldCard == nil {
                    foldCard = try decodeFoldCardFromMixedCard(reader.readLengthDelimited())
                } else {
                    _ = try reader.readLengthDelimited()
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        let cursor = CommentCursor(
            next: cursorNext,
            nextOffset: nextOffset,
            isEnd: cursorIsEnd
        )
        let pagination: CommentReplyPagination? = {
            guard let count = subjectControl?.count, count >= 0 else { return nil }
            return CommentReplyPagination(num: nil, size: nil, count: count)
        }()

        return CommentPage(
            replies: replies,
            topReplies: topReplies,
            root: nil,
            cursor: cursor,
            page: pagination,
            subjectControl: subjectControl,
            foldCard: foldCard
        )
    }

    static func decodeCursorReply(_ bytes: [UInt8]) throws -> (next: String, isEnd: Bool) {
        var cursor = BiliProtoReader(bytes: bytes)
        var cursorNext = ""
        var cursorIsEnd = false
        while !cursor.isAtEnd {
            let cursorKey = try cursor.readKey()
            switch (cursorKey.field, cursorKey.wire) {
            case (1, .varint):
                cursorNext = String(try cursor.readVarint())
            case (1, .lengthDelimited):
                cursorNext = try cursor.readString()
            case (4, .varint):
                cursorIsEnd = try cursor.readVarint() != 0
            default:
                try cursor.skipField(wire: cursorKey.wire)
            }
        }
        return (cursorNext, cursorIsEnd)
    }

    static func decodeFeedPaginationReplyOffset(_ bytes: [UInt8]) throws -> String {
        var pagination = BiliProtoReader(bytes: bytes)
        var nextOffset = ""
        while !pagination.isAtEnd {
            let paginationKey = try pagination.readKey()
            switch (paginationKey.field, paginationKey.wire) {
            case (1, .lengthDelimited):
                nextOffset = try pagination.readString()
            default:
                try pagination.skipField(wire: paginationKey.wire)
            }
        }
        return nextOffset
    }

    /// MixedCard: 1 type(2=FOLD), 5 fold(FoldCard: 1 bottomText, 2 foldPagination FeedPagination)
    static func decodeFoldCardFromMixedCard(_ bytes: [UInt8]) throws -> CommentFoldCard? {
        var card = BiliProtoReader(bytes: bytes)
        var cardType = 0
        var foldBytes: [UInt8]?
        while !card.isAtEnd {
            let cardKey = try card.readKey()
            switch (cardKey.field, cardKey.wire) {
            case (1, .varint):
                cardType = Int(Int64(bitPattern: try card.readVarint()))
            case (5, .lengthDelimited):
                foldBytes = try card.readLengthDelimited()
            default:
                try card.skipField(wire: cardKey.wire)
            }
        }
        guard cardType == 2, let foldBytes else { return nil }
        return try decodeFoldCard(foldBytes)
    }

    private static func decodeFoldCard(_ bytes: [UInt8]) throws -> CommentFoldCard? {
        var fold = BiliProtoReader(bytes: bytes)
        var bottomText = ""
        var pageSize: Int?
        var offset = ""
        while !fold.isAtEnd {
            let foldKey = try fold.readKey()
            switch (foldKey.field, foldKey.wire) {
            case (1, .lengthDelimited):
                bottomText = try fold.readString().trimmingCharacters(in: .whitespacesAndNewlines)
            case (2, .lengthDelimited):
                var pagination = BiliProtoReader(bytes: try fold.readLengthDelimited())
                while !pagination.isAtEnd {
                    let paginationKey = try pagination.readKey()
                    switch (paginationKey.field, paginationKey.wire) {
                    case (1, .varint):
                        let size = Int(Int64(bitPattern: try pagination.readVarint()))
                        if size > 0 { pageSize = size }
                    case (2, .lengthDelimited):
                        offset = try pagination.readString().trimmingCharacters(in: .whitespacesAndNewlines)
                    default:
                        try pagination.skipField(wire: paginationKey.wire)
                    }
                }
            default:
                try fold.skipField(wire: foldKey.wire)
            }
        }
        guard !offset.isEmpty else { return nil }
        return CommentFoldCard(
            bottomText: bottomText.isEmpty ? "展开被折叠的评论" : bottomText,
            pageSize: pageSize,
            offset: offset
        )
    }

    /// SubjectControl: 1 upMid, 13 inputDisable, 14 rootText, 16 count, 17 title。
    static func decodeSubjectControl(_ bytes: [UInt8]) throws -> CommentSubjectControl {
        var reader = BiliProtoReader(bytes: bytes)
        var upMid: Int?
        var inputDisable = false
        var rootText: String?
        var count: Int?
        var title: String?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint):
                let raw = Int64(bitPattern: try reader.readVarint())
                if raw > 0 { upMid = Int(raw) }
            case (13, .varint):
                inputDisable = try reader.readVarint() != 0
            case (14, .lengthDelimited):
                let text = try reader.readString().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { rootText = text }
            case (16, .varint):
                let raw = Int64(bitPattern: try reader.readVarint())
                if raw >= 0 { count = Int(raw) }
            case (17, .lengthDelimited):
                let text = try reader.readString().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { title = text }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        return CommentSubjectControl(
            upMid: upMid,
            inputDisable: inputDisable,
            rootText: rootText,
            title: title,
            count: count
        )
    }

    /// ReplyInfo: 1 replies, 2 id, 5 mid, 6 root, 7 parent, 8 dialog, 9 like,
    /// 10 ctime, 11 count, 12 content, 13 member,
    /// 14 replyControl(1 action, 2 upLike, 3 upReply, 12 isUpTop, 13 isAdminTop, 14 isVoteTop,
    /// 18 isNote, 19 cardLabels, 27 isNoteV2, 30 voteOption, 37 translationSwitch)。
    static func decodeReply(_ bytes: [UInt8], forcedPinned: Bool) throws -> Comment {
        var reader = BiliProtoReader(bytes: bytes)
        var nested: [Comment] = []
        var rpid = 0
        var fallbackMID: Int?
        var rootID: Int?
        var parentID: Int?
        var dialogID: Int?
        var like: Int?
        var ctime: Int?
        var replyCount: Int?
        var content: CommentContent?
        var member: CommentMember?
        var likeState: Int?
        var upLike = false
        var upReply = false
        var isUpTop = false
        var isAdminTop = false
        var isVoteTop = false
        var isNote = false
        var cardLabels: [CommentCardLabel] = []
        var voteOption: CommentVoteOption?
        var translationSwitch: CommentTranslationSwitch = .unspecified

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                nested.append(try decodeReply(reader.readLengthDelimited(), forcedPinned: false))
            case (2, .varint):
                rpid = Int(Int64(bitPattern: try reader.readVarint()))
            case (5, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { fallbackMID = raw }
            case (6, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { rootID = raw }
            case (7, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { parentID = raw }
            case (8, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { dialogID = raw }
            case (9, .varint):
                like = Int(Int64(bitPattern: try reader.readVarint()))
            case (10, .varint):
                ctime = Int(Int64(bitPattern: try reader.readVarint()))
            case (11, .varint):
                replyCount = Int(Int64(bitPattern: try reader.readVarint()))
            case (12, .lengthDelimited):
                content = try decodeContent(reader.readLengthDelimited())
            case (13, .lengthDelimited):
                member = try decodeMember(reader.readLengthDelimited())
            case (14, .lengthDelimited):
                var control = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !control.isAtEnd {
                    let controlKey = try control.readKey()
                    switch (controlKey.field, controlKey.wire) {
                    case (1, .varint):
                        let action = Int(Int64(bitPattern: try control.readVarint()))
                        if action != 0 { likeState = action }
                    case (2, .varint):
                        upLike = try control.readVarint() != 0
                    case (3, .varint):
                        upReply = try control.readVarint() != 0
                    case (12, .varint):
                        isUpTop = try control.readVarint() != 0
                    case (13, .varint):
                        isAdminTop = try control.readVarint() != 0
                    case (14, .varint):
                        isVoteTop = try control.readVarint() != 0
                    case (18, .varint), (27, .varint):
                        if try control.readVarint() != 0 {
                            isNote = true
                        }
                    case (19, .lengthDelimited):
                        if let label = try decodeCardLabel(control.readLengthDelimited()) {
                            cardLabels.append(label)
                        }
                    case (30, .lengthDelimited):
                        voteOption = try decodeVoteOption(control.readLengthDelimited())
                    case (37, .varint):
                        let raw = Int(Int64(bitPattern: try control.readVarint()))
                        translationSwitch = CommentTranslationSwitch(rawValue: raw) ?? .unspecified
                    default:
                        try control.skipField(wire: controlKey.wire)
                    }
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        if member == nil, let fallbackMID {
            member = CommentMember(mid: String(fallbackMID), uname: nil, avatar: nil, levelInfo: nil)
        } else if let existing = member, existing.mid == nil, let fallbackMID {
            member = CommentMember(
                mid: String(fallbackMID),
                uname: existing.uname,
                avatar: existing.avatar,
                levelInfo: existing.levelInfo,
                isSeniorMember: existing.isSeniorMember,
                vipType: existing.vipType,
                vipStatus: existing.vipStatus,
                nicknameColor: existing.nicknameColor
            )
        }

        return Comment(
            rpid: rpid,
            rootID: rootID,
            parentID: parentID,
            dialogID: dialogID,
            member: member,
            content: content,
            like: like,
            ctime: ctime,
            replies: nested,
            replyCount: replyCount,
            likeState: likeState,
            isPinned: forcedPinned || isUpTop || isAdminTop || isVoteTop,
            isUpLiked: upLike,
            isUpReplied: upReply,
            translationSwitch: translationSwitch,
            cardLabels: cardLabels,
            voteOption: voteOption,
            isNote: isNote
        )
    }

    /// Content: 1 message, 2 members(map<string, Member>), 3 emotes(map<string, Emote>),
    /// 4 topics(map<string, Topic>), 5 urls(map<string, Url>), 6 vote(Vote),
    /// 7 atNameToMid(map<string, Int64>), 8 richText(RichText), 9 pictures。
    static func decodeContent(_ bytes: [UInt8]) throws -> CommentContent {
        var reader = BiliProtoReader(bytes: bytes)
        var message: String?
        var emotes: [String: CommentEmote] = [:]
        var pictures: [DynamicImageItem] = []
        var mentions: [BiliMention] = []
        var seenMentionKeys = Set<String>()
        var urlEntries: [String: DynamicJSONValue] = [:]
        var topics: [String: CommentTopic] = [:]
        var vote: CommentVoteRef?
        var richNote: CommentRichNote?
        var hasGoodsMetadata = false

        func appendMention(_ mention: BiliMention?) {
            guard let mention else { return }
            let key = "\(mention.text.lowercased())|\(mention.mid ?? 0)"
            guard seenMentionKeys.insert(key).inserted else { return }
            mentions.append(mention)
        }

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                message = try reader.readString()
            case (2, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var memberKey = ""
                var memberValue: CommentMember?
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .lengthDelimited):
                        memberKey = try entry.readString()
                    case (2, .lengthDelimited):
                        memberValue = try decodeMember(entry.readLengthDelimited())
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                let mid = memberValue?.mid.flatMap(Int.init)
                let name = memberValue?.uname ?? memberKey
                if !name.isEmpty {
                    appendMention(BiliMention(text: name, mid: mid))
                }
            case (3, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var emoteKey = ""
                var emoteValue: CommentEmote?
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .lengthDelimited):
                        emoteKey = try entry.readString()
                    case (2, .lengthDelimited):
                        emoteValue = try decodeEmote(entry.readLengthDelimited())
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                if !emoteKey.isEmpty, let emoteValue {
                    emotes[emoteKey] = emoteValue
                }
            case (4, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var topicKey = ""
                var topicValue: CommentTopic?
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .lengthDelimited):
                        topicKey = try entry.readString()
                    case (2, .lengthDelimited):
                        topicValue = try decodeTopic(title: topicKey, bytes: entry.readLengthDelimited())
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                if !topicKey.isEmpty {
                    topics[topicKey] = topicValue ?? CommentTopic(title: topicKey, link: nil, id: nil)
                }
            case (5, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var urlKey = ""
                var decodedURL: DecodedReplyURL?
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .lengthDelimited):
                        urlKey = try entry.readString()
                    case (2, .lengthDelimited):
                        decodedURL = try decodeURL(entry.readLengthDelimited())
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                if !urlKey.isEmpty {
                    if decodedURL?.isGoods == true
                        || BiliContentFilter.isGoodsText(urlKey)
                        || (decodedURL?.pcURL.map(BiliContentFilter.isGoodsText) == true)
                        || (decodedURL?.appURLSchema.map(BiliContentFilter.isGoodsText) == true) {
                        hasGoodsMetadata = true
                    }
                    if let decodedURL {
                        urlEntries[urlKey] = decodedURL.asDynamicJSONValue()
                    }
                }
            case (6, .lengthDelimited):
                vote = try decodeVote(bytes: reader.readLengthDelimited())
            case (7, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var atName = ""
                var atMID = 0
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .lengthDelimited):
                        atName = try entry.readString()
                    case (2, .varint):
                        atMID = Int(Int64(bitPattern: try entry.readVarint()))
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                if !atName.isEmpty, atMID > 0 {
                    appendMention(BiliMention(text: atName, mid: atMID))
                }
            case (8, .lengthDelimited):
                richNote = try decodeRichNote(reader.readLengthDelimited())
            case (9, .lengthDelimited):
                if let picture = try decodePicture(reader.readLengthDelimited()) {
                    pictures.append(picture)
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        let jumpURLs: DynamicJSONValue? = urlEntries.isEmpty ? nil : .object(urlEntries)
        return CommentContent(
            message: message,
            emotes: emotes,
            pictures: pictures,
            jumpURLs: jumpURLs,
            mentions: mentions,
            topics: topics,
            vote: vote,
            richNote: richNote,
            hasGoodsMetadata: hasGoodsMetadata
        )
    }

    private static func decodeTopic(title: String, bytes: [UInt8]) throws -> CommentTopic {
        var reader = BiliProtoReader(bytes: bytes)
        var link: String?
        var id: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                let value = try reader.readString()
                if !value.isEmpty { link = value }
            case (2, .varint):
                let value = Int(Int64(bitPattern: try reader.readVarint()))
                if value > 0 { id = value }
            default:
                try reader.skipField(wire: key.wire)
            }
        }
        return CommentTopic(title: title, link: link, id: id)
    }

    private static func decodeVote(bytes: [UInt8]) throws -> CommentVoteRef? {
        var reader = BiliProtoReader(bytes: bytes)
        var id = 0
        var title = ""
        var count: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint):
                id = Int(Int64(bitPattern: try reader.readVarint()))
            case (2, .lengthDelimited):
                title = try reader.readString()
            case (3, .varint):
                count = Int(Int64(bitPattern: try reader.readVarint()))
            default:
                try reader.skipField(wire: key.wire)
            }
        }
        guard id > 0 || !title.isEmpty else { return nil }
        return CommentVoteRef(id: id, title: title, count: count)
    }

    private static func decodeRichNote(_ bytes: [UInt8]) throws -> CommentRichNote? {
        var reader = BiliProtoReader(bytes: bytes)
        var summary: String?
        var clickURL: String?
        var opusID: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var note = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !note.isAtEnd {
                    let noteKey = try note.readKey()
                    switch (noteKey.field, noteKey.wire) {
                    case (1, .lengthDelimited):
                        let value = try note.readString()
                        if !value.isEmpty { summary = value }
                    case (3, .lengthDelimited):
                        let value = try note.readString()
                        if !value.isEmpty { clickURL = value }
                    default:
                        try note.skipField(wire: noteKey.wire)
                    }
                }
            case (2, .lengthDelimited):
                var opus = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !opus.isAtEnd {
                    let opusKey = try opus.readKey()
                    switch (opusKey.field, opusKey.wire) {
                    case (1, .varint):
                        let raw = Int(Int64(bitPattern: try opus.readVarint()))
                        if raw > 0 { opusID = raw }
                    default:
                        try opus.skipField(wire: opusKey.wire)
                    }
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }
        guard summary != nil || clickURL != nil || opusID != nil else { return nil }
        return CommentRichNote(summary: summary, clickURL: clickURL, opusID: opusID)
    }

    private static func decodeCardLabel(_ bytes: [UInt8]) throws -> CommentCardLabel? {
        var reader = BiliProtoReader(bytes: bytes)
        var textContent = ""
        var jumpURL: String?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                textContent = try reader.readString()
            case (11, .lengthDelimited):
                let value = try reader.readString()
                if !value.isEmpty { jumpURL = value }
            default:
                try reader.skipField(wire: key.wire)
            }
        }
        guard !textContent.isEmpty else { return nil }
        return CommentCardLabel(textContent: textContent, jumpURL: jumpURL)
    }

    private static func decodeVoteOption(_ bytes: [UInt8]) throws -> CommentVoteOption? {
        var reader = BiliProtoReader(bytes: bytes)
        var labelKind: CommentVoteOption.LabelKind = .unspecified
        var desc = ""
        var idx: Int?
        var voteID: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                labelKind = CommentVoteOption.LabelKind(rawValue: raw) ?? .unspecified
            case (2, .lengthDelimited):
                desc = try reader.readString()
            case (3, .varint):
                idx = Int(Int64(bitPattern: try reader.readVarint()))
            case (4, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { voteID = raw }
            default:
                try reader.skipField(wire: key.wire)
            }
        }
        guard !desc.isEmpty else { return nil }
        return CommentVoteOption(labelKind: labelKind, desc: desc, idx: idx, voteID: voteID)
    }

    private struct DecodedReplyURL {
        let title: String?
        let appURLSchema: String?
        let pcURL: String?
        let isGoods: Bool
        let isWordSearch: Bool

        func asDynamicJSONValue() -> DynamicJSONValue {
            var object: [String: DynamicJSONValue] = [:]
            if let title, !title.isEmpty { object["title"] = .string(title) }
            if let appURLSchema, !appURLSchema.isEmpty { object["app_url_schema"] = .string(appURLSchema) }
            if let pcURL, !pcURL.isEmpty { object["pc_url"] = .string(pcURL) }
            if isGoods { object["goods_cm_control"] = .number("1") }
            if isWordSearch { object["is_word_search"] = .bool(true) }
            return .object(object)
        }
    }

    /// Url: 1 title, 4 appUrlSchema, 10 extra(Url_Extra), 13 pcUrl。
    /// Url_Extra: 1 goodsItemId, 2 goodsPrefetchedCache, 4 isWordSearch, 5 goodsCmControl。
    private static func decodeURL(_ bytes: [UInt8]) throws -> DecodedReplyURL {
        var reader = BiliProtoReader(bytes: bytes)
        var title: String?
        var appURLSchema: String?
        var pcURL: String?
        var isGoods = false
        var isWordSearch = false

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                title = try reader.readString()
            case (4, .lengthDelimited):
                appURLSchema = try reader.readString()
            case (10, .lengthDelimited):
                var extra = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !extra.isAtEnd {
                    let extraKey = try extra.readKey()
                    switch (extraKey.field, extraKey.wire) {
                    case (1, .varint):
                        if Int64(bitPattern: try extra.readVarint()) > 0 {
                            isGoods = true
                        }
                    case (2, .lengthDelimited):
                        if !(try extra.readString()).isEmpty {
                            isGoods = true
                        }
                    case (4, .varint):
                        isWordSearch = try extra.readVarint() != 0
                    case (5, .varint):
                        if Int64(bitPattern: try extra.readVarint()) == 1 {
                            isGoods = true
                        }
                    default:
                        try extra.skipField(wire: extraKey.wire)
                    }
                }
            case (13, .lengthDelimited):
                pcURL = try reader.readString()
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        return DecodedReplyURL(
            title: title,
            appURLSchema: appURLSchema,
            pcURL: pcURL,
            isGoods: isGoods,
            isWordSearch: isWordSearch
        )
    }

    /// Emote: 1 size, 2 url, 3 jumpUrl, 4 jumpTitle, 7 gifUrl, 8 text, 9 webpUrl。
    private static func decodeEmote(_ bytes: [UInt8]) throws -> CommentEmote {
        var reader = BiliProtoReader(bytes: bytes)
        var size: Int?
        var url: String?
        var jumpURL: String?
        var jumpTitle: String?
        var gifURL: String?
        var text: String?
        var webpURL: String?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint):
                let raw = Int(Int64(bitPattern: try reader.readVarint()))
                if raw > 0 { size = raw }
            case (2, .lengthDelimited):
                url = try reader.readString()
            case (3, .lengthDelimited):
                let value = try reader.readString()
                if !value.isEmpty { jumpURL = value }
            case (4, .lengthDelimited):
                let value = try reader.readString()
                if !value.isEmpty { jumpTitle = value }
            case (7, .lengthDelimited):
                gifURL = try reader.readString()
            case (8, .lengthDelimited):
                text = try reader.readString()
            case (9, .lengthDelimited):
                webpURL = try reader.readString()
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        return CommentEmote(
            text: text,
            url: url ?? webpURL,
            gifURL: gifURL,
            webpURL: webpURL,
            size: size,
            jumpURL: jumpURL,
            jumpTitle: jumpTitle
        )
    }

    /// Picture: 1 imgSrc, 2 imgWidth(double/varint), 3 imgHeight(double/varint), 4 imgSize(double/varint)。
    private static func decodePicture(_ bytes: [UInt8]) throws -> DynamicImageItem? {
        var reader = BiliProtoReader(bytes: bytes)
        var src = ""
        var width: Int?
        var height: Int?
        var size: Double?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                src = try reader.readString()
            case (2, .fixed64):
                let value = try reader.readDouble()
                if value.isFinite, value > 0 { width = Int(value.rounded()) }
            case (2, .varint):
                let value = Int(Int64(bitPattern: try reader.readVarint()))
                if value > 0 { width = value }
            case (3, .fixed64):
                let value = try reader.readDouble()
                if value.isFinite, value > 0 { height = Int(value.rounded()) }
            case (3, .varint):
                let value = Int(Int64(bitPattern: try reader.readVarint()))
                if value > 0 { height = value }
            case (4, .fixed64):
                let value = try reader.readDouble()
                if value.isFinite, value > 0 { size = value }
            case (4, .varint):
                let value = Double(try reader.readVarint())
                if value > 0 { size = value }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        guard !src.isEmpty else { return nil }
        return DynamicImageItem(
            url: src,
            width: width,
            height: height,
            size: size
        )
    }

    /// Member: 1 mid, 2 name, 4 face, 5 level, 7 vipType, 8 vipStatus, 32 isSeniorMember。
    private static func decodeMember(_ bytes: [UInt8]) throws -> CommentMember {
        var reader = BiliProtoReader(bytes: bytes)
        var mid: String?
        var uname: String?
        var avatar: String?
        var level = 0
        var vipType = 0
        var vipStatus = 0
        var isSeniorMember = false

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint):
                let raw = Int64(bitPattern: try reader.readVarint())
                if raw > 0 { mid = String(raw) }
            case (2, .lengthDelimited):
                uname = try reader.readString()
            case (4, .lengthDelimited):
                avatar = try reader.readString()
            case (5, .varint):
                level = Int(Int64(bitPattern: try reader.readVarint()))
            case (7, .varint):
                vipType = Int(Int64(bitPattern: try reader.readVarint()))
            case (8, .varint):
                vipStatus = Int(Int64(bitPattern: try reader.readVarint()))
            case (32, .varint):
                isSeniorMember = Int(Int64(bitPattern: try reader.readVarint())) == 1
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        return CommentMember(
            mid: mid,
            uname: uname,
            avatar: avatar,
            levelInfo: level > 0 ? CommentLevelInfo(currentLevel: level) : nil,
            isSeniorMember: isSeniorMember,
            vipType: vipType,
            vipStatus: vipStatus
        )
    }
}

/// 子评论楼层详情 gRPC 编解码器（DetailListReq / DetailListReply）。
nonisolated enum BiliReplyDetailListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/DetailList"
    static let pageSize = 20

    /// DetailListReq: 1 oid, 2 type, 3 root, 4 rpid, 6 scene(0=REPLY), 7 mode(2=time 3=hot), 8 pagination
    static func encodeRequest(
        oid: Int,
        type: Int,
        root: Int,
        rpid: Int? = nil,
        sort: CommentSort? = nil,
        offset: String? = nil
    ) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendVarint(field: 3, value: UInt64(max(root, 0)))
        if let rpid, rpid > 0 {
            request.appendVarint(field: 4, value: UInt64(rpid))
        }
        request.appendVarint(field: 6, value: 0)
        if let sort {
            request.appendVarint(field: 7, value: sort == .time ? 2 : 3)
        }
        request.appendMessage(field: 8) { pagination in
            pagination.appendVarint(field: 1, value: UInt64(pageSize))
            let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !normalizedOffset.isEmpty {
                pagination.appendString(field: 2, value: normalizedOffset)
            }
        }
        return request.data
    }

    /// DetailListReply: 1 cursor, 2 subjectControl, 3 root(ReplyInfo -> root.replies), 8 paginationReply, 11 mixedCards
    static func decodePage(_ data: Data) throws -> CommentPage {
        var reader = BiliProtoReader(data: data)
        var cursorNext = ""
        var cursorIsEnd = false
        var subjectControl: CommentSubjectControl?
        var root: Comment?
        var nextOffset = ""
        var foldCard: CommentFoldCard?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                (cursorNext, cursorIsEnd) = try BiliReplyMainListCodec.decodeCursorReply(reader.readLengthDelimited())
            case (2, .lengthDelimited):
                subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readLengthDelimited())
            case (3, .lengthDelimited):
                root = try BiliReplyMainListCodec.decodeReply(reader.readLengthDelimited(), forcedPinned: false)
            case (8, .lengthDelimited):
                nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readLengthDelimited())
            case (11, .lengthDelimited):
                if foldCard == nil {
                    foldCard = try BiliReplyMainListCodec.decodeFoldCardFromMixedCard(reader.readLengthDelimited())
                } else {
                    _ = try reader.readLengthDelimited()
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        let resolvedReplies = root?.replies ?? []
        let trimmedNextOffset = nextOffset.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedIsEnd = cursorIsEnd || trimmedNextOffset.isEmpty || resolvedReplies.isEmpty
        let cursor = CommentCursor(
            next: nil,
            nextOffset: trimmedNextOffset,
            isEnd: resolvedIsEnd
        )
        let pagination: CommentReplyPagination? = root?.replyCount.map {
            CommentReplyPagination(num: nil, size: pageSize, count: $0)
        }
        return CommentPage(
            replies: resolvedReplies,
            topReplies: [],
            root: root,
            cursor: cursor,
            page: pagination,
            subjectControl: subjectControl,
            foldCard: foldCard
        )
    }
}

/// 评论对话楼中楼链路 gRPC 编解码器（DialogListReq / DialogListReply）。
nonisolated enum BiliReplyDialogListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/DialogList"
    static let pageSize = 20

    /// DialogListReq: 1 oid, 2 type, 3 root, 4 dialog, 6 pagination(FeedPagination)
    static func encodeRequest(
        oid: Int,
        type: Int,
        root: Int,
        dialog: Int,
        size: Int = pageSize,
        offset: String? = nil
    ) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendVarint(field: 3, value: UInt64(max(root, 0)))
        request.appendVarint(field: 4, value: UInt64(max(dialog, 0)))
        request.appendMessage(field: 6) { pagination in
            pagination.appendVarint(field: 1, value: UInt64(max(size, 1)))
            let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !normalizedOffset.isEmpty {
                pagination.appendString(field: 2, value: normalizedOffset)
            }
        }
        return request.data
    }

    /// DialogListReply: 1 cursor, 2 subjectControl, 3 replies, 5 paginationReply
    static func decodePage(_ data: Data) throws -> CommentPage {
        var reader = BiliProtoReader(data: data)
        var cursorNext = ""
        var cursorIsEnd = false
        var subjectControl: CommentSubjectControl?
        var replies: [Comment] = []
        var nextOffset = ""

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                (cursorNext, cursorIsEnd) = try BiliReplyMainListCodec.decodeCursorReply(reader.readLengthDelimited())
            case (2, .lengthDelimited):
                subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readLengthDelimited())
            case (3, .lengthDelimited):
                replies.append(try BiliReplyMainListCodec.decodeReply(reader.readLengthDelimited(), forcedPinned: false))
            case (5, .lengthDelimited):
                nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readLengthDelimited())
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        let trimmedNextOffset = nextOffset.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedIsEnd = cursorIsEnd || trimmedNextOffset.isEmpty || replies.isEmpty
        let cursor = CommentCursor(
            next: nil,
            nextOffset: trimmedNextOffset,
            isEnd: resolvedIsEnd
        )
        return CommentPage(
            replies: replies,
            topReplies: [],
            root: nil,
            cursor: cursor,
            page: nil,
            subjectControl: subjectControl
        )
    }
}

/// 折叠评论列表 gRPC 编解码器（FoldListReq / FoldListResp）。
nonisolated enum BiliReplyFoldListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/FoldList"

    /// FoldListReq: 1 oid, 2 type, 4 pagination(FeedPagination)
    static func encodeRequest(
        oid: Int,
        type: Int,
        foldCard: CommentFoldCard
    ) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendMessage(field: 4) { pagination in
            if let pageSize = foldCard.pageSize, pageSize > 0 {
                pagination.appendVarint(field: 1, value: UInt64(pageSize))
            }
            if !foldCard.offset.isEmpty {
                pagination.appendString(field: 2, value: foldCard.offset)
            }
        }
        return request.data
    }

    /// FoldListResp: 1 replies, 2 paginationReply, 3 title, 4 subjectControl
    static func decodePage(_ data: Data) throws -> CommentPage {
        var reader = BiliProtoReader(data: data)
        var replies: [Comment] = []
        var nextOffset = ""
        var title: String?
        var subjectControl: CommentSubjectControl?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                replies.append(try BiliReplyMainListCodec.decodeReply(reader.readLengthDelimited(), forcedPinned: false))
            case (2, .lengthDelimited):
                nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readLengthDelimited())
            case (3, .lengthDelimited):
                let rawTitle = try reader.readString().trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTitle.isEmpty { title = rawTitle }
            case (4, .lengthDelimited):
                subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readLengthDelimited())
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        let resolvedControl: CommentSubjectControl? = {
            guard let title, subjectControl?.title == nil else { return subjectControl }
            return CommentSubjectControl(
                upMid: subjectControl?.upMid,
                inputDisable: subjectControl?.inputDisable ?? false,
                rootText: subjectControl?.rootText,
                title: title,
                count: subjectControl?.count
            )
        }()
        let cursor = CommentCursor(next: "", nextOffset: nextOffset, isEnd: nextOffset.isEmpty)
        return CommentPage(
            replies: replies,
            topReplies: [],
            root: nil,
            cursor: cursor,
            page: nil,
            subjectControl: resolvedControl
        )
    }
}

/// 评论翻译 gRPC 编解码器（TranslateReplyReq / TranslateReplyResp）。
nonisolated enum BiliReplyTranslateCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/TranslateReply"

    /// TranslateReplyReq: 1 type, 2 oid, 3 rpids(repeated int64)
    static func encodeRequest(
        type: Int,
        oid: Int,
        rpids: [Int]
    ) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(type, 0)))
        request.appendVarint(field: 2, value: UInt64(max(oid, 0)))
        for rpid in rpids where rpid > 0 {
            request.appendVarint(field: 3, value: UInt64(rpid))
        }
        return request.data
    }

    /// TranslateReplyResp: 1 map<int64, ReplyInfo> translatedReplies
    static func decodeResponse(_ data: Data) throws -> [Int: CommentContent] {
        var reader = BiliProtoReader(data: data)
        var translated: [Int: CommentContent] = [:]

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var entry = BiliProtoReader(bytes: try reader.readLengthDelimited())
                var rpid = 0
                var replyBytes: [UInt8]?
                while !entry.isAtEnd {
                    let entryKey = try entry.readKey()
                    switch (entryKey.field, entryKey.wire) {
                    case (1, .varint):
                        rpid = Int(Int64(bitPattern: try entry.readVarint()))
                    case (2, .lengthDelimited):
                        replyBytes = try entry.readLengthDelimited()
                    default:
                        try entry.skipField(wire: entryKey.wire)
                    }
                }
                if rpid > 0, let replyBytes,
                   let content = try decodeTranslatedContent(fromReplyBytes: replyBytes) {
                    translated[rpid] = content
                }
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        return translated
    }

    /// ReplyInfo: 12 content, 17 translatedContent。优先取 field 17，缺失时回退 field 12。
    private static func decodeTranslatedContent(fromReplyBytes bytes: [UInt8]) throws -> CommentContent? {
        var reader = BiliProtoReader(bytes: bytes)
        var translatedBytes: [UInt8]?
        var fallbackContentBytes: [UInt8]?

        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (12, .lengthDelimited):
                fallbackContentBytes = try reader.readLengthDelimited()
            case (17, .lengthDelimited):
                translatedBytes = try reader.readLengthDelimited()
            default:
                try reader.skipField(wire: key.wire)
            }
        }

        if let targetBytes = translatedBytes ?? fallbackContentBytes {
            return try BiliReplyMainListCodec.decodeContent(targetBytes)
        }
        return nil
    }
}

extension BiliAPIClient {
    /// 仅在非游客且持有 App `access_key` 时启用 gRPC 评论通道；纯网页 Cookie /
    /// 游客 / 未登录场景直走网页接口，避免无谓的 300ms 重试延迟与分页误拦截。
    func canUseCommentsGrpcChannel() async -> Bool {
        let context = await videoListenPlaylistRequestContext()
        return Self.canUseCommentsGrpcChannel(for: context)
    }

    private static func commentsGrpcAccessKey(from context: VideoListenPlaylistRequestContext) -> String {
        guard !context.guestModeEnabled else { return "" }
        return context.appAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func hasWebSessionCookie(in context: VideoListenPlaylistRequestContext) -> Bool {
        let sessdata = Self.cookieValue(named: "SESSDATA", in: context.cookieHeader)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !sessdata.isEmpty
    }

    private static func canUseCommentsGrpcChannel(for context: VideoListenPlaylistRequestContext) -> Bool {
        let accessKey = commentsGrpcAccessKey(from: context)
        if !accessKey.isEmpty {
            return true
        }
        return context.guestModeEnabled || !hasWebSessionCookie(in: context)
    }

    /// gRPC 评论主楼分页。失败由调用方按策略处理；凭据不足（游客模式）时直接抛错。
    func fetchCommentsViaGrpc(
        oid: Int,
        type: Int,
        cursor: String,
        sort: CommentSort,
        rpid: Int? = nil
    ) async throws -> CommentPage {
        let message = BiliReplyMainListCodec.encodeRequest(
            oid: oid,
            type: type,
            sort: sort,
            offset: cursor,
            rpid: rpid
        )
        let payload = try await performCommentsGrpcRequest(
            path: BiliReplyMainListCodec.endpointPath,
            message: message,
            priority: URLSessionTask.highPriority
        )
        return try BiliReplyMainListCodec.decodePage(payload)
    }

    func fetchCommentRepliesViaGrpc(
        oid: Int,
        type: Int,
        root: Int,
        rpid: Int? = nil,
        sort: CommentSort? = nil,
        offset: String? = nil
    ) async throws -> CommentPage {
        let message = BiliReplyDetailListCodec.encodeRequest(
            oid: oid,
            type: type,
            root: root,
            rpid: rpid,
            sort: sort,
            offset: offset
        )
        let payload = try await performCommentsGrpcRequest(
            path: BiliReplyDetailListCodec.endpointPath,
            message: message,
            priority: URLSessionTask.defaultPriority
        )
        return try BiliReplyDetailListCodec.decodePage(payload)
    }

    func fetchCommentDialogViaGrpc(
        oid: Int,
        type: Int,
        root: Int,
        dialog: Int,
        size: Int = BiliReplyDialogListCodec.pageSize,
        offset: String? = nil
    ) async throws -> CommentPage {
        let message = BiliReplyDialogListCodec.encodeRequest(
            oid: oid,
            type: type,
            root: root,
            dialog: dialog,
            size: size,
            offset: offset
        )
        let payload = try await performCommentsGrpcRequest(
            path: BiliReplyDialogListCodec.endpointPath,
            message: message,
            priority: URLSessionTask.defaultPriority
        )
        return try BiliReplyDialogListCodec.decodePage(payload)
    }

    func fetchFoldedCommentsViaGrpc(
        oid: Int,
        type: Int,
        foldCard: CommentFoldCard
    ) async throws -> CommentPage {
        let message = BiliReplyFoldListCodec.encodeRequest(
            oid: oid,
            type: type,
            foldCard: foldCard
        )
        let payload = try await performCommentsGrpcRequest(
            path: BiliReplyFoldListCodec.endpointPath,
            message: message,
            priority: URLSessionTask.defaultPriority
        )
        return try BiliReplyFoldListCodec.decodePage(payload)
    }

    func translateCommentsViaGrpc(
        oid: Int,
        type: Int,
        rpids: [Int]
    ) async throws -> [Int: CommentContent] {
        let message = BiliReplyTranslateCodec.encodeRequest(
            type: type,
            oid: oid,
            rpids: rpids
        )
        let payload = try await performCommentsGrpcRequest(
            path: BiliReplyTranslateCodec.endpointPath,
            message: message,
            priority: URLSessionTask.highPriority,
            requiresAuthentication: true
        )
        return try BiliReplyTranslateCodec.decodeResponse(payload)
    }

    private func performCommentsGrpcRequest(
        path: String,
        message: Data,
        priority: Float,
        requiresAuthentication: Bool = false
    ) async throws -> Data {
        let context = await videoListenPlaylistRequestContext()
        let effectiveAccessKey = Self.commentsGrpcAccessKey(from: context)
        let hasWebSessionCookie = Self.hasWebSessionCookie(in: context)
        if requiresAuthentication {
            guard !effectiveAccessKey.isEmpty else {
                throw BiliReplyMainListCodec.CodecError.invalidResponse
            }
        } else if !context.guestModeEnabled && effectiveAccessKey.isEmpty && hasWebSessionCookie {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }

        let isAnonymous = effectiveAccessKey.isEmpty
        let requestCookieHeader = isAnonymous ? context.anonymousCookieHeader : context.cookieHeader
        let buvid: String = {
            if isAnonymous {
                return Self.cookieValue(named: "buvid3", in: context.anonymousCookieHeader)
                    ?? Self.cookieValue(named: "buvid4", in: context.anonymousCookieHeader)
                    ?? Self.cookieValue(named: "buvid3", in: context.cookieHeader)
                    ?? Self.cookieValue(named: "buvid4", in: context.cookieHeader)
                    ?? ""
            }
            return Self.cookieValue(named: "buvid3", in: context.cookieHeader)
                ?? Self.cookieValue(named: "buvid4", in: context.cookieHeader)
                ?? Self.cookieValue(named: "buvid3", in: context.anonymousCookieHeader)
                ?? Self.cookieValue(named: "buvid4", in: context.anonymousCookieHeader)
                ?? ""
        }()
        let profile = BiliAppSigner.Profile.androidHD
        let headers = BiliListenerPlaylistCodec.grpcHeaders(
            accessKey: effectiveAccessKey,
            buvid: buvid,
            networkClass: PlaybackEnvironment.current.networkClass,
            traceID: Self.piliPlusTraceID()
        )
        var request = try await makeRequest(
            base: appURL,
            path: path,
            query: [:],
            referer: "https://www.bilibili.com",
            userAgent: profile.userAgent,
            cookieHeader: requestCookieHeader,
            additionalHeaders: headers,
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        request.httpMethod = "POST"
        request.httpBody = BiliListenerPlaylistCodec.frame(message)

        let (data, response) = try await self.data(
            for: request,
            priority: priority,
            retryPolicy: .api
        )
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        if let biliStatus = httpResponse.value(forHTTPHeaderField: "bili-status-code"),
           Int(biliStatus) ?? 1 != 0 {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        if let grpcStatus = httpResponse.value(forHTTPHeaderField: "grpc-status"),
           Int(grpcStatus) ?? 1 != 0 {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        return try BiliListenerPlaylistCodec.unframe(data)
    }
}
