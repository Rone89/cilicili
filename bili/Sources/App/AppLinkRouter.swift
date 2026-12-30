import Foundation
import SafariServices
import SwiftUI

struct InAppBrowserItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct InAppBrowserView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context _: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        return SFSafariViewController(url: url, configuration: configuration)
    }
    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}

enum AppLinkDestination {
    case video(VideoItem)
    case videoComment(VideoCommentRoute)
    case liveRoom(LiveRoom)
    case user(VideoOwner)
    case article(ArticleRoute)
    case topic(TopicDetailRoute)
    case music(MusicDetailRoute)
    case browser(URL)
}

nonisolated struct VideoCommentAnchor: Hashable, Sendable {
    let rootID: Int
    let secondaryID: Int?
    init?(rootID: Int?, secondaryID: Int? = nil) {
        guard let rootID, rootID > 0 else { return nil }
        self.rootID = rootID
        self.secondaryID = secondaryID.flatMap { $0 > 0 ? $0 : nil }
    }
    init?(url: URL) {
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        self.init(
            rootID: queryItems.firstValue(named: "comment_root_id").flatMap(Int.init),
            secondaryID: queryItems.firstValue(named: "comment_secondary_id").flatMap(Int.init))
    }
}

nonisolated struct VideoCommentRoute: Hashable, Sendable {
    let video: VideoItem
    let anchor: VideoCommentAnchor
}

