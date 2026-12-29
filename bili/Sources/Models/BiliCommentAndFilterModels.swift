import Foundation
import os


nonisolated struct CommentSubjectControl: Equatable, Hashable, Sendable {
    let upMid: Int?
    let inputDisable: Bool
    let rootText, title: String?
    let count: Int?
    init(upMid: Int? = nil, inputDisable: Bool = false, rootText: String? = nil, title: String? = nil,
        count: Int? = nil) {
        self.upMid = upMid
        self.inputDisable = inputDisable
        self.rootText = rootText
        self.title = title
        self.count = count
    }
}

private nonisolated struct CommentWebControlPayload: Decodable, Sendable {
    let inputDisable: Bool?
    let rootInputText: String?
    enum CodingKeys: String, CodingKey { case inputDisable = "input_disable", rootInputText = "root_input_text" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputDisable = c.lossyBool(.inputDisable)
        rootInputText = c.lossyStr(.rootInputText)
    }
}

private nonisolated struct CommentWebUpperPayload: Decodable, Sendable {
    let mid: Int?
    enum CodingKeys: String, CodingKey { case mid }
    init(from decoder: Decoder) throws { mid = try decoder.container(keyedBy: CodingKeys.self).lossyInt(.mid) }
}

nonisolated struct CommentFoldCard: Equatable, Hashable, Sendable {
    let bottomText: String
    let pageSize: Int?
    let offset: String
}

nonisolated enum CommentPageSource: Equatable, Sendable { case grpc, web }

nonisolated struct CommentPage: Decodable, Sendable {
    let replies, topReplies: [Comment]?
    let root: Comment?
    let cursor: CommentCursor?
    let page: CommentReplyPagination?
    let subjectControl: CommentSubjectControl?
    let foldCard: CommentFoldCard?
    let source: CommentPageSource?
    enum CodingKeys: String, CodingKey {
        case replies, root, cursor, page, control, upper, topReplies = "top_replies"
    }
    init(replies: [Comment]?, topReplies: [Comment]?, root: Comment? = nil, cursor: CommentCursor?,
        page: CommentReplyPagination? = nil, subjectControl: CommentSubjectControl? = nil,
        foldCard: CommentFoldCard? = nil, source: CommentPageSource? = nil) {
        self.replies = replies
        self.topReplies = topReplies
        self.root = root
        self.cursor = cursor
        self.page = page
        self.subjectControl = subjectControl
        self.foldCard = foldCard
        self.source = source
    }
    func withSource(_ source: CommentPageSource) -> CommentPage {
        CommentPage(replies: replies, topReplies: topReplies, root: root, cursor: cursor, page: page,
            subjectControl: subjectControl, foldCard: foldCard, source: source)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = nil
        replies = try c.opt(.replies)
        topReplies = (try c.opt(.topReplies) as [Comment]?)?.map { $0.markingPinned() }
        root = try c.opt(.root)
        cursor = try c.opt(.cursor)
        page = try c.opt(.page)
        foldCard = nil
        let webControl: CommentWebControlPayload? = c.soft(.control)
        let webUpper: CommentWebUpperPayload? = c.soft(.upper)
        subjectControl = (webControl != nil || webUpper != nil)
            ? CommentSubjectControl(upMid: webUpper?.mid, inputDisable: webControl?.inputDisable ?? false,
                rootText: webControl?.rootInputText?.trimmedNil, title: nil, count: page?.count) : nil
    }
    nonisolated func hasMoreReplyPages(requestedPage: Int) -> Bool {
        let receivedCount = replies?.count ?? 0
        guard receivedCount > 0 else { return false }
        if let p = page, let size = p.size, let num = p.num, let count = p.count, size > 0, num > 0, count >= 0 {
            return max(requestedPage, num) < (count + size - 1) / size
        }
        return receivedCount >= 20
    }
}

nonisolated struct CommentReplyPagination: Decodable, Sendable {
    let num, size, count: Int?
}

nonisolated enum CommentThreadPaginationPolicy {
    static func hasMoreReplies(page: CommentPage, requestedPage: Int, requestOffset: String?, reset: Bool,
        existingCount: Int, mergedCount: Int) -> Bool {
        guard (page.replies?.count ?? 0) > 0, reset || mergedCount > existingCount else { return false }
        if let serverTotal = page.root?.replyCount, serverTotal >= 0, mergedCount >= serverTotal { return false }
        if let cursor = page.cursor {
            guard cursor.isEnd != true, let nextOffset = cursor.effectiveNext, !nextOffset.isEmpty else { return false }
            return reset || requestOffset?.emptyToNil != nextOffset
        }
        return page.hasMoreReplyPages(requestedPage: requestedPage)
    }
    static func hasMoreDialogReplies(page: CommentPage, requestOffset: String?, reset: Bool, existingCount: Int,
        mergedCount: Int) -> Bool {
        guard (page.replies?.count ?? 0) > 0, reset || mergedCount > existingCount,
            let cursor = page.cursor, cursor.isEnd == false, let nextOffset = cursor.effectiveNext, !nextOffset.isEmpty
        else { return false }
        return reset || requestOffset?.emptyToNil != nextOffset
    }
}

nonisolated struct CommentCursor: Decodable, Sendable {
    let next, nextOffset: String?
    let isEnd: Bool?
    var effectiveNext: String? { nextOffset?.trimmedNil ?? next?.trimmedNil }
    enum CodingKeys: String, CodingKey {
        case next, nextOffset = "next_offset", isEnd = "is_end", paginationReply = "pagination_reply"
    }
    init(next: String?, nextOffset: String?, isEnd: Bool?) {
        self.next = next?.trimmedNil
        self.nextOffset = nextOffset?.trimmedNil
        self.isEnd = isEnd
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        next = c.lossyStr(.next)
        let nested: CommentCursorPaginationReply? = c.soft(.paginationReply)
        nextOffset = c.lossyStr(.nextOffset) ?? nested?.nextOffset
        isEnd = c.lossyBool(.isEnd) ?? nested?.isEnd
    }
}

nonisolated private struct CommentCursorPaginationReply: Decodable, Sendable {
    let nextOffset: String?
    let isEnd: Bool?
    enum CodingKeys: String, CodingKey { case nextOffset = "next_offset", isEnd = "is_end" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nextOffset = c.lossyStr(.nextOffset)
        isEnd = c.lossyBool(.isEnd)
    }
}

nonisolated struct CommentTopic: Decodable, Equatable, Hashable, Sendable {
    let title: String
    let link: String?
    let id: Int?
    enum CodingKeys: String, CodingKey { case link, id }
    init(title: String = "", link: String?, id: Int? = nil) {
        self.title = title
        self.link = link
        self.id = id
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = ""
        link = c.lossyStr(.link)
        id = c.lossyInt(.id)
    }
}

nonisolated struct CommentVoteRef: Decodable, Equatable, Hashable, Sendable {
    let id: Int
    let title: String
    let count: Int?
    enum CodingKeys: String, CodingKey { case id, title, count }
    init(id: Int, title: String, count: Int? = nil) {
        self.id = id
        self.title = title
        self.count = count
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lossyInt(.id) ?? 0
        title = c.lossyStr(.title) ?? ""
        count = c.lossyInt(.count)
    }
}

