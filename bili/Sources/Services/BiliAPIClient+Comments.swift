import Foundation
import QuartzCore
import os

struct DynamicCommentImage: Encodable, Equatable, Sendable {
    let imageURL: String
    let width, height, size: Int
    enum CodingKeys: String, CodingKey {
        case imageURL = "img_src", width = "img_width", height = "img_height", size = "img_size"
    }
}

private nonisolated struct DynamicCommentImageUploadPayload: Decodable, Sendable {
    let imageURL: String?
    let width, height, size: Int?
    enum CodingKeys: String, CodingKey {
        case imageURL = "image_url", width = "image_width", height = "image_height", size = "img_size"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imageURL = try c.opt(.imageURL)
        width = c.lossyInt(.width)
        height = c.lossyInt(.height)
        size = c.lossyDouble(.size).map(Int.init)
    }
}

nonisolated struct CommentEmotePackageModel: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let iconURL: String?
    let type, emoteSizeTier: Int
    let emotes: [BiliInlineEmote]
    var isTextEmotePackage: Bool { type == 4 }
    var isLargeEmotePackage: Bool { !isTextEmotePackage && emoteSizeTier >= 2 }
}

private nonisolated struct CommentSubmissionPayload: Decodable, Sendable {
    let reply: Comment?
    let rpid: Int?
    enum CodingKeys: String, CodingKey { case reply, rpid }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reply = c.soft(.reply)
        rpid = c.lossyInt(.rpid)
    }
}

private nonisolated struct CommentEmoteMetaPayload: Decodable, Sendable {
    let size: Int?
    enum CodingKeys: String, CodingKey { case size }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = c.lossyInt(.size)
    }
}

private nonisolated struct CommentEmotePanelPayload: Decodable, Sendable { let packages: [CommentEmotePackage]? }

private nonisolated struct CommentEmotePackage: Decodable, Sendable {
    let id: Int?
    let text, url: String?
    let type: Int?
    let meta: CommentEmoteMetaPayload?
    let emotes: [DynamicCommentPanelEmote]?
    enum CodingKeys: String, CodingKey { case id, text, url, type, meta, emotes = "emote" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id)
        text = c.lossyStr(.text)
        url = c.lossyStr(.url)
        type = c.lossyInt(.type)
        meta = c.soft(.meta)
        emotes = c.soft(.emotes)
    }
}

private nonisolated struct DynamicCommentPanelEmote: Decodable, Sendable {
    let text, url: String?
    let width, height: Double?
    let meta: CommentEmoteMetaPayload?
    enum CodingKeys: String, CodingKey { case text, url, width, height, meta }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.lossyStr(.text)
        url = c.lossyStr(.url)
        width = c.lossyDouble(.width)
        height = c.lossyDouble(.height)
        meta = c.soft(.meta)
    }
}

nonisolated enum CommentSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case hot, time
    var id: Self { self }
    var title: String { self == .hot ? "最热" : "最新" }
    var shortSortLabel: String { self == .hot ? "热度" : "时间" }
    var menuItemTitle: String { self == .hot ? "按热度排序" : "按时间排序" }
    var symbolName: String { self == .hot ? "flame" : "clock" }
    var toggled: CommentSort { self == .hot ? .time : .hot }
}

nonisolated private struct CommentPaginationRequest: Encodable { let offset: String }

nonisolated struct DanmakuRequestContext: Sendable {
    let commentURL, apiURL: URL
    let guestModeCookieHeader: String?
}

nonisolated struct DanmakuXMLParseContext: Sendable {
    let cid, maxItems: Int
    init(cid: Int, maxItems: Int = 6_000) {
        self.cid = cid
        self.maxItems = maxItems
    }
}

nonisolated struct DanmakuSegmentParseContext: Sendable {
    let cid, segmentIndex, maxItems: Int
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
    let bvid, message: String
    let progressMilliseconds: Int
    let mode: DanmakuSendMode
    let fontSize: DanmakuSendFontSize
    let colorRGB: UInt32
    let isVIPColorful, isUploaderBadge: Bool
    init(cid: Int, bvid: String, message: String, progressMilliseconds: Int, mode: DanmakuSendMode = .scroll,
        fontSize: DanmakuSendFontSize = .standard, colorRGB: UInt32 = DanmakuSendStylePreference.defaultColorRGB,
        isVIPColorful: Bool = false, isUploaderBadge: Bool = false) {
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
    func formFields(csrf: String, rndMicroseconds: Int64) -> [String: String] {
        var fields: [String: String] = ["type": "1", "oid": String(cid), "msg": message, "mode": String(mode.rawValue),
            "bvid": bvid, "progress": String(max(0, progressMilliseconds)),
            "color": String(isVIPColorful ? DanmakuSendStylePreference.defaultColorRGB : (colorRGB & 0xFF_FF_FF)),
            "fontsize": String(fontSize.rawValue), "pool": "0", "rnd": String(rndMicroseconds), "csrf": csrf]
        if isVIPColorful { fields["colorful"] = String(DanmakuItem.vipGradualColorType) }
        if isUploaderBadge { fields["checkbox_type"] = "4" }
        return fields
    }
}

nonisolated struct DanmakuPostResponse: Decodable, Equatable, Sendable {
    let dmid: Int64?
    let dmidStr: String?
    private enum CodingKeys: String, CodingKey { case dmid, dmidStr = "dmid_str" }
    init(dmid: Int64?, dmidStr: String? = nil) {
        self.dmid = dmid
        self.dmidStr = dmidStr
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dmid = c.soft(.dmid) ?? (c.soft(.dmid) as String?).flatMap(Int64.init)
        dmidStr = c.soft(.dmidStr)
    }
    var resolvedIdentifier: String {
        if let dmidStr, !dmidStr.isEmpty { return dmidStr }
        if let dmid, dmid > 0 { return String(dmid) }
        return UUID().uuidString
    }
}

private nonisolated struct VideoCoinResponseData: Decodable, Sendable {
    private struct GaiaData: Decodable, Sendable { let decisions: [String]? }
    let requiresVerification: Bool
    let like: Bool?
    private enum CodingKeys: String, CodingKey { case gaData = "ga_data", like }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let gaData: GaiaData? = c.soft(.gaData)
        requiresVerification = gaData?.decisions?.contains("verify_captcha_level2") == true
        like = c.lossyBool(.like)
    }
}

nonisolated struct AccountBlacklistPage: Decodable, Sendable {
    let list: [AccountBlockedUser]?
    let total: Int
}

nonisolated struct AccountBlockedUser: Decodable, Identifiable, Sendable {
    let mid: Int
    let uname: String
    var id: Int { mid }
}

// MARK: - Reply gRPC Codecs

nonisolated extension BiliProtoWriter {
    fileprivate mutating func appendFeedPagination(field: Int, size: Int?, offset: String?) {
        appendMessage(field: field) { pagination in
            if let size, size > 0 { pagination.appendVarint(field: 1, value: UInt64(size)) }
            let normalized = offset?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !normalized.isEmpty { pagination.appendString(field: 2, value: normalized) }
        }
    }
}

nonisolated extension BiliProtoReader {
    fileprivate mutating func readSignedInt() throws -> Int { Int(Int64(bitPattern: try readVarint())) }
    fileprivate mutating func readPositiveInt() throws -> Int? {
        let v = try readSignedInt()
        return v > 0 ? v : nil
    }
    fileprivate mutating func readTrimmedNonEmpty() throws -> String? { try readString().trimmedNil }
}