nonisolated enum AppLinkRouter {
    private static let shortHosts: Set<String> = ["b23.tv", "bili2233.cn", "bili22.cn", "bili23.cn", "bili33.cn"]
    private static let bareBiliPrefixes = [
        "www.", "b23.tv/", "bili2233.cn/", "bili22.cn/", "bili23.cn/", "bili33.cn/", "bilibili.com/", "m.bilibili.com/",
        "live.bilibili.com/",
    ]
    private static let rawURLTextRegex = try? NSRegularExpression(
        pattern:
            #"(?i)^(?:(?:https?:)?//|www\.|b23\.tv/|bili2233\.cn/|bili22\.cn/|bili23\.cn/|bili33\.cn/|bilibili\.com/|m\.bilibili\.com/|live\.bilibili\.com/)"#
    )
    static func destination(for url: URL, api: BiliAPIClient) async -> AppLinkDestination {
        let unwrappedURL = unwrappedExternalURL(url)
        let normalizedURL = normalizedHTTPURL(unwrappedURL) ?? unwrappedURL
        if let internalDest = await internalDestination(for: normalizedURL, api: api) { return internalDest }
        if isShortBiliHost(normalizedURL.host), let resolvedURL = await resolvedRedirectURL(from: normalizedURL),
            resolvedURL.absoluteString != normalizedURL.absoluteString,
            let destination = await internalDestination(for: normalizedHTTPURL(resolvedURL) ?? resolvedURL, api: api)
        {
            return destination
        }
        return .browser(normalizedURL)
    }
    static func canHandle(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "bilibili", "cilicili"].contains(scheme)
    }
    static func unwrappedExternalURL(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "bilibili" || scheme == "cilicili" else { return url }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        for key in ["url", "target", "jump_url", "link"] {
            if let raw = queryItems.firstValue(named: key), let http = normalizedHTTPURLString(raw),
                let resolved = URL(string: http)
            {
                return resolved
            }
        }
        let host = (components?.host ?? "").lowercased()
        let pathSegments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let queryString = components?.percentEncodedQuery.map { "?\($0)" } ?? ""
        if host == "topic", let topicRoute = topicRoute(from: url) {
            return canonicalTopicURL(topicID: topicRoute.topicID, topicName: topicRoute.initialTitle) ?? url
        }
        if host == "music", let musicRoute = musicRoute(from: url) {
            return canonicalMusicURL(musicID: musicRoute.musicID, musicTitle: musicRoute.initialTitle) ?? url
        }
        guard let first = pathSegments.first, !first.isEmpty else { return url }
        switch host {
        case "video":
            let normalized =
                (first.uppercased().hasPrefix("BV") || first.lowercased().hasPrefix("av"))
                ? first : (first.allSatisfy(\.isNumber) ? "av\(first)" : first)
            return URL(string: "https://www.bilibili.com/video/\(normalized)\(queryString)") ?? url
        case "bangumi", "pgc":
            if pathSegments.count >= 2 {
                let kind = pathSegments[0].lowercased()
                let id = pathSegments[1]
                if !id.isEmpty, kind == "season" || kind == "ep" || kind == "episode" {
                    let prefixTag = kind == "season" ? "ss" : "ep"
                    let prefix = id.lowercased().hasPrefix(prefixTag) ? id : "\(prefixTag)\(id)"
                    return URL(string: "https://www.bilibili.com/bangumi/play/\(prefix)\(queryString)") ?? url
                }
            } else {
                let prefix =
                    first.lowercased().hasPrefix("ss") || first.lowercased().hasPrefix("ep") ? first : "ss\(first)"
                return URL(string: "https://www.bilibili.com/bangumi/play/\(prefix)\(queryString)") ?? url
            }
        case "article", "read":
            let cv = first.lowercased().hasPrefix("cv") ? first : "cv\(first)"
            return URL(string: "https://www.bilibili.com/read/\(cv)\(queryString)") ?? url
        case "opus": return URL(string: "https://www.bilibili.com/opus/\(first)\(queryString)") ?? url
        case "space", "author": return URL(string: "https://space.bilibili.com/\(first)\(queryString)") ?? url
        case "live": return URL(string: "https://live.bilibili.com/\(first)\(queryString)") ?? url
        default: break
        }
        return url
    }
    static func displayTitle(for url: URL) -> String {
        let normalizedURL = normalizedHTTPURL(url) ?? url
        if topicRoute(from: normalizedURL) != nil { return "打开话题" }
        if musicRoute(from: normalizedURL) != nil { return "打开音乐" }
        if BiliVideoLink(url: normalizedURL) != nil { return "打开视频" }
        if liveRoom(from: normalizedURL) != nil { return "打开直播间" }
        if userOwner(from: normalizedURL) != nil { return "打开用户" }
        if isShortBiliHost(normalizedURL.host) { return "打开链接" }
        guard let host = normalizedURL.host else { return "查看链接" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    static func inlineTitle(for url: URL, title rawTitle: String? = nil) -> String {
        let trimmed = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, normalizedHTTPURLString(trimmed) == nil, !looksLikeRawURLText(trimmed) { return trimmed }
        return displayTitle(for: url)
    }
    static func normalizedHTTPURL(_ url: URL) -> URL? {
        normalizedHTTPURLString(url.absoluteString).flatMap(URL.init(string:))
    }
    static func normalizedHTTPURLString(_ rawValue: String) -> String? {
        var value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        value = value.normalizedBiliURL()
        if bareBiliPrefixes.contains(where: value.hasPrefix) { value = "https://\(value)" }
        guard let components = URLComponents(string: value), let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https", components.host?.isEmpty == false
        else { return nil }
        return value
    }
    static func commentAnchor(for url: URL) -> VideoCommentAnchor? {
        let normalizedURL = normalizedHTTPURL(url) ?? url
        return BiliVideoLink(url: normalizedURL) != nil ? VideoCommentAnchor(url: normalizedURL) : nil
    }
    static func userOwner(from url: URL) -> VideoOwner? {
        let url = normalizedHTTPURL(url) ?? url
        guard isBiliHost(url.host), url.host?.lowercased() == "space.bilibili.com",
            let mid = url.pathComponents.dropFirst().compactMap({
                Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            }).first, mid > 0
        else { return nil }
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let name = queryItems.firstValue(named: "name") ?? queryItems.firstValue(named: "uname") ?? "用户主页"
        return VideoOwner(mid: mid, name: name, face: queryItems.firstValue(named: "face")?.normalizedBiliURL())
    }
    static func canonicalTopicURL(topicID: Int64, topicName: String? = nil) -> URL? {
        guard topicID > 0 else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "m.bilibili.com"
        components.path = "/topic-detail"
        var items = [URLQueryItem(name: "topic_id", value: String(topicID))]
        if let trimmedName = topicName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedName.isEmpty {
            items.append(URLQueryItem(name: "topic_name", value: trimmedName))
        }
        components.queryItems = items
        return components.url
    }
    static func topicRoute(from url: URL) -> TopicDetailRoute? {
        let resolvedURL = normalizedHTTPURL(url) ?? url
        guard let components = URLComponents(url: resolvedURL, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased()
        else { return nil }
        let queryItems = components.queryItems ?? []
        let rawTitle = queryItems.firstValue(named: "topic_name") ?? queryItems.firstValue(named: "name")
        let trimmedTitle = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initialTitle = trimmedTitle.isEmpty ? nil : trimmedTitle
        let host = (components.host ?? "").lowercased()
        let pathSegments = resolvedURL.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let normalizedPath = "/" + pathSegments.map { $0.lowercased() }.joined(separator: "/")

        if scheme == "bilibili" || scheme == "cilicili" {
            guard host == "topic" else { return nil }
            let topicID =
                queryItems.firstValue(named: "topic_id").flatMap(parsePositiveTopicID)
                ?? pathSegments.compactMap(parsePositiveTopicID).first
            guard let topicID else { return nil }
            return TopicDetailRoute(topicID: topicID, initialTitle: initialTitle)
        }

        guard scheme == "http" || scheme == "https", isBiliHost(host) else { return nil }
        if host == "m.bilibili.com", normalizedPath == "/topic-detail" {
            guard let topicID = queryItems.firstValue(named: "topic_id").flatMap(parsePositiveTopicID) else {
                return nil
            }
            return TopicDetailRoute(topicID: topicID, initialTitle: initialTitle)
        }
        if (host == "www.bilibili.com" || host == "bilibili.com"), normalizedPath == "/v/topic/detail" {
            guard let topicID = queryItems.firstValue(named: "topic_id").flatMap(parsePositiveTopicID) else {
                return nil
            }
            return TopicDetailRoute(topicID: topicID, initialTitle: initialTitle)
        }
        if host == "t.bilibili.com", pathSegments.first?.lowercased() == "topic" {
            let topicID =
                queryItems.firstValue(named: "topic_id").flatMap(parsePositiveTopicID)
                ?? pathSegments.dropFirst().compactMap(parsePositiveTopicID).first
            guard let topicID else { return nil }
            return TopicDetailRoute(topicID: topicID, initialTitle: initialTitle)
        }
        return nil
    }
    private static func parsePositiveTopicID(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
            let id = Int64(trimmed), id > 0
        else { return nil }
        return id
    }
    static func canonicalMusicURL(musicID: String, musicTitle: String? = nil) -> URL? {
        guard let normalizedID = normalizedMusicID(musicID) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "music.bilibili.com"
        components.path = "/h5/music-detail"
        var items = [URLQueryItem(name: "music_id", value: normalizedID)]
        if let trimmedTitle = musicTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedTitle.isEmpty {
            items.append(URLQueryItem(name: "music_title", value: trimmedTitle))
        }
        components.queryItems = items
        return components.url
    }
    static func musicRoute(from url: URL) -> MusicDetailRoute? {
        let resolvedURL = normalizedHTTPURL(url) ?? url
        guard let components = URLComponents(url: resolvedURL, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased()
        else { return nil }
        let queryItems = components.queryItems ?? []
        let rawTitle = queryItems.firstValue(named: "music_title") ?? queryItems.firstValue(named: "title")
        let trimmedTitle = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initialTitle = trimmedTitle.isEmpty ? nil : trimmedTitle
        let host = (components.host ?? "").lowercased()
        let pathSegments = resolvedURL.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        let normalizedPath = "/" + pathSegments.map { $0.lowercased() }.joined(separator: "/")

        if scheme == "bilibili" || scheme == "cilicili" {
            guard host == "music" else { return nil }
            if pathSegments.isEmpty {
                guard let musicID = queryItems.firstValue(named: "music_id").flatMap(normalizedMusicID) else {
                    return nil
                }
                return MusicDetailRoute(musicID: musicID, initialTitle: initialTitle)
            }
            let firstSegment = pathSegments[0]
            let lowerFirst = firstSegment.lowercased()
            if lowerFirst == "detail" {
                let candidate =
                    queryItems.firstValue(named: "music_id")
                    ?? (pathSegments.count >= 2 ? pathSegments[1] : nil)
                guard let musicID = candidate.flatMap(normalizedMusicID) else { return nil }
                return MusicDetailRoute(musicID: musicID, initialTitle: initialTitle)
            }
            if pathSegments.count == 1, lowerFirst.hasPrefix("ma"), firstSegment.count > 2,
                let musicID = normalizedMusicID(firstSegment)
            {
                return MusicDetailRoute(musicID: musicID, initialTitle: initialTitle)
            }
            return nil
        }

        guard scheme == "http" || scheme == "https", isBiliHost(host) else { return nil }
        guard normalizedPath.contains("music-detail") else { return nil }
        guard let musicID = queryItems.firstValue(named: "music_id").flatMap(normalizedMusicID) else {
            return nil
        }
        return MusicDetailRoute(musicID: musicID, initialTitle: initialTitle)
    }
    private static func normalizedMusicID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "0" else { return nil }
        let isValidChars = trimmed.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x5F
                || byte == 0x2D
        }
        return isValidChars ? trimmed : nil
    }
    private static func internalDestination(for normalizedURL: URL, api: BiliAPIClient) async -> AppLinkDestination? {
        if let topic = topicRoute(from: normalizedURL) { return .topic(topic) }
        if let music = musicRoute(from: normalizedURL) { return .music(music) }
        if let videoLink = BiliVideoLink(url: normalizedURL), let video = await videoItem(for: videoLink, api: api) {
            return commentAnchor(for: normalizedURL).map { .videoComment(VideoCommentRoute(video: video, anchor: $0)) }
                ?? .video(video)
        }
        if let room = liveRoom(from: normalizedURL) { return .liveRoom(room) }
        if let owner = userOwner(from: normalizedURL) { return .user(owner) }
        let source = ArticleRoute.parseSource(from: normalizedURL)
        if case .url = source { return nil }
        return .article(ArticleRoute(source: source, title: "专栏", webURL: normalizedURL))
    }
    private static func videoItem(for link: BiliVideoLink, api: BiliAPIClient) async -> VideoItem? {
        if let bvid = link.bvid {
            return VideoItem(
                bvid: bvid, aid: link.aid, title: "正在加载", pic: nil, desc: nil, duration: nil, pubdate: nil, owner: nil,
                stat: nil, cid: nil, pages: nil, dimension: nil, historyResumeTime: link.resumeTime, historyCID: nil)
        }
        guard let aid = link.aid, let item = try? await api.fetchVideoDetail(aid: aid) else { return nil }
        guard let resumeTime = link.resumeTime, resumeTime > 0.25 else { return item }
        return VideoItem(
            bvid: item.bvid, aid: item.aid, title: item.title, pic: item.pic, desc: item.desc, duration: item.duration,
            pubdate: item.pubdate, owner: item.owner, stat: item.stat, cid: item.cid, pages: item.pages,
            dimension: item.dimension, historyResumeTime: resumeTime, historyCID: item.historyCID)
    }
    private static func liveRoom(from url: URL) -> LiveRoom? {
        guard isBiliHost(url.host), url.host?.lowercased().contains("live.bilibili.com") == true,
            url.pathComponents.count >= 2,
            let roomID = url.pathComponents.dropFirst().compactMap({
                Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            }).first, roomID > 0
        else { return nil }
        return LiveRoom(
            roomID: roomID, title: "正在进入直播间", uname: "直播间", uid: nil, face: nil, cover: nil, keyframe: nil, online: nil,
            areaName: nil, parentAreaName: nil, liveStatus: 1)
    }
    private static func resolvedRedirectURL(from url: URL) async -> URL? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent")
        return (try? await BiliURLSessionFactory.sharedRedirectResolutionSession.data(for: request))?.1.url
    }
    static func isShortBiliURL(_ url: URL) -> Bool { isShortBiliHost(url.host) }
    static func resolveShortBiliRedirectURL(from url: URL) async -> URL? {
        guard isShortBiliHost(url.host) else { return nil }
        return await resolvedRedirectURL(from: url)
    }
    fileprivate static func isBiliHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "bilibili.com" || host.hasSuffix(".bilibili.com")
    }
    fileprivate static func isShortBiliHost(_ host: String?) -> Bool {
        host.map { shortHosts.contains($0.lowercased()) } ?? false
    }
    private static func looksLikeRawURLText(_ value: String) -> Bool {
        guard let regex = rawURLTextRegex else { return false }
        return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
}