nonisolated struct CommentRichNote: Decodable, Equatable, Hashable, Sendable {
    let summary, clickURL: String?
    let opusID: Int?
    enum CodingKeys: String, CodingKey { case summary, clickURL = "click_url", opusID = "opus_id" }
    init(summary: String? = nil, clickURL: String? = nil, opusID: Int? = nil) {
        self.summary = summary
        self.clickURL = clickURL
        self.opusID = opusID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = c.lossyStr(.summary)
        clickURL = c.lossyStr(.clickURL)
        opusID = c.lossyInt(.opusID)
    }
    var resolvedURL: URL? {
        if let raw = clickURL?.trimmedNil, let url = URL(string: raw.normalizedBiliURL()) ?? URL(string: raw) {
            return url
        }
        return (opusID ?? 0) > 0 ? URL(string: "https://www.bilibili.com/opus/\(opusID!)") : nil
    }
}

nonisolated struct CommentCardLabel: Decodable, Equatable, Hashable, Sendable {
    let textContent: String
    let jumpURL: String?
    enum CodingKeys: String, CodingKey { case textContent = "text_content", jumpURL = "jump_url" }
    init(textContent: String, jumpURL: String? = nil) {
        self.textContent = textContent
        self.jumpURL = jumpURL
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        textContent = c.lossyStr(.textContent) ?? ""
        jumpURL = c.lossyStr(.jumpURL)
    }
}

nonisolated struct CommentVoteOption: Decodable, Equatable, Hashable, Sendable {
    enum LabelKind: Int, Equatable, Hashable, Sendable {
        case unspecified = 0, red = 1, blue = 2, plain = 3
    }
    let labelKind: LabelKind
    let desc: String
    let idx, voteID: Int?
    enum CodingKeys: String, CodingKey { case desc, idx, labelKind = "label_kind", voteID = "vote_id" }
    init(labelKind: LabelKind, desc: String, idx: Int? = nil, voteID: Int? = nil) {
        self.labelKind = labelKind
        self.desc = desc
        self.idx = idx
        self.voteID = voteID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        labelKind = LabelKind(rawValue: c.lossyInt(.labelKind) ?? 0) ?? .unspecified
        desc = c.lossyStr(.desc) ?? ""
        idx = c.lossyInt(.idx)
        voteID = c.lossyInt(.voteID)
    }
}

nonisolated enum CommentTranslationSwitch: Int, Equatable, Hashable, Sendable {
    case unspecified = 0, unsupported = 1, showTranslation = 2, showOrigin = 3
}

nonisolated struct Comment: Identifiable, Decodable, Hashable, Sendable {
    let rpid: Int
    let rootID, parentID, dialogID: Int?
    let member: CommentMember?
    let content: CommentContent?
    let like, ctime: Int?
    let replies: [Comment]?
    let replyCount, likeState: Int?
    let isPinned, isUpLiked, isUpReplied: Bool
    let translationSwitch: CommentTranslationSwitch
    let cardLabels: [CommentCardLabel]
    let voteOption: CommentVoteOption?
    let isNote: Bool
    var id: Int { rpid }
    var canTranslate: Bool { translationSwitch == .showTranslation }
    var hasUpLikedCardLabel: Bool { cardLabels.contains { $0.textContent.trimmedNil == "UP主觉得很赞" } }
    var containsGoodsPromotion: Bool {
        content?.containsGoodsPromotion == true || replies?.contains(where: \.containsGoodsPromotion) == true
    }
    var pinnedDynamicLinkTargets: PinnedDynamicLinkTargets {
        guard isPinned else { return PinnedDynamicLinkTargets(dynamicIDs: [], shortURLs: []) }
        return BiliContentFilter.extractDynamicLinkTargets(from: content)
    }
    var containsPinnedLotteryDynamic: Bool {
        guard isPinned else { return false }
        if content?.containsLotteryMetadata == true { return true }
        if cardLabels.contains(where: {
            BiliContentFilter.isLotteryMetadataText($0.textContent)
                || ($0.jumpURL.map(BiliContentFilter.isLotteryMetadataText) == true)
        }) { return true }
        let titles = BiliContentFilter.jumpURLTitles(in: content?.jumpURLs)
        if titles.contains(where: BiliContentFilter.isLotteryMetadataText) { return true }
        let targets = BiliContentFilter.extractDynamicLinkTargets(from: content)
        let combinedText = ([content?.message] + titles.map(Optional.some))
            .compactMap { $0?.trimmedNil }
            .joined(separator: "\n")
        if targets.hasAnyCandidate {
            return !combinedText.isEmpty && BiliContentFilter.isPinnedLotteryLinkContextText(combinedText)
        }
        guard let message = content?.message?.trimmedNil else { return false }
        return BiliContentFilter.isStrictPinnedLotteryText(message)
    }
    enum CodingKeys: String, CodingKey {
        case rpid, member, content, like, ctime, replies, action, rootID = "root", parentID = "parent"
        case dialogID = "dialog", replyCount = "rcount", likeState = "like_state", isPinned = "is_pinned"
        case isUpLiked = "is_up_liked", isUpReplied = "is_up_replied", upAction = "up_action"
        case replyControl = "reply_control"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rpid = c.lossyInt(.rpid) ?? 0
        rootID = c.lossyInt(.rootID)
        parentID = c.lossyInt(.parentID)
        dialogID = c.lossyInt(.dialogID)
        member = try c.opt(.member)
        content = try c.opt(.content)
        like = c.lossyInt(.like)
        ctime = c.lossyInt(.ctime)
        replies = try c.opt(.replies)
        replyCount = c.lossyInt(.replyCount)
        likeState = c.lossyInt(.action, .likeState)
        let upAction: CommentUpAction? = c.soft(.upAction)
        let rc: CommentReplyControl? = c.soft(.replyControl)
        isPinned = (c.lossyBool(.isPinned) ?? false) || (rc?.isUpTop ?? false)
            || (rc?.isAdminTop ?? false) || (rc?.isVoteTop ?? false)
        isUpLiked = (c.lossyBool(.isUpLiked) ?? false) || (upAction?.like ?? false) || (rc?.upLike ?? false)
        isUpReplied = (c.lossyBool(.isUpReplied) ?? false) || (upAction?.reply ?? false) || (rc?.upReply ?? false)
        translationSwitch = rc?.translationSwitch.flatMap(CommentTranslationSwitch.init(rawValue:)) ?? .unspecified
        cardLabels = rc?.cardLabels?.filter { !$0.textContent.isEmpty } ?? []
        voteOption = rc?.voteOption
        isNote = (rc?.isNote ?? false) || (rc?.isNoteV2 ?? false)
    }
    init(rpid: Int, rootID: Int? = nil, parentID: Int? = nil, dialogID: Int? = nil, member: CommentMember? = nil,
        content: CommentContent? = nil, like: Int? = nil, ctime: Int? = nil, replies: [Comment]? = nil,
        replyCount: Int? = nil, likeState: Int? = nil, isPinned: Bool = false, isUpLiked: Bool = false,
        isUpReplied: Bool = false, translationSwitch: CommentTranslationSwitch = .unspecified,
        cardLabels: [CommentCardLabel] = [], voteOption: CommentVoteOption? = nil, isNote: Bool = false) {
        self.rpid = rpid
        self.rootID = rootID
        self.parentID = parentID
        self.dialogID = dialogID
        self.member = member
        self.content = content
        self.like = like
        self.ctime = ctime
        self.replies = replies
        self.replyCount = replyCount
        self.likeState = likeState
        self.isPinned = isPinned
        self.isUpLiked = isUpLiked
        self.isUpReplied = isUpReplied
        self.translationSwitch = translationSwitch
        self.cardLabels = cardLabels
        self.voteOption = voteOption
        self.isNote = isNote
    }
    private func copy(replies: [Comment]?, replyCount: Int?, isPinned: Bool) -> Comment {
        Comment(rpid: rpid, rootID: rootID, parentID: parentID, dialogID: dialogID, member: member, content: content,
            like: like, ctime: ctime, replies: replies, replyCount: replyCount, likeState: likeState,
            isPinned: isPinned, isUpLiked: isUpLiked, isUpReplied: isUpReplied, translationSwitch: translationSwitch,
            cardLabels: cardLabels, voteOption: voteOption, isNote: isNote)
    }
    func markingPinned() -> Comment { withPinned(true) }
    func withPinned(_ pinned: Bool) -> Comment {
        isPinned == pinned ? self : copy(replies: replies, replyCount: replyCount, isPinned: pinned)
    }
    func withReplies(_ updatedReplies: [Comment]?) -> Comment {
        replies == updatedReplies ? self : copy(replies: updatedReplies, replyCount: replyCount, isPinned: isPinned)
    }
    func withInsertedSubReply(_ reply: Comment) -> Comment {
        var existing = replies ?? []
        if !existing.contains(where: { $0.id == reply.id }) { existing.insert(reply, at: 0) }
        return copy(replies: existing, replyCount: max((replyCount ?? (replies?.count ?? 0)) + 1, existing.count),
            isPinned: isPinned)
    }
    func removingReplies(matching targetRPID: Int) -> Comment {
        guard let existing = replies, existing.contains(where: { $0.id == targetRPID }) else { return self }
        let remaining = existing.filter { $0.id != targetRPID }
        let nextCount = replyCount.map { max(remaining.count, $0 - (existing.count - remaining.count)) }
        return copy(replies: remaining, replyCount: nextCount, isPinned: isPinned)
    }
}

