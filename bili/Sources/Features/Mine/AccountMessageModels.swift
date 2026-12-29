import Combine
import Foundation

nonisolated struct AccountMessageDiagnosticEvent: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let operation, outcome: String
    let durationMilliseconds: Int
    let details: [String: String]
}

@MainActor final class AccountMessageDiagnosticsStore: ObservableObject {
    static let shared = AccountMessageDiagnosticsStore()
    @Published private(set) var events: [AccountMessageDiagnosticEvent] = []
    private let maximumEventCount = 80
    private init() {}
    func record(operation: String, startedAt: Date, outcome: String, details: [String: String] = [:]) {
        events.append(
            AccountMessageDiagnosticEvent(
                id: UUID(), timestamp: Date(), operation: operation, outcome: outcome,
                durationMilliseconds: max(0, Int(Date().timeIntervalSince(startedAt) * 1_000)), details: details))
        if events.count > maximumEventCount { events.removeFirst(events.count - maximumEventCount) }
    }
    func reset() { events = [] }
    private static let reportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
    var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        let formatter = Self.reportDateFormatter
        var lines = [
            "CiliCili 账号消息诊断", "generated: \(formatter.string(from: Date()))", "version: \(version) (\(build))",
            "events: \(events.count)", "success: \(events.filter { $0.outcome == "success" }.count)",
            "failure: \(events.filter { $0.outcome == "failure" }.count)", "", "关键链路",
            diagnosticSummary(title: "通知分页", operations: ["feed_page"]),
            diagnosticSummary(title: "私信分页", operations: ["private_sessions", "private_messages"]),
            diagnosticSummary(
                title: "已读回执", operations: ["private_read_ack", "private_mark_all_read", "mark_all_read"]),
            diagnosticSummary(title: "表情面板", operations: ["emote_panel"]),
            diagnosticSummary(
                title: "私信发送", operations: ["private_send_text", "private_send_image", "private_image_upload"]),
            diagnosticSummary(
                title: "会话管理",
                operations: [
                    "private_session_pin", "private_session_mute", "private_session_remove", "private_message_withdraw",
                    "private_message_report",
                ]), "", "最近事件",
        ]
        if events.isEmpty {
            lines.append("  暂无记录")
        } else {
            for event in events.suffix(40).reversed() {
                let detailText = event.details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
                    separator: " ")
                let suffix = detailText.isEmpty ? "" : " · \(detailText)"
                lines.append(
                    "  \(formatter.string(from: event.timestamp)) · \(event.operation) · \(event.outcome) · \(event.durationMilliseconds)ms\(suffix)"
                )
            }
        }
        lines += ["", "隐私: 不包含消息正文、用户 ID、Cookie、访问令牌或私信对象信息。"]
        return lines.joined(separator: "\n")
    }
    private func diagnosticSummary(title: String, operations: Set<String>) -> String {
        let matching = events.filter { operations.contains($0.operation) }
        guard !matching.isEmpty else { return "  \(title): 未记录" }
        let failures = matching.filter { $0.outcome == "failure" }.count
        let average = matching.reduce(0) { $0 + $1.durationMilliseconds } / matching.count
        return
            "  \(title): \(matching.count) 次 · 失败 \(failures) · 平均 \(average)ms · 最近 \(matching.last?.outcome ?? "-")"
    }
}

nonisolated enum AccountMessageCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case reply, mention, like, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .reply: "回复我的"
        case .mention: "@ 我"
        case .like: "收到的赞"
        case .system: "系统通知"
        }
    }
    var systemImage: String {
        switch self {
        case .reply: "text.bubble"
        case .mention: "at"
        case .like: "heart"
        case .system: "bell"
        }
    }
    var emptyTitle: String {
        switch self {
        case .reply: "还没有回复"
        case .mention: "还没有 @ 你"
        case .like: "还没有收到赞"
        case .system: "还没有系统通知"
        }
    }
}

nonisolated struct AccountMessageUnreadSummary: Equatable, Sendable {
    let reply, mention, like, system: Int
    init(reply: Int = 0, mention: Int = 0, like: Int = 0, system: Int = 0) {
        self.reply = max(0, reply)
        self.mention = max(0, mention)
        self.like = max(0, like)
        self.system = max(0, system)
    }
    static let empty = AccountMessageUnreadSummary()
    var total: Int { reply + mention + like + system }
    func count(for category: AccountMessageCategory) -> Int {
        switch category {
        case .reply: reply
        case .mention: mention
        case .like: like
        case .system: system
        }
    }
    func markingRead(_ category: AccountMessageCategory) -> AccountMessageUnreadSummary {
        switch category {
        case .reply: AccountMessageUnreadSummary(mention: mention, like: like, system: system)
        case .mention: AccountMessageUnreadSummary(reply: reply, like: like, system: system)
        case .like: AccountMessageUnreadSummary(reply: reply, mention: mention, system: system)
        case .system: AccountMessageUnreadSummary(reply: reply, mention: mention, like: like)
        }
    }
    func badgeText(for category: AccountMessageCategory? = nil) -> String? {
        let value = category.map(count(for:)) ?? total
        guard value > 0 else { return nil }
        return value > 99 ? "99+" : String(value)
    }
}

nonisolated struct AccountMessageCursor: Equatable, Sendable {
    let id, timestamp: Int?
    let isEnd: Bool
    init(id: Int?, timestamp: Int?, isEnd: Bool) {
        self.id = id
        self.timestamp = timestamp
        self.isEnd = isEnd
    }
    var canLoadMore: Bool { !isEnd && id != nil }
}

nonisolated struct AccountMessageLink: Equatable, Sendable {
    let nativeURI, webURLString: String?
    init(nativeURI: String? = nil, webURLString: String? = nil) {
        self.nativeURI = nativeURI?.nonEmptyAccountMessageText
        self.webURLString = webURLString?.nonEmptyAccountMessageText
    }
    var resolvedURL: URL? { AccountMessageLinkResolver.resolve(nativeURI: nativeURI, webURLString: webURLString) }
    var commentTarget: AccountMessageCommentTarget? {
        AccountMessageLinkResolver.commentTarget(nativeURI: nativeURI, webURLString: webURLString)
    }
}