nonisolated struct BiliVideoLink {
    private static let bvidRegex = try? NSRegularExpression(pattern: #"(?i)\b(BV[0-9A-Za-z]{8,})\b"#)
    private static let aidRegex = try? NSRegularExpression(pattern: #"(?i)(?:^|/|[?&])av(\d+)"#)
    private static let normalizedBVIDRegex = try? NSRegularExpression(pattern: #"(?i)^BV[0-9A-Za-z]{8,}$"#)
    private static let hmsTimeRegex = try? NSRegularExpression(
        pattern: #"(?i)^\s*(?:(\d+(?:\.\d+)?)h)?(?:(\d+(?:\.\d+)?)m)?(?:(\d+(?:\.\d+)?)s?)?\s*$"#)
    let bvid: String?
    let aid: Int?
    let resumeTime: TimeInterval?
    init?(url: URL) {
        guard AppLinkRouter.normalizedHTTPURL(url) != nil,
            AppLinkRouter.isBiliHost(url.host) || AppLinkRouter.isShortBiliHost(url.host)
        else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        let resolvedBVID =
            queryItems.firstValue(named: "bvid").flatMap(Self.normalizedBVID) ?? Self.firstCapture(
                of: Self.bvidRegex, in: url.path
            ).flatMap(Self.normalizedBVID)
            ?? Self.firstCapture(of: Self.bvidRegex, in: url.absoluteString).flatMap(Self.normalizedBVID)
        let resolvedAID =
            queryItems.firstValue(named: "aid").flatMap(Int.init)
            ?? Self.firstCapture(of: Self.aidRegex, in: url.path).flatMap(Int.init)
        guard resolvedBVID != nil || resolvedAID != nil else { return nil }
        bvid = resolvedBVID
        aid = resolvedAID
        resumeTime = Self.resumeTime(queryItems: queryItems, fragment: components?.fragment)
    }
    private static func firstCapture(of regex: NSRegularExpression?, in value: String) -> String? {
        guard let regex,
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)),
            let range = Range(match.range(at: 1), in: value)
        else { return nil }
        return String(value[range])
    }
    private static func normalizedBVID(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = normalizedBVIDRegex,
            regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) != nil
        else { return nil }
        return "BV\(trimmed.dropFirst(2))"
    }
    private static func resumeTime(queryItems: [URLQueryItem], fragment: String?) -> TimeInterval? {
        for key in ["t", "start", "time"] {
            if let parsed = parseTime(queryItems.firstValue(named: key)) { return parsed }
        }
        if let startProgress = queryItems.firstValue(named: "start_progress").flatMap(Double.init), startProgress > 0 {
            return startProgress / 1000
        }
        if let fragment, fragment.hasPrefix("t="), let parsed = parseTime(String(fragment.dropFirst(2))) {
            return parsed
        }
        return nil
    }
    private static func parseTime(_ value: String?) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if let seconds = Double(value), seconds > 0 { return seconds }
        guard let regex = hmsTimeRegex,
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value))
        else { return nil }
        func num(_ index: Int) -> Double {
            guard match.numberOfRanges > index, match.range(at: index).location != NSNotFound,
                let range = Range(match.range(at: index), in: value)
            else { return 0 }
            return Double(value[range]) ?? 0
        }
        let total = num(1) * 3600 + num(2) * 60 + num(3)
        return total > 0 ? total : nil
    }
}