private nonisolated struct CommentUpAction: Decodable, Sendable {
    let like, reply: Bool?
    enum CodingKeys: String, CodingKey { case like, reply }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        like = c.lossyBool(.like)
        reply = c.lossyBool(.reply)
    }
}

private nonisolated struct CommentReplyControl: Decodable, Sendable {
    let upLike, upReply, isUpTop, isAdminTop, isVoteTop, isNote, isNoteV2: Bool?
    let cardLabels: [CommentCardLabel]?
    let voteOption: CommentVoteOption?
    let translationSwitch: Int?
    enum CodingKeys: String, CodingKey {
        case upLike = "up_like", upReply = "up_reply", isUpTop = "is_up_top", isAdminTop = "is_admin_top"
        case isVoteTop = "is_vote_top", isNote = "is_note", isNoteV2 = "is_note_v2", cardLabels = "card_labels"
        case voteOption = "vote_option", translationSwitch = "translation_switch"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upLike = c.lossyBool(.upLike)
        upReply = c.lossyBool(.upReply)
        isUpTop = c.lossyBool(.isUpTop)
        isAdminTop = c.lossyBool(.isAdminTop)
        isVoteTop = c.lossyBool(.isVoteTop)
        isNote = c.lossyBool(.isNote)
        isNoteV2 = c.lossyBool(.isNoteV2)
        cardLabels = c.soft(.cardLabels)
        voteOption = c.soft(.voteOption)
        translationSwitch = c.lossyInt(.translationSwitch)
    }
}

nonisolated struct CommentMember: Decodable, Hashable, Sendable {
    let mid, uname, avatar: String?
    let levelInfo: CommentLevelInfo?
    let isSeniorMember: Bool
    let vipType, vipStatus: Int
    let nicknameColor: String?
    enum CodingKeys: String, CodingKey {
        case mid, uname, avatar, vip, levelInfo = "level_info", isSeniorMember = "is_senior_member"
    }
    init(mid: String?, uname: String?, avatar: String?, levelInfo: CommentLevelInfo? = nil,
        isSeniorMember: Bool = false, vipType: Int = 0, vipStatus: Int = 0, nicknameColor: String? = nil) {
        self.mid = mid
        self.uname = uname
        self.avatar = avatar
        self.levelInfo = levelInfo
        self.isSeniorMember = isSeniorMember
        self.vipType = vipType
        self.vipStatus = vipStatus
        self.nicknameColor = nicknameColor
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyStr(.mid)
        uname = try c.opt(.uname)
        avatar = try c.opt(.avatar)
        levelInfo = try c.opt(.levelInfo)
        isSeniorMember = c.lossyInt(.isSeniorMember) == 1
        let vip: CommentMemberVIP? = c.soft(.vip)
        vipType = vip?.vipType ?? 0
        vipStatus = vip?.vipStatus ?? 0
        nicknameColor = vip?.nicknameColor
    }
    nonisolated var hasVIPNicknameColor: Bool { nicknameColor?.trimmedNil != nil || (vipStatus == 1 && vipType >= 2) }
    nonisolated var videoOwner: VideoOwner? {
        guard let numericMID = mid?.trimmedNil.flatMap(Int.init), numericMID > 0 else { return nil }
        return VideoOwner(mid: numericMID, name: uname?.trimmedNil ?? "用户 \(numericMID)", face: avatar)
    }
}

private nonisolated struct CommentMemberVIP: Decodable, Sendable {
    let vipType, vipStatus: Int?
    let nicknameColor: String?
    enum CodingKeys: String, CodingKey {
        case vipType, type, vipStatus, status, nicknameColorSnake = "nickname_color"
        case nicknameColorCamel = "nicknameColor"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vipType = c.lossyInt(.vipType, .type)
        vipStatus = c.lossyInt(.vipStatus, .status)
        nicknameColor = try c.firstOpt(.nicknameColorSnake, .nicknameColorCamel)
    }
}

nonisolated struct CommentLevelInfo: Hashable, Sendable {
    let currentLevel: Int?
}

nonisolated extension CommentLevelInfo: Decodable {
    enum CodingKeys: String, CodingKey { case currentLevel = "current_level" }
    init(from decoder: Decoder) throws {
        currentLevel = try decoder.container(keyedBy: CodingKeys.self).lossyInt(.currentLevel)
    }
}

private nonisolated struct CommentWebRichText: Decodable, Sendable { let note: CommentRichNote? }

private nonisolated struct CommentContentDynamicKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }
    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

private nonisolated let commentContentKnownStructuredKeys: Set<String> = [
    "message", "emote", "emotes", "pictures", "pics", "images", "jump_url", "jump_urls", "urls",
    "topics", "vote", "rich_text", "max_line", "plat", "device",
]

private nonisolated let commentContentMentionKeys: Set<String> = [
    "at_name_to_mid", "atNameToMid", "at_name_to_mid_map", "atNameToMidMap",
    "members", "member", "at_members", "atMembers", "users", "user",
]