nonisolated struct AccountMessageCommentTarget: Identifiable, Hashable, Sendable {
    let oid: String
    let type, rootID: Int
    let secondaryID: Int?
    let originalURL: URL?
    var id: String { "\(type)-\(oid)-\(rootID)-\(secondaryID ?? 0)" }
    var contentTitle: String {
        switch type {
        case 1: "原视频"
        case 11, 16, 17: "原动态"
        case 12: "原专栏"
        case 22: "原 Opus"
        default: "原内容"
        }
    }
}

nonisolated struct AccountMessageCommentThread: Equatable {
    let root: Comment
    let replies: [Comment]
    let focusedReplyID: Int?
    let requestedReplyWasUnavailable: Bool
}

nonisolated struct AccountMessageUnavailableTarget: Identifiable, Equatable, Sendable {
    let id, title, message: String
    let originalURL: URL?
}

nonisolated enum AccountMessageRouteResolution: Equatable, Sendable {
    case open(URL)
    case comment(AccountMessageCommentTarget)
    case unavailable(AccountMessageUnavailableTarget)
}

nonisolated enum AccountMessageRouteError: LocalizedError {
    case commentUnavailable
    var errorDescription: String? {
        switch self {
        case .commentUnavailable: "这条评论可能已被删除、折叠或仅对部分用户可见。"
        }
    }
}

nonisolated enum AccountMessageInboxFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unread, reply, mention, like, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .unread: "未读"
        case .reply: "回复"
        case .mention: "@ 我"
        case .like: "赞"
        case .system: "系统"
        }
    }
    var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .unread: "envelope.badge"
        default: category?.systemImage ?? "bell"
        }
    }
    var category: AccountMessageCategory? {
        switch self {
        case .all, .unread: nil
        case .reply: .reply
        case .mention: .mention
        case .like: .like
        case .system: .system
        }
    }
}

nonisolated struct AccountMessageActor: Identifiable, Equatable, Sendable {
    let mid: Int?
    let name: String
    let avatarURLString: String?
    var id: String { mid.map { "mid-\($0)" } ?? "\(name)-\(avatarURLString ?? "-")" }
    var owner: VideoOwner? {
        guard let mid, mid > 0 else { return nil }
        return VideoOwner(mid: mid, name: name, face: avatarURLString)
    }
}

nonisolated struct AccountMessageItem: Identifiable, Equatable, Sendable {
    let id: String
    let serverID: Int?
    let category: AccountMessageCategory
    let actors: [AccountMessageActor]
    let count: Int
    let title, body: String
    let contextLines: [String]
    let timestamp: Date?
    let timestampText, coverURLString: String?
    let link: AccountMessageLink
    let isLatest: Bool
    var noticeState: Int?
    var actorDisplayName: String? { actors.isEmpty ? nil : actors.map(\.name).joined(separator: "、") }
    var avatarURLString: String? { actors.first?.avatarURLString }
    var primaryOwner: VideoOwner? { actors.first?.owner }
    var canDelete: Bool { serverID != nil }
    var canShowLikeDetail: Bool { category == .like && count > 1 && serverID != nil }
    var isLikeNotificationMuted: Bool { noticeState == 1 }
    var displayTime: String? {
        timestamp.flatMap(BiliFormatters.accountMessageDateTime) ?? timestampText?.nonEmptyAccountMessageText
    }
    var routeURL: URL? { link.resolvedURL }
    var commentTarget: AccountMessageCommentTarget? { link.commentTarget }
    var searchableText: String {
        ([title, body] + contextLines + actors.map(\.name)).joined(separator: "\n").folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current
        ).lowercased()
    }
}

nonisolated struct AccountMessagePage: Equatable, Sendable {
    let items: [AccountMessageItem]
    let nextCursor: AccountMessageCursor?
    let hasMore: Bool
    let lastViewAt: Date?
    init(items: [AccountMessageItem], nextCursor: AccountMessageCursor?, hasMore: Bool, lastViewAt: Date? = nil) {
        self.items = items
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.lastViewAt = lastViewAt
    }
}

nonisolated struct AccountMessageLikeDetailItem: Identifiable, Equatable, Sendable {
    let actor: AccountMessageActor
    let timestamp: Date?
    var id: String { "\(actor.id)-\(Int(timestamp?.timeIntervalSince1970 ?? 0))" }
    var displayTime: String? { BiliFormatters.accountMessageDateTime(timestamp) }
}

nonisolated struct AccountMessageLikeDetailPage: Equatable, Sendable {
    let title: String?
    let items: [AccountMessageLikeDetailItem]
    let hasMore: Bool
    let nextLastMID: Int?
}

nonisolated struct AccountMessageFollower: Identifiable, Equatable, Sendable {
    let actor: AccountMessageActor
    let sign: String?
    let followedAt: Date?
    var id: String { actor.id }
    var displayTime: String? { BiliFormatters.accountMessageDateTime(followedAt) }
}

nonisolated struct AccountMessageFollowerPage: Equatable, Sendable {
    let items: [AccountMessageFollower]
    let total: Int?
    let hasMore: Bool
}

nonisolated struct AccountPrivateMessageSession: Identifiable, Equatable, Sendable {
    let talkerID: Int
    let actor: AccountMessageActor
    let preview: String
    let timestamp: Date?
    var unreadCount: Int
    let lastMessageSequence: Int?
    var isPinned, isMuted: Bool
    var id: Int { talkerID }
    var displayTime: String? { BiliFormatters.accountMessageDateTime(timestamp) }
}