extension Array where Element == URLQueryItem {
    fileprivate nonisolated func firstValue(named name: String) -> String? {
        first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

extension EnvironmentValues {
    @Entry var openAppURLAction: EnvironmentAction<URL>? = nil
    @Entry var openVideoAction: EnvironmentAction<VideoItem>? = nil
    @Entry var openLiveRoomAction: EnvironmentAction<LiveRoom>? = nil
    @Entry var prewarmLiveRoomAction: EnvironmentAction<LiveRoom>? = nil
    @Entry var prewarmVideoRouteAction: EnvironmentAction<VideoItem>? = nil
    @Entry var openPgcSeasonRouteAction: EnvironmentAction<PgcSeasonRoute>? = nil
    @Entry var openVideoOwnerRouteAction: EnvironmentAction<VideoOwner>? = nil
    @Entry var shouldAllowVideoRouteTap: EnvironmentQuery<Bool>? = nil
}

struct AppLinkButton<Label: View>: View {
    let url: URL
    @ViewBuilder let label: () -> Label
    @Environment(\.openAppURLAction) private var openAppURL
    var body: some View {
        if let openAppURL {
            Button(action: { openAppURL(url) }, label: label).buttonStyle(.plain)
        } else {
            Link(destination: url, label: label)
        }
    }
}

enum BiliTextLinkExtractor {
    private static let linkMatchRegex = try? NSRegularExpression(
        pattern:
            #"(?i)(?:(?:https?:)?//|www\.|b23\.tv/|bili2233\.cn/|bili22\.cn/|bili23\.cn/|bili33\.cn/|bilibili\.com/|m\.bilibili\.com/|live\.bilibili\.com/)[^\s<>"']+"#
    )
    private static let trailingPunctuation = CharacterSet(charactersIn: ".,，。!！?？;；:：、)]}）】》\"'")
    private static let mediaHints = ["icon", "image", "img", "pic", "cover", "avatar", "face", "gif", "webp"]
    private static func containsPotentialLinkPrefix(_ text: String) -> Bool {
        var prev3: UInt8 = 0
        var prev2: UInt8 = 0
        var prev1: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x2F { return true } // '/' covers "//", "b23.tv/", "bilibili.com/", etc.
            if byte == 0x2E, (prev3 | 0x20) == 0x77, (prev2 | 0x20) == 0x77, (prev1 | 0x20) == 0x77 {
                return true // case-insensitive "www."
            }
            prev3 = prev2
            prev2 = prev1
            prev1 = byte
        }
        return false
    }
    static func matches(in text: String?) -> [BiliTextLinkMatch] {
        guard let text, !text.isEmpty, containsPotentialLinkPrefix(text), let regex = linkMatchRegex else {
            return []
        }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).compactMap { match in
            guard let textRange = Range(match.range, in: text) else { return nil }
            var trimmed = String(text[textRange])
            while let last = trimmed.last, let scalar = String(last).unicodeScalars.first,
                trailingPunctuation.contains(scalar)
            { trimmed.removeLast() }
            guard !trimmed.isEmpty, let normalized = AppLinkRouter.normalizedHTTPURLString(trimmed),
                let url = URL(string: normalized)
            else { return nil }
            return BiliTextLinkMatch(
                range: NSRange(location: match.range.location, length: (trimmed as NSString).length), url: url)
        }
    }
    static func urls(in content: CommentContent?) -> [URL] {
        guard let content else { return [] }
        return (urls(in: content.message) + urls(in: content.jumpURLs)).removingDuplicateURLs()
    }
    static func urls(in text: String?) -> [URL] { matches(in: text).map(\.url).removingDuplicateURLs() }
    static func urls(in value: DynamicJSONValue?) -> [URL] {
        guard let value else { return [] }
        switch value {
        case .string(let string), .number(let string): return urls(in: string)
        case .array(let values): return values.flatMap { urls(in: $0) }.removingDuplicateURLs()
        case .object(let object):
            let preferredKeys = ["jump_url", "jumpUrl", "url", "uri", "link", "native_url", "raw_url"]
            var result = object.keys.flatMap { urls(in: $0) } + preferredKeys.flatMap { urls(in: object[$0]) }
            for (key, child) in object where !preferredKeys.contains(key) {
                let lower = key.lowercased()
                let isNavKey =
                    (lower.contains("url") || lower.contains("uri") || lower.contains("link"))
                    && !mediaHints.contains(where: lower.contains)
                if isNavKey || child.isContainer { result.append(contentsOf: urls(in: child)) }
            }
            return result.removingDuplicateURLs()
        case .bool, .null: return []
        }
    }
    static func urls(in segments: [DynamicTextSegment]) -> [URL] {
        segments.compactMap { segment -> URL? in
            guard case .link(_, let rawURL) = segment, let normalized = AppLinkRouter.normalizedHTTPURLString(rawURL)
            else { return nil }
            return URL(string: normalized)
        }.removingDuplicateURLs()
    }
}