nonisolated struct CommentContent: Decodable, Hashable, Sendable {
    let message: String?
    let emotes: [String: CommentEmote]
    let pictures: [DynamicImageItem]
    let jumpURLs: DynamicJSONValue?
    let mentions: [BiliMention]
    let topics: [String: CommentTopic]
    let vote: CommentVoteRef?
    let richNote: CommentRichNote?
    private let hasGoodsMetadata: Bool
    private let hasLotteryMetadata: Bool
    enum CodingKeys: String, CodingKey {
        case message, emote, emotes, urls, pictures, pics, images, topics, vote, jumpURL = "jump_url"
        case jumpURLs = "jump_urls", richText = "rich_text"
    }
    init(message: String?, emotes: [String: CommentEmote] = [:], pictures: [DynamicImageItem] = [],
        jumpURLs: DynamicJSONValue? = nil, mentions: [BiliMention] = [], topics: [String: CommentTopic] = [:],
        vote: CommentVoteRef? = nil, richNote: CommentRichNote? = nil, hasGoodsMetadata: Bool = false,
        hasLotteryMetadata: Bool = false) {
        self.message = message
        self.emotes = emotes
        self.pictures = pictures
        self.jumpURLs = jumpURLs
        self.mentions = mentions
        self.topics = topics
        self.vote = vote
        self.richNote = richNote
        self.hasGoodsMetadata = hasGoodsMetadata
        self.hasLotteryMetadata = hasLotteryMetadata
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = c.lossyStr(.message)
        emotes = try c.firstOpt(.emote, .emotes) ?? [:]
        jumpURLs = c.soft(.jumpURL, .jumpURLs, .urls)
        pictures = c.soft(.pictures, .pics, .images) ?? []
        topics = c.soft(.topics) ?? [:]
        vote = c.soft(.vote)
        richNote = (c.soft(.richText) as CommentWebRichText?)?.note

        var mentionObject: [String: DynamicJSONValue]?
        var extraGoods = false
        var extraLottery = message.map(BiliContentFilter.isLotteryMetadataText) == true
            || richNote?.summary.map(BiliContentFilter.isLotteryMetadataText) == true
            || richNote?.clickURL.map(BiliContentFilter.isLotteryMetadataText) == true
            || vote.map { BiliContentFilter.isLotteryMetadataText($0.title) } == true
        if !extraGoods {
            extraGoods = richNote?.summary.map(BiliContentFilter.isGoodsText) == true
                || richNote?.clickURL.map(BiliContentFilter.isGoodsText) == true
                || vote.map { BiliContentFilter.isGoodsText($0.title) } == true
        }
        if let dyn = try? decoder.container(keyedBy: CommentContentDynamicKey.self) {
            for key in dyn.allKeys {
                let name = key.stringValue
                if commentContentKnownStructuredKeys.contains(name) { continue }
                let isMentionKey = commentContentMentionKeys.contains(name) || name.trimmedNil?.hasPrefix("@") == true
                if isMentionKey {
                    if let val = try? dyn.decode(DynamicJSONValue.self, forKey: key) {
                        if mentionObject == nil { mentionObject = [:] }
                        mentionObject?[name] = val
                        if !extraGoods, val.containsGoodsMetadata { extraGoods = true }
                        if !extraLottery, val.containsLotteryMetadata { extraLottery = true }
                    }
                } else {
                    if !extraGoods && BiliContentFilter.isGoodsText(name) { extraGoods = true }
                    if !extraLottery && BiliContentFilter.isLotteryMetadataText(name) { extraLottery = true }
                    if !extraGoods || !extraLottery,
                        let val = try? dyn.decode(DynamicJSONValue.self, forKey: key)
                    {
                        let wrapped = DynamicJSONValue.object([name: val])
                        if !extraGoods, wrapped.containsGoodsMetadata { extraGoods = true }
                        if !extraLottery, wrapped.containsLotteryMetadata { extraLottery = true }
                    }
                }
            }
        }
        mentions = BiliMentionExtractor.commentMentions(
            raw: mentionObject.map(DynamicJSONValue.object), message: message, jumpURLs: jumpURLs)
        hasGoodsMetadata = extraGoods
        hasLotteryMetadata = extraLottery
    }
    func emote(for text: String) -> CommentEmote? { emotes[text] ?? emotes.values.first { $0.text == text } }
    var containsGoodsPromotion: Bool {
        hasGoodsMetadata || message.map(BiliContentFilter.isGoodsText) == true
            || jumpURLs?.containsGoodsMetadata == true
    }
    var containsLotteryMetadata: Bool {
        hasLotteryMetadata
            || jumpURLs?.containsLotteryMetadata == true
            || topics.keys.contains(where: BiliContentFilter.isLotteryMetadataText)
            || topics.values.contains {
                BiliContentFilter.isLotteryMetadataText($0.title)
                    || ($0.link.map(BiliContentFilter.isLotteryMetadataText) == true)
            }
    }
}

private nonisolated struct CommentEmoteMeta: Decodable, Sendable { let size: Int? }

nonisolated struct CommentEmote: Decodable, Hashable, Sendable {
    let text, url, gifURL, webpURL: String?
    let width, height, size: Int?
    let jumpURL, jumpTitle: String?
    enum CodingKeys: String, CodingKey {
        case text, url, width, height, size, meta, gifUrl, webpUrl, jumpUrl, gifURL = "gif_url", webpURL = "webp_url"
        case jumpURL = "jump_url", jumpTitle = "jump_title", jumpTitleCamel = "jumpTitle"
    }
    init(text: String?, url: String?, gifURL: String? = nil, webpURL: String? = nil, width: Int? = nil,
        height: Int? = nil, size: Int? = nil, jumpURL: String? = nil, jumpTitle: String? = nil) {
        self.text = text
        self.url = url
        self.gifURL = gifURL
        self.webpURL = webpURL
        self.width = width
        self.height = height
        self.size = size
        self.jumpURL = jumpURL
        self.jumpTitle = jumpTitle
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.lossyStr(.text)
        url = c.lossyStr(.url)
        gifURL = c.lossyStr(.gifURL, .gifUrl)
        webpURL = c.lossyStr(.webpURL, .webpUrl)
        width = c.lossyInt(.width)
        height = c.lossyInt(.height)
        size = c.lossyInt(.size) ?? (c.soft(.meta) as CommentEmoteMeta?)?.size
        jumpURL = c.lossyStr(.jumpURL, .jumpUrl)
        jumpTitle = c.lossyStr(.jumpTitle, .jumpTitleCamel)
    }
    var displayURL: String? { (url ?? webpURL ?? gifURL)?.normalizedBiliURL() }
    var animatedPreviewURL: String? { (webpURL ?? gifURL ?? url)?.normalizedBiliURL() }
    var effectiveSizeScale: Int { max(size ?? 1, 1) }
}

nonisolated struct BiliMention: Hashable, Sendable {
    let text: String
    let mid: Int?
    let url: String?
    init?(text: String?, mid: Int? = nil, url: String? = nil) {
        guard let raw = text?.removingHTMLTags().trimmedNil?.trimmingCharacters(in: CharacterSet(charactersIn: "：:")),
            !raw.isEmpty
        else { return nil }
        self.text = raw.hasPrefix("@") ? raw : "@\(raw)"
        self.mid = mid ?? Self.userMID(in: url)
        self.url = url?.trimmedNil
    }
    var name: String { text.hasPrefix("@") ? String(text.dropFirst()) : text }
    var destinationURL: URL? {
        if let mid, mid > 0 {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "space.bilibili.com"
            components.path = "/\(mid)"
            if !name.isEmpty { components.queryItems = [URLQueryItem(name: "name", value: name)] }
            return components.url
        }
        guard let normalized = url?.normalizedBiliURL() else { return nil }
        if let mid = Self.userMID(in: normalized), mid > 0 { return URL(string: "https://space.bilibili.com/\(mid)") }
        return URL(string: normalized)
    }
    static func userMID(in rawURL: String?) -> Int? {
        guard let normalized = rawURL?.trimmedNil?.normalizedBiliURL() else { return nil }
        if let components = URLComponents(string: normalized) {
            if let queryMID = components.queryItems?.first(where: {
                ["mid", "uid", "vmid"].contains($0.name.lowercased())
            })?.value.flatMap(Int.init) { return queryMID }
            let host = components.host?.lowercased()
            if host == "space.bilibili.com" || host == "space" {
                return components.path.split(separator: "/").compactMap { Int($0) }.first
            }
        }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        for regex in BiliModelCompiledRegex.spaceMIDRegexes {
            if let match = regex.firstMatch(in: normalized, range: range),
                let matchRange = Range(match.range(at: 1), in: normalized), let mid = Int(normalized[matchRange])
            { return mid }
        }
        return nil
    }
}