nonisolated enum BiliReplyMainListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/MainList"
    static let pageSize = 20
    enum CodecError: LocalizedError {
        case invalidResponse
        var errorDescription: String? { "评论 gRPC 接口返回了无法识别的数据" }
    }
    static func encodeRequest(oid: Int, type: Int, sort: CommentSort, offset: String?, rpid: Int? = nil) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        if let rpid, rpid > 0 { request.appendVarint(field: 6, value: UInt64(rpid)) }
        request.appendVarint(field: 9, value: sort == .time ? 2 : 3)
        request.appendFeedPagination(field: 10, size: pageSize, offset: offset)
        return request.data
    }
    static func decodePage(_ data: Data) throws -> CommentPage {
        try BiliProtoReader.withPinnedData(data) { reader in
            var replies: [Comment] = []
            replies.reserveCapacity(pageSize)
            var topReplies: [Comment] = []
            var cursorNext = ""
            var cursorIsEnd = false
            var subjectControl: CommentSubjectControl?
            var nextOffset = ""
            var foldCard: CommentFoldCard?
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .lengthDelimited): (cursorNext, cursorIsEnd) = try decodeCursorReply(reader.readSubmessage())
                case (2, .lengthDelimited):
                    replies.append(try decodeReply(reader.readSubmessage(), forcedPinned: false))
                case (3, .lengthDelimited): subjectControl = try decodeSubjectControl(reader.readSubmessage())
                case (4, .lengthDelimited), (5, .lengthDelimited), (6, .lengthDelimited), (14, .lengthDelimited):
                    topReplies.append(try decodeReply(reader.readSubmessage(), forcedPinned: true))
                case (20, .lengthDelimited): nextOffset = try decodeFeedPaginationReplyOffset(reader.readSubmessage())
                case (27, .lengthDelimited):
                    if foldCard == nil {
                        foldCard = try decodeFoldCardFromMixedCard(reader.readSubmessage())
                    } else { try reader.skipField(wire: .lengthDelimited) }
                default: try reader.skipField(wire: key.wire)
                }
            }
            let cursor = CommentCursor(next: cursorNext, nextOffset: nextOffset, isEnd: cursorIsEnd)
            let pagination = subjectControl?.count.flatMap {
                $0 >= 0 ? CommentReplyPagination(num: nil, size: nil, count: $0) : nil
            }
            return CommentPage(replies: replies, topReplies: topReplies, root: nil, cursor: cursor, page: pagination,
                subjectControl: subjectControl, foldCard: foldCard)
        }
    }
    static func decodeCursorReply(_ initialCursor: BiliProtoReader) throws -> (next: String, isEnd: Bool) {
        var cursor = initialCursor
        var cursorNext = ""
        var cursorIsEnd = false
        while !cursor.isAtEnd {
            let key = try cursor.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): cursorNext = String(try cursor.readVarint())
            case (1, .lengthDelimited): cursorNext = try cursor.readString()
            case (4, .varint): cursorIsEnd = try cursor.readVarint() != 0
            default: try cursor.skipField(wire: key.wire)
            }
        }
        return (cursorNext, cursorIsEnd)
    }
    static func decodeFeedPaginationReplyOffset(_ initialPagination: BiliProtoReader) throws -> String {
        var pagination = initialPagination
        var nextOffset = ""
        while !pagination.isAtEnd {
            let key = try pagination.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): nextOffset = try pagination.readString()
            default: try pagination.skipField(wire: key.wire)
            }
        }
        return nextOffset
    }
    static func decodeFoldCardFromMixedCard(_ initialCard: BiliProtoReader) throws -> CommentFoldCard? {
        var card = initialCard
        var cardType = 0
        var foldReader: BiliProtoReader?
        while !card.isAtEnd {
            let key = try card.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): cardType = try card.readSignedInt()
            case (5, .lengthDelimited): foldReader = try card.readSubmessage()
            default: try card.skipField(wire: key.wire)
            }
        }
        guard cardType == 2, var fold = foldReader else { return nil }
        var bottomText = ""
        var pageSize: Int?
        var offset = ""
        while !fold.isAtEnd {
            let key = try fold.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): bottomText =
                try fold.readString().trimmingCharacters(in: .whitespacesAndNewlines)
            case (2, .lengthDelimited):
                var pagination = try fold.readSubmessage()
                while !pagination.isAtEnd {
                    let pk = try pagination.readKey()
                    switch (pk.field, pk.wire) {
                    case (1, .varint): pageSize = try pagination.readPositiveInt() ?? pageSize
                    case (2, .lengthDelimited):
                        offset = try pagination.readString().trimmingCharacters(in: .whitespacesAndNewlines)
                    default: try pagination.skipField(wire: pk.wire)
                    }
                }
            default: try fold.skipField(wire: key.wire)
            }
        }
        guard !offset.isEmpty else { return nil }
        return CommentFoldCard(
            bottomText: bottomText.isEmpty ? "展开被折叠的评论" : bottomText, pageSize: pageSize, offset: offset)
    }
    static func decodeSubjectControl(_ initialReader: BiliProtoReader) throws -> CommentSubjectControl {
        var reader = initialReader
        var upMid, count: Int?
        var inputDisable = false
        var rootText, title: String?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): upMid = try reader.readPositiveInt() ?? upMid
            case (13, .varint): inputDisable = try reader.readVarint() != 0
            case (14, .lengthDelimited): rootText = try reader.readTrimmedNonEmpty() ?? rootText
            case (16, .varint):
                let raw = try reader.readSignedInt()
                if raw >= 0 { count = raw }
            case (17, .lengthDelimited): title = try reader.readTrimmedNonEmpty() ?? title
            default: try reader.skipField(wire: key.wire)
            }
        }
        return CommentSubjectControl(
            upMid: upMid, inputDisable: inputDisable, rootText: rootText, title: title, count: count)
    }
    static func decodeReply(_ initialReader: BiliProtoReader, forcedPinned: Bool) throws -> Comment {
        var reader = initialReader
        var nested: [Comment] = []
        var rpid = 0
        var fallbackMID, rootID, parentID, dialogID, like, ctime, replyCount, likeState: Int?
        var content: CommentContent?
        var member: CommentMember?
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
                nested.append(try decodeReply(reader.readSubmessage(), forcedPinned: false))
            case (2, .varint): rpid = try reader.readSignedInt()
            case (5, .varint): fallbackMID = try reader.readPositiveInt() ?? fallbackMID
            case (6, .varint): rootID = try reader.readPositiveInt() ?? rootID
            case (7, .varint): parentID = try reader.readPositiveInt() ?? parentID
            case (8, .varint): dialogID = try reader.readPositiveInt() ?? dialogID
            case (9, .varint): like = try reader.readSignedInt()
            case (10, .varint): ctime = try reader.readSignedInt()
            case (11, .varint): replyCount = try reader.readSignedInt()
            case (12, .lengthDelimited): content = try decodeContent(reader.readSubmessage())
            case (13, .lengthDelimited): member = try decodeMember(reader.readSubmessage())
            case (14, .lengthDelimited):
                var control = try reader.readSubmessage()
                while !control.isAtEnd {
                    let ck = try control.readKey()
                    switch (ck.field, ck.wire) {
                    case (1, .varint):
                        let action = try control.readSignedInt()
                        if action != 0 { likeState = action }
                    case (2, .varint): upLike = try control.readVarint() != 0
                    case (3, .varint): upReply = try control.readVarint() != 0
                    case (12, .varint): isUpTop = try control.readVarint() != 0
                    case (13, .varint): isAdminTop = try control.readVarint() != 0
                    case (14, .varint): isVoteTop = try control.readVarint() != 0
                    case (18, .varint), (27, .varint): if try control.readVarint() != 0 { isNote = true }
                    case (19, .lengthDelimited):
                        if let label = try decodeCardLabel(control.readSubmessage()) { cardLabels.append(label) }
                    case (30, .lengthDelimited): voteOption = try decodeVoteOption(control.readSubmessage())
                    case (37, .varint):
                        translationSwitch = CommentTranslationSwitch(rawValue: try control.readSignedInt())
                            ?? .unspecified
                    default: try control.skipField(wire: ck.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        if member == nil, let fallbackMID {
            member = CommentMember(mid: String(fallbackMID), uname: nil, avatar: nil, levelInfo: nil)
        } else if let existing = member, existing.mid == nil, let fallbackMID {
            member = CommentMember(mid: String(fallbackMID), uname: existing.uname, avatar: existing.avatar,
                levelInfo: existing.levelInfo, isSeniorMember: existing.isSeniorMember, vipType: existing.vipType,
                vipStatus: existing.vipStatus, nicknameColor: existing.nicknameColor)
        }
        return Comment(rpid: rpid, rootID: rootID, parentID: parentID, dialogID: dialogID, member: member,
            content: content, like: like, ctime: ctime, replies: nested, replyCount: replyCount, likeState: likeState,
            isPinned: forcedPinned || isUpTop || isAdminTop || isVoteTop, isUpLiked: upLike, isUpReplied: upReply,
            translationSwitch: translationSwitch, cardLabels: cardLabels, voteOption: voteOption, isNote: isNote)
    }
    private static func decodeMapEntry(_ initialEntry: BiliProtoReader) throws -> (
        key: String, valueReader: BiliProtoReader?, valueInt: Int?
    ) {
        var entry = initialEntry
        var key = ""
        var valueReader: BiliProtoReader?
        var valueInt: Int?
        while !entry.isAtEnd {
            let ek = try entry.readKey()
            switch (ek.field, ek.wire) {
            case (1, .lengthDelimited): key = try entry.readString()
            case (2, .lengthDelimited): valueReader = try entry.readSubmessage()
            case (2, .varint): valueInt = try entry.readSignedInt()
            default: try entry.skipField(wire: ek.wire)
            }
        }
        return (key, valueReader, valueInt)
    }
    static func decodeContent(_ initialReader: BiliProtoReader) throws -> CommentContent {
        var reader = initialReader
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
        var hasLotteryMetadata = false
        func appendMention(_ mention: BiliMention?) {
            guard let mention else { return }
            let key = "\(mention.text.lowercased())|\(mention.mid ?? 0)"
            if seenMentionKeys.insert(key).inserted { mentions.append(mention) }
        }
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): message = try reader.readString()
            case (2, .lengthDelimited):
                let (memberKey, valReader, _) = try decodeMapEntry(reader.readSubmessage())
                let memberValue = try valReader.map(decodeMember)
                let name = memberValue?.uname ?? memberKey
                if !name.isEmpty { appendMention(BiliMention(text: name, mid: memberValue?.mid.flatMap(Int.init))) }
            case (3, .lengthDelimited):
                let (emoteKey, valReader, _) = try decodeMapEntry(reader.readSubmessage())
                if !emoteKey.isEmpty, let valReader { emotes[emoteKey] = try decodeEmote(valReader) }
            case (4, .lengthDelimited):
                let (topicKey, valReader, _) = try decodeMapEntry(reader.readSubmessage())
                if !topicKey.isEmpty {
                    topics[topicKey] =
                        try valReader.map { try decodeTopic(title: topicKey, reader: $0) }
                        ?? CommentTopic(title: topicKey, link: nil, id: nil)
                }
            case (5, .lengthDelimited):
                let (urlKey, valReader, _) = try decodeMapEntry(reader.readSubmessage())
                if !urlKey.isEmpty {
                    let decodedURL = try valReader.map(decodeURL)
                    if decodedURL?.isGoods == true || BiliContentFilter.isGoodsText(urlKey)
                        || (decodedURL?.pcURL.map(BiliContentFilter.isGoodsText) == true)
                        || (decodedURL?.appURLSchema.map(BiliContentFilter.isGoodsText) == true)
                    { hasGoodsMetadata = true }
                    if decodedURL?.isWordSearch != true,
                        BiliContentFilter.isLotteryMetadataText(urlKey)
                            || (decodedURL?.title.map(BiliContentFilter.isLotteryMetadataText) == true)
                            || (decodedURL?.prefixIcon.map(BiliContentFilter.isLotteryMetadataText) == true)
                            || (decodedURL?.pcURL.map(BiliContentFilter.isLotteryMetadataText) == true)
                            || (decodedURL?.appURLSchema.map(BiliContentFilter.isLotteryMetadataText) == true)
                    { hasLotteryMetadata = true }
                    if let decodedURL { urlEntries[urlKey] = decodedURL.asDynamicJSONValue() }
                }
            case (6, .lengthDelimited): vote = try decodeVote(reader: reader.readSubmessage())
            case (7, .lengthDelimited):
                let (atName, _, atMID) = try decodeMapEntry(reader.readSubmessage())
                if !atName.isEmpty, let atMID, atMID > 0 { appendMention(BiliMention(text: atName, mid: atMID)) }
            case (8, .lengthDelimited): richNote = try decodeRichNote(reader.readSubmessage())
            case (9, .lengthDelimited):
                if let picture = try decodePicture(reader.readSubmessage()) { pictures.append(picture) }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return CommentContent(message: message, emotes: emotes, pictures: pictures,
            jumpURLs: urlEntries.isEmpty ? nil : .object(urlEntries), mentions: mentions, topics: topics, vote: vote,
            richNote: richNote, hasGoodsMetadata: hasGoodsMetadata, hasLotteryMetadata: hasLotteryMetadata)
    }
    private static func decodeTopic(title: String, reader initialReader: BiliProtoReader) throws -> CommentTopic {
        var reader = initialReader
        var link: String?
        var id: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): link = try reader.readString().emptyToNil ?? link
            case (2, .varint): id = try reader.readPositiveInt() ?? id
            default: try reader.skipField(wire: key.wire)
            }
        }
        return CommentTopic(title: title, link: link, id: id)
    }
    private static func decodeVote(reader initialReader: BiliProtoReader) throws -> CommentVoteRef? {
        var reader = initialReader
        var id = 0
        var title = ""
        var count: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): id = try reader.readSignedInt()
            case (2, .lengthDelimited): title = try reader.readString()
            case (3, .varint): count = try reader.readSignedInt()
            default: try reader.skipField(wire: key.wire)
            }
        }
        return (id > 0 || !title.isEmpty) ? CommentVoteRef(id: id, title: title, count: count) : nil
    }
    private static func decodeRichNote(_ initialReader: BiliProtoReader) throws -> CommentRichNote? {
        var reader = initialReader
        var summary, clickURL: String?
        var opusID: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var note = try reader.readSubmessage()
                while !note.isAtEnd {
                    let nk = try note.readKey()
                    switch (nk.field, nk.wire) {
                    case (1, .lengthDelimited): summary = try note.readString().emptyToNil ?? summary
                    case (3, .lengthDelimited): clickURL = try note.readString().emptyToNil ?? clickURL
                    default: try note.skipField(wire: nk.wire)
                    }
                }
            case (2, .lengthDelimited):
                var opus = try reader.readSubmessage()
                while !opus.isAtEnd {
                    let ok = try opus.readKey()
                    switch (ok.field, ok.wire) {
                    case (1, .varint): opusID = try opus.readPositiveInt() ?? opusID
                    default: try opus.skipField(wire: ok.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return (summary != nil || clickURL != nil || opusID != nil)
            ? CommentRichNote(summary: summary, clickURL: clickURL, opusID: opusID) : nil
    }
    private static func decodeCardLabel(_ initialReader: BiliProtoReader) throws -> CommentCardLabel? {
        var reader = initialReader
        var textContent = ""
        var jumpURL: String?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): textContent = try reader.readString()
            case (11, .lengthDelimited): jumpURL = try reader.readString().emptyToNil ?? jumpURL
            default: try reader.skipField(wire: key.wire)
            }
        }
        return textContent.isEmpty ? nil : CommentCardLabel(textContent: textContent, jumpURL: jumpURL)
    }
    private static func decodeVoteOption(_ initialReader: BiliProtoReader) throws -> CommentVoteOption? {
        var reader = initialReader
        var labelKind: CommentVoteOption.LabelKind = .unspecified
        var desc = ""
        var idx, voteID: Int?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): labelKind = CommentVoteOption.LabelKind(rawValue: try reader.readSignedInt())
                ?? .unspecified
            case (2, .lengthDelimited): desc = try reader.readString()
            case (3, .varint): idx = try reader.readSignedInt()
            case (4, .varint): voteID = try reader.readPositiveInt() ?? voteID
            default: try reader.skipField(wire: key.wire)
            }
        }
        return desc.isEmpty ? nil : CommentVoteOption(labelKind: labelKind, desc: desc, idx: idx, voteID: voteID)
    }
    private struct DecodedReplyURL {
        let title, prefixIcon, appURLSchema, pcURL: String?
        let isGoods, isWordSearch: Bool
        func asDynamicJSONValue() -> DynamicJSONValue {
            var object: [String: DynamicJSONValue] = [:]
            if let title, !title.isEmpty { object["title"] = .string(title) }
            if let prefixIcon, !prefixIcon.isEmpty { object["prefix_icon"] = .string(prefixIcon) }
            if let appURLSchema, !appURLSchema.isEmpty { object["app_url_schema"] = .string(appURLSchema) }
            if let pcURL, !pcURL.isEmpty { object["pc_url"] = .string(pcURL) }
            if isGoods { object["goods_cm_control"] = .number("1") }
            if isWordSearch { object["is_word_search"] = .bool(true) }
            return .object(object)
        }
    }
    private static func decodeURL(_ initialReader: BiliProtoReader) throws -> DecodedReplyURL {
        var reader = initialReader
        var title, prefixIcon, appURLSchema, pcURL: String?
        var isGoods = false
        var isWordSearch = false
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): title = try reader.readString()
            case (3, .lengthDelimited): prefixIcon = try reader.readString()
            case (4, .lengthDelimited): appURLSchema = try reader.readString()
            case (10, .lengthDelimited):
                var extra = try reader.readSubmessage()
                while !extra.isAtEnd {
                    let ek = try extra.readKey()
                    switch (ek.field, ek.wire) {
                    case (1, .varint): if try extra.readSignedInt() > 0 { isGoods = true }
                    case (2, .lengthDelimited): if !(try extra.readString()).isEmpty { isGoods = true }
                    case (4, .varint): isWordSearch = try extra.readVarint() != 0
                    case (5, .varint): if try extra.readSignedInt() == 1 { isGoods = true }
                    default: try extra.skipField(wire: ek.wire)
                    }
                }
            case (13, .lengthDelimited): pcURL = try reader.readString()
            default: try reader.skipField(wire: key.wire)
            }
        }
        return DecodedReplyURL(
            title: title, prefixIcon: prefixIcon, appURLSchema: appURLSchema, pcURL: pcURL, isGoods: isGoods,
            isWordSearch: isWordSearch)
    }
    private static func decodeEmote(_ initialReader: BiliProtoReader) throws -> CommentEmote {
        var reader = initialReader
        var size: Int?
        var url, jumpURL, jumpTitle, gifURL, text, webpURL: String?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): size = try reader.readPositiveInt() ?? size
            case (2, .lengthDelimited): url = try reader.readString()
            case (3, .lengthDelimited): jumpURL = try reader.readString().emptyToNil ?? jumpURL
            case (4, .lengthDelimited): jumpTitle = try reader.readString().emptyToNil ?? jumpTitle
            case (7, .lengthDelimited): gifURL = try reader.readString()
            case (8, .lengthDelimited): text = try reader.readString()
            case (9, .lengthDelimited): webpURL = try reader.readString()
            default: try reader.skipField(wire: key.wire)
            }
        }
        return CommentEmote(text: text, url: url ?? webpURL, gifURL: gifURL, webpURL: webpURL, size: size,
            jumpURL: jumpURL, jumpTitle: jumpTitle)
    }
    private static func decodePicture(_ initialReader: BiliProtoReader) throws -> DynamicImageItem? {
        var reader = initialReader
        var src = ""
        var width, height: Int?
        var size: Double?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited): src = try reader.readString()
            case (2, .fixed64):
                let v = try reader.readDouble()
                if v.isFinite, v > 0 { width = Int(v.rounded()) }
            case (2, .varint): width = try reader.readPositiveInt() ?? width
            case (3, .fixed64):
                let v = try reader.readDouble()
                if v.isFinite, v > 0 { height = Int(v.rounded()) }
            case (3, .varint): height = try reader.readPositiveInt() ?? height
            case (4, .fixed64):
                let v = try reader.readDouble()
                if v.isFinite, v > 0 { size = v }
            case (4, .varint):
                let v = Double(try reader.readVarint())
                if v > 0 { size = v }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return src.isEmpty ? nil : DynamicImageItem(url: src, width: width, height: height, size: size)
    }
    private static func decodeMember(_ initialReader: BiliProtoReader) throws -> CommentMember {
        var reader = initialReader
        var mid, uname, avatar: String?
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
            case (2, .lengthDelimited): uname = try reader.readString()
            case (4, .lengthDelimited): avatar = try reader.readString()
            case (5, .varint): level = try reader.readSignedInt()
            case (7, .varint): vipType = try reader.readSignedInt()
            case (8, .varint): vipStatus = try reader.readSignedInt()
            case (32, .varint): isSeniorMember = try reader.readSignedInt() == 1
            default: try reader.skipField(wire: key.wire)
            }
        }
        return CommentMember(
            mid: mid, uname: uname, avatar: avatar, levelInfo: level > 0 ? CommentLevelInfo(currentLevel: level) : nil,
            isSeniorMember: isSeniorMember, vipType: vipType, vipStatus: vipStatus)
    }
}