nonisolated struct AccountPrivateMessage: Identifiable, Equatable, Sendable {
    let sequence: Int
    let messageKey: Int?
    let messageType, senderID: Int
    let text: String
    let imageURLString: String?
    let routeURL: URL?
    let timestamp: Date?
    let isOutgoing: Bool
    var isWithdrawn: Bool
    var id: Int { sequence }
    var canWithdraw: Bool { isOutgoing && !isWithdrawn && messageKey != nil }
    var canReport: Bool { !isOutgoing && !isWithdrawn && messageKey != nil }
    var displayTime: String? { BiliFormatters.accountMessageDateTime(timestamp) }

    static func mergedBySequence(_ messages: [Self], with updates: [Self] = []) -> [Self] {
        var bySequence = [Int: Self](minimumCapacity: messages.count)
        for batch in [messages, updates] {
            for message in batch {
                // A stale copy must never restore a withdrawn message.
                if !message.isWithdrawn, bySequence[message.sequence]?.isWithdrawn == true { continue }
                bySequence[message.sequence] = message
            }
        }
        return bySequence.values.sorted { $0.sequence < $1.sequence }
    }
}

nonisolated struct AccountPrivateMessagePage: Equatable, Sendable {
    let items: [AccountPrivateMessage]
    let hasMore: Bool
    let nextEndSequence: Int?
}

nonisolated struct AccountPrivateMessageImageUpload: Equatable, Sendable {
    let url: String
    let width, height: Int
    let size: Double
}

nonisolated struct AccountMessageTextSegment: Equatable, Sendable {
    let text: String
    let url: URL?
}

nonisolated enum AccountMessageRichTextParser {
    private static let segmentRegex = try? NSRegularExpression(
        pattern:
            #"#\{([^}]*)\}\{([^}]*)\}|https?://[^\s，。！？、；：【】（）]+|www\.[^\s，。！？、；：【】（）]+|【((?:BV[0-9A-Za-z]+)|(?:av)?[0-9]+)】|（([0-9]+)）"#,
        options: [.caseInsensitive])
    private static func mayContainRichSegment(_ text: String) -> Bool {
        var prev3: UInt8 = 0
        var prev2: UInt8 = 0
        var prev1: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x23 { return true } // '#' for #{...}{...}
            if byte == 0x2F, prev2 == 0x3A, prev1 == 0x2F { return true } // "://"
            if byte == 0x2E, (prev3 | 0x20) == 0x77, (prev2 | 0x20) == 0x77, (prev1 | 0x20) == 0x77 {
                return true // case-insensitive "www."
            }
            if byte == 0x90, prev2 == 0xE3, prev1 == 0x80 { return true } // '【'
            if byte == 0x88, prev2 == 0xEF, prev1 == 0xBC { return true } // '（'
            prev3 = prev2
            prev2 = prev1
            prev1 = byte
        }
        return false
    }
    static func segments(from text: String) -> [AccountMessageTextSegment] {
        guard !text.isEmpty, mayContainRichSegment(text), let expression = segmentRegex else {
            return [AccountMessageTextSegment(text: text, url: nil)]
        }
        let source = text as NSString
        let matches = expression.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return [AccountMessageTextSegment(text: text, url: nil)] }
        var segments: [AccountMessageTextSegment] = []
        var location = 0
        for match in matches {
            if match.range.location > location {
                append(
                    source.substring(with: NSRange(location: location, length: match.range.location - location)),
                    url: nil, to: &segments)
            }
            let raw = source.substring(with: match.range)
            if let label = capture(1, in: match, source: source),
                let destination = capture(2, in: match, source: source), let url = resolvedURL(destination)
            {
                append(label, url: url, to: &segments)
            } else if let videoID = capture(3, in: match, source: source), let url = videoURL(videoID) {
                append(raw, url: url, to: &segments)
            } else if let dynamicID = capture(4, in: match, source: source),
                let url = URL(string: "https://t.bilibili.com/\(dynamicID)")
            {
                append("查看动态", url: url, to: &segments)
            } else if let url = resolvedURL(raw) {
                append("网页链接", url: url, to: &segments)
            } else {
                append(raw, url: nil, to: &segments)
            }
            location = NSMaxRange(match.range)
        }
        if location < source.length { append(source.substring(from: location), url: nil, to: &segments) }
        return segments
    }
    static func attributedString(from text: String) -> AttributedString {
        segments(from: text).reduce(into: AttributedString()) { result, segment in
            var value = AttributedString(segment.text)
            value.link = segment.url
            result.append(value)
        }
    }
    static func containsLink(in text: String) -> Bool { segments(from: text).contains { $0.url != nil } }
    private static func capture(_ index: Int, in match: NSTextCheckingResult, source: NSString) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : source.substring(with: range).nonEmptyAccountMessageText
    }
    private static func resolvedURL(_ rawValue: String) -> URL? {
        let value = rawValue.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.lowercased().hasPrefix("bilibili://")
            ? AccountMessageLinkResolver.resolve(nativeURI: value, webURLString: nil)
            : AccountMessageLinkResolver.resolve(nativeURI: nil, webURLString: value)
    }
    private static func videoURL(_ rawValue: String) -> URL? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        let path = lower.hasPrefix("bv") || lower.hasPrefix("av") ? value : "av\(value)"
        return URL(string: "https://www.bilibili.com/video/\(path)")
    }
    private static func append(_ text: String, url: URL?, to segments: inout [AccountMessageTextSegment]) {
        guard !text.isEmpty else { return }
        if url == nil, let last = segments.last, last.url == nil {
            segments[segments.count - 1] = AccountMessageTextSegment(text: last.text + text, url: nil)
        } else {
            segments.append(AccountMessageTextSegment(text: text, url: url))
        }
    }
}