nonisolated enum BiliMentionExtractor {
    static func commentMentions(raw: DynamicJSONValue?, message _: String?, jumpURLs: DynamicJSONValue?)
        -> [BiliMention]
    { unique(mentions(in: raw, context: .commentRoot) + mentions(in: jumpURLs, context: .jumpURLs)) }
    static func richTextMention(object: [String: DynamicJSONValue], type: String?, text: String?) -> BiliMention? {
        guard type?.uppercased().contains("AT") == true else { return nil }
        let url = object.firstText("jump_url", "jumpUrl", "url", "uri", "link")
        let mid = object.firstInt("rid", "mid", "uid", "user_id", "user_mid", "vmid") ?? BiliMention.userMID(in: url)
        let mentionText = firstNonBlankDynamicText([text, object.firstText("orig_text", "text", "name", "uname")])
        return BiliMention(text: mentionText, mid: mid, url: url)
    }
    private enum Context { case commentRoot, jumpURLs, memberList, nested }
    private static func mentions(in value: DynamicJSONValue?, context: Context) -> [BiliMention] {
        guard let value else { return [] }
        switch value {
        case .array(let values):
            return unique(values.flatMap { mentions(in: $0, context: context == .jumpURLs ? .jumpURLs : .memberList) })
        case .object(let object):
            var result = ["at_name_to_mid", "atNameToMid", "at_name_to_mid_map", "atNameToMidMap"].flatMap { key -> [BiliMention] in
                guard case .object(let map)? = object[key] else { return [] }
                return map.compactMap { BiliMention(text: $0.key, mid: $0.value.intValueForDynamicParsing) }
            }
            for (key, child) in object where key.trimmedNil?.hasPrefix("@") == true {
                let url = firstNavigationalText(in: child)
                let mid = firstMID(in: child) ?? BiliMention.userMID(in: url)
                if let mention = BiliMention(text: key, mid: mid, url: url) { result.append(mention) }
            }
            if context == .memberList, let mention = mentionObject(object) { result.append(mention) }
            for key in ["members", "member", "at_members", "atMembers", "users", "user", "jump_url", "jump_urls",
                "jumpURL", "jumpURLs"] {
                guard let child = object[key] else { continue }
                result.append(contentsOf: mentions(in: child, context: key.lowercased().contains("jump") ? .jumpURLs : .memberList))
            }
            if context == .jumpURLs || context == .nested {
                for child in object.values { result.append(contentsOf: mentions(in: child, context: .nested)) }
            }
            return unique(result)
        case .string, .number, .bool, .null: return []
        }
    }
    private static func mentionObject(_ object: [String: DynamicJSONValue]) -> BiliMention? {
        let url = object.firstText("jump_url", "jumpUrl", "space_url", "spaceUrl", "url", "uri", "link")
        let mid = object.firstInt("mid", "uid", "user_id", "user_mid", "vmid", "rid") ?? BiliMention.userMID(in: url)
        let text = object.firstText("uname", "name", "nickname", "text", "orig_text")
        guard mid != nil || text?.hasPrefix("@") == true || BiliMention.userMID(in: url) != nil else { return nil }
        return BiliMention(text: text, mid: mid, url: url)
    }
    private static func firstMID(in value: DynamicJSONValue) -> Int? {
        switch value {
        case .object(let object):
            object.firstInt("mid", "uid", "user_id", "user_mid", "vmid", "rid")
                ?? BiliMention.userMID(in: firstNavigationalText(in: value))
        case .array(let values): values.lazy.compactMap(firstMID).first
        case .string(let s), .number(let s): BiliMention.userMID(in: s)
        case .bool, .null: nil
        }
    }
    private static func firstNavigationalText(in value: DynamicJSONValue) -> String? {
        switch value {
        case .string(let s), .number(let s): s
        case .array(let values): values.lazy.compactMap(firstNavigationalText).first
        case .object(let object):
            object.firstText(
                "jump_url", "jumpUrl", "space_url", "spaceUrl", "url", "uri", "link", "native_url", "raw_url")
                ?? object.values.lazy.compactMap(firstNavigationalText).first
        case .bool, .null: nil
        }
    }
    private static func unique(_ mentions: [BiliMention]) -> [BiliMention] {
        var seen = Set<String>()
        return mentions.filter { seen.insert("\($0.text)|\($0.mid.map(String.init) ?? "")|\($0.url ?? "")").inserted }
    }
}