nonisolated enum BiliReplyDetailListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/DetailList"
    static let pageSize = 20
    static func encodeRequest(oid: Int, type: Int, root: Int, rpid: Int? = nil, sort: CommentSort? = nil,
        offset: String? = nil) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendVarint(field: 3, value: UInt64(max(root, 0)))
        if let rpid, rpid > 0 { request.appendVarint(field: 4, value: UInt64(rpid)) }
        request.appendVarint(field: 6, value: 0)
        if let sort { request.appendVarint(field: 7, value: sort == .time ? 2 : 3) }
        request.appendFeedPagination(field: 8, size: pageSize, offset: offset)
        return request.data
    }
    static func decodePage(_ data: Data) throws -> CommentPage {
        try BiliProtoReader.withPinnedData(data) { reader in
            var cursorIsEnd = false
            var subjectControl: CommentSubjectControl?
            var root: Comment?
            var nextOffset = ""
            var foldCard: CommentFoldCard?
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .lengthDelimited):
                    (_, cursorIsEnd) = try BiliReplyMainListCodec.decodeCursorReply(reader.readSubmessage())
                case (2, .lengthDelimited):
                    subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readSubmessage())
                case (3, .lengthDelimited):
                    root = try BiliReplyMainListCodec.decodeReply(reader.readSubmessage(), forcedPinned: false)
                case (8, .lengthDelimited):
                    nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readSubmessage())
                case (11, .lengthDelimited):
                    if foldCard == nil {
                        foldCard = try BiliReplyMainListCodec.decodeFoldCardFromMixedCard(reader.readSubmessage())
                    } else { try reader.skipField(wire: .lengthDelimited) }
                default: try reader.skipField(wire: key.wire)
                }
            }
            let resolvedReplies = root?.replies ?? []
            let trimmedNextOffset = nextOffset.trimmedNil ?? ""
            let cursor = CommentCursor(next: nil, nextOffset: trimmedNextOffset,
                isEnd: cursorIsEnd || trimmedNextOffset.isEmpty || resolvedReplies.isEmpty)
            let pagination = root?.replyCount.map { CommentReplyPagination(num: nil, size: pageSize, count: $0) }
            return CommentPage(replies: resolvedReplies, topReplies: [], root: root, cursor: cursor, page: pagination,
                subjectControl: subjectControl, foldCard: foldCard)
        }
    }
}

nonisolated enum BiliReplyDialogListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/DialogList"
    static let pageSize = 20
    static func encodeRequest(oid: Int, type: Int, root: Int, dialog: Int, size: Int = pageSize, offset: String? = nil)
        -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendVarint(field: 3, value: UInt64(max(root, 0)))
        request.appendVarint(field: 4, value: UInt64(max(dialog, 0)))
        request.appendFeedPagination(field: 6, size: max(size, 1), offset: offset)
        return request.data
    }
    static func decodePage(_ data: Data) throws -> CommentPage {
        try BiliProtoReader.withPinnedData(data) { reader in
            var cursorIsEnd = false
            var subjectControl: CommentSubjectControl?
            var replies: [Comment] = []
            var nextOffset = ""
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .lengthDelimited):
                    (_, cursorIsEnd) = try BiliReplyMainListCodec.decodeCursorReply(reader.readSubmessage())
                case (2, .lengthDelimited):
                    subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readSubmessage())
                case (3, .lengthDelimited):
                    replies.append(
                        try BiliReplyMainListCodec.decodeReply(reader.readSubmessage(), forcedPinned: false))
                case (5, .lengthDelimited):
                    nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readSubmessage())
                default: try reader.skipField(wire: key.wire)
                }
            }
            let trimmedNextOffset = nextOffset.trimmedNil ?? ""
            let cursor = CommentCursor(next: nil, nextOffset: trimmedNextOffset,
                isEnd: cursorIsEnd || trimmedNextOffset.isEmpty || replies.isEmpty)
            return CommentPage(
                replies: replies, topReplies: [], root: nil, cursor: cursor, page: nil, subjectControl: subjectControl)
        }
    }
}