nonisolated struct BiliTextLinkMatch: Hashable {
    let range: NSRange
    let url: URL
}

extension DynamicJSONValue {
    fileprivate var isContainer: Bool {
        switch self {
        case .array, .object: true
        case .string, .number, .bool, .null: false
        }
    }
}

extension Array where Element == URL {
    fileprivate nonisolated func removingDuplicateURLs() -> [URL] {
        var seen = Set<String>()
        return filter { seen.insert($0.absoluteString).inserted }
    }
}

struct VideoOwnerRouteLink<Label: View>: View {
    let owner: VideoOwner
    @ViewBuilder let label: () -> Label
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.shouldAllowVideoRouteTap) private var shouldAllowVideoRouteTap
    var body: some View {
        if let openVideoOwnerRoute {
            Button {
                guard shouldAllowVideoRouteTap?() ?? true else { return }
                openVideoOwnerRoute(owner)
            } label: {
                label()
            }.buttonStyle(.plain)
        } else {
            NavigationLink(value: owner, label: label).buttonStyle(.plain)
        }
    }
}

struct VideoRouteLink<Label: View>: View {
    let video: VideoItem
    let onOpen: (() -> Void)?
    @ViewBuilder let label: () -> Label
    @Environment(\.openVideoAction) private var openVideo
    @Environment(\.prewarmVideoRouteAction) private var prewarmVideoRoute
    @Environment(\.shouldAllowVideoRouteTap) private var shouldAllowVideoRouteTap
    init(_ video: VideoItem, onOpen: (() -> Void)? = nil, @ViewBuilder label: @escaping () -> Label) {
        self.video = video
        self.onOpen = onOpen
        self.label = label
    }
    var body: some View {
        if let openVideo {
            Button {
                guard shouldAllowVideoRouteTap?() ?? true else { return }
                onOpen?()
                openVideo(video)
            } label: {
                label()
            }.buttonStyle(
                VideoRoutePrewarmButtonStyle(
                    animatesPress: false,
                    onPress: { prewarmVideoRoute?(video) },
                    onRelease: { VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: video.bvid) }))
        } else {
            NavigationLink(value: video, label: label).buttonStyle(
                VideoRoutePrewarmButtonStyle(
                    animatesPress: true,
                    onPress: {
                        onOpen?()
                        prewarmVideoRoute?(video)
                    },
                    onRelease: { VideoPlaybackStandbyPool.shared.scheduleAbandonedPressCleanup(forBVID: video.bvid) }))
        }
    }
}

private struct VideoRoutePrewarmButtonStyle: ButtonStyle {
    let animatesPress: Bool
    let onPress: () -> Void
    var onRelease: (() -> Void)? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(animatesPress && configuration.isPressed ? 0.94 : 1)
            .scaleEffect(animatesPress && configuration.isPressed ? 0.985 : 1).animation(
                animatesPress ? .smooth(duration: 0.12) : nil, value: configuration.isPressed
            ).onChange(of: configuration.isPressed) { wasPressed, isPressed in
                if isPressed {
                    onPress()
                } else if wasPressed {
                    onRelease?()
                }
            }
    }
}