enum BiliContentFilter {
    nonisolated static let goodsURLPrefix = "https://gaoneng.bilibili.com/tetris"
    nonisolated static let dynamicAdKeywords = ["领券", "满减", "美团", "清仓", "热卖", "闪购", "神券", "手淘", "淘宝", "推广", "下单", "转转",
        "按摩仪", "拼多多", "优惠券", "百亿补贴", "长按复制", "全网最低", "券后价格", "手机京东", "长按copy", "长按Fu制", "全网zui低"]
    private nonisolated static let pinnedLotteryDrawCountRegex = try? NSRegularExpression(
        pattern: #"(?:抽\s*(?:取|选|送)?|揪)\s*[0-9一二三四五六七八九十两俩几]+\s*(?:位|名|个|份|人)"#,
        options: [.caseInsensitive])
    private nonisolated static let pinnedLotteryActionContextRegex = try? NSRegularExpression(
        pattern: #"(?:转发|评论|关注|点赞|三连|预约|点击).{0,12}(?:抽|开奖|中奖)"#,
        options: [.caseInsensitive])
    private nonisolated static let strictPinnedLotteryActionRegex = try? NSRegularExpression(
        pattern: #"(?:评论区?|动态|转发|关注|三连|预约|点赞).{0,14}(?:抽奖|开奖|中奖)"#,
        options: [.caseInsensitive])
    private nonisolated static let strictPinnedLotteryResultRegex = try? NSRegularExpression(
        pattern: #"(?:开奖|中奖).{0,12}(?:动态|评论|私信|公布|抽)"#,
        options: [.caseInsensitive])
    private nonisolated static let dynamicIDLinkRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:t\.bilibili\.com/|m\.bilibili\.com/dynamic/|(?:www\.)?bilibili\.com/opus/|bilibili://(?:opus/detail|following/detail|dynamic)/)(\d{6,})"#)
    private nonisolated static let shortBiliLinkRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:https?:)?//(?:b23\.tv|bili2233\.cn|bili22\.cn|bili23\.cn|bili33\.cn)/[0-9A-Za-z_-]+"#)
    private nonisolated static let goodsSubstringBytes = Array("goods".utf8)
    private nonisolated static let mallSubstringBytes = Array("mall".utf8)
    private nonisolated static let lotterySubstringBytes = Array("lottery".utf8)
    private nonisolated static let biliSubstringBytes = Array("bili".utf8)
    private nonisolated static let goodsWithGoodsKeywordBytes: [[UInt8]] = [
        "additional_type_goods", "desc_type_goods", "goods_cm_control", "goods_item_id", "goods_prefetched_cache",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsWithMallKeywordBytes: [[UInt8]] = [
        "mall.bilibili.com", "b23.tv/mall", "bilibili.com/mall",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsOtherASCIIBytes: [[UInt8]] = [
        "gaoneng.bilibili.com/tetris", "small_shop",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsCJKBytes: [[UInt8]] = ["会员购", "小黄车"].map { Array($0.utf8) }
    private nonisolated static let lotteryASCIIBytes: [[UInt8]] = [
        "rich_text_node_type_lottery", "richtext_node_type_lottery", "additional_type_lottery",
        "additional_type_upower_lottery", "upower_lottery", "lottery_svr", "/lottery/", "lottery_id=",
        "bilibili://lottery", "gift_lottery", "dynamic_lottery",
    ].map { Array($0.utf8) }
    private nonisolated static let jiangUTF8Bytes = Array("奖".utf8)
    private nonisolated static let chouUTF8Bytes = Array("抽".utf8)
    private nonisolated static let jiuUTF8Bytes = Array("揪".utf8)
    private nonisolated static let yuYueYouLiUTF8Bytes = Array("预约有礼".utf8)
    private nonisolated static let lotteryMetadataJiangCJKBytes: [[UInt8]] = [
        "互动抽奖", "预约抽奖", "充电抽奖", "抽奖动态", "中奖名单", "抽奖结果", "转发抽奖", "评论抽奖", "评论区抽奖", "动态抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let pinnedLotteryLinkContextCJKBytes: [[UInt8]] = [
        "抽奖", "开奖", "中奖", "奖品", "抽一位", "抽个", "转发抽", "评论抽", "关注抽", "三连抽", "预约抽", "大抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let strictPinnedLotteryCJKBytes: [[UInt8]] = [
        "参与抽奖", "抽奖活动", "已开奖", "来抽奖", "去抽奖",
    ].map { Array($0.utf8) }
    private nonisolated static let goodsAdditionalTypeBytes = Array("additional_type_goods".utf8)
    private nonisolated static let lotteryAdditionalTypeBytes = Array("additional_type_lottery".utf8)
    private nonisolated static let upowerLotteryAdditionalTypeBytes = Array("additional_type_upower_lottery".utf8)
    private nonisolated static let goodsKeyBytes: [[UInt8]] = [
        "goods", "commodity", "commerce", "shop", "mall",
    ].map { Array($0.utf8) }
    private nonisolated static let dynamicAdCandidateDrawBytes = Array("dynamic_type_draw".utf8)
    private nonisolated static let dynamicAdCandidateWordBytes = Array("dynamic_type_word".utf8)
    private nonisolated static let dynamicAdCandidateArticleBytes = Array("dynamic_type_article".utf8)
    private nonisolated static let pureCJKDynamicAdBytes: [[UInt8]] = [
        "领券", "满减", "美团", "清仓", "热卖", "闪购", "神券", "手淘", "淘宝", "推广",
        "下单", "转转", "按摩仪", "拼多多", "优惠券", "百亿补贴", "长按复制", "全网最低", "券后价格", "手机京东",
    ].map { Array($0.utf8) }
    private nonisolated static let mixedDynamicAdKeywords = ["长按copy", "长按Fu制", "全网zui低"]
    private nonisolated static let mixedDynamicAdPrefixBytes: [[UInt8]] = ["长按", "全网"].map { Array($0.utf8) }
    private nonisolated static let pureCJKDynamicAdBuckets: [[[UInt8]]] = {
        var buckets = Array(repeating: [[UInt8]](), count: 64)
        for pattern in pureCJKDynamicAdBytes { buckets[Int(pattern[1] & 0x3F)].append(pattern) }
        return buckets
    }()
    private nonisolated static let mixedDynamicAdPrefixBuckets: [[[UInt8]]] = {
        var buckets = Array(repeating: [[UInt8]](), count: 64)
        for pattern in mixedDynamicAdPrefixBytes { buckets[Int(pattern[1] & 0x3F)].append(pattern) }
        return buckets
    }()

    @inline(__always) private nonisolated static func foldASCII(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte + 32) : byte
    }
    @inline(__always) private nonisolated static func withUTF8Bytes(
        _ text: String, _ body: (UnsafeBufferPointer<UInt8>) -> Bool
    ) -> Bool {
        if let result = text.utf8.withContiguousStorageIfAvailable(body) { return result }
        var copy = text
        copy.makeContiguousUTF8()
        return copy.utf8.withContiguousStorageIfAvailable(body) ?? false
    }
    private nonisolated static func equalsASCIIFolded(_ buf: UnsafeBufferPointer<UInt8>, _ lowerNeedle: [UInt8]) -> Bool {
        let count = lowerNeedle.count
        guard buf.count == count else { return false }
        for i in 0..<count where foldASCII(buf[i]) != lowerNeedle[i] { return false }
        return true
    }
    private nonisolated static func containsASCIIFolded(
        _ buf: UnsafeBufferPointer<UInt8>, _ lowerNeedle: [UInt8]
    ) -> Bool {
        let needleCount = lowerNeedle.count
        guard needleCount > 0, buf.count >= needleCount else { return false }
        let first = lowerNeedle[0]
        let limit = buf.count - needleCount
        var i = 0
        while i <= limit {
            if foldASCII(buf[i]) == first {
                var j = 1
                while j < needleCount, foldASCII(buf[i + j]) == lowerNeedle[j] { j += 1 }
                if j == needleCount { return true }
            }
            i += 1
        }
        return false
    }
    private nonisolated static func containsExactUTF8(_ buf: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0, buf.count >= needleCount else { return false }
        let first = needle[0]
        let limit = buf.count - needleCount
        var i = 0
        while i <= limit {
            if buf[i] == first {
                var j = 1
                while j < needleCount, buf[i + j] == needle[j] { j += 1 }
                if j == needleCount { return true }
            }
            i += 1
        }
        return false
    }
    @inline(__always) private nonisolated static func matchesBytesAt(
        _ buf: UnsafeBufferPointer<UInt8>, index: Int, pattern: [UInt8]
    ) -> Bool {
        let len = pattern.count
        guard index + len <= buf.count else { return false }
        for offset in 0..<len where buf[index + offset] != pattern[offset] { return false }
        return true
    }
    private nonisolated static func scanScriptFlags(
        _ buf: UnsafeBufferPointer<UInt8>
    ) -> (hasASCIIAlpha: Bool, hasNonASCII: Bool) {
        var hasASCIIAlpha = false
        var hasNonASCII = false
        for byte in buf {
            if byte >= 0x80 {
                hasNonASCII = true
                if hasASCIIAlpha { return (true, true) }
            } else if (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) {
                hasASCIIAlpha = true
                if hasNonASCII { return (true, true) }
            }
        }
        return (hasASCIIAlpha, hasNonASCII)
    }
    private nonisolated static func containsSlash(_ buf: UnsafeBufferPointer<UInt8>) -> Bool {
        for byte in buf where byte == 0x2F { return true }
        return false
    }
    private nonisolated static func containsDoubleSlash(_ buf: UnsafeBufferPointer<UInt8>) -> Bool {
        guard buf.count >= 2 else { return false }
        var prev: UInt8 = 0
        for byte in buf {
            if byte == 0x2F && prev == 0x2F { return true }
            prev = byte
        }
        return false
    }

    nonisolated static func isGoodsDynamicAdditionalType(_ type: String?) -> Bool {
        guard let type, type.utf8.count >= goodsAdditionalTypeBytes.count else { return false }
        return withUTF8Bytes(type) { containsASCIIFolded($0, goodsAdditionalTypeBytes) }
    }
    nonisolated static func isLotteryDynamicAdditionalType(_ type: String?) -> Bool {
        guard let type, type.utf8.count >= lotteryAdditionalTypeBytes.count else { return false }
        return withUTF8Bytes(type) {
            containsASCIIFolded($0, lotteryAdditionalTypeBytes)
                || containsASCIIFolded($0, upowerLotteryAdditionalTypeBytes)
        }
    }
    nonisolated static func isGoodsKey(_ key: String) -> Bool {
        guard key.utf8.count >= 4 else { return false }
        return withUTF8Bytes(key) { buf in
            for pattern in goodsKeyBytes where containsASCIIFolded(buf, pattern) { return true }
            return false
        }
    }
    nonisolated static func isLotteryKey(_ key: String) -> Bool {
        guard key.utf8.count >= lotterySubstringBytes.count else { return false }
        return withUTF8Bytes(key) { containsASCIIFolded($0, lotterySubstringBytes) }
    }
    nonisolated static func isGoodsText(_ text: String) -> Bool {
        guard text.utf8.count >= 9 else { return false } // min pattern length: "会员购"/"小黄车" = 9 UTF-8 bytes, "small_shop" = 10
        return withUTF8Bytes(text) { buf in
            let flags = scanScriptFlags(buf)
            if flags.hasASCIIAlpha {
                if containsASCIIFolded(buf, goodsSubstringBytes) {
                    for pattern in goodsWithGoodsKeywordBytes where containsASCIIFolded(buf, pattern) { return true }
                }
                if containsASCIIFolded(buf, mallSubstringBytes) {
                    for pattern in goodsWithMallKeywordBytes where containsASCIIFolded(buf, pattern) { return true }
                }
                for pattern in goodsOtherASCIIBytes where containsASCIIFolded(buf, pattern) { return true }
            }
            if flags.hasNonASCII {
                for pattern in goodsCJKBytes where containsExactUTF8(buf, pattern) { return true }
            }
            return false
        }
    }
    nonisolated static func isLotteryMetadataText(_ text: String) -> Bool {
        guard text.utf8.count >= 9 else { return false } // min pattern length: "/lottery/" = 9 bytes, CJK 4-char = 12 bytes
        return withUTF8Bytes(text) { buf in
            let flags = scanScriptFlags(buf)
            if flags.hasASCIIAlpha, containsASCIIFolded(buf, lotterySubstringBytes) {
                for pattern in lotteryASCIIBytes where containsASCIIFolded(buf, pattern) { return true }
            }
            if flags.hasNonASCII {
                if containsExactUTF8(buf, jiangUTF8Bytes) {
                    for pattern in lotteryMetadataJiangCJKBytes where containsExactUTF8(buf, pattern) { return true }
                }
                if containsExactUTF8(buf, yuYueYouLiUTF8Bytes) { return true }
            }
            return false
        }
    }
    nonisolated static func isPinnedLotteryLinkContextText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if isLotteryMetadataText(text) { return true }
        let matchedOrNeedsRegex: (matched: Bool, needsRegex: Bool) = {
            var matched = false
            var needsRegex = false
            _ = withUTF8Bytes(text) { buf in
                let hasChou = containsExactUTF8(buf, chouUTF8Bytes)
                let hasJiang = containsExactUTF8(buf, jiangUTF8Bytes)
                if hasChou || hasJiang {
                    for pattern in pinnedLotteryLinkContextCJKBytes where containsExactUTF8(buf, pattern) {
                        matched = true
                        return true
                    }
                    needsRegex = true
                    return false
                }
                if containsExactUTF8(buf, jiuUTF8Bytes) {
                    needsRegex = true
                }
                return false
            }
            return (matched, needsRegex)
        }()
        if matchedOrNeedsRegex.matched { return true }
        guard matchedOrNeedsRegex.needsRegex else { return false }
        return matchesRegex(pinnedLotteryDrawCountRegex, in: text)
            || matchesRegex(pinnedLotteryActionContextRegex, in: text)
    }
    nonisolated static func isStrictPinnedLotteryText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if isLotteryMetadataText(text) { return true }
        let matchedOrNeedsRegex: (matched: Bool, needsRegex: Bool) = {
            var matched = false
            var needsRegex = false
            _ = withUTF8Bytes(text) { buf in
                let hasJiang = containsExactUTF8(buf, jiangUTF8Bytes)
                if hasJiang {
                    for pattern in strictPinnedLotteryCJKBytes where containsExactUTF8(buf, pattern) {
                        matched = true
                        return true
                    }
                    needsRegex = true
                    return false
                }
                if containsExactUTF8(buf, chouUTF8Bytes) || containsExactUTF8(buf, jiuUTF8Bytes) {
                    needsRegex = true
                }
                return false
            }
            return (matched, needsRegex)
        }()
        if matchedOrNeedsRegex.matched { return true }
        guard matchedOrNeedsRegex.needsRegex else { return false }
        return matchesRegex(pinnedLotteryDrawCountRegex, in: text)
            || matchesRegex(strictPinnedLotteryActionRegex, in: text)
            || matchesRegex(strictPinnedLotteryResultRegex, in: text)
    }
    nonisolated static func extractDynamicIDs(from text: String) -> [String] {
        guard let regex = dynamicIDLinkRegex, text.utf8.count >= 20 else { return [] }
        let mayContainLink = withUTF8Bytes(text) { containsSlash($0) && containsASCIIFolded($0, biliSubstringBytes) }
        guard mayContainLink else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var ids: [String] = []
        for match in regex.matches(in: text, range: range) {
            guard match.numberOfRanges > 1, let captureRange = Range(match.range(at: 1), in: text) else { continue }
            let id = String(text[captureRange])
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }
    nonisolated static func extractDynamicLinkTargets(from content: CommentContent?) -> PinnedDynamicLinkTargets {
        guard let content else { return PinnedDynamicLinkTargets(dynamicIDs: [], shortURLs: []) }
        var rawStrings: [String] = []
        if let message = content.message?.trimmedNil { rawStrings.append(message) }
        collectJSONStrings(in: content.jumpURLs, into: &rawStrings)
        var seenIDs = Set<String>()
        var dynamicIDs: [String] = []
        var seenShortURLs = Set<String>()
        var shortURLs: [URL] = []
        for text in rawStrings {
            for id in extractDynamicIDs(from: text) where seenIDs.insert(id).inserted {
                dynamicIDs.append(id)
            }
            if let regex = shortBiliLinkRegex, text.utf8.count >= 10,
                withUTF8Bytes(text, containsDoubleSlash)
            {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in regex.matches(in: text, range: range) {
                    guard let matchRange = Range(match.range, in: text) else { continue }
                    let raw = String(text[matchRange])
                    let normalized = raw.hasPrefix("//") ? "https:\(raw)" : raw
                    if let url = URL(string: normalized), seenShortURLs.insert(url.absoluteString).inserted {
                        shortURLs.append(url)
                    }
                }
            }
        }
        return PinnedDynamicLinkTargets(dynamicIDs: dynamicIDs, shortURLs: shortURLs)
    }
    nonisolated static func jumpURLTitles(in value: DynamicJSONValue?) -> [String] {
        var titles: [String] = []
        collectJumpURLTitles(in: value, into: &titles)
        return titles
    }
    private nonisolated static func matchesRegex(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }
    private nonisolated static func collectJSONStrings(in value: DynamicJSONValue?, into result: inout [String]) {
        guard let value else { return }
        switch value {
        case .string(let s), .number(let s):
            if let trimmed = s.trimmedNil { result.append(trimmed) }
        case .array(let values):
            for child in values { collectJSONStrings(in: child, into: &result) }
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return }
            for (key, child) in object {
                if let trimmedKey = key.trimmedNil { result.append(trimmedKey) }
                collectJSONStrings(in: child, into: &result)
            }
        case .bool, .null:
            break
        }
    }
    private nonisolated static func collectJumpURLTitles(in value: DynamicJSONValue?, into titles: inout [String]) {
        guard let value else { return }
        switch value {
        case .array(let values):
            for child in values { collectJumpURLTitles(in: child, into: &titles) }
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return }
            for key in ["title", "orig_text"] {
                if let text = object[key]?.textValueForDynamicParsing?.trimmedNil { titles.append(text) }
            }
            for child in object.values { collectJumpURLTitles(in: child, into: &titles) }
        case .string, .number, .bool, .null:
            break
        }
    }
    nonisolated static func isDynamicAdCandidateType(_ type: String?) -> Bool {
        guard let type else { return false }
        let len = type.utf8.count
        guard len == 17 || len == 20 else { return false }
        return withUTF8Bytes(type) { buf in
            if len == 17 {
                return equalsASCIIFolded(buf, dynamicAdCandidateDrawBytes)
                    || equalsASCIIFolded(buf, dynamicAdCandidateWordBytes)
            }
            return equalsASCIIFolded(buf, dynamicAdCandidateArticleBytes)
        }
    }
    nonisolated static func isDynamicAdText(_ text: String?) -> Bool {
        guard let text, text.utf8.count >= 6 else { return false }
        var needsMixedCheck = false
        let matchedPureCJK = withUTF8Bytes(text) { buf in
            let count = buf.count
            guard count >= 6 else { return false }
            let limit = count - 5
            var i = 0
            while i < limit {
                let b0 = buf[i]
                if b0 >= 0xE4 && b0 <= 0xE9 {
                    let slot = Int(buf[i + 1] & 0x3F)
                    let candidates = pureCJKDynamicAdBuckets[slot]
                    if !candidates.isEmpty {
                        for pattern in candidates where matchesBytesAt(buf, index: i, pattern: pattern) {
                            return true
                        }
                    }
                    if !needsMixedCheck {
                        let prefixCandidates = mixedDynamicAdPrefixBuckets[slot]
                        if !prefixCandidates.isEmpty {
                            for prefix in prefixCandidates where matchesBytesAt(buf, index: i, pattern: prefix) {
                                needsMixedCheck = true
                                break
                            }
                        }
                    }
                    i += 3
                } else if b0 < 0x80 {
                    i += 1
                } else if b0 < 0xE0 {
                    i += 2
                } else if b0 < 0xF0 {
                    i += 3
                } else {
                    i += 4
                }
            }
            return false
        }
        if matchedPureCJK { return true }
        guard needsMixedCheck else { return false }
        return mixedDynamicAdKeywords.contains { text.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) != nil }
    }
}