nonisolated enum BiliReplyFoldListCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/FoldList"
    static func encodeRequest(oid: Int, type: Int, foldCard: CommentFoldCard) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(oid, 0)))
        request.appendVarint(field: 2, value: UInt64(max(type, 0)))
        request.appendMessage(field: 4) { pagination in
            if let pageSize = foldCard.pageSize, pageSize > 0 {
                pagination.appendVarint(field: 1, value: UInt64(pageSize))
            }
            if !foldCard.offset.isEmpty { pagination.appendString(field: 2, value: foldCard.offset) }
        }
        return request.data
    }
    static func decodePage(_ data: Data) throws -> CommentPage {
        try BiliProtoReader.withPinnedData(data) { reader in
            var replies: [Comment] = []
            var nextOffset = ""
            var title: String?
            var subjectControl: CommentSubjectControl?
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .lengthDelimited):
                    replies.append(
                        try BiliReplyMainListCodec.decodeReply(reader.readSubmessage(), forcedPinned: false))
                case (2, .lengthDelimited):
                    nextOffset = try BiliReplyMainListCodec.decodeFeedPaginationReplyOffset(reader.readSubmessage())
                case (3, .lengthDelimited): title = try reader.readTrimmedNonEmpty() ?? title
                case (4, .lengthDelimited):
                    subjectControl = try BiliReplyMainListCodec.decodeSubjectControl(reader.readSubmessage())
                default: try reader.skipField(wire: key.wire)
                }
            }
            let resolvedControl: CommentSubjectControl? = (title != nil && subjectControl?.title == nil)
                ? CommentSubjectControl(upMid: subjectControl?.upMid, inputDisable: subjectControl?.inputDisable ?? false,
                    rootText: subjectControl?.rootText, title: title, count: subjectControl?.count) : subjectControl
            return CommentPage(replies: replies, topReplies: [], root: nil,
                cursor: CommentCursor(next: "", nextOffset: nextOffset, isEnd: nextOffset.isEmpty), page: nil,
                subjectControl: resolvedControl)
        }
    }
}

nonisolated enum BiliReplyTranslateCodec {
    static let endpointPath = "/bilibili.main.community.reply.v1.Reply/TranslateReply"
    static func encodeRequest(type: Int, oid: Int, rpids: [Int]) -> Data {
        var request = BiliProtoWriter()
        request.appendVarint(field: 1, value: UInt64(max(type, 0)))
        request.appendVarint(field: 2, value: UInt64(max(oid, 0)))
        for rpid in rpids where rpid > 0 { request.appendVarint(field: 3, value: UInt64(rpid)) }
        return request.data
    }
    static func decodeResponse(_ data: Data) throws -> [Int: CommentContent] {
        try BiliProtoReader.withPinnedData(data) { reader in
            var translated: [Int: CommentContent] = [:]
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .lengthDelimited):
                    var entry = try reader.readSubmessage()
                    var rpid = 0
                    var replyReader: BiliProtoReader?
                    while !entry.isAtEnd {
                        let ek = try entry.readKey()
                        switch (ek.field, ek.wire) {
                        case (1, .varint): rpid = try entry.readSignedInt()
                        case (2, .lengthDelimited): replyReader = try entry.readSubmessage()
                        default: try entry.skipField(wire: ek.wire)
                        }
                    }
                    if rpid > 0, let replyReader, let content = try decodeTranslatedContent(from: replyReader) {
                        translated[rpid] = content
                    }
                default: try reader.skipField(wire: key.wire)
                }
            }
            return translated
        }
    }
    private static func decodeTranslatedContent(from initialReader: BiliProtoReader) throws -> CommentContent? {
        var reader = initialReader
        var translatedReader, fallbackContentReader: BiliProtoReader?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (12, .lengthDelimited): fallbackContentReader = try reader.readSubmessage()
            case (17, .lengthDelimited): translatedReader = try reader.readSubmessage()
            default: try reader.skipField(wire: key.wire)
            }
        }
        guard let targetReader = translatedReader ?? fallbackContentReader else { return nil }
        return try BiliReplyMainListCodec.decodeContent(targetReader)
    }
}

private nonisolated let riskControlCommentLogger = Logger(subsystem: "cc.bili", category: "RiskControl")

// MARK: - BiliAPIClient Comments, Danmaku & Interactions