nonisolated enum AccountMessageLinkResolver {
    static func resolve(nativeURI: String?, webURLString: String?) -> URL? {
        let nativeResolvedURL: URL? = nativeURI?.nonEmptyAccountMessageText.flatMap(URL.init(string:)).flatMap {
            AppLinkRouter.normalizedHTTPURL($0).map(normalizedMessageURL) ?? httpURL(forBiliNativeURL: $0)
        }
        if let webURLString, let url = normalizedHTTPURL(from: webURLString) {
            if let nativeResolvedURL, let anchor = AppLinkRouter.commentAnchor(for: nativeResolvedURL) {
                return addingCommentAnchor(
                    rootID: anchor.rootID, secondaryID: anchor.secondaryID.map(String.init), to: url)
            }
            return url
        }
        return nativeResolvedURL
    }
    static func commentTarget(nativeURI: String?, webURLString: String?) -> AccountMessageCommentTarget? {
        let nativeURL = nativeURI?.nonEmptyAccountMessageText.flatMap(URL.init(string:))
        let webURL = webURLString.flatMap(normalizedHTTPURL(from:))
        if let nativeURL, let target = nativeCommentTarget(from: nativeURL, preferredOriginalURL: webURL) {
            return target
        }
        return webURL.flatMap(webCommentTarget(from:))
    }
    static func httpURL(forBiliNativeURL url: URL) -> URL? {
        guard url.scheme?.lowercased() == "bilibili" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let path = cleanedPath(of: url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch host {
        case "video":
            if let bvid = queryValue("bvid", in: query) ?? firstBVID(in: path) {
                return videoURL(path: bvid, queryItems: query)
            }
            if let aid = queryValue("aid", "avid", in: query) ?? firstAVID(in: path) ?? firstNumeric(in: path) {
                return videoURL(path: "av\(aid)", queryItems: query)
            }
        case "live":
            if let roomID = queryValue("room_id", "roomid", in: query) ?? firstNumeric(in: path) {
                return URL(string: "https://live.bilibili.com/\(roomID)")
            }
        case "space":
            if let mid = queryValue("mid", in: query) ?? firstNumeric(in: path) {
                return URL(string: "https://space.bilibili.com/\(mid)")
            }
        case "main":
            if let mid = queryValue("mid", "uid", in: query) { return URL(string: "https://space.bilibili.com/\(mid)") }
        case "dynamic":
            if let dynamicID = queryValue("dynamic_id", "id", in: query) ?? firstNumeric(in: path) {
                return URL(string: "https://t.bilibili.com/\(dynamicID)")
            }
        case "following" where path.first?.lowercased() == "detail":
            if let articleID = path.first(where: { $0.lowercased().hasPrefix("cv") })?.droppingPrefix("cv") {
                return URL(string: "https://www.bilibili.com/read/cv\(articleID)")
            }
            if let dynamicID = firstNumeric(in: path) { return URL(string: "https://t.bilibili.com/\(dynamicID)") }
        case "opus":
            if let opusID = queryValue("id", in: query) ?? firstNumeric(in: path) {
                return URL(string: "https://www.bilibili.com/opus/\(opusID)")
            }
        case "article":
            if let articleID = firstNumeric(in: path) {
                return URL(string: "https://www.bilibili.com/read/cv\(articleID)")
            }
        case "pgc", "bangumi":
            if let episodeID = queryValue("ep_id", in: query) ?? path.first(where: { $0.hasPrefix("ep") })?
                .droppingPrefix("ep") ?? pathComponent(after: "ep", in: path)
            {
                return URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)")
            }
            if let seasonID = queryValue("season_id", in: query) ?? path.first(where: { $0.hasPrefix("ss") })?
                .droppingPrefix("ss") ?? pathComponent(after: "season", in: path)
            {
                return URL(string: "https://www.bilibili.com/bangumi/play/ss\(seasonID)")
            }
        case "comment":
            guard path.count >= 4, ["detail", "msg_fold"].contains(path[0].lowercased()), let type = Int(path[1]),
                let subjectID = Int(path[2]), let rootID = Int(path[3])
            else { return nil }
            let secondaryID = queryValue("anchor", "comment_secondary_id", in: query)
            if let enterURI = queryValue("enterUri", "enter_uri", in: query), let enterURL = URL(string: enterURI),
                let destination = httpURL(forBiliNativeURL: enterURL)
            {
                return addingCommentAnchor(rootID: rootID, secondaryID: secondaryID, to: destination)
            }
            if type == 1 {
                return videoURL(
                    path: "av\(subjectID)", queryItems: commentQueryItems(rootID: rootID, secondaryID: secondaryID))
            }
            return fallbackContentURL(type: type, oid: String(subjectID))
        case "browser": if let nestedURL = queryValue("url", in: query) { return normalizedHTTPURL(from: nestedURL) }
        default: break
        }
        return nil
    }
    private static func cleanedPath(of url: URL) -> [String] {
        url.pathComponents.dropFirst().map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter {
            !$0.isEmpty
        }
    }
    private static func nativeCommentTarget(from url: URL, preferredOriginalURL: URL?) -> AccountMessageCommentTarget? {
        guard url.scheme?.lowercased() == "bilibili", url.host?.lowercased() == "comment" else { return nil }
        let path = cleanedPath(of: url)
        guard path.count >= 4, ["detail", "msg_fold"].contains(path[0].lowercased()), let type = Int(path[1]),
            let rootID = Int(path[3]), rootID > 0
        else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let oid = path[2]
        let secondaryID = queryValue("anchor", "comment_secondary_id", in: query).flatMap(Int.init)
        let enterURL = queryValue("enterUri", "enter_uri", in: query).flatMap(URL.init(string:)).flatMap {
            AppLinkRouter.normalizedHTTPURL($0) ?? httpURL(forBiliNativeURL: $0)
        }
        let originalURL =
            preferredOriginalURL.flatMap { webCommentTarget(from: $0) == nil ? $0 : nil } ?? enterURL
            ?? fallbackContentURL(type: type, oid: oid)
        return AccountMessageCommentTarget(
            oid: oid, type: type, rootID: rootID, secondaryID: secondaryID, originalURL: originalURL)
    }
    private static func webCommentTarget(from url: URL) -> AccountMessageCommentTarget? {
        guard url.path.lowercased().contains("/h5/comment/sub") else { return nil }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let oid = queryValue("oid", in: query), let rootID = queryValue("root", in: query).flatMap(Int.init),
            rootID > 0
        else { return nil }
        let type =
            queryValue("type", in: query).flatMap(Int.init)
            ?? (queryValue("pageType", in: query).flatMap(Int.init) == 1 ? 1 : 0)
        guard type > 0 else { return nil }
        return AccountMessageCommentTarget(
            oid: oid, type: type, rootID: rootID,
            secondaryID: queryValue("comment_secondary_id", in: query).flatMap(Int.init),
            originalURL: fallbackContentURL(type: type, oid: oid))
    }
    private static func fallbackContentURL(type: Int, oid: String) -> URL? {
        switch type {
        case 1: URL(string: "https://www.bilibili.com/video/av\(oid)")
        case 11, 16, 17: URL(string: "https://t.bilibili.com/\(oid)")
        case 12: URL(string: "https://www.bilibili.com/read/\(oid.lowercased().hasPrefix("cv") ? oid : "cv\(oid)")")
        case 22: URL(string: "https://www.bilibili.com/opus/\(oid)")
        default: nil
        }
    }
    private static func videoURL(path: String, queryItems: [URLQueryItem]) -> URL? {
        var components = URLComponents(string: "https://www.bilibili.com/video/\(path)")
        let filtered = queryItems.filter { isCommentQueryName($0.name) }
        components?.queryItems = filtered.isEmpty ? nil : filtered
        return components?.url
    }
    private static func addingCommentAnchor(rootID: Int, secondaryID: String?, to url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var queryItems = (components?.queryItems ?? []).filter { !isCommentQueryName($0.name) }
        queryItems.append(contentsOf: commentQueryItems(rootID: rootID, secondaryID: secondaryID))
        components?.queryItems = queryItems
        return components?.url ?? url
    }
    private static func isCommentQueryName(_ name: String) -> Bool {
        name.caseInsensitiveCompare("comment_root_id") == .orderedSame
            || name.caseInsensitiveCompare("comment_secondary_id") == .orderedSame
    }
    private static func commentQueryItems(rootID: Int, secondaryID: String?) -> [URLQueryItem] {
        [
            URLQueryItem(name: "comment_root_id", value: String(rootID)),
            secondaryID.flatMap(Int.init).map { URLQueryItem(name: "comment_secondary_id", value: String($0)) },
        ].compactMap { $0 }
    }
    private static func normalizedHTTPURL(from rawValue: String) -> URL? {
        let normalized =
            URL(string: rawValue).flatMap(AppLinkRouter.normalizedHTTPURL)
            ?? AppLinkRouter.normalizedHTTPURLString(rawValue).flatMap(URL.init(string:))
        return normalized.map(normalizedMessageURL)
    }
    private static func normalizedMessageURL(_ url: URL) -> URL {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard url.path.lowercased().contains("/h5/comment/sub"),
            let subjectID = queryValue("oid", in: query).flatMap(Int.init),
            let rootID = queryValue("root", in: query).flatMap(Int.init),
            queryValue("pageType", in: query).flatMap(Int.init) == 1,
            let videoURL = videoURL(
                path: "av\(subjectID)",
                queryItems: commentQueryItems(
                    rootID: rootID, secondaryID: queryValue("comment_secondary_id", in: query)))
        else { return url }
        return videoURL
    }
    private static func queryValue(_ names: String..., in queryItems: [URLQueryItem]) -> String? {
        for name in names {
            if let match = queryItems.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value?
                .nonEmptyAccountMessageText
            {
                return match
            }
        }
        return nil
    }
    private static func firstBVID(in values: [String]) -> String? {
        values.first { value in
            let utf8 = value.utf8
            guard utf8.count > 2 else { return false }
            var iter = utf8.makeIterator()
            guard iter.next() == 0x42, iter.next() == 0x56 else { return false }  // "BV"
            while let b = iter.next() {
                let isAlnum = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                if !isAlnum { return false }
            }
            return true
        }
    }
    private static func firstNumeric(in values: [String]) -> String? { values.first { Int($0) != nil } }
    private static func firstAVID(in values: [String]) -> String? {
        values.first { $0.lowercased().hasPrefix("av") && Int($0.dropFirst(2)) != nil }.flatMap {
            $0.droppingPrefix("av") ?? $0.droppingPrefix("AV")
        }
    }
    private static func pathComponent(after value: String, in values: [String]) -> String? {
        guard let index = values.firstIndex(where: { $0.caseInsensitiveCompare(value) == .orderedSame }),
            values.indices.contains(index + 1), !values[index + 1].isEmpty
        else { return nil }
        return values[index + 1]
    }
}