nonisolated struct BiliCommentFilterPolicy: Equatable, Sendable {
    let blocksGoodsComments, blocksPinnedLotteryComments, blocksAtOnlyComments: Bool
    let blockedAtMentionLimit: Int
    let blockedKeywords: [String]
    let blockedAuthorMIDs: Set<Int64>
    init(blocksGoodsComments: Bool = true, blocksPinnedLotteryComments: Bool = false,
        blocksAtOnlyComments: Bool = false, blockedAtMentionLimit: Int = 0,
        blockedKeywords: [String] = [], blockedAuthorMIDs: Set<Int64> = []) {
        self.blocksGoodsComments = blocksGoodsComments
        self.blocksPinnedLotteryComments = blocksPinnedLotteryComments
        self.blocksAtOnlyComments = blocksAtOnlyComments
        self.blockedAtMentionLimit = max(0, blockedAtMentionLimit)
        self.blockedKeywords = blockedKeywords.compactMap(\.trimmedNil)
        self.blockedAuthorMIDs = blockedAuthorMIDs
    }
    func shouldHide(_ comment: Comment) -> Bool {
        if let mid = comment.member?.mid?.trimmedNil.flatMap(Int64.init),
            blockedAuthorMIDs.contains(mid) { return true }
        if blocksGoodsComments, comment.containsGoodsPromotion { return true }
        if blocksPinnedLotteryComments, comment.containsPinnedLotteryDynamic { return true }
        if blocksAtOnlyComments, Self.isAtOnlyComment(comment) { return true }
        if blockedAtMentionLimit > 0, (comment.content?.mentions.count ?? 0) >= blockedAtMentionLimit { return true }
        if !blockedKeywords.isEmpty, let message = comment.content?.message, !message.isEmpty,
            Self.matchesBlockedKeywords(blockedKeywords, in: message)
        { return true }
        return false
    }
    func filter(_ comments: [Comment]) -> [Comment] {
        comments.compactMap { comment in
            guard !shouldHide(comment) else { return nil }
            guard let nested = comment.replies, !nested.isEmpty else { return comment }
            let filteredNested = nested.filter { !shouldHide($0) }
            guard filteredNested.count != nested.count else { return comment }
            return comment.withReplies(filteredNested)
        }
    }
    private static let compiledRegexCache = OSAllocatedUnfairLock<[String: NSRegularExpression?]>(uncheckedState: [:])
    private static func cachedRegex(forPattern pattern: String) -> NSRegularExpression? {
        compiledRegexCache.withLockUnchecked { cache in
            if let cached = cache[pattern] { return cached }
            let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            if cache.count >= 128 { cache.removeAll(keepingCapacity: true) }
            cache[pattern] = compiled
            return compiled
        }
    }
    static func matchesBlockedKeywords(_ keywords: [String], in message: String) -> Bool {
        var cachedSearchRange: NSRange?
        for keyword in keywords {
            if keyword.count >= 2, keyword.hasPrefix("/"), keyword.hasSuffix("/") {
                let pattern = String(keyword.dropFirst().dropLast())
                if !pattern.isEmpty, let regex = cachedRegex(forPattern: pattern) {
                    let searchRange = cachedSearchRange ?? {
                        let range = NSRange(message.startIndex..<message.endIndex, in: message)
                        cachedSearchRange = range
                        return range
                    }()
                    if regex.firstMatch(in: message, range: searchRange) != nil { return true }
                }
            }
            if message.range(of: keyword, options: [.caseInsensitive, .widthInsensitive]) != nil { return true }
        }
        return false
    }
    static func isAtOnlyComment(_ comment: Comment) -> Bool {
        guard let content = comment.content, !content.mentions.isEmpty, content.emotes.isEmpty,
            content.pictures.isEmpty, let message = content.message, !message.isEmpty
        else { return false }
        let mentionNames = Set(content.mentions.compactMap { m -> String? in
            guard let trimmed = m.text.trimmedNil else { return nil }
            return trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        })
        guard !mentionNames.isEmpty else { return false }
        var index = message.startIndex
        if let rootID = comment.rootID, let parentID = comment.parentID, rootID != parentID {
            guard let colonIndex = message.firstIndex(of: ":") else { return false }
            index = message.index(after: colonIndex)
        }
        var hasAtToken = false
        while index < message.endIndex {
            let ch = message[index]
            if ch == " " || ch == "\n" || ch == "\r" || ch == "\t" {
                index = message.index(after: index)
                continue
            }
            guard ch == "@" else { return false }
            index = message.index(after: index)
            let nameStart = index
            while index < message.endIndex, !" @\n\r\t".contains(message[index]) {
                index = message.index(after: index)
            }
            guard index > nameStart, mentionNames.contains(String(message[nameStart..<index])) else { return false }
            hasAtToken = true
        }
        return hasAtToken
    }
}