extension BiliAPIClient {
    private static var skipsCommentsGrpcChannel: Bool {
        #if DEBUG
            return UITestVideoDetailNetworkFixture.isEnabled
        #else
            return false
        #endif
    }
    nonisolated static func isCommentRequestCancellation(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return true }
        if nsError.domain == "Swift.CancellationError" { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isCommentRequestCancellation(underlying)
        }
        return false
    }
    func canUseCommentsGrpcChannel() async -> Bool {
        let context = await videoListenPlaylistRequestContext()
        let accessKey = Self.commentsGrpcAccessKey(from: context)
        if !accessKey.isEmpty { return true }
        return context.guestModeEnabled || !Self.hasWebSessionCookie(in: context)
    }
    private static func commentsGrpcAccessKey(from context: VideoListenPlaylistRequestContext) -> String {
        context.guestModeEnabled ? "" : (context.appAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }
    private static func hasWebSessionCookie(in context: VideoListenPlaylistRequestContext) -> Bool {
        !(Self.cookieValue(named: "SESSDATA", in: context.cookieHeader)?.trimmingCharacters(
            in: .whitespacesAndNewlines) ?? "").isEmpty
    }
    nonisolated static func decodeCommentsGrpcResponse<T: Sendable>(
        _ framedData: Data,
        priority: TaskPriority = .userInitiated,
        decode: @escaping @Sendable (Data) throws -> T
    ) async throws -> T {
        try await Task.detached(priority: priority) {
            let payload = try BiliListenerPlaylistCodec.unframe(framedData)
            return try decode(payload)
        }.value
    }
    func fetchCommentsViaGrpc(oid: Int, type: Int, cursor: String, sort: CommentSort, rpid: Int? = nil) async throws
        -> CommentPage {
        try await performCommentsGrpcRequest(
            path: BiliReplyMainListCodec.endpointPath,
            message: BiliReplyMainListCodec.encodeRequest(oid: oid, type: type, sort: sort, offset: cursor, rpid: rpid),
            priority: URLSessionTask.highPriority
        ) { try BiliReplyMainListCodec.decodePage($0) }
    }
    func fetchCommentRepliesViaGrpc(oid: Int, type: Int, root: Int, rpid: Int? = nil, sort: CommentSort? = nil,
        offset: String? = nil) async throws -> CommentPage {
        try await performCommentsGrpcRequest(
            path: BiliReplyDetailListCodec.endpointPath, message: BiliReplyDetailListCodec.encodeRequest(
                oid: oid, type: type, root: root, rpid: rpid, sort: sort, offset: offset),
            priority: URLSessionTask.defaultPriority
        ) { try BiliReplyDetailListCodec.decodePage($0) }
    }
    func fetchCommentDialogViaGrpc(oid: Int, type: Int, root: Int, dialog: Int,
        size: Int = BiliReplyDialogListCodec.pageSize, offset: String? = nil) async throws -> CommentPage {
        try await performCommentsGrpcRequest(
            path: BiliReplyDialogListCodec.endpointPath, message: BiliReplyDialogListCodec.encodeRequest(
                oid: oid, type: type, root: root, dialog: dialog, size: size, offset: offset),
            priority: URLSessionTask.defaultPriority
        ) { try BiliReplyDialogListCodec.decodePage($0) }
    }
    func fetchFoldedCommentsViaGrpc(oid: Int, type: Int, foldCard: CommentFoldCard) async throws -> CommentPage {
        try await performCommentsGrpcRequest(
            path: BiliReplyFoldListCodec.endpointPath,
            message: BiliReplyFoldListCodec.encodeRequest(oid: oid, type: type, foldCard: foldCard),
            priority: URLSessionTask.defaultPriority
        ) { try BiliReplyFoldListCodec.decodePage($0) }
    }
    func translateCommentsViaGrpc(oid: Int, type: Int, rpids: [Int]) async throws -> [Int: CommentContent] {
        try await performCommentsGrpcRequest(
            path: BiliReplyTranslateCodec.endpointPath,
            message: BiliReplyTranslateCodec.encodeRequest(type: type, oid: oid, rpids: rpids),
            priority: URLSessionTask.highPriority, requiresAuthentication: true
        ) { try BiliReplyTranslateCodec.decodeResponse($0) }
    }
    private func performCommentsGrpcRequest<T: Sendable>(
        path: String, message: Data, priority: Float, requiresAuthentication: Bool = false,
        decode: @escaping @Sendable (Data) throws -> T
    ) async throws -> T {
        let context = await videoListenPlaylistRequestContext()
        let effectiveAccessKey = Self.commentsGrpcAccessKey(from: context)
        if requiresAuthentication {
            guard !effectiveAccessKey.isEmpty else { throw BiliReplyMainListCodec.CodecError.invalidResponse }
        } else if !context.guestModeEnabled && effectiveAccessKey.isEmpty && Self.hasWebSessionCookie(in: context) {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        let isAnonymous = effectiveAccessKey.isEmpty
        let primaryCookies = isAnonymous ? context.anonymousCookieHeader : context.cookieHeader
        let secondaryCookies = isAnonymous ? context.cookieHeader : context.anonymousCookieHeader
        let buvid = Self.cookieValue(named: "buvid3", in: primaryCookies)
            ?? Self.cookieValue(named: "buvid4", in: primaryCookies)
            ?? Self.cookieValue(named: "buvid3", in: secondaryCookies)
            ?? Self.cookieValue(named: "buvid4", in: secondaryCookies) ?? ""
        let profile = BiliAppSigner.Profile.androidHD
        let headers = BiliListenerPlaylistCodec.grpcHeaders(
            accessKey: effectiveAccessKey, buvid: buvid, networkClass: PlaybackEnvironment.current.networkClass,
            traceID: Self.piliPlusTraceID())
        var request = try await makeRequest(
            base: appURL, path: path, query: [:], referer: "https://www.bilibili.com", userAgent: profile.userAgent,
            cookieHeader: primaryCookies, additionalHeaders: headers, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.httpBody = BiliListenerPlaylistCodec.frame(message)
        let (data, response) = try await self.data(for: request, priority: priority, retryPolicy: .api)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw BiliReplyMainListCodec.CodecError.invalidResponse
        }
        for header in ["bili-status-code", "grpc-status"] {
            if let status = httpResponse.value(forHTTPHeaderField: header), Int(status) ?? 1 != 0 {
                throw BiliReplyMainListCodec.CodecError.invalidResponse
            }
        }
        return try await Self.decodeCommentsGrpcResponse(data, priority: .userInitiated, decode: decode)
    }
    nonisolated static func defaultCommentReferer(oid: String, type: Int) -> String {
        switch type {
        case 1: return "https://www.bilibili.com/video/av\(oid)/"
        case 33: return "https://www.bilibili.com/bangumi/play/ep\(oid)"
        default: return "https://t.bilibili.com/"
        }
    }
    private nonisolated static func resolvedCommentReferer(_ referer: String?, fallback: String) -> String {
        guard let trimmed = referer?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
            let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host, !host.isEmpty
        else { return fallback }
        return trimmed
    }
    @discardableResult func addDynamicComment(oid: String, type: Int, message: String, root: Int? = nil,
        parent: Int? = nil, pictures: [DynamicCommentImage]? = nil, atNameToMid: [String: Int]? = nil,
        syncToDynamic: Bool = false, referer: String? = nil) async throws -> Comment? {
        let normalizedOID = oid.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedOID.isEmpty, type > 0, !normalizedMessage.isEmpty, root.map({ $0 > 0 }) ?? true,
            parent.map({ $0 > 0 }) ?? true, (root == nil) == (parent == nil)
        else { throw BiliAPIError.missingPayload }
        let atNameToMidJSON: String?
        if let validEntries = atNameToMid?.filter({ !$0.key.isEmpty && $0.value > 0 }), !validEntries.isEmpty {
            atNameToMidJSON = String(decoding: try JSONEncoder.bili.encode(validEntries), as: UTF8.self)
        } else {
            atNameToMidJSON = nil
        }
        let picturesJSON: String?
        if let pictures, !pictures.isEmpty {
            picturesJSON = String(decoding: try JSONEncoder.bili.encode(pictures), as: UTF8.self)
        } else {
            picturesJSON = nil
        }
        let initialContext = await interactionRequestContext()
        if let rawAccessKey = initialContext.appAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawAccessKey.isEmpty
        {
            let profile = BiliAppSigner.Profile.androidHD
            let buvid = Self.appLoginBuvid()
            let mid = initialContext.currentUserMID.flatMap { $0 > 0 ? String($0) : nil }
                ?? Self.cookieValue(named: "DedeUserID", in: initialContext.cookieHeader)
            var fields = [
                "access_key": rawAccessKey,
                "oid": normalizedOID,
                "type": String(type),
                "message": normalizedMessage,
                "plat": "2",
                "build": profile.build,
                "mobi_app": profile.mobiApp,
                "platform": profile.platform,
                "channel": profile.channel,
                "c_locale": "zh_CN",
                "s_locale": "zh_CN",
                "statistics": profile.statistics,
            ]
            if let root, let parent {
                fields["root"] = String(root)
                fields["parent"] = String(parent)
            }
            if let atNameToMidJSON { fields["at_name_to_mid"] = atNameToMidJSON }
            if let picturesJSON { fields["pictures"] = picturesJSON }
            if syncToDynamic { fields["sync_to_dynamic"] = "1" }
            let signedFields = BiliAppSigner.sign(fields, profile: profile)
            let url = baseURL.appendingPathComponent("/x/v2/reply/add")
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            request.setValue(BiliURLSessionFactory.responseCompressionHeader, forHTTPHeaderField: "Accept-Encoding")
            request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
            for (key, value) in Self.appSignedHeaders(buvid: buvid, profile: profile, mid: mid) {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
            request.httpBody = Self.formBody(from: signedFields)
            let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority, retryPolicy: .api)
            guard !data.isEmpty else { throw BiliAPIError.emptyData }
            let response: BiliResponse<CommentSubmissionPayload> = try await Self.decode(
                data, priority: URLSessionTask.highPriority)
            riskControlCommentLogger.info(
                "commentSubmit channel=app code=\(response.code, privacy: .public) hasReply=\((response.payload?.reply != nil), privacy: .public)"
            )
            try response.checkCode()
            BiliCommentFirstPageCache.shared.invalidate(oid: normalizedOID, type: type)
            return response.payload?.reply
        }
        let (csrf, interactionContext) = try await requireInteractionCSRF()
        await ensureRiskControlSessionReadyIfNeededForWrite()
        let refreshedCookieHeader = await interactionRequestContext().cookieHeader
        let resolvedCookieHeader = refreshedCookieHeader.isEmpty ? interactionContext.cookieHeader : refreshedCookieHeader
        var body = ["oid": normalizedOID, "type": String(type), "message": normalizedMessage, "plat": "1",
            "csrf": csrf]
        if let root, let parent {
            body["root"] = String(root)
            body["parent"] = String(parent)
        }
        if let atNameToMidJSON { body["at_name_to_mid"] = atNameToMidJSON }
        if let picturesJSON { body["pictures"] = picturesJSON }
        if syncToDynamic { body["sync_to_dynamic"] = "1" }
        let resolvedReferer = Self.resolvedCommentReferer(
            referer, fallback: Self.defaultCommentReferer(oid: normalizedOID, type: type))
        let response: BiliResponse<CommentSubmissionPayload> = try await postForm(
            base: baseURL, path: "/x/v2/reply/add", body: body, referer: resolvedReferer,
            userAgent: Self.webUserAgent, cookieHeader: resolvedCookieHeader, retryPolicy: .api)
        riskControlCommentLogger.info(
            "commentSubmit channel=web code=\(response.code, privacy: .public) hasReply=\((response.payload?.reply != nil), privacy: .public)"
        )
        try response.checkCode()
        BiliCommentFirstPageCache.shared.invalidate(oid: normalizedOID, type: type)
        return response.payload?.reply
    }
    func uploadDynamicCommentImage(_ imageData: Data, referer: String? = nil) async throws -> DynamicCommentImage {
        let csrf = try await requireCSRF()
        await ensureRiskControlSessionReadyIfNeededForWrite()
        let resolvedReferer = Self.resolvedCommentReferer(referer, fallback: "https://t.bilibili.com/")
        let boundary = "CiliCiliBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let body = Self.buildMultipartBody(
            boundary: boundary, fields: ["biz": "new_dyn", "category": "daily", "csrf": csrf],
            fileField: "file_up", fileName: "comment.jpg", mimeType: "image/jpeg", fileData: imageData)
        var request = try await makeRequest(
            base: baseURL, path: "/x/dynamic/feed/draw/upload_bfs", query: [:], referer: resolvedReferer,
            userAgent: Self.webUserAgent, cookieHeader: await interactionRequestContext().cookieHeader)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        request.httpBody = body
        let (data, _) = try await data(for: request, priority: URLSessionTask.highPriority, retryPolicy: .api)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let response: BiliResponse<DynamicCommentImageUploadPayload> = try await Self.decode(
            data, priority: URLSessionTask.highPriority)
        guard response.code == 0, let payload = response.payload, let imageURL = payload.imageURL?.trimmedNil,
            let width = payload.width, let height = payload.height
        else { throw BiliAPIError.api(code: response.code, message: response.displayMessage) }
        return DynamicCommentImage(
            imageURL: imageURL.normalizedBiliURL(), width: width, height: height, size: payload.size ?? imageData.count)
    }
    func fetchCommentEmotePackages() async throws -> [CommentEmotePackageModel] {
        let response: BiliResponse<CommentEmotePanelPayload> = try await get(
            base: baseURL, path: "/x/emote/user/panel/web", query: ["business": "reply", "web_location": "333.1245"],
            referer: "https://www.bilibili.com/", responseCachePolicy: .long)
        try response.checkCode()
        var seenPackageIDs = Set<Int>()
        return (response.payload?.packages ?? []).enumerated().compactMap { index, package in
            let packageType = package.type ?? 1
            let isTextPackage = packageType == 4
            var seenTokens = Set<String>()
            let emotes = (package.emotes ?? []).compactMap { emote -> BiliInlineEmote? in
                guard let text = emote.text?.trimmedNil, seenTokens.insert(text).inserted else { return nil }
                let url = emote.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard isTextPackage || !url.isEmpty else { return nil }
                return BiliInlineEmote(token: text, url: url, width: emote.width, height: emote.height)
            }
            guard !emotes.isEmpty else { return nil }
            let rawID = package.id ?? (index + 1)
            let resolvedID = seenPackageIDs.insert(rawID).inserted ? rawID : (10_000 + index)
            let title = package.text?.trimmedNil ?? "表情"
            let iconURL = package.url?.trimmedNil?.normalizedBiliURL()
            let sizeTier = package.meta?.size ?? package.emotes?.first?.meta?.size ?? 1
            return CommentEmotePackageModel(id: resolvedID, title: title, iconURL: iconURL, type: packageType,
                emoteSizeTier: max(1, sizeTier), emotes: emotes)
        }
    }
    func setCommentLike(oid: String, type: Int, rpid: Int, liked: Bool, referer: String = "https://www.bilibili.com")
        async throws {
        try await postCommentMutation(path: "/x/v2/reply/action", oid: oid, type: type, rpid: rpid,
            extraBody: ["action": liked ? "1" : "0"], referer: referer, retryPolicy: .idempotentMutation)
    }
    func setCommentDislike(oid: String, type: Int, rpid: Int, disliked: Bool,
        referer: String = "https://www.bilibili.com") async throws {
        try await postCommentMutation(path: "/x/v2/reply/hate", oid: oid, type: type, rpid: rpid,
            extraBody: ["action": disliked ? "1" : "0"], referer: referer, retryPolicy: .idempotentMutation)
    }
    func deleteComment(oid: String, type: Int, rpid: Int, referer: String = "https://www.bilibili.com") async throws {
        try await postCommentMutation(path: "/x/v2/reply/del", oid: oid, type: type, rpid: rpid, extraBody: [:],
            referer: referer, retryPolicy: .api)
    }
    func setCommentPinned(oid: String, type: Int, rpid: Int, pinned: Bool, referer: String = "https://www.bilibili.com")
        async throws {
        try await postCommentMutation(path: "/x/v2/reply/top", oid: oid, type: type, rpid: rpid,
            extraBody: ["action": pinned ? "1" : "0"], referer: referer, retryPolicy: .idempotentMutation)
    }
    func reportComment(oid: String, type: Int, rpid: Int, reasonType: Int, reasonDesc: String? = nil,
        addToBlacklist: Bool = true, referer: String = "https://www.bilibili.com") async throws {
        var extraBody: [String: String] = ["reason": String(reasonType),
            "add_blacklist": addToBlacklist ? "true" : "false", "gaia_source": "main_h5", "platform": "android",
            "scene": "main"]
        if let trimmed = reasonDesc?.trimmedNil { extraBody["content"] = trimmed }
        try await postCommentMutation(path: "/x/v2/reply/report", oid: oid, type: type, rpid: rpid,
            extraBody: extraBody, referer: referer, retryPolicy: .api)
    }
    func translateComment(oid: String, type: Int, rpid: Int) async throws -> CommentContent {
        guard let numericOID = oid.trimmedNil.flatMap(Int.init), numericOID > 0, type > 0, rpid > 0,
            let content = try await translateCommentsViaGrpc(oid: numericOID, type: type, rpids: [rpid])[rpid]
        else { throw BiliAPIError.missingPayload }
        return content
    }
    private func postCommentMutation(path: String, oid: String, type: Int, rpid: Int, extraBody: [String: String],
        referer: String, retryPolicy: BiliNetworkRetryPolicy) async throws {
        guard let normalizedOID = oid.trimmedNil, type > 0, rpid > 0 else { throw BiliAPIError.missingPayload }
        let (csrf, context) = try await requireInteractionCSRF()
        var body = ["oid": normalizedOID, "type": String(type), "rpid": String(rpid), "csrf": csrf]
        for (key, value) in extraBody { body[key] = value }
        try await postFormOK(
            path: path, body: body, referer: referer, cookieHeader: context.cookieHeader, retryPolicy: retryPolicy)
        BiliCommentFirstPageCache.shared.invalidate(oid: normalizedOID, type: type)
    }
    func fetchComments(aid: Int, cursor: String = "", sort: CommentSort = .hot, cookieHeader: String? = nil,
        cursorSource: CommentPageSource? = nil)
        async throws -> CommentPage
    {
        try await fetchComments(
            oid: String(aid), type: 1, cursor: cursor, sort: sort, cookieHeader: cookieHeader, cursorSource: cursorSource)
    }
    func fetchComments(oid: String, type: Int, cursor: String = "", sort: CommentSort = .hot,
        cookieHeader: String? = nil, cursorSource: CommentPageSource? = nil) async throws -> CommentPage {
        let startedAt = CACurrentMediaTime()
        let isPagination = !cursor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let paginationSource = isPagination ? cursorSource : nil
        // A Web cursor belongs to the Web endpoint even if the first page
        // reached it through the gRPC fallback.
        if paginationSource != .web, !Self.skipsCommentsGrpcChannel, cookieHeader == nil,
            let oidNumber = Int(oid), oidNumber > 0,
            await canUseCommentsGrpcChannel() {
            var lastGrpcError: Error?
            for attempt in 0..<2 {
                do {
                    let page = try await fetchCommentsViaGrpc(oid: oidNumber, type: type, cursor: cursor, sort: sort)
                    Self.logCommentChannel(
                        oid: oid,
                        message: "commentSource=grpc items=\(page.replies?.count ?? 0) cursor=\(cursor.isEmpty ? "-" : "set") attempt=\(attempt + 1) ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))")
                    return page.withSource(.grpc)
                } catch {
                    if Self.isCommentRequestCancellation(error) { throw CancellationError() }
                    lastGrpcError = error
                    let reason = String(error.localizedDescription.replacingOccurrences(of: " ", with: "_").prefix(60))
                    Self.logCommentChannel(
                        oid: oid,
                        message: "commentSource=grpcFailed attempt=\(attempt + 1) reason=\(reason) cursor=\(cursor.isEmpty ? "-" : "set")")
                    if attempt == 0 {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        if Task.isCancelled { throw CancellationError() }
                    }
                }
            }
            if isPagination, let lastGrpcError { throw lastGrpcError }
        }
        if paginationSource == .grpc {
            throw BiliAPIError.api(code: -1, message: "评论登录状态已变化，请刷新后重试")
        }
        let pagination =
            cursor.isEmpty
            ? #"{"offset":""}"#
            : String(decoding: try JSONEncoder.bili.encode(CommentPaginationRequest(offset: cursor)), as: UTF8.self)
        let resolvedCookieHeader = await resolvedCommentCookieHeader(cookieHeader)
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL, path: "/x/v2/reply/main", query: [
                "oid": oid, "type": String(type), "mode": sort == .hot ? "3" : "2", "plat": "1",
                "pagination_str": pagination,
            ], cookieHeader: resolvedCookieHeader, cachePolicy: .reloadIgnoringLocalCacheData,
            priority: isPagination ? URLSessionTask.defaultPriority : URLSessionTask.highPriority)
        if response.code != 0 {
            Self.logCommentChannel(
                oid: oid,
                message: "commentSource=webFailed code=\(response.code) ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))")
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        let page = response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
        Self.logCommentChannel(
            oid: oid,
            message: "commentSource=web items=\(page.replies?.count ?? 0) cursor=\(cursor.isEmpty ? "-" : "set") ms=\(Int((CACurrentMediaTime() - startedAt) * 1000))")
        return page.withSource(.web)
    }
    private static func logCommentChannel(oid: String, message: String) {
        PlayerMetricsLog.record(.manifestStage, metricsID: "comments-\(oid)", message: message)
    }
    func fetchCommentReplies(aid: Int, root: Int, page: Int = 1, sort: CommentSort? = nil, cookieHeader: String? = nil,
        offset: String? = nil, rpid: Int? = nil) async throws -> CommentPage {
        try await fetchCommentReplies(oid: String(aid), type: 1, root: root, page: page, sort: sort,
            cookieHeader: cookieHeader, offset: offset, rpid: rpid)
    }
    func fetchCommentReplies(oid: String, type: Int, root: Int, page: Int = 1, sort: CommentSort? = nil,
        cookieHeader: String? = nil, offset: String? = nil, rpid: Int? = nil) async throws -> CommentPage {
        let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesOffsetPagination = normalizedOffset.map { !$0.isEmpty } ?? false
        if !Self.skipsCommentsGrpcChannel, cookieHeader == nil, usesOffsetPagination || rpid != nil || page == 1,
            let oidNumber = Int(oid), oidNumber > 0, await canUseCommentsGrpcChannel() {
            do {
                return try await fetchCommentRepliesViaGrpc(
                    oid: oidNumber, type: type, root: root, rpid: rpid, sort: sort, offset: normalizedOffset)
            } catch {
                if Self.isCommentRequestCancellation(error) { throw CancellationError() }
                if usesOffsetPagination { throw error }
            }
        }
        var query = ["oid": oid, "type": String(type), "root": String(root), "pn": String(page), "ps": "20"]
        if let sort { query["sort"] = sort == .time ? "1" : "2" }
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL, path: "/x/v2/reply/reply", query: query,
            cookieHeader: await resolvedCommentCookieHeader(cookieHeader), cachePolicy: .reloadIgnoringLocalCacheData,
            priority: URLSessionTask.defaultPriority)
        try response.checkCode()
        return response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
    }
    func fetchCommentDialog(aid: Int, root: Int, dialog: Int, size: Int = 20, cookieHeader: String? = nil,
        offset: String? = nil) async throws -> CommentPage {
        try await fetchCommentDialog(oid: String(aid), type: 1, root: root, dialog: dialog, size: size,
            cookieHeader: cookieHeader, offset: offset)
    }
    func fetchCommentDialog(oid: String, type: Int, root: Int, dialog: Int, size: Int = 20,
        cookieHeader: String? = nil, offset: String? = nil) async throws -> CommentPage {
        let normalizedOffset = offset?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesOffsetPagination = normalizedOffset.map { !$0.isEmpty } ?? false
        if !Self.skipsCommentsGrpcChannel, cookieHeader == nil, let oidNumber = Int(oid), oidNumber > 0,
            await canUseCommentsGrpcChannel() {
            do {
                return try await fetchCommentDialogViaGrpc(
                    oid: oidNumber, type: type, root: root, dialog: dialog, size: size, offset: normalizedOffset)
            } catch {
                if Self.isCommentRequestCancellation(error) { throw CancellationError() }
                if usesOffsetPagination { throw error }
            }
        }
        let response: BiliResponse<CommentPage> = try await get(
            base: baseURL, path: "/x/v2/reply/dialog/cursor", query: [
                "oid": oid, "type": String(type), "root": String(root), "dialog": String(dialog), "size": String(size),
            ], cookieHeader: await resolvedCommentCookieHeader(cookieHeader),
            cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.defaultPriority)
        try response.checkCode()
        return response.payload ?? CommentPage(replies: [], topReplies: [], cursor: nil)
    }
    func fetchFoldedComments(oid: String, type: Int, foldCard: CommentFoldCard) async throws -> CommentPage {
        guard let oidNumber = Int(oid), oidNumber > 0 else { throw BiliAPIError.missingPayload }
        return try await fetchFoldedCommentsViaGrpc(oid: oidNumber, type: type, foldCard: foldCard)
    }
    private func resolvedCommentCookieHeader(_ cookieHeader: String?) async -> String {
        if let cookieHeader { return cookieHeader }
        let context = await transportRequestContext(purpose: .interaction)
        return context.guestModeEnabled ? context.anonymousCookieHeader : context.cookieHeader
    }
    // MARK: - Danmaku
    nonisolated static func parseDanmakuXML(_ data: Data, context: DanmakuXMLParseContext) async throws -> [DanmakuItem]
    {
        try await Task.detached(priority: .userInitiated) {
            try DanmakuXMLParser(cid: context.cid, maxItems: context.maxItems).parse(data: data)
        }.value
    }
    nonisolated static func parseDanmakuSegment(_ data: Data, context: DanmakuSegmentParseContext) async throws
        -> [DanmakuItem]
    { try await parseDanmakuSegmentResult(data, context: context).items }
    nonisolated static func parseDanmakuSegmentResult(_ data: Data, context: DanmakuSegmentParseContext) async throws
        -> DanmakuSegmentParseResult {
        try await Task.detached(priority: .userInitiated) {
            try DanmakuSegmentProtobufParser(cid: context.cid, segmentIndex: context.segmentIndex,
                maxItems: context.maxItems).parseResult(data: data)
        }.value
    }
    private nonisolated static let danmakuErrorMessages: [Int: String] = [
        -101: "请先登录账号后再发送弹幕", -102: "账号已被封禁，暂无法发送弹幕", -111: "登录校验已失效，请重新登录", -400: "弹幕参数无效", 36_700: "系统繁忙，请稍后再试",
        36_701: "弹幕包含敏感词，无法发送", 36_702: "弹幕字数不能超过 100 字", 36_703: "发送弹幕过于频繁，请稍后再试", 36_704: "当前视频已禁止发送弹幕",
        36_705: "当前账号等级不足，暂无法发送该类型弹幕", 36_706: "当前账号等级不足，无法发送顶端弹幕", 36_707: "当前账号等级不足，无法发送底端弹幕",
        36_708: "当前账号等级不足，无法发送彩色弹幕", 36_714: "弹幕发送时间不合法", 36_715: "当前视频弹幕数量已达上限"]
    nonisolated static func danmakuPostErrorMessage(code: Int, fallback: String) -> String {
        danmakuErrorMessages[code] ?? (fallback.isEmpty ? "发送弹幕失败（错误码 \(code)）" : fallback)
    }
    func danmakuRequestContext() async -> DanmakuRequestContext {
        let snapshot = requestSnapshot()
        return DanmakuRequestContext(commentURL: commentURL, apiURL: baseURL,
            guestModeCookieHeader: snapshot.guestModeEnabled ? snapshot.anonymousCookieHeader : nil)
    }
    func fetchDanmakuData(for request: URLRequest, priority: Float = URLSessionTask.defaultPriority) async throws
        -> (Data, URLResponse)
    {
        try await data(for: request, priority: priority)
    }
    func fetchDanmaku(cid: Int) async throws -> [DanmakuItem] {
        if let cached = await DanmakuResourceCache.shared.danmaku(for: cid, segmentIndex: 0) { return cached }
        return try await ResourceRequestLimiter.shared.runDanmaku { [self] in
            if let cached = await DanmakuResourceCache.shared.danmaku(for: cid, segmentIndex: 0) { return cached }
            let context = await danmakuRequestContext()
            var request = try await makeRequest(base: context.commentURL, path: "/\(cid).xml", query: [:],
                referer: "https://www.bilibili.com", userAgent: Self.webUserAgent,
                cookieHeader: context.guestModeCookieHeader, cachePolicy: .returnCacheDataElseLoad)
            request.networkServiceType = .responsiveData
            request.timeoutInterval = 8
            request.setValue("application/xml,text/xml,*/*", forHTTPHeaderField: "Accept")
            let (data, response) = try await fetchDanmakuData(for: request)
            guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode),
                !data.isEmpty
            else { throw BiliAPIError.emptyData }
            let items = try await Self.parseDanmakuXML(data, context: DanmakuXMLParseContext(cid: cid))
            await DanmakuResourceCache.shared.storeDanmaku(items, for: cid, segmentIndex: 0)
            return items
        }
    }
    func fetchDanmakuSegment(cid: Int, segmentIndex: Int) async throws -> [DanmakuItem] {
        try await fetchDanmakuSegmentWithState(cid: cid, segmentIndex: segmentIndex).items
    }
    func fetchDanmakuSegmentWithState(
        cid: Int, segmentIndex: Int, priority: Float = URLSessionTask.defaultPriority
    ) async throws -> DanmakuSegmentFetchResult {
        let normalizedSegmentIndex = max(1, segmentIndex)
        return try await DanmakuResourceCache.shared.coalescedFetchSegment(
            cid: cid, segmentIndex: normalizedSegmentIndex
        ) { [self] in
            try await ResourceRequestLimiter.shared.runDanmaku { [self] in
                if let cached = await DanmakuResourceCache.shared.danmaku(for: cid, segmentIndex: normalizedSegmentIndex)
                {
                    return DanmakuSegmentFetchResult(
                        items: cached,
                        isClosedByOwner: await DanmakuResourceCache.shared.isDanmakuClosedByOwner(for: cid))
                }
                let context = await self.danmakuRequestContext()
                var request = try await self.makeRequest(base: context.apiURL, path: "/x/v2/dm/web/seg.so",
                    query: ["type": "1", "oid": String(cid), "segment_index": String(normalizedSegmentIndex)],
                    referer: "https://www.bilibili.com", userAgent: Self.webUserAgent,
                    cookieHeader: context.guestModeCookieHeader, cachePolicy: .returnCacheDataElseLoad)
                request.networkServiceType = .responsiveData
                request.timeoutInterval = 8
                request.setValue("application/octet-stream,*/*", forHTTPHeaderField: "Accept")
                let (data, response) = try await self.fetchDanmakuData(for: request, priority: priority)
                guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode)
                else {
                    throw BiliAPIError.emptyData
                }
                let parsed = try await Self.parseDanmakuSegmentResult(
                    data, context: DanmakuSegmentParseContext(cid: cid, segmentIndex: normalizedSegmentIndex))
                await DanmakuResourceCache.shared.storeDanmaku(
                    parsed.items, for: cid, segmentIndex: normalizedSegmentIndex)
                if parsed.isClosedByOwner { await DanmakuResourceCache.shared.storeDanmakuClosedByOwner(true, for: cid) }
                return DanmakuSegmentFetchResult(items: parsed.items, isClosedByOwner: parsed.isClosedByOwner)
            }
        }
    }
    func sendVideoDanmaku(_ request: DanmakuPostRequest) async throws -> DanmakuPostResponse {
        let trimmed = request.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BiliAPIError.api(code: -400, message: "请输入弹幕内容") }
        guard trimmed.count <= DanmakuSendStylePreference.maxMessageLength else {
            throw BiliAPIError.api(code: 36_702, message: Self.danmakuPostErrorMessage(code: 36_702, fallback: ""))
        }
        guard request.cid > 0, !request.bvid.isEmpty else { throw BiliAPIError.missingPayload }
        let normalizedRequest = DanmakuPostRequest(cid: request.cid, bvid: request.bvid, message: trimmed,
            progressMilliseconds: request.progressMilliseconds, mode: request.mode, fontSize: request.fontSize,
            colorRGB: request.colorRGB, isVIPColorful: request.isVIPColorful, isUploaderBadge: request.isUploaderBadge)
        let (csrf, context) = try await requireInteractionCSRF()
        let body = normalizedRequest.formFields(csrf: csrf,
            rndMicroseconds: Int64(Date().timeIntervalSince1970 * 1_000_000))
        let response: BiliResponse<DanmakuPostResponse> = try await postForm(
            base: baseURL, path: "/x/v2/dm/post", body: body,
            referer: "https://www.bilibili.com/video/\(normalizedRequest.bvid)", userAgent: Self.webUserAgent,
            cookieHeader: context.cookieHeader, retryPolicy: BiliNetworkRetryPolicy(
                label: "danmakuPost", attempts: 1, baseDelayNanoseconds: 0, maxDelayNanoseconds: 0,
                jitterNanoseconds: 0, retryMethods: []))
        guard response.code == 0 else {
            throw BiliAPIError.api(code: response.code,
                message: Self.danmakuPostErrorMessage(code: response.code, fallback: response.displayMessage ?? ""))
        }
        return response.payload ?? DanmakuPostResponse(dmid: nil, dmidStr: nil)
    }
    // MARK: - Interactions
    private func favoriteFolderSummaries(rid: Int? = nil, context: InteractionRequestContext) async throws
        -> [FavoriteFolder] {
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        guard let userMID = context.currentUserMID, userMID > 0 else { throw BiliAPIError.missingPayload }
        var query = ["up_mid": String(userMID), "type": "2"]
        if let rid { query["rid"] = String(rid) }
        let response: BiliResponse<FavoriteFolderListData> = try await get(
            base: baseURL, path: "/x/v3/fav/folder/created/list-all", query: query, cookieHeader: context.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData)
        try response.checkCode()
        return response.payload?.list ?? []
    }
    func fetchVideoInteractionState(aid: Int, bvid: String?) async throws -> VideoInteractionState {
        let context = await interactionRequestContext()
        guard context.isLoggedIn || context.appAccessKey?.isEmpty == false else { throw BiliAPIError.missingSESSDATA }
        do {
            var query = ["aid": String(aid)]
            if let bvid, !bvid.isEmpty { query["bvid"] = bvid }
            if !context.isLoggedIn, let accessKey = context.appAccessKey, !accessKey.isEmpty {
                query["access_key"] = accessKey
            }
            let relationState: VideoArchiveRelationState = try await getPayload(
                path: "/x/web-interface/archive/relation", query: query, cookieHeader: context.cookieHeader,
                cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.defaultPriority)
            var state = relationState.interactionState
            state.isFollowing = false
            return state
        } catch is CancellationError { throw CancellationError() } catch {}
        guard context.isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        async let like: BiliResponse<Int> = get(base: baseURL, path: "/x/web-interface/archive/has/like",
            query: ["aid": String(aid)], cookieHeader: context.cookieHeader,
            cachePolicy: .reloadIgnoringLocalCacheData, priority: URLSessionTask.defaultPriority)
        async let coin: BiliResponse<VideoCoinState> = get(
            base: baseURL, path: "/x/web-interface/archive/coins", query: ["aid": String(aid)],
            cookieHeader: context.cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData,
            priority: URLSessionTask.defaultPriority)
        async let favorite: BiliResponse<VideoFavoriteState> = get(
            base: baseURL, path: "/x/v2/fav/video/favoured", query: ["aid": String(aid)],
            cookieHeader: context.cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData,
            priority: URLSessionTask.defaultPriority)
        let (likeResponse, coinResponse, favoriteResponse) = try await (like, coin, favorite)
        try likeResponse.checkCode()
        try coinResponse.checkCode()
        try favoriteResponse.checkCode()
        return VideoInteractionState(
            isLiked: (likeResponse.payload ?? 0) == 1, coinCount: coinResponse.payload?.multiply ?? 0,
            isFavorited: favoriteResponse.payload?.favoured ?? false, isFollowing: false)
    }
    func toggleVideoLike(aid: Int, liked: Bool) async throws {
        let (csrf, context) = try await requireInteractionCSRF()
        try await postFormOK(
            path: "/x/web-interface/archive/like", body: [
                "aid": String(aid), "like": liked ? "1" : "2", "csrf": csrf, "cross_domain": "true",
                "source": "web_normal", "ga": "1",
            ], cookieHeader: context.cookieHeader, retryPolicy: .idempotentMutation)
    }
    private nonisolated struct DynamicThumbRequestBody: Encodable {
        let dynIDStr: String
        let up: Int
        enum CodingKeys: String, CodingKey {
            case dynIDStr = "dyn_id_str", up
        }
    }
    func setDynamicLike(dynamicID: String, liked: Bool) async throws {
        guard let normalizedID = dynamicID.trimmedNil else { throw BiliAPIError.missingPayload }
        let (csrf, context) = try await requireInteractionCSRF()
        var request = try await makeRequest(base: baseURL, path: "/x/dynamic/feed/dyn/thumb", query: ["csrf": csrf],
            referer: "https://t.bilibili.com/\(normalizedID)", cookieHeader: context.cookieHeader)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            DynamicThumbRequestBody(dynIDStr: normalizedID, up: liked ? 1 : 2))
        let (data, _) = try await data(
            for: request, priority: URLSessionTask.highPriority, retryPolicy: .idempotentMutation)
        guard !data.isEmpty else { throw BiliAPIError.emptyData }
        let response: BiliResponse<EmptyBiliPayload> = try await Self.decode(data,
            priority: URLSessionTask.highPriority)
        try response.checkCode()
    }
    @discardableResult func addVideoCoin(aid: Int, multiply: Int = 1, selectLike: Bool = false) async throws -> Bool? {
        guard (1...2).contains(multiply) else { throw BiliAPIError.api(code: -1, message: "投币数量无效") }
        let (csrf, context) = try await requireInteractionCSRF()
        let response: BiliResponse<VideoCoinResponseData>
        if let accessKey = context.appAccessKey, !accessKey.isEmpty {
            let body = BiliAppSigner.sign(
                [
                    "aid": String(aid), "multiply": String(multiply), "select_like": selectLike ? "1" : "0",
                    "access_key": accessKey, ], profile: .androidLogin)
            response = try await postForm(base: appURL, path: "/x/v2/view/coin/add", body: body,
                userAgent: BiliAppSigner.Profile.androidLogin.userAgent)
        } else {
            response = try await postForm(
                base: baseURL, path: "/x/web-interface/coin/add", body: [
                    "aid": String(aid), "multiply": String(multiply), "select_like": selectLike ? "1" : "0",
                    "csrf": csrf, "cross_domain": "true", "source": "web_normal", "ga": "1",
                ], cookieHeader: context.cookieHeader)
        }
        guard response.code == 0 else {
            if response.code == -401, response.payload?.requiresVerification == true {
                throw BiliAPIError.api(code: response.code, message: "B站要求安全验证，请在官方页面验证并确认投币状态")
            }
            throw BiliAPIError.api(code: response.code, message: response.displayMessage)
        }
        return response.payload?.like
    }
    func setVideoFavorite(aid: Int, favorited: Bool) async throws {
        let (csrf, context) = try await requireInteractionCSRF()
        let folderIDs = try await favoriteFolderSummaries(rid: aid, context: context).filter { $0.id > 0 }.map(\.id)
        let targetIDs: [Int]
        if favorited {
            guard let folderID = folderIDs.first else { throw BiliAPIError.missingPayload }
            targetIDs = [folderID]
        } else {
            guard !folderIDs.isEmpty else { throw BiliAPIError.missingPayload }
            targetIDs = folderIDs
        }
        let joined = targetIDs.map(String.init).joined(separator: ",")
        try await submitFavoriteMutation(aid: aid, addMediaIDs: favorited ? joined : "",
            delMediaIDs: favorited ? "" : joined, csrf: csrf, cookieHeader: context.cookieHeader)
        await MainActor.run { libraryStore.recordAccountLibraryChange() }
    }
    func fetchFavoriteFolders(for aid: Int? = nil) async throws -> [FavoriteFolder] {
        try await favoriteFolderSummaries(rid: aid, context: await interactionRequestContext()).filter { $0.id > 0 }
    }
    func setVideoFavorite(aid: Int, addFolderIDs: Set<Int>, removeFolderIDs: Set<Int>) async throws {
        let (csrf, context) = try await requireInteractionCSRF()
        let addIDs = addFolderIDs.filter { $0 > 0 && !removeFolderIDs.contains($0) }.sorted()
        let removeIDs = removeFolderIDs.filter { $0 > 0 && !addFolderIDs.contains($0) }.sorted()
        guard !addIDs.isEmpty || !removeIDs.isEmpty else { return }
        try await submitFavoriteMutation(aid: aid, addMediaIDs: addIDs.map(String.init).joined(separator: ","),
            delMediaIDs: removeIDs.map(String.init).joined(separator: ","), csrf: csrf,
            cookieHeader: context.cookieHeader)
        await MainActor.run { libraryStore.recordAccountLibraryChange() }
    }
    private func submitFavoriteMutation(aid: Int, addMediaIDs: String, delMediaIDs: String, csrf: String,
        cookieHeader: String) async throws {
        try await postFormOK(
            path: "/x/v3/fav/resource/deal", body: [
                "rid": String(aid), "type": "2", "add_media_ids": addMediaIDs, "del_media_ids": delMediaIDs,
                "csrf": csrf, "platform": "web", "gaia_source": "web_normal", "ga": "1",
            ], cookieHeader: cookieHeader)
    }
    func setUploaderFollowing(mid: Int, following: Bool, expectedAccountMID: Int? = nil) async throws {
        try await modifyUploaderRelation(
            mid: mid, action: following ? "1" : "2", expectedAccountMID: expectedAccountMID)
    }
    func blockUploader(mid: Int) async throws {
        guard mid > 0 else { throw BiliAPIError.missingPayload }
        try await modifyUploaderRelation(mid: mid, action: "5")
    }
    func unblockUploader(mid: Int, expectedAccountMID: Int) async throws {
        guard mid > 0 else { throw BiliAPIError.missingPayload }
        try await modifyUploaderRelation(mid: mid, action: "6", expectedAccountMID: expectedAccountMID)
    }
    func fetchAccountBlacklist(page: Int, expectedAccountMID: Int) async throws -> AccountBlacklistPage {
        let context = await interactionRequestContext(purpose: .main)
        guard context.currentUserMID == expectedAccountMID else { throw BiliAPIError.missingSESSDATA }
        var query = ["pn": String(page), "ps": "50"]
        if !context.isLoggedIn {
            guard let key = context.appAccessKey, !key.isEmpty else { throw BiliAPIError.missingSESSDATA }
            query["access_key"] = key
        }
        return try await getPayload(
            path: "/x/relation/blacks", query: query, userAgent: Self.webUserAgent, cookieHeader: context.cookieHeader)
    }
    private func modifyUploaderRelation(mid: Int, action: String, expectedAccountMID: Int? = nil) async throws {
        let context = await interactionRequestContext(purpose: .main)
        if let expectedAccountMID, context.currentUserMID != expectedAccountMID { throw BiliAPIError.missingSESSDATA }
        if let csrf = context.csrfToken, context.isLoggedIn {
            try await postFormOK(
                path: "/x/relation/modify", body: [
                    "fid": String(mid), "act": action, "re_src": "11", "csrf": csrf, "gaia_source": "web_normal",
                    "ga": "1", ], cookieHeader: context.cookieHeader)
            return
        }
        if let accessKey = context.appAccessKey, !accessKey.isEmpty {
            let profile = BiliAppSigner.Profile.androidLogin
            let response: BiliResponse<EmptyBiliPayload> = try await postSignedAPIForm(
                path: "/x/relation/modify", fields: [
                    "access_key": accessKey, "fid": String(mid), "act": action, "re_src": "11",
                    "gaia_source": "app_normal", ], profile: profile, cookieHeader: context.cookieHeader,
                additionalHeaders: Self.interactionAppHeaders(cookieHeader: context.cookieHeader, profile: profile))
            try response.checkCode()
            return
        }
        throw BiliAPIError.missingSESSDATA
    }
}