nonisolated extension String {
    var nonEmptyAccountMessageText: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    func droppingPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        let value = String(dropFirst(prefix.count))
        return value.isEmpty ? nil : value
    }
}

nonisolated struct AccountMessageFeedState: Equatable {
    var state: LoadingState = .idle
    var loadMoreState: LoadingState = .idle
    var items: [AccountMessageItem] = []
    var cursor: AccountMessageCursor?
    var hasMore = false
    var lastViewAt: Date?
    var newItemIDs = Set<String>()
}

@MainActor final class AccountMessageCenterViewModel: ObservableObject {
    @Published private(set) var unreadSummary = AccountMessageUnreadSummary.empty
    @Published private(set) var privateMessageUnreadCount = 0
    @Published private(set) var inlineEmotes = [String: BiliInlineEmote]()
    @Published private(set) var unreadState: LoadingState = .idle
    @Published private(set) var feeds: [AccountMessageCategory: AccountMessageFeedState] {
        didSet { feedsRevision &+= 1 }
    }
    @Published private(set) var mutatingItemIDs = Set<String>()
    @Published private(set) var actionErrorMessage: String?
    @Published private(set) var isMarkingAllRead = false
    private struct FilteredItemsCacheKey: Equatable {
        let feedsRevision: Int
        let filter: AccountMessageInboxFilter
        let normalizedQuery: String
    }
    private var feedsRevision = 0
    private var cachedFilteredItemsKey: FilteredItemsCacheKey?
    private var cachedFilteredItems: [AccountMessageItem] = []
    private let service: AccountMessageService
    private let sessionStore: SessionStore
    let diagnosticsStore: AccountMessageDiagnosticsStore
    private var sessionCancellable: AnyCancellable?
    private var privateUnreadTask, inlineEmoteTask: Task<Void, Never>?
    private var hasLoadedInlineEmotes = false
    private var lastUnreadRefreshAt: Date?
    private var privateMessageUnreadGeneration = 0
    private let unreadRefreshInterval: TimeInterval = 45
    init(
        service: AccountMessageService, sessionStore: SessionStore,
        diagnosticsStore: AccountMessageDiagnosticsStore? = nil
    ) {
        self.service = service
        self.sessionStore = sessionStore
        self.diagnosticsStore = diagnosticsStore ?? .shared
        self.feeds = Self.emptyFeedStates
        sessionCancellable = sessionStore.$playbackCredentialVersion.dropFirst().sink { [weak self] _ in
            self?.resetForSessionChange()
        }
    }
    var totalUnreadBadgeText: String? { Self.badgeText(unreadSummary.total + privateMessageUnreadCount) }
    var hasUnreadMessages: Bool { unreadSummary.total + privateMessageUnreadCount > 0 }
    var privateMessageUnreadBadgeText: String? { Self.badgeText(privateMessageUnreadCount) }
    func unreadBadgeText(for category: AccountMessageCategory) -> String? { unreadSummary.badgeText(for: category) }
    func feedState(for category: AccountMessageCategory) -> AccountMessageFeedState {
        feeds[category] ?? AccountMessageFeedState()
    }
    func refreshUnread(force: Bool = false) async {
        guard sessionStore.isLoggedIn else {
            resetForSessionChange()
            return
        }
        guard !unreadState.isLoading else { return }
        if !force, let lastUnreadRefreshAt, Date().timeIntervalSince(lastUnreadRefreshAt) < unreadRefreshInterval {
            return
        }
        let credentialVersion = sessionStore.playbackCredentialVersion
        unreadState = .loading
        refreshPrivateMessageUnread(credentialVersion: credentialVersion)
        loadInlineEmotesIfNeeded(credentialVersion: credentialVersion)
        do {
            let summary = try await service.fetchUnreadSummary()
            guard isCurrentSession(credentialVersion) else { return }
            unreadSummary = summary
            unreadState = .loaded
            lastUnreadRefreshAt = Date()
        } catch { if isCurrentSession(credentialVersion) { unreadState = .failed(error.localizedDescription) } }
    }
    func loadIfNeeded(_ category: AccountMessageCategory) async {
        let feed = feedState(for: category)
        if feed.items.isEmpty, !feed.state.isLoading { await refresh(category) }
    }
    func refresh(_ category: AccountMessageCategory) async {
        guard sessionStore.isLoggedIn else {
            resetForSessionChange()
            return
        }
        guard !feedState(for: category).state.isLoading else { return }
        let credentialVersion = sessionStore.playbackCredentialVersion
        let unreadCountBeforeLoad = unreadSummary.count(for: category)
        var feed = feedState(for: category)
        feed.state = .loading
        feed.loadMoreState = .idle
        feeds[category] = feed
        do {
            let page = try await service.fetchPage(category: category)
            guard isCurrentSession(credentialVersion) else { return }
            feed.items = Self.appendingUnique(page.items, to: [])
            feed.cursor = page.nextCursor
            feed.hasMore = page.hasMore && page.nextCursor?.canLoadMore == true
            feed.lastViewAt = page.lastViewAt
            feed.newItemIDs = Self.newItemIDs(
                in: feed.items, unreadCount: unreadCountBeforeLoad, lastViewAt: page.lastViewAt)
            feed.state = .loaded
            feed.loadMoreState = .idle
            feeds[category] = feed
            unreadSummary = unreadSummary.markingRead(category)
        } catch {
            guard isCurrentSession(credentialVersion) else { return }
            feed.state = .failed(error.localizedDescription)
            feeds[category] = feed
        }
    }
    func loadMoreIfNeeded(_ category: AccountMessageCategory, current item: AccountMessageItem) async {
        if feedState(for: category).items.last?.id == item.id { await loadMore(category) }
    }
    func loadMore(_ category: AccountMessageCategory) async {
        guard sessionStore.isLoggedIn else {
            resetForSessionChange()
            return
        }
        let currentFeed = feedState(for: category)
        guard currentFeed.hasMore, let cursor = currentFeed.cursor, cursor.canLoadMore, !currentFeed.state.isLoading,
            !currentFeed.loadMoreState.isLoading
        else { return }
        let credentialVersion = sessionStore.playbackCredentialVersion
        var feed = currentFeed
        feed.loadMoreState = .loading
        feeds[category] = feed
        do {
            let page = try await service.fetchPage(category: category, cursor: cursor)
            guard isCurrentSession(credentialVersion) else { return }
            let previousCount = feed.items.count
            feed.items = Self.appendingUnique(page.items, to: feed.items)
            feed.cursor = page.nextCursor
            feed.hasMore = page.hasMore && page.nextCursor != cursor && feed.items.count > previousCount
            feed.loadMoreState = .idle
            feeds[category] = feed
        } catch {
            guard isCurrentSession(credentialVersion) else { return }
            feed.loadMoreState = .failed(error.localizedDescription)
            feeds[category] = feed
        }
    }
    func resetForSessionChange() {
        privateUnreadTask?.cancel()
        privateUnreadTask = nil
        inlineEmoteTask?.cancel()
        inlineEmoteTask = nil
        unreadSummary = .empty
        replacePrivateMessageUnreadCount(0)
        inlineEmotes = [:]
        hasLoadedInlineEmotes = false
        unreadState = .idle
        feeds = Self.emptyFeedStates
        cachedFilteredItemsKey = nil
        cachedFilteredItems = []
        mutatingItemIDs = []
        actionErrorMessage = nil
        isMarkingAllRead = false
        lastUnreadRefreshAt = nil
        diagnosticsStore.reset()
    }
    func delete(_ item: AccountMessageItem) async {
        guard mutatingItemIDs.insert(item.id).inserted else { return }
        defer { mutatingItemIDs.remove(item.id) }
        do {
            try await service.delete(item)
            var feed = feedState(for: item.category)
            feed.items.removeAll { $0.id == item.id }
            feeds[item.category] = feed
        } catch { actionErrorMessage = error.localizedDescription }
    }
    func toggleLikeNotification(_ item: AccountMessageItem) async {
        guard item.category == .like, mutatingItemIDs.insert(item.id).inserted else { return }
        defer { mutatingItemIDs.remove(item.id) }
        let muted = !item.isLikeNotificationMuted
        do {
            try await service.setLikeNotificationMuted(muted, for: item)
            var feed = feedState(for: .like)
            guard let index = feed.items.firstIndex(where: { $0.id == item.id }) else { return }
            feed.items[index].noticeState = muted ? 1 : 0
            feeds[.like] = feed
        } catch { actionErrorMessage = error.localizedDescription }
    }
    func fetchLikeDetail(for item: AccountMessageItem, page: Int, lastMID: Int?) async throws
        -> AccountMessageLikeDetailPage
    {
        guard item.category == .like, let serverID = item.serverID else {
            throw BiliAPIError.api(code: -1, message: "这条点赞通知没有详情")
        }
        return try await service.fetchLikeDetail(cardID: serverID, page: page, lastMID: lastMID)
    }
    func fetchFollowers(page: Int, pageSize: Int = 20) async throws -> AccountMessageFollowerPage {
        try await service.fetchFollowers(page: page, pageSize: pageSize)
    }
    func fetchPrivateMessageSessions() async throws -> [AccountPrivateMessageSession] {
        let sessions = try await service.fetchPrivateMessageSessions()
        replacePrivateMessageUnreadCount(sessions.reduce(0) { $0 + max(0, $1.unreadCount) })
        return sessions
    }
    func fetchPrivateMessages(talkerID: Int, endSequence: Int? = nil, pageSize: Int = 20) async throws
        -> AccountPrivateMessagePage
    { try await service.fetchPrivateMessages(talkerID: talkerID, endSequence: endSequence, pageSize: pageSize) }
    func sendPrivateTextMessage(talkerID: Int, text: String) async throws {
        try await service.sendPrivateTextMessage(talkerID: talkerID, text: text)
    }
    func sendPrivateImageMessage(talkerID: Int, imageData: Data) async throws {
        try await service.sendPrivateImageMessage(talkerID: talkerID, imageData: imageData)
    }
    func withdrawPrivateMessage(talkerID: Int, messageKey: Int) async throws {
        try await service.withdrawPrivateMessage(talkerID: talkerID, messageKey: messageKey)
    }
    func reportPrivateMessage(accusedUserID: Int, messageKey: Int, reasonType: Int, reasonDescription: String)
        async throws
    {
        try await service.reportPrivateMessage(
            accusedUserID: accusedUserID, messageKey: messageKey, reasonType: reasonType,
            reasonDescription: reasonDescription)
    }
    func setPrivateMessageSessionPinned(talkerID: Int, pinned: Bool) async throws {
        try await service.setPrivateMessageSessionPinned(talkerID: talkerID, pinned: pinned)
    }
    func setPrivateMessageSessionMuted(talkerID: Int, muted: Bool) async throws {
        try await service.setPrivateMessageSessionMuted(talkerID: talkerID, muted: muted)
    }
    func removePrivateMessageSession(talkerID: Int) async throws {
        try await service.removePrivateMessageSession(talkerID: talkerID)
    }
    func resolveRoute(for item: AccountMessageItem) async -> AccountMessageRouteResolution {
        await service.resolveRoute(for: item)
    }
    func fetchCommentThread(for target: AccountMessageCommentTarget) async throws -> AccountMessageCommentThread {
        try await service.fetchCommentThread(for: target)
    }
    func loadAllIfNeeded() async { await runAcrossCategories(AccountMessageCategory.allCases, loadIfNeeded) }
    func refreshAll() async { await runAcrossCategories(AccountMessageCategory.allCases, refresh) }
    func loadMoreForInbox(filter: AccountMessageInboxFilter) async {
        await runAcrossCategories(inboxCategories(for: filter), loadMore)
    }
    private func runAcrossCategories(
        _ categories: [AccountMessageCategory], _ operation: @escaping @MainActor (AccountMessageCategory) async -> Void
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for category in categories { group.addTask { await operation(category) } }
        }
    }
    func hasMoreForInbox(filter: AccountMessageInboxFilter) -> Bool {
        inboxCategories(for: filter).contains { feedState(for: $0).hasMore }
    }
    func isLoadingMoreForInbox(filter: AccountMessageInboxFilter) -> Bool {
        inboxCategories(for: filter).contains { feedState(for: $0).loadMoreState.isLoading }
    }
    func loadMoreErrorsForInbox(filter: AccountMessageInboxFilter) -> [String] {
        inboxCategories(for: filter).compactMap { category in
            guard case .failed(let message) = feedState(for: category).loadMoreState else { return nil }
            return "\(category.title)：\(message)"
        }
    }
    func markAllNotificationsRead() async {
        guard sessionStore.isLoggedIn, !isMarkingAllRead else { return }
        isMarkingAllRead = true
        defer { isMarkingAllRead = false }
        do {
            try await service.markAllNotificationsRead()
            unreadSummary = .empty
            for category in AccountMessageCategory.allCases {
                var feed = feedState(for: category)
                feed.newItemIDs = []
                feeds[category] = feed
            }
            lastUnreadRefreshAt = Date()
        } catch { actionErrorMessage = error.localizedDescription }
    }
    func filteredItems(filter: AccountMessageInboxFilter, searchText: String) -> [AccountMessageItem] {
        let normalizedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current
        ).lowercased()
        let cacheKey = FilteredItemsCacheKey(
            feedsRevision: feedsRevision, filter: filter, normalizedQuery: normalizedQuery)
        if cachedFilteredItemsKey == cacheKey {
            return cachedFilteredItems
        }
        let result = AccountMessageCategory.allCases.flatMap { feedState(for: $0).items }.filter { item in
            if filter == .unread, !isNew(item) { return false }
            if let category = filter.category, item.category != category { return false }
            return normalizedQuery.isEmpty || item.searchableText.contains(normalizedQuery)
        }.sorted { ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast) }
        cachedFilteredItemsKey = cacheKey
        cachedFilteredItems = result
        return result
    }
    func isNew(_ item: AccountMessageItem) -> Bool { feedState(for: item.category).newItemIDs.contains(item.id) }
    var isLoadingAllFeeds: Bool { AccountMessageCategory.allCases.contains { feedState(for: $0).state.isLoading } }
    var loadedFeedErrorMessages: [String] {
        AccountMessageCategory.allCases.compactMap { category in
            guard case .failed(let message) = feedState(for: category).state else { return nil }
            return "\(category.title)：\(message)"
        }
    }
    func markPrivateMessageSessionRead(talkerID: Int, ackSequence: Int, unreadCount: Int) async throws {
        let credentialVersion = sessionStore.playbackCredentialVersion
        try await service.markPrivateMessageSessionRead(talkerID: talkerID, ackSequence: ackSequence)
        guard isCurrentSession(credentialVersion) else { return }
        replacePrivateMessageUnreadCount(max(0, privateMessageUnreadCount - max(0, unreadCount)))
    }
    func privateMessageDraft(talkerID: Int) -> String {
        talkerID > 0 ? (UserDefaults.standard.string(forKey: privateMessageDraftKey(talkerID: talkerID)) ?? "") : ""
    }
    func savePrivateMessageDraft(_ draft: String, talkerID: Int) {
        guard talkerID > 0 else { return }
        let key = privateMessageDraftKey(talkerID: talkerID)
        if draft.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(draft, forKey: key)
        }
    }
    func isMutating(_ item: AccountMessageItem) -> Bool { mutatingItemIDs.contains(item.id) }
    func clearActionError() { actionErrorMessage = nil }
    nonisolated static func appendingUnique(_ newItems: [AccountMessageItem], to existingItems: [AccountMessageItem])
        -> [AccountMessageItem]
    {
        var seen = Set(existingItems.map(\.id))
        var result = existingItems
        for item in newItems where seen.insert(item.id).inserted { result.append(item) }
        return result
    }
    private static let emptyFeedStates = Dictionary(
        uniqueKeysWithValues: AccountMessageCategory.allCases.map { ($0, AccountMessageFeedState()) })
    private static func newItemIDs(in items: [AccountMessageItem], unreadCount: Int, lastViewAt: Date?) -> Set<String> {
        if unreadCount > 0 { return Set(items.prefix(unreadCount).map(\.id)) }
        if let lastViewAt { return Set(items.filter { ($0.timestamp ?? .distantPast) > lastViewAt }.map(\.id)) }
        return Set(items.filter(\.isLatest).map(\.id))
    }
    private func refreshPrivateMessageUnread(credentialVersion: Int) {
        privateUnreadTask?.cancel()
        let unreadGeneration = privateMessageUnreadGeneration
        privateUnreadTask = Task { [weak self] in
            guard let self, let count = try? await service.fetchPrivateMessageUnreadCount(), !Task.isCancelled,
                isCurrentSession(credentialVersion), privateMessageUnreadGeneration == unreadGeneration
            else { return }
            privateMessageUnreadCount = count
        }
    }
    private func replacePrivateMessageUnreadCount(_ count: Int) {
        privateMessageUnreadGeneration &+= 1
        privateMessageUnreadCount = max(0, count)
    }
    private func loadInlineEmotesIfNeeded(credentialVersion: Int) {
        guard !hasLoadedInlineEmotes, inlineEmoteTask == nil else { return }
        inlineEmoteTask = Task { [weak self] in
            guard let self else { return }
            defer { inlineEmoteTask = nil }
            guard let emotes = try? await service.fetchAccountMessageInlineEmotes(), !Task.isCancelled,
                isCurrentSession(credentialVersion)
            else { return }
            inlineEmotes = emotes
            hasLoadedInlineEmotes = true
        }
    }
    private static func badgeText(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }
    private func isCurrentSession(_ credentialVersion: Int) -> Bool {
        sessionStore.isLoggedIn && sessionStore.playbackCredentialVersion == credentialVersion
    }
    private func inboxCategories(for filter: AccountMessageInboxFilter) -> [AccountMessageCategory] {
        filter.category.map { [$0] } ?? AccountMessageCategory.allCases
    }
    private func privateMessageDraftKey(talkerID: Int) -> String {
        let accountID =
            sessionStore.user?.mid ?? sessionStore.cookieHeader().split(separator: ";").compactMap { item -> Int? in
                let pair = item.split(separator: "=", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return pair.count == 2 && pair[0] == "DedeUserID" ? Int(pair[1]) : nil
            }.first ?? 0
        return "cc.bili.accountMessage.privateDraft.\(accountID).\(talkerID)"
    }
}