private nonisolated final class PinnedLotteryDynamicVerdictCache: Sendable {
    static let shared = PinnedLotteryDynamicVerdictCache()
    private static let maxEntries = 256
    private struct State: Sendable {
        var verdictByDynamicID: [String: Bool] = [:]
        var verdictByShortURL: [String: Bool] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    func dynamicVerdict(for id: String) -> Bool? {
        state.withLock { $0.verdictByDynamicID[id] }
    }
    func setDynamicVerdict(_ verdict: Bool, for id: String) {
        state.withLock { s in
            if s.verdictByDynamicID.count >= Self.maxEntries {
                s.verdictByDynamicID.removeAll(keepingCapacity: true)
            }
            s.verdictByDynamicID[id] = verdict
        }
    }
    func shortURLVerdict(for urlString: String) -> Bool? {
        state.withLock { $0.verdictByShortURL[urlString] }
    }
    func setShortURLVerdict(_ verdict: Bool, for urlString: String) {
        state.withLock { s in
            if s.verdictByShortURL.count >= Self.maxEntries {
                s.verdictByShortURL.removeAll(keepingCapacity: true)
            }
            s.verdictByShortURL[urlString] = verdict
        }
    }
    func reset() {
        state.withLock { s in
            s.verdictByDynamicID.removeAll()
            s.verdictByShortURL.removeAll()
        }
    }
}

extension BiliAPIClient {
    nonisolated static func cachedPinnedLotteryDynamicVerdict(for comment: Comment) -> Bool? {
        guard comment.isPinned else { return false }
        let targets = comment.pinnedDynamicLinkTargets
        guard targets.hasAnyCandidate else { return false }
        let cache = PinnedLotteryDynamicVerdictCache.shared
        let dynamicCandidates = Array(targets.dynamicIDs.prefix(2))
        let shortCandidates = Array(targets.shortURLs.prefix(2))
        if dynamicCandidates.contains(where: { cache.dynamicVerdict(for: $0) == true })
            || shortCandidates.contains(where: { cache.shortURLVerdict(for: $0.absoluteString) == true })
        { return true }
        let allDynamicFalse = dynamicCandidates.allSatisfy { cache.dynamicVerdict(for: $0) == false }
        let allShortFalse = shortCandidates.allSatisfy { cache.shortURLVerdict(for: $0.absoluteString) == false }
        return (allDynamicFalse && allShortFalse) ? false : nil
    }
    #if DEBUG
    nonisolated static func resetPinnedLotteryDynamicVerdictCacheForTesting() {
        PinnedLotteryDynamicVerdictCache.shared.reset()
    }
    #endif
    nonisolated func verifyPinnedCommentLinksToLotteryDynamic(
        _ comment: Comment,
        resolveShortURL: (@Sendable (URL) async -> URL?)? = nil
    ) async -> Bool {
        guard comment.isPinned else { return false }
        if comment.containsPinnedLotteryDynamic { return true }
        if let cached = Self.cachedPinnedLotteryDynamicVerdict(for: comment) { return cached }
        let targets = comment.pinnedDynamicLinkTargets
        guard targets.hasAnyCandidate else { return false }
        let cache = PinnedLotteryDynamicVerdictCache.shared
        func checkDynamicID(_ dynamicID: String) async -> Bool? {
            if let cached = cache.dynamicVerdict(for: dynamicID) { return cached }
            guard !Task.isCancelled else { return nil }
            let item: DynamicFeedItem? = await withTaskGroup(of: DynamicFeedItem?.self) { group in
                group.addTask { try? await self.fetchDynamicDetail(id: dynamicID) }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    return nil
                }
                guard let first = await group.next() else { return nil }
                group.cancelAll()
                return first
            }
            guard let item else { return nil }
            let isLottery = item.containsLotteryPromotion
            cache.setDynamicVerdict(isLottery, for: dynamicID)
            return isLottery
        }
        for dynamicID in targets.dynamicIDs.prefix(2) {
            if await checkDynamicID(dynamicID) == true { return true }
        }
        for shortURL in targets.shortURLs.prefix(2) {
            let shortKey = shortURL.absoluteString
            if let cachedShort = cache.shortURLVerdict(for: shortKey) {
                if cachedShort { return true }
                continue
            }
            guard !Task.isCancelled else { return false }
            let resolved: URL?
            if let resolveShortURL {
                resolved = await resolveShortURL(shortURL)
            } else {
                resolved = await AppLinkRouter.resolveShortBiliRedirectURL(from: shortURL)
            }
            guard let resolved else { continue }
            if BiliContentFilter.isLotteryMetadataText(resolved.absoluteString) {
                cache.setShortURLVerdict(true, for: shortKey)
                return true
            }
            let resolvedIDs = BiliContentFilter.extractDynamicIDs(from: resolved.absoluteString)
            if resolvedIDs.isEmpty {
                cache.setShortURLVerdict(false, for: shortKey)
                continue
            }
            var allResolvedFalse = true
            for dynamicID in resolvedIDs.prefix(2) {
                if let verdict = await checkDynamicID(dynamicID) {
                    if verdict {
                        cache.setShortURLVerdict(true, for: shortKey)
                        return true
                    }
                } else {
                    allResolvedFalse = false
                }
            }
            if allResolvedFalse { cache.setShortURLVerdict(false, for: shortKey) }
        }
        return false
    }
}
