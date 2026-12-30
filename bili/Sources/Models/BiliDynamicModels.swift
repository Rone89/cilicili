import CoreGraphics
import Foundation


nonisolated func firstNonBlankDynamicText(_ values: [String?]) -> String? {
    values.compactMap { $0?.removingHTMLTags().trimmedNil }.first
}

nonisolated private func joinedDynamicText(_ values: [String?], separator: String = "") -> String? {
    values.compactMap { $0?.removingHTMLTags().trimmedNil }.joined(separator: separator).emptyToNil
}

nonisolated private func extractLooseBVID(_ text: String?) -> String? {
    guard let text, let regex = BiliModelCompiledRegex.looseBVIDRegex,
        let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let range = Range(match.range, in: text)
    else { return nil }
    return String(text[range])
}

nonisolated enum DynamicTextSegment: Hashable {
    case text(String)
    case emoji(text: String, url: String?)
    case link(title: String, url: String)
    case mention(text: String, mid: Int?, url: String?)
    var displayText: String {
        switch self {
        case .text(let text), .emoji(let text, _), .mention(let text, _, _): text
        case .link(let title, _): title.isEmpty ? "查看链接" : title
        }
    }
    static func displayText(from segments: [DynamicTextSegment]) -> String? {
        firstNonBlankDynamicText([segments.map(\.displayText).joined()])
    }
}

nonisolated private func firstNonEmptyDynamicSegments(_ values: [[DynamicTextSegment]]) -> [DynamicTextSegment] {
    guard let segments = values.first(where: { DynamicTextSegment.displayText(from: $0)?.isEmpty == false }) else {
        return []
    }
    return normalizedDynamicSegments(segments)
}

nonisolated private func normalizedDynamicSegments(_ segments: [DynamicTextSegment]) -> [DynamicTextSegment] {
    var result = [DynamicTextSegment]()
    for segment in segments {
        switch segment {
        case .text(let value) where !value.isEmpty:
            if case .text(let previous) = result.last {
                result[result.count - 1] = .text(previous + value)
            } else { result.append(.text(value)) }
        case .emoji(let text, let url) where !text.isEmpty: result.append(.emoji(text: text, url: url))
        case .link(let title, let url) where !url.isEmpty:
            result.append(.link(title: title.isEmpty ? "查看链接" : title, url: url))
        case .mention(let text, let mid, let url) where !text.isEmpty:
            result.append(.mention(text: text, mid: mid, url: url))
        default: break
        }
    }
    while case .text(let value)? = result.first {
        if let trimmed = value.trimmedNil {
            result[0] = .text(trimmed)
            break
        }
        result.removeFirst()
    }
    while case .text(let value)? = result.last {
        if let trimmed = value.trimmedNil {
            result[result.count - 1] = .text(trimmed)
            break
        }
        result.removeLast()
    }
    return result
}

nonisolated private func dynamicPlainTextSegments(_ text: String?) -> [DynamicTextSegment] {
    guard let text, !text.isEmpty else { return [] }
    let normalizedText = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    guard normalizedText.contains("//"), let regex = BiliModelCompiledRegex.dynamicPlainTextURLRegex else {
        return [.text(normalizedText)]
    }
    let matches = regex.matches(
        in: normalizedText, range: NSRange(normalizedText.startIndex..<normalizedText.endIndex, in: normalizedText))
    guard !matches.isEmpty else { return [.text(normalizedText)] }
    var result = [DynamicTextSegment]()
    var cursor = normalizedText.startIndex
    let punctuation = CharacterSet(charactersIn: ".,，。!！?？;；:：、)]}）】》\"'")
    for match in matches {
        guard let range = Range(match.range, in: normalizedText), range.lowerBound >= cursor else { continue }
        if range.lowerBound > cursor { result.append(.text(String(normalizedText[cursor..<range.lowerBound]))) }
        let rawURL = String(normalizedText[range])
        var urlPart = rawURL
        var trailing = ""
        while let last = urlPart.last, let scalar = String(last).unicodeScalars.first, punctuation.contains(scalar) {
            trailing.insert(last, at: trailing.startIndex)
            urlPart.removeLast()
        }
        if let url = normalizedOpenDynamicURL(urlPart) {
            result.append(.link(title: "查看链接", url: url))
        } else { result.append(.text(rawURL)) }
        if !trailing.isEmpty { result.append(.text(trailing)) }
        cursor = range.upperBound
    }
    if cursor < normalizedText.endIndex { result.append(.text(String(normalizedText[cursor...]))) }
    return normalizedDynamicSegments(result)
}

nonisolated private func normalizedOpenDynamicURL(_ raw: String?) -> String? {
    guard let normalized = raw?.trimmedNil?.normalizedBiliURL(),
        let components = URLComponents(string: normalized), let scheme = components.scheme?.lowercased(),
        (scheme == "http" || scheme == "https"), components.host?.isEmpty == false
    else { return nil }
    return normalized
}

nonisolated private func shouldRenderDynamicLinkNode(type: String?, url: String?) -> Bool {
    let upper = (type ?? "").uppercased()
    if ["AT", "EMOJI"].contains(where: upper.contains) { return false }
    if ["WEB", "LINK", "URL", "ARTICLE", "GOODS", "VOTE", "LOTTERY"].contains(where: upper.contains) { return true }
    return normalizedOpenDynamicURL(url) != nil
}

nonisolated private func topicDetailFallbackURL(object: [String: DynamicJSONValue], text: String?) -> String? {
    guard let rawRID = object["rid"]?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines),
        let rid = Int64(rawRID), rid > 0,
        var components = URLComponents(string: "https://m.bilibili.com/topic-detail")
    else { return nil }
    var queryItems = [URLQueryItem(name: "topic_id", value: String(rid))]
    let topicName = text?.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
    if let topicName, !topicName.isEmpty {
        queryItems.append(URLQueryItem(name: "topic_name", value: topicName))
    }
    components.queryItems = queryItems
    return components.url?.absoluteString
}

nonisolated private func uniqueDynamicImages(_ groups: [[DynamicImageItem]]) -> [DynamicImageItem] {
    var seen = Set<String>()
    return groups.flatMap { $0 }.filter { item in
        let key = item.normalizedURL ?? item.url
        return !key.isEmpty && seen.insert(key).inserted
    }
}

nonisolated struct PinnedDynamicLinkTargets: Equatable, Sendable {
    let dynamicIDs: [String]
    let shortURLs: [URL]
    var hasAnyCandidate: Bool { !dynamicIDs.isEmpty || !shortURLs.isEmpty }
}

nonisolated private struct DynamicCodingKey: CodingKey {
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

nonisolated enum DynamicJSONValue: Codable, Hashable, Sendable {
    case string(String), number(String), bool(Bool), array([DynamicJSONValue]), object([String: DynamicJSONValue]), null
    private static let textLookupKeys = ["text", "orig_text", "raw_text", "content", "summary", "desc", "title"]
    private static let majorFallbackKeys = ["common", "article", "pgc", "courses", "music", "medialist", "ugc_season"]
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() {
                self = .null
                return
            }
            if let value = try? single.decode(String.self) {
                self = .string(value)
                return
            }
            if let object = try? decoder.container(keyedBy: DynamicCodingKey.self) {
                let keys = object.allKeys
                var values = [String: DynamicJSONValue](minimumCapacity: keys.count)
                for key in keys {
                    values[key.stringValue] = try? object.decode(DynamicJSONValue.self, forKey: key)
                }
                self = .object(values)
                return
            }
            if let value = try? single.decode(Int.self) {
                self = .number(String(value))
                return
            }
            if var array = try? decoder.unkeyedContainer() {
                var values = [DynamicJSONValue]()
                if let count = array.count { values.reserveCapacity(count) }
                while !array.isAtEnd {
                    if let value = try? array.decode(DynamicJSONValue.self) {
                        values.append(value)
                    } else { _ = try? array.decode(DynamicDiscardedValue.self) }
                }
                self = .array(values)
                return
            }
            if let value = try? single.decode(Bool.self) {
                self = .bool(value)
                return
            }
            if let value = try? single.decode(Double.self) {
                self = .number(BiliFormatters.fixedDecimal(value, fractionDigits: 3))
                return
            }
            self = .null
            return
        }
        if let object = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            let keys = object.allKeys
            var values = [String: DynamicJSONValue](minimumCapacity: keys.count)
            for key in keys {
                values[key.stringValue] = try? object.decode(DynamicJSONValue.self, forKey: key)
            }
            self = .object(values)
            return
        }
        if var array = try? decoder.unkeyedContainer() {
            var values = [DynamicJSONValue]()
            if let count = array.count { values.reserveCapacity(count) }
            while !array.isAtEnd {
                if let value = try? array.decode(DynamicJSONValue.self) {
                    values.append(value)
                } else { _ = try? array.decode(DynamicDiscardedValue.self) }
            }
            self = .array(values)
            return
        }
        self = .null
    }
    func encode(to encoder: Encoder) throws {
        switch self {
        case .string(let value), .number(let value):
            var c = encoder.singleValueContainer()
            try c.encode(value)
        case .bool(let value):
            var c = encoder.singleValueContainer()
            try c.encode(value)
        case .array(let values):
            var c = encoder.unkeyedContainer()
            for value in values { try c.encode(value) }
        case .object(let object):
            var c = encoder.container(keyedBy: DynamicCodingKey.self)
            for (key, value) in object {
                if let codingKey = DynamicCodingKey(stringValue: key) { try c.encode(value, forKey: codingKey) }
            }
        case .null:
            var c = encoder.singleValueContainer()
            try c.encodeNil()
        }
    }
    var textValue: String? {
        switch self {
        case .string(let value), .number(let value): value
        case .bool, .array, .object, .null: nil
        }
    }
    var dynamicDisplayText: String? {
        switch self {
        case .string(let value), .number(let value): value
        case .array(let values): joinedDynamicText(values.map(\.dynamicDisplayText))
        case .object(let object):
            object["rich_text_nodes"]?.richTextNodesDisplayText
                ?? firstNonBlankDynamicText(Self.textLookupKeys.map { object[$0]?.dynamicDisplayText })
        case .bool, .null: nil
        }
    }
    var dynamicTextSegments: [DynamicTextSegment] {
        switch self {
        case .string(let value), .number(let value): return dynamicPlainTextSegments(value)
        case .array(let values): return normalizedDynamicSegments(values.flatMap(\.dynamicTextSegments))
        case .object(let object):
            if let richText = object["rich_text_nodes"]?.richTextNodesSegments, !richText.isEmpty { return richText }
            return firstNonEmptyDynamicSegments(Self.textLookupKeys.map { object[$0]?.dynamicTextSegments ?? [] })
        case .bool, .null: return []
        }
    }
    var richTextNodesDisplayText: String? { DynamicTextSegment.displayText(from: richTextNodesSegments) }
    var richTextNodesSegments: [DynamicTextSegment] {
        switch self {
        case .array(let values): normalizedDynamicSegments(values.flatMap(\.richTextNodeSegments))
        case .object: richTextNodeSegments
        case .string(let value), .number(let value): dynamicPlainTextSegments(value)
        case .bool, .null: []
        }
    }
    var richTextNodeSegments: [DynamicTextSegment] {
        switch self {
        case .object(let object):
            let type = object["type"]?.textValue
            let emojiObj = object["emoji"]?.objectValue
            let text = firstNonBlankDynamicText([object.firstText("text", "orig_text", "raw_text"), emojiObj?["text"]?.textValue])
            let emojiText = firstNonBlankDynamicText([emojiObj?["text"]?.textValue, object["emoji"]?.textValue, text])
            let emojiURL = firstNonBlankDynamicText([
                emojiObj?.firstText("icon_url", "url", "gif_url", "image_url", "img_url", "webp_url"),
                object.firstText("icon_url", "emoji_url"), ])?.normalizedBiliURL()
            if emojiObj != nil || (type ?? "").uppercased().contains("EMOJI"), let emojiText, !emojiText.isEmpty {
                return [.emoji(text: emojiText, url: emojiURL)]
            }
            if let mention = BiliMentionExtractor.richTextMention(object: object, type: type, text: text) {
                return [.mention(text: mention.text, mid: mention.mid, url: mention.url)]
            }
            let linkCandidate = object.firstText("jump_url", "url", "uri", "link")
            if (type ?? "").uppercased().contains("TOPIC") {
                let topicURL = normalizedOpenDynamicURL(linkCandidate) ?? topicDetailFallbackURL(object: object, text: text)
                if let topicURL {
                    return [.link(title: text ?? "话题", url: topicURL)]
                }
                return dynamicPlainTextSegments(text)
            }
            if shouldRenderDynamicLinkNode(type: type, url: linkCandidate),
                let url = normalizedOpenDynamicURL(linkCandidate ?? text)
            { return [.link(title: "查看链接", url: url)] }
            return dynamicPlainTextSegments(text)
        case .string(let value), .number(let value): return dynamicPlainTextSegments(value)
        case .array, .bool, .null: return []
        }
    }
    var dynamicImageItems: [DynamicImageItem] {
        switch self {
        case .array(let values): return values.flatMap(\.dynamicImageItems)
        case .object(let object):
            let head = imageItem(from: object).map { [[$0]] } ?? []
            return uniqueDynamicImages(head + ["pics", "images", "items", "covers"].map { object[$0]?.dynamicImageItems ?? [] })
        case .string, .number, .bool, .null: return []
        }
    }
    var dynamicMajorFallbackDisplayText: String? {
        switch self {
        case .object(let object): firstNonBlankDynamicText(
            Self.majorFallbackKeys.map { object[$0]?.dynamicDisplayText })
        case .array(let values): firstNonBlankDynamicText(values.map(\.dynamicMajorFallbackDisplayText))
        case .string, .number, .bool, .null: nil
        }
    }
    var dynamicMajorFallbackTextSegments: [DynamicTextSegment] {
        switch self {
        case .object(let object): firstNonEmptyDynamicSegments(
            Self.majorFallbackKeys.map { object[$0]?.dynamicTextSegments ?? [] })
        case .array(let values): firstNonEmptyDynamicSegments(values.map(\.dynamicMajorFallbackTextSegments))
        case .string, .number, .bool, .null: []
        }
    }
    var dynamicMajorFallbackImageItems: [DynamicImageItem] {
        switch self {
        case .object(let object): uniqueDynamicImages(Self.majorFallbackKeys.map { object[$0]?.dynamicImageItems
            ?? [] })
        case .array(let values): uniqueDynamicImages(values.map(\.dynamicMajorFallbackImageItems))
        case .string, .number, .bool, .null: []
        }
    }
    var dynamicMajorFallbackArchive: DynamicArchive? {
        switch self {
        case .object(let object):
            for key in ["common", "ugc_season", "medialist", "archive", "video"] {
                if let archive = object[key]?.dynamicVideoArchiveCandidate { return archive }
            }
            return dynamicVideoArchiveCandidate
        case .array(let values): return values.lazy.compactMap(\.dynamicMajorFallbackArchive).first
        case .string, .number, .bool, .null: return nil
        }
    }
    var dynamicMajorFallbackLive: DynamicLive? {
        switch self {
        case .object(let object):
            for key in ["live", "live_rcmd", "common", "additional"] {
                guard let value = object[key] else { continue }
                let isExplicitLiveKey = (key == "live" || key == "live_rcmd")
                guard isExplicitLiveKey || Self.hasLiveCandidateFields(value) else { continue }
                if let live = DynamicLive(jsonValue: value), live.hasLiveIdentity {
                    return live
                }
            }
            return nil
        case .array(let values): return values.lazy.compactMap(\.dynamicMajorFallbackLive).first
        case .string, .number, .bool, .null: return nil
        }
    }
    private static func hasLiveCandidateFields(_ value: DynamicJSONValue) -> Bool {
        switch value {
        case .object(let obj):
            if obj["live_play_info"] != nil || obj["room_id"] != nil || obj["roomid"] != nil
                || obj["live_status"] != nil || obj["live_cover"] != nil || obj["room_cover"] != nil
                || obj["watched_show"] != nil
            { return true }
            if let link = obj.firstText("link", "jump_url", "url"),
                link.localizedCaseInsensitiveContains("live.bilibili.com")
            { return true }
            for key in ["content", "card"] {
                if let nested = obj[key], hasLiveCandidateFields(nested) { return true }
            }
            return false
        case .string(let text):
            return text.contains("live_play_info") || text.contains("room_id") || text.contains("roomid")
                || text.localizedCaseInsensitiveContains("live.bilibili.com")
        case .array(let values):
            return values.contains(where: hasLiveCandidateFields)
        case .number, .bool, .null:
            return false
        }
    }
    var containsGoodsMetadata: Bool {
        switch self {
        case .string(let value), .number(let value): return BiliContentFilter.isGoodsText(value)
        case .bool, .null: return false
        case .array(let values): return values.contains(where: \.containsGoodsMetadata)
        case .object(let object):
            return object.contains { key, value in
                (BiliContentFilter.isGoodsKey(key) && !value.isEmptyMetadataValue)
                    || BiliContentFilter.isGoodsText(key) || value.containsGoodsMetadata
            }
        }
    }
    var containsLotteryMetadata: Bool {
        switch self {
        case .string(let value), .number(let value): return BiliContentFilter.isLotteryMetadataText(value)
        case .bool, .null: return false
        case .array(let values): return values.contains(where: \.containsLotteryMetadata)
        case .object(let object):
            if case .bool(true) = object["is_word_search"] { return false }
            return object.contains { key, value in
                (BiliContentFilter.isLotteryKey(key) && value.isTruthyLotteryMetadataValue)
                    || BiliContentFilter.isLotteryMetadataText(key) || value.containsLotteryMetadata
            }
        }
    }
    var accountVideoEntries: [AccountVideoEntry] {
        switch self {
        case .array(let values): return values.compactMap(\.accountVideoEntry)
        case .object(let object):
            for key in ["list", "medias", "items", "archives"] {
                let entries = object[key]?.accountVideoEntries ?? []
                if !entries.isEmpty { return entries }
            }
            return accountVideoEntry.map { [$0] } ?? []
        case .string, .number, .bool, .null: return []
        }
    }
    var intValueForDynamicParsing: Int? { intValue }
    var textValueForDynamicParsing: String? { textValue }
    var objectValueForDynamicParsing: [String: DynamicJSONValue]? { objectValue }
    private var dynamicVideoArchiveCandidate: DynamicArchive? {
        objectValue.flatMap(DynamicArchive.init(fallbackObject:))
    }
    private var accountVideoEntry: AccountVideoEntry? {
        guard case .object(let object) = self else { return nil }
        let history = object["history"]?.objectValue
        let upper = object["upper"]?.objectValue
        let ownerObject = object["owner"]?.objectValue
        let statObject = object.firstObject("stat", "cnt_info")
        let routeURL = object.firstText("uri", "url", "link")
        let isPGCHistory = history?["business"]?.textValue?.lowercased().contains("pgc") == true
        let routePGCEpisodeID = Self.pgcID(from: routeURL, prefix: "ep")
        let rawPGCEpisodeID = Self.positiveID(history?.firstInt("epid", "ep_id") ?? object.firstInt("epid", "ep_id"))
            ?? (isPGCHistory ? Self.positiveID(history?["oid"]?.intValue) : nil)
        let isPGC = routePGCEpisodeID != nil || rawPGCEpisodeID != nil || isPGCHistory
            || routeURL?.contains("/bangumi/play/") == true
        let pgcEpisodeID = isPGC ? (routePGCEpisodeID ?? rawPGCEpisodeID) : nil
        let pgcSeasonID = isPGC ? (Self.positiveID(object["season_id"]?.intValue ?? history?["season_id"]?.intValue)
                ?? Self.pgcID(from: routeURL, prefix: "ss")) : nil
        let routeBVID = firstNonBlankDynamicText([
            object["bvid"]?.textValue, history?["bvid"]?.textValue, object["bvid_str"]?.textValue,
        ]) ?? extractLooseBVID(routeURL)
        guard let bvid = (routeBVID ?? pgcEpisodeID.map { "ep\($0)" } ?? pgcSeasonID.map { "ss\($0)" })?.emptyToNil else {
            return nil
        }
        let aid = object["aid"]?.intValue ?? history?["aid"]?.intValue
            ?? (!isPGC ? (object.firstInt("id", "rid") ?? history?["oid"]?.intValue) : nil)
        let title = object.firstText("title", "long_title", "name") ?? "未命名视频"
        let pic = object.firstText("pic", "cover", "cover_url", "thumbnail")?.normalizedBiliURL()
        let duration = object["duration"]?.intValue
        let cid =
            object["cid"]?.intValue ?? object["ugc"]?.objectValue?["first_cid"]?.intValue
            ?? history?["cid"]?.intValue
        let ownerMID = upper?["mid"]?.intValue ?? ownerObject?["mid"]?.intValue ?? object.firstInt("author_mid", "mid")
        let ownerName = firstNonBlankDynamicText([
            upper?["name"]?.textValue, ownerObject?["name"]?.textValue,
            object.firstText("author_name", "author", "owner_name"), ])
        let ownerFace = firstNonBlankDynamicText([
            upper?["face"]?.textValue, ownerObject?["face"]?.textValue, object.firstText("author_face", "owner_face"),
        ])?.normalizedBiliURL()
        let owner = (ownerMID != nil || ownerName != nil || ownerFace != nil)
            ? VideoOwner(mid: ownerMID ?? 0, name: ownerName ?? "", face: ownerFace) : nil
        let stat = VideoStat(view: statObject?.firstInt("play", "view"), danmaku: statObject?["danmaku"]?.intValue,
            reply: statObject?["reply"]?.intValue, like: statObject?["like"]?.intValue,
            coin: statObject?["coin"]?.intValue, favorite: statObject?.firstInt("collect", "favorite"))
        let timestamp = ["view_at", "fav_time", "add_at", "mtime", "ctime"].lazy.compactMap { object[$0]?.doubleValue }.first
        let playbackTime = object["progress"]?.doubleValue.map { $0 < 0 ? TimeInterval(duration ?? 0) : TimeInterval($0) }
        let historyBusiness = history?["business"]?.textValue?.trimmedNil
        let historyOID = Self.positiveID(history?["oid"]?.intValue)
        let historyBadge = object.firstText("badge", "tag_name")?.trimmedNil
        let historyRawKID = object.firstText("kid") ?? history?["kid"]?.textValue
        let prefersPGCPlaceholder = isPGC || VideoItem.matchesPGCHistoryHint(badge: historyBadge, ownerName: ownerName)
        return AccountVideoEntry(
            bvid: bvid, aid: aid, title: title, pic: pic, duration: duration, owner: owner, stat: stat, cid: cid,
            savedAt: timestamp.map { Date(timeIntervalSince1970: $0) } ?? Date(), playbackTime: playbackTime,
            playbackDuration: duration.map(TimeInterval.init), pgcSeasonID: pgcSeasonID, pgcEpisodeID: pgcEpisodeID,
            prefersPGCPlaceholder: prefersPGCPlaceholder, historyBusiness: historyBusiness, historyOID: historyOID,
            historyBadge: historyBadge, historyRawKID: historyRawKID)
    }
    private func imageItem(from object: [String: DynamicJSONValue]) -> DynamicImageItem? {
        guard let url = object.firstText("src", "url", "img_src", "raw_url", "image_url", "cover", "cover_url", "pic",
            "thumb", "thumbnail", "gif_url", "gifUrl", "animated_url", "animatedUrl")?.emptyToNil
        else { return nil }
        let livePhotoValue = object["live_photo"] ?? object["livePhoto"]
        let isExplicitLive = dynamicTruthy(object["is_live_photo"]) || dynamicTruthy(object["isLivePhoto"])
        let livePhotoFlag = isExplicitLive ? "live-photo"
            : (livePhotoValue.map { dynamicTruthy($0) ? "live-photo" : $0.textValue } ?? nil)
        let livePhotoObjectURL = livePhotoValue?.objectValue?.firstText(
            "video_url", "video_src", "live_video_url", "liveVideoUrl", "videoUrl", "url", "src")
        return DynamicImageItem(
            url: url, width: object.firstInt("width", "img_width", "image_width", "w"),
            height: object.firstInt("height", "img_height", "image_height", "h"),
            size: ["size", "img_size", "image_size"].lazy.compactMap { object[$0]?.doubleValue }.first,
            mediaType: firstNonBlankDynamicText([
                object.firstText("media_type", "mediaType", "mime_type", "mimeType", "image_type", "imageType",
                    "img_type", "picture_type", "type", "format"),
                livePhotoFlag, ]),
            isLivePhoto: isExplicitLive || dynamicTruthy(livePhotoValue), liveVideoURL: firstNonBlankDynamicText([
                object.firstText("live_video_url", "liveVideoUrl", "video_url", "videoUrl", "video_src", "videoSrc",
                    "live_url", "liveUrl"),
                livePhotoObjectURL, ]),
            isAnimatedGIF: dynamicTruthy(object["is_gif"]) || dynamicTruthy(object["isGif"]),
            animatedImageURL: object.firstText("gif_url", "gifUrl", "animated_url", "animatedUrl"))
    }
    private func dynamicTruthy(_ value: DynamicJSONValue?) -> Bool {
        switch value {
        case .bool(let flag): return flag
        case .number(let s), .string(let s):
            return ["1", "true", "yes", "on", "live", "live-photo", "livephoto"].contains(s.trimmedNil?.lowercased() ?? "")
        default: return false
        }
    }
    private var intValue: Int? {
        switch self {
        case .number(let s), .string(let s): Int(s)
        case .bool(let flag): flag ? 1 : 0
        case .array, .object, .null: nil
        }
    }
    private var doubleValue: Double? {
        switch self {
        case .number(let s), .string(let s): Double(s)
        case .bool, .array, .object, .null: nil
        }
    }
    private var objectValue: [String: DynamicJSONValue]? {
        if case .object(let object) = self { return object }
        return nil
    }
    private var isEmptyMetadataValue: Bool {
        switch self {
        case .null: true
        case .string(let s), .number(let s): s.trimmedNil == nil
        case .bool: false
        case .array(let values): values.isEmpty
        case .object(let object): object.isEmpty
        }
    }
    private var isTruthyLotteryMetadataValue: Bool {
        switch self {
        case .null:
            return false
        case .bool(let v):
            return v
        case .number(let s):
            return (Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
        case .string(let s):
            guard let trimmed = s.trimmedNil?.lowercased() else { return false }
            return !["0", "false", "no", "null", "none"].contains(trimmed)
        case .array(let values):
            return !values.isEmpty
        case .object(let object):
            return !object.isEmpty
        }
    }
    private static func pgcID(from text: String?, prefix: String) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        var searchStart = text.startIndex
        while let prefixRange = text.range(of: prefix, range: searchStart..<text.endIndex) {
            var cursor = prefixRange.upperBound
            if cursor < text.endIndex, text[cursor] == "/" { cursor = text.index(after: cursor) }
            let digitStart = cursor
            while cursor < text.endIndex, text[cursor].isASCII, text[cursor].isNumber {
                cursor = text.index(after: cursor)
            }
            if cursor > digitStart, let parsed = positiveID(Int(text[digitStart..<cursor])) { return parsed }
            searchStart = prefixRange.upperBound
        }
        return nil
    }
    private static func positiveID(_ value: Int?) -> Int? { (value ?? 0) > 0 ? value : nil }
}

nonisolated private struct DynamicDiscardedValue: Decodable {}

nonisolated struct DynamicFeedData: Decodable, Hashable {
    let items: [DynamicFeedItem]?
    let hasMore: Bool?
    let offset: String?
    enum CodingKeys: String, CodingKey { case items, offset, hasMore = "has_more" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.opt(.items)
        hasMore = c.lossyBool(.hasMore)
        offset = c.lossyStr(.offset)
    }
}

nonisolated struct DynamicDetailData: Decodable, Hashable { let item: DynamicFeedItem? }

nonisolated struct DynamicPortalData: Decodable, Hashable {
    let liveUsers: DynamicPortalLiveUsers?
    let upList: DynamicPortalUpList?
    enum CodingKeys: String, CodingKey { case liveUsers = "live_users", upList = "up_list" }
}

nonisolated struct DynamicPortalLiveUsers: Decodable, Hashable {
    let count: Int?
    let items: [DynamicPortalLiveUser]
    enum CodingKeys: String, CodingKey { case count, items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
        items = try c.opt(.items) ?? []
    }
}

nonisolated struct DynamicPortalUpList: Decodable, Hashable {
    let items: [DynamicPortalUpItem]
    let hasMore: Bool?
    let offset: String?
    enum CodingKeys: String, CodingKey { case items, offset, hasMore = "has_more" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.opt(.items) ?? []
        hasMore = c.lossyBool(.hasMore)
        offset = c.lossyStr(.offset)
    }
}

nonisolated struct DynamicPortalUpItem: Decodable, Hashable {
    let mid: Int
    let uname: String
    let face: String?
    let hasUpdate: Bool?
    enum CodingKeys: String, CodingKey { case mid, uname, name, face, hasUpdate = "has_update" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        uname = c.lossyStr(.uname, .name) ?? ""
        face = c.lossyStr(.face)?.normalizedBiliURL()
        hasUpdate = c.lossyBool(.hasUpdate)
    }
    var owner: VideoOwner { VideoOwner(mid: mid, name: uname, face: face) }
}

nonisolated struct DynamicPortalLiveUser: Decodable, Hashable {
    let mid: Int
    let uname: String
    let face: String?
    let roomID: Int?
    let title: String?
    enum CodingKeys: String, CodingKey {
        case mid, uname, name, face, title, roomID = "room_id", roomIDAlt = "roomid", roomIDCamel = "roomId"
        case jumpURL = "jump_url"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid) ?? 0
        uname = c.lossyStr(.uname, .name) ?? ""
        face = c.lossyStr(.face)?.normalizedBiliURL()
        title = c.lossyStr(.title)
        roomID = c.lossyInt(.roomID, .roomIDAlt, .roomIDCamel)
            ?? c.lossyStr(.jumpURL).flatMap(Self.firstPositiveInteger(in:))
    }
    private static func firstPositiveInteger(in text: String) -> Int? {
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if text[cursor].isASCII, text[cursor].isNumber {
                let start = cursor
                while cursor < text.endIndex, text[cursor].isASCII, text[cursor].isNumber {
                    cursor = text.index(after: cursor)
                }
                if let parsed = Int(text[start..<cursor]) { return parsed }
            } else {
                cursor = text.index(after: cursor)
            }
        }
        return nil
    }
    var owner: VideoOwner { VideoOwner(mid: mid, name: uname, face: face) }
    var liveRoom: LiveRoom? {
        guard let roomID, roomID > 0 else { return nil }
        return LiveRoom(roomID: roomID, title: title?.trimmedNil ?? uname, uname: uname, uid: mid > 0 ? mid : nil,
            face: face, cover: nil, keyframe: nil, online: nil, areaName: nil, parentAreaName: nil, liveStatus: 1)
    }
}

nonisolated protocol DynamicModularCard {
    var type: String? { get }
    var modules: DynamicModules? { get }
}

nonisolated extension DynamicModularCard {
    var author: DynamicAuthor? { modules?.moduleAuthor }
    var displayText: String? {
        firstNonBlankDynamicText([modules?.moduleDynamic?.desc?.displayText,
            modules?.moduleDynamic?.major?.displayText])
    }
    var textSegments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([modules?.moduleDynamic?.desc?.segments ?? [],
            modules?.moduleDynamic?.major?.segments ?? []])
    }
    var pgc: DynamicPGC? {
        (type == "DYNAMIC_TYPE_PGC" || type == "DYNAMIC_TYPE_PGC_UNION") ? modules?.moduleDynamic?.major?.pgc : nil
    }
    var archive: DynamicArchive? { modules?.moduleDynamic?.major?.resolvedArchive }
    var live: DynamicLive? { modules?.moduleDynamic?.major?.live }
    var paidContent: DynamicPaidContent? { modules?.moduleDynamic?.paidContent }
    var imageItems: [DynamicImageItem] {
        uniqueDynamicImages([modules?.moduleDynamic?.major?.imageItems ?? [],
            modules?.moduleDynamic?.desc?.imageItems ?? []])
    }
    fileprivate var keywordFilterTextSources: [String] {
        [
            displayText, DynamicTextSegment.displayText(from: textSegments), archive?.title, archive?.desc,
            live?.displayTitle, paidContent?.title, paidContent?.subtitle,
        ].compactMap { $0?.trimmedNil }
    }
}

nonisolated struct DynamicFeedItem: Identifiable, Decodable, Hashable, DynamicModularCard {
    nonisolated var id: String { idStr }
    let idStr: String
    let type: String?
    let basic: DynamicBasic?
    let modules: DynamicModules?
    let original: DynamicOriginalItem?
    var isForward: Bool { type == "DYNAMIC_TYPE_FORWARD" }
    var containsGoodsPromotion: Bool {
        modules?.moduleDynamic?.containsGoodsPromotion == true || original?.containsGoodsPromotion == true
    }
    var containsLotteryPromotion: Bool {
        modules?.moduleDynamic?.containsLotteryPromotion == true || original?.containsLotteryPromotion == true
    }
    var containsDynamicAdPromotion: Bool {
        (BiliContentFilter.isDynamicAdCandidateType(type) && modules?.moduleDynamic?.containsDynamicAdPromotion == true)
            || original?.containsDynamicAdPromotion == true
    }
    var isChargingVideo: Bool {
        func hasChargingSignal(paid: DynamicPaidContent?, archive: DynamicArchive?, pubAction: String?, tag: String?
        ) -> Bool {
            if let paid, paid.isChargeExclusive, !paid.isChargeArticleLike, paid.kind != .article,
                paid.kind != .course {
                return true
            }
            return archive?.isChargingExclusive == true
                || VideoItem.isChargingBadgeText(pubAction) || VideoItem.isChargingBadgeText(tag)
        }
        return hasChargingSignal(
            paid: paidContent, archive: archive, pubAction: author?.pubAction, tag: modules?.moduleTag?.content)
            || hasChargingSignal(paid: original?.paidContent, archive: original?.archive,
                pubAction: original?.author?.pubAction, tag: original?.modules?.moduleTag?.content)
    }
    var replyCount: Int? {
        modules?.moduleStat?.comment?.count ?? modules?.moduleStat?.reply?.count ?? modules?.moduleStat?.comments?.count
    }
    var repostCount: Int? { modules?.moduleStat?.forward?.count ?? modules?.moduleStat?.repost?.count }
    var likeCount: Int? { modules?.moduleStat?.like?.count }
    var isLiked: Bool { modules?.moduleStat?.like?.status == true }
    var commentOID: String? { firstNonBlankDynamicText([basic?.commentIDStr, basic?.ridStr, idStr]) }
    var commentType: Int? { basic?.commentType }
    var contentDiagnosticSummary: String {
        let majorKeys = modules?.moduleDynamic?.major?.diagnosticKeys.joined(separator: ",") ?? "-"
        let additional = modules?.moduleDynamic?.additional
        let additionalKeys = additional?.diagnosticKeys.joined(separator: ",") ?? "-"
        return "id=\(idStr) type=\(type ?? "-") major=[\(majorKeys)] additionalType=\(additional?.type ?? "-") additional=[\(additionalKeys)] originalType=\(original?.type ?? "-")"
    }
    enum CodingKeys: String, CodingKey {
        case type, basic, modules, idStr = "id_str", idValue = "id", original = "orig"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idStr = c.lossyStr(.idStr, .idValue) ?? UUID().uuidString
        type = try c.opt(.type)
        basic = c.soft(.basic)
        modules = try c.opt(.modules)
        original = c.soft(.original)
    }
    func matchesBlockedDynamicKeywords(_ keywords: [String]) -> Bool {
        let normalizedKeywords = keywords.compactMap(\.trimmedNil)
        guard !normalizedKeywords.isEmpty else { return false }
        let searchText = (keywordFilterTextSources + (original?.keywordFilterTextSources ?? [])).joined(separator: "\n")
        guard !searchText.isEmpty else { return false }
        return normalizedKeywords.contains {
            searchText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
        }
    }
}

nonisolated struct DynamicBasic: Decodable, Hashable {
    let commentIDStr: String?
    let commentType: Int?
    let ridStr: String?
    enum CodingKeys: String, CodingKey {
        case commentIDStr = "comment_id_str", commentType = "comment_type", ridStr = "rid_str"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commentIDStr = c.lossyStr(.commentIDStr)
        commentType = c.lossyInt(.commentType)
        ridStr = c.lossyStr(.ridStr)
    }
}

nonisolated struct DynamicOriginalItem: Identifiable, Decodable, Hashable, DynamicModularCard {
    var id: String { idStr }
    let idStr: String
    let type: String?
    let modules: DynamicModules?
    let visible: Bool?
    var hasDisplayableContent: Bool {
        displayText?.isEmpty == false || DynamicTextSegment.displayText(from: textSegments)?.isEmpty == false
            || archive != nil || live != nil || paidContent != nil || !imageItems.isEmpty
    }
    var containsGoodsPromotion: Bool { modules?.moduleDynamic?.containsGoodsPromotion == true }
    var containsLotteryPromotion: Bool { modules?.moduleDynamic?.containsLotteryPromotion == true }
    var containsDynamicAdPromotion: Bool {
        BiliContentFilter.isDynamicAdCandidateType(type) && modules?.moduleDynamic?.containsDynamicAdPromotion == true
    }
    enum CodingKeys: String, CodingKey { case type, modules, visible, idStr = "id_str", idValue = "id" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idStr = c.lossyStr(.idStr, .idValue) ?? UUID().uuidString
        type = try c.opt(.type)
        modules = try c.opt(.modules)
        visible = c.lossyBool(.visible)
    }
}

nonisolated struct DynamicModules: Decodable, Hashable {
    let moduleAuthor: DynamicAuthor?
    let moduleDynamic: DynamicModuleDynamic?
    let moduleStat: DynamicModuleStat?
    let moduleTag: RecommendFeedReason?
    enum CodingKeys: String, CodingKey {
        case moduleAuthor = "module_author", moduleDynamic = "module_dynamic", moduleStat = "module_stat"
        case moduleTag = "module_tag"
    }
}

nonisolated struct DynamicAuthor: Decodable, Hashable {
    let mid: Int?
    let name, face, pubTime: String?
    let pubTS: Int?
    let pubAction: String?
    enum CodingKeys: String, CodingKey {
        case mid, name, face, pubTime = "pub_time", pubTS = "pub_ts", pubAction = "pub_action"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mid = c.lossyInt(.mid)
        name = try c.opt(.name)
        face = try c.opt(.face)
        pubTime = try c.opt(.pubTime)
        pubTS = c.lossyInt(.pubTS)
        pubAction = try c.opt(.pubAction)
    }
    var owner: VideoOwner { VideoOwner(mid: mid ?? 0, name: name ?? "", face: face) }
}

nonisolated struct DynamicModuleDynamic: Decodable, Hashable {
    let desc: DynamicText?
    let major: DynamicMajor?
    let additional: DynamicAdditional?
    enum CodingKeys: String, CodingKey { case desc, major, additional }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desc = c.soft(.desc)
        major = c.soft(.major)
        additional = c.soft(.additional)
    }
    var paidContent: DynamicPaidContent? { major?.paidContent ?? additional?.paidContent }
    var containsGoodsPromotion: Bool {
        additional?.containsGoodsPromotion == true || desc?.containsGoodsPromotion == true
            || major?.containsGoodsPromotion == true
    }
    var containsLotteryPromotion: Bool {
        additional?.containsLotteryPromotion == true || desc?.containsLotteryMetadata == true
            || major?.containsLotteryMetadata == true
    }
    var containsDynamicAdPromotion: Bool {
        desc?.containsDynamicAdPromotion == true || major?.containsDynamicAdPromotion == true
    }
}

nonisolated struct DynamicText: Decodable, Hashable {
    let text: String?
    let segments: [DynamicTextSegment]
    let imageItems: [DynamicImageItem]
    let containsGoodsPromotion: Bool
    let containsLotteryMetadata: Bool
    var displayText: String? { firstNonBlankDynamicText([DynamicTextSegment.displayText(from: segments), text]) }
    init(from decoder: Decoder) throws {
        let raw = try DynamicJSONValue(from: decoder)
        text = raw.dynamicDisplayText
        segments = raw.dynamicTextSegments
        imageItems = raw.dynamicImageItems
        containsGoodsPromotion = raw.containsGoodsMetadata
        containsLotteryMetadata = raw.containsLotteryMetadata
    }
    var containsDynamicAdPromotion: Bool { BiliContentFilter.isDynamicAdText(displayText) }
}

nonisolated struct DynamicAdditional: Decodable, Hashable {
    let type: String?
    let raw: DynamicJSONValue
    enum CodingKeys: String, CodingKey { case type }
    init(from decoder: Decoder) throws {
        raw = try DynamicJSONValue(from: decoder)
        type = try decoder.container(keyedBy: CodingKeys.self).lossyStr(.type)
    }
    var containsGoodsPromotion: Bool {
        BiliContentFilter.isGoodsDynamicAdditionalType(type) || raw.containsGoodsMetadata
    }
    var containsLotteryPromotion: Bool {
        BiliContentFilter.isLotteryDynamicAdditionalType(type) || raw.containsLotteryMetadata
    }
    var paidContent: DynamicPaidContent? { DynamicPaidContent(raw: raw, sourceKey: type, preferredKind: nil) }
    var diagnosticKeys: [String] { raw.objectValueForDynamicParsing?.keys.sorted() ?? [] }
}

nonisolated struct DynamicMajor: Decodable, Hashable {
    let article: DynamicArticle?
    let pgc: DynamicPGC?
    let archive: DynamicArchive?
    let opus: DynamicOpus?
    let draw: DynamicDraw?
    let live: DynamicLive?
    let paidContent: DynamicPaidContent?
    private let fallbackArchive: DynamicArchive?
    let fallbackDisplayText: String?
    let fallbackSegments: [DynamicTextSegment]
    let fallbackImageItems: [DynamicImageItem]
    let diagnosticKeys: [String]
    let containsLotteryMetadata: Bool
    var resolvedArchive: DynamicArchive? {
        (archive?.bvid?.isEmpty == false) ? archive : (fallbackArchive ?? archive)
    }
    var displayText: String? { firstNonBlankDynamicText([draw?.displayText, opus?.displayText, fallbackDisplayText]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([draw?.segments ?? [], opus?.segments ?? [], fallbackSegments])
    }
    var imageItems: [DynamicImageItem] {
        uniqueDynamicImages([draw?.items ?? [], opus?.pics ?? [], fallbackImageItems])
    }
    var containsGoodsPromotion: Bool { draw?.containsGoodsPromotion == true || opus?.containsGoodsPromotion == true }
    var containsDynamicAdPromotion: Bool {
        draw?.containsDynamicAdPromotion == true || opus?.containsDynamicAdPromotion == true
            || BiliContentFilter.isDynamicAdText(fallbackDisplayText)
            || BiliContentFilter.isDynamicAdText(DynamicTextSegment.displayText(from: fallbackSegments))
    }
    private static let pureStructuredMajorKeys: Set<String> = [
        "type", "archive", "opus", "draw", "pgc", "live", "live_rcmd",
    ]
    enum CodingKeys: String, CodingKey { case type, archive, opus, draw, live, pgc, common, liveRcmd = "live_rcmd" }
    init(from decoder: Decoder) throws {
        let allContainer = try decoder.container(keyedBy: DynamicCodingKey.self)
        let topKeys = allContainer.allKeys.map(\.stringValue)
        diagnosticKeys = topKeys.sorted()
        let keySet = Set(topKeys)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let majorType = c.lossyStr(.type)?.lowercased() ?? ""
        pgc = keySet.contains("pgc") ? c.soft(.pgc) : nil
        archive = keySet.contains("archive") ? c.soft(.archive) : nil
        opus = keySet.contains("opus") ? c.soft(.opus) : nil
        draw = keySet.contains("draw") ? c.soft(.draw) : nil
        let decodedLive: DynamicLive? =
            (keySet.contains("live") || keySet.contains("live_rcmd")) ? c.soft(.live, .liveRcmd) : nil
        let hasStructuredPrimary = pgc != nil || archive != nil || opus != nil || draw != nil || decodedLive != nil
        let hasExtraKeys = keySet.contains { !Self.pureStructuredMajorKeys.contains($0) }
        let needsPaidOrLotteryInspection = (archive?.isChargingExclusive == true)
            || majorType.contains("upower") || majorType.contains("charge")
            || majorType.contains("paid") || majorType.contains("blocked")
            || majorType.contains("lottery") || majorType.contains("live")
        if hasStructuredPrimary && !hasExtraKeys && !needsPaidOrLotteryInspection {
            article = nil
            live = decodedLive
            paidContent = nil
            fallbackArchive = nil
            fallbackDisplayText = nil
            fallbackSegments = []
            fallbackImageItems = []
            containsLotteryMetadata = (opus?.containsLotteryMetadata == true)
                || (draw?.containsLotteryMetadata == true)
                || (archive?.title.map(BiliContentFilter.isLotteryMetadataText) == true)
                || (archive?.desc.map(BiliContentFilter.isLotteryMetadataText) == true)
            return
        }
        let raw = try DynamicJSONValue(from: decoder)
        article = DynamicArticle(raw: raw.objectValueForDynamicParsing?["article"])
        live = decodedLive ?? raw.dynamicMajorFallbackLive
        paidContent = DynamicPaidContent(raw: raw, sourceKey: nil, preferredKind: nil)
        fallbackArchive = raw.dynamicMajorFallbackArchive
        fallbackDisplayText = raw.dynamicMajorFallbackDisplayText
        fallbackSegments = raw.dynamicMajorFallbackTextSegments
        fallbackImageItems = raw.dynamicMajorFallbackImageItems
        containsLotteryMetadata = raw.containsLotteryMetadata
    }
}

nonisolated struct DynamicPaidContent: Hashable {
    enum Kind: String, Hashable { case video, article, course, collection, unknown }
    let kind: Kind
    let title: String
    let subtitle, cover, jumpURL, bvid: String?
    let aid, cvid: Int?
    let badgeText: String
    let isChargeExclusive, isLocked: Bool
    init?(raw: DynamicJSONValue, sourceKey: String?, preferredKind: Kind?) {
        guard case .object(let rootObject) = raw else { return nil }
        let rootType = rootObject["type"]?.textValueForDynamicParsing
        for candidate in Self.candidateObjects(from: rootObject, sourceKey: sourceKey) {
            if let content = Self.content(
                from: candidate.object, sourceKey: candidate.key, rootType: rootType, preferredKind: preferredKind) {
                self = content
                return
            }
        }
        return nil
    }
    private init(kind: Kind, title: String, subtitle: String?, cover: String?, jumpURL: String?, bvid: String?,
        aid: Int?, cvid: Int?, badgeText: String, isChargeExclusive: Bool, isLocked: Bool) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.jumpURL = jumpURL
        self.bvid = bvid
        self.aid = aid
        self.cvid = cvid
        self.badgeText = badgeText
        self.isChargeExclusive = isChargeExclusive
        self.isLocked = isLocked
    }
    var normalizedCoverURL: String? { cover?.normalizedBiliURL() }
    var normalizedJumpURL: URL? {
        if let jumpURL, let url = URL(string: jumpURL.normalizedBiliURL()) { return url }
        if let bvid, !bvid.isEmpty { return URL(string: "https://www.bilibili.com/video/\(bvid)") }
        return (cvid ?? 0) > 0 ? URL(string: "https://www.bilibili.com/read/cv\(cvid!)") : nil
    }
    var isChargeArticleLike: Bool {
        guard isChargeExclusive else { return false }
        if kind == .article || cvid != nil { return true }
        let corpus = [title, subtitle, badgeText].compactMap { $0?.trimmedNil }.joined(separator: " ").lowercased()
        return corpus.contains("专栏") || corpus.contains("article")
    }
    func chargePageURL(author: DynamicAuthor?) -> URL? {
        if let mid = author?.mid, mid > 0 { return URL(string: "https://www.bilibili.com/h5/upower/index?mid=\(mid)") }
        guard let url = normalizedJumpURL, url.absoluteString.lowercased().contains("upower") else { return nil }
        return url
    }
    func asVideoItem(author: DynamicAuthor?) -> VideoItem? {
        guard kind == .video, let bvid, !bvid.isEmpty else { return nil }
        return VideoItem(bvid: bvid, aid: aid, title: title, pic: normalizedCoverURL, desc: subtitle, duration: nil,
            pubdate: author?.pubTS, owner: author?.owner, stat: nil, cid: nil, pages: nil, dimension: nil,
            isChargingExclusive: isChargeExclusive)
    }
    private static func candidateObjects(from root: [String: DynamicJSONValue], sourceKey: String?) -> [(
        key: String, object: [String: DynamicJSONValue]
    )] {
        var result = [(key: String, object: [String: DynamicJSONValue])]()
        var seenKeys = Set<String>()
        func append(_ key: String, value: DynamicJSONValue?) {
            guard let value else { return }
            switch value {
            case .object(let object):
                guard seenKeys.insert("\(key)#\(object.keys.sorted().joined(separator: ","))").inserted else { return }
                result.append((key, object))
                for nestedKey in ["content", "card", "item", "resource", "source", "sketch", "desc", "badge", "button",
                    "cover_info"] {
                    if let nested = object[nestedKey]?.objectValueForDynamicParsing {
                        append("\(key).\(nestedKey)", value: .object(nested))
                    }
                }
            case .array(let values):
                for (index, item) in values.enumerated() { append("\(key).\(index)", value: item) }
            case .string(let text):
                if Self.looksLikeJSONContainer(text), let data = text.data(using: .utf8),
                    let decoded = try? JSONDecoder.bili.decode(DynamicJSONValue.self, from: data)
                { append(key, value: decoded) }
            case .number, .bool, .null: return
            }
        }
        if let sourceKey { append(sourceKey, value: .object(root)) }
        for key in [
            "upower_common", "upower_lottery", "charge", "paid", "blocked", "common", "article", "courses", "course",
            "pgc", "ugc_season", "medialist", "subscription", "subscription_new", "archive", "video",
        ] { append(key, value: root[key]) }
        append("root", value: .object(root))
        return result
    }
    private static func looksLikeJSONContainer(_ text: String) -> Bool {
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte == 0x7B || byte == 0x5B  // '{' or '['
        }
        return false
    }
    private static func content(from object: [String: DynamicJSONValue], sourceKey: String, rootType: String?,
        preferredKind: Kind?) -> DynamicPaidContent? {
        let objectType = object["type"]?.textValueForDynamicParsing
        let objectSubtype = object["sub_type"]?.textValueForDynamicParsing
        let chargeSignalCorpus = [
            sourceKey, rootType, objectType, objectSubtype,
            object["badge_text"]?.dynamicDisplayText, object["type_name"]?.dynamicDisplayText,
            object["hint_message"]?.dynamicDisplayText,
            object["badge"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText,
            object["badge"]?.objectValueForDynamicParsing?["title"]?.dynamicDisplayText,
            object["button"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText,
        ].compactMap { $0?.trimmedNil }
        let lowerSource = "\(sourceKey) \(rootType ?? "") \(objectType ?? "") \(objectSubtype ?? "")".lowercased()
        let isChargeExclusive = hasTruthyChargeFlag(in: object) || chargeSignalCorpus.contains(where: isChargeMarker)
        guard isChargeExclusive else { return nil }
        let kind = preferredKind ?? inferredKind(source: lowerSource, object: object)
        let jumpURLText = normalizedJumpURLString(
            object.firstText("jump_url", "jumpUrl", "url", "uri", "link", "web_url", "schema"))
        let bvid = firstNonBlankDynamicText([object.firstText("bvid", "bvid_str"), extractLooseBVID(jumpURLText)])
        let cvid = object.firstInt("cvid", "cv_id") ?? Self.cvid(from: jumpURLText)
            ?? (kind == .article ? object.firstInt("id", "rid") : nil)
        let resolvedKind: Kind = (kind == .unknown && bvid != nil) ? .video
            : ((kind == .unknown && cvid != nil) ? .article : kind)
        let title = object.firstDisplayText(
            "title", "name", "long_title", "headline", "desc", "summary", "content", "message", "hint_message")
            ?? defaultLabel(kind: resolvedKind, isChargeExclusive: true, fallbackSuffix: "内容")
        guard title.trimmedNil != nil else { return nil }
        let subtitle = firstNonBlankDynamicText([
            object.firstDisplayText("sub_title", "subtitle"),
            object["desc"]?.dynamicDisplayText == title ? nil : object["desc"]?.dynamicDisplayText,
            object["summary"]?.dynamicDisplayText == title ? nil : object["summary"]?.dynamicDisplayText,
            object["hint_message"]?.dynamicDisplayText == title ? nil : object["hint_message"]?.dynamicDisplayText, ])
        let badgeCandidate = firstNonBlankDynamicText([
            object.firstDisplayText("badge_text", "type_name", "label", "tag"),
            object["badge"]?.objectValueForDynamicParsing?.firstDisplayText("text", "title"),
            object["button"]?.objectValueForDynamicParsing?["text"]?.dynamicDisplayText, ])
        let badge = (badgeCandidate.map(isChargeMarker) == true ? badgeCandidate : nil)
            ?? defaultLabel(kind: resolvedKind, isChargeExclusive: true, fallbackSuffix: "")
        let isLocked = lowerSource.contains("blocked") || chargeSignalCorpus.contains { text in
            let lower = text.lowercased()
            return ["不可见", "暂不可见", "需充电", "解锁", "locked"].contains(where: lower.contains)
        }
        return DynamicPaidContent(
            kind: resolvedKind, title: title, subtitle: subtitle, cover: firstImageURL(from: object),
            jumpURL: jumpURLText, bvid: bvid, aid: object.firstInt("aid", "id", "rid"), cvid: cvid,
            badgeText: badge, isChargeExclusive: true, isLocked: isLocked)
    }
    private static func inferredKind(source: String, object: [String: DynamicJSONValue]) -> Kind {
        if source.contains("article") || source.contains("read") || cvid(from: source) != nil { return .article }
        if source.contains("course") { return .course }
        if ["pgc", "season", "medialist", "subscription"].contains(where: source.contains) { return .collection }
        if ["archive", "video", "ugc"].contains(where: source.contains) || object["bvid"] != nil || object["bvid_str"] != nil {
            return .video
        }
        return (object["cvid"] != nil || object["cv_id"] != nil) ? .article : .unknown
    }
    private static func hasTruthyChargeFlag(in object: [String: DynamicJSONValue]) -> Bool {
        [
            "is_upower_exclusive", "is_upower_play", "is_charge", "is_charged",
            "need_charge", "need_pay", "is_paid", "pay_only", "locked",
        ].contains { key in
            switch object[key] {
            case .bool(let v): v
            case .number(let v): v != "0"
            case .string(let v): ["1", "true", "yes"].contains(v.trimmedNil?.lowercased() ?? "")
            default: false
            }
        }
    }
    private static func isChargeMarker(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["upower", "charge", "paid", "exclusive", "充电", "付费", "专属"].contains(where: lower.contains)
    }
    private static func firstImageURL(from object: [String: DynamicJSONValue]) -> String? {
        for key in ["cover", "cover_url", "pic", "image", "image_url", "img_src", "thumbnail", "thumb", "bg_img",
            "background", "poster"] {
            if let value = object[key] {
                if let normalized = value.textValueForDynamicParsing?.trimmedNil?.normalizedBiliURL(),
                    normalized.hasPrefix("http://") || normalized.hasPrefix("https://")
                { return normalized }
                if let nested = value.objectValueForDynamicParsing, let url = firstImageURL(from: nested) { return url }
            }
        }
        for key in ["covers", "pics", "images", "items"] {
            if let url = object[key]?.dynamicImageItems.first?.normalizedURL { return url }
        }
        for key in ["cover_info", "image", "pic", "content", "card", "item", "resource"] {
            if let nested = object[key]?.objectValueForDynamicParsing,
                let url = firstImageURL(from: nested) { return url }
        }
        return nil
    }
    private static func defaultLabel(kind: Kind, isChargeExclusive: Bool, fallbackSuffix: String) -> String {
        if isChargeExclusive {
            switch kind {
            case .video: return "充电视频"
            case .article: return "充电专栏"
            case .course: return "充电课程"
            case .collection, .unknown: return "充电专属\(fallbackSuffix)"
            }
        }
        switch kind {
        case .video: return "视频"
        case .article: return "专栏"
        case .course: return "课程"
        case .collection: return "合集"
        case .unknown: return "动态内容"
        }
    }
    private static func normalizedJumpURLString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmedNil else { return nil }
        if let bvid = extractLooseBVID(trimmed) { return "https://www.bilibili.com/video/\(bvid)" }
        if let cvid = cvid(from: trimmed) { return "https://www.bilibili.com/read/cv\(cvid)" }
        let normalized = trimmed.normalizedBiliURL()
        return (normalized.hasPrefix("http://") || normalized.hasPrefix("https://")) ? normalized : nil
    }
    private static func cvid(from text: String?) -> Int? {
        guard let text else { return nil }
        let fullRange = NSRange(text.startIndex..., in: text)
        for regex in BiliModelCompiledRegex.cvidRegexes {
            if let match = regex.firstMatch(in: text, range: fullRange), match.numberOfRanges >= 2,
                let range = Range(match.range(at: 1), in: text), let value = Int(text[range])
            { return value }
        }
        return nil
    }
}

nonisolated struct DynamicLive: Decodable, Hashable {
    let title, cover: String?
    let roomID, uid: Int?
    let link: String?
    let online: Int?
    let areaName, watchedText: String?
    let liveStatus: Int?
    let badgeText: String?
    init?(jsonValue: DynamicJSONValue) {
        switch jsonValue {
        case .string(let value):
            guard Self.looksLikeJSONContainer(value), let data = value.data(using: .utf8),
                let decoded = try? JSONDecoder.bili.decode(DynamicLive.self, from: data)
            else { return nil }
            self = decoded
        case .object(let rawObject):
            self.init(rawObject: rawObject)
        case .array, .number, .bool, .null:
            return nil
        }
    }
    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(String.self),
            Self.looksLikeJSONContainer(value), let data = value.data(using: .utf8),
            let decoded = try? JSONDecoder.bili.decode(DynamicLive.self, from: data) {
            self = decoded
            return
        }
        let rawObject = try DynamicJSONValue(from: decoder).objectValueForDynamicParsing ?? [:]
        self.init(rawObject: rawObject)
    }
    private init(rawObject: [String: DynamicJSONValue]) {
        let embeddedObject = Self.embeddedContentObject(from: rawObject) ?? [:]
        let object = rawObject.merging(embeddedObject) { current, _ in current }
        let source = embeddedObject["live_play_info"]?.objectValueForDynamicParsing
            ?? rawObject["live_play_info"]?.objectValueForDynamicParsing
            ?? object["live_play_info"]?.objectValueForDynamicParsing ?? object
        let watchedShow = source["watched_show"]?.objectValueForDynamicParsing
        let pendants = source["pendants"]?.objectValueForDynamicParsing ?? object["pendants"]?.objectValueForDynamicParsing
        title = firstNonBlankDynamicText([source["title"]?.textValue, object.firstText("title", "desc")])
        cover = Self.firstImageURL(from: [source, object, embeddedObject, rawObject])
        let linkValue = firstNonBlankDynamicText([
            source.firstText("link", "jump_url", "url"), object.firstText("link", "jump_url"), ])?.normalizedBiliURL()
        roomID = source.firstInt("room_id", "roomid") ?? Self.roomID(from: linkValue) ?? object.firstInt("room_id", "roomid")
        uid = source["uid"]?.intValueForDynamicParsing ?? object["uid"]?.intValueForDynamicParsing
        link = linkValue
        online = source.firstInt("online", "watched_show") ?? watchedShow?.firstInt("num", "watched_num")
        areaName = firstNonBlankDynamicText([source.firstText("area_name", "area"), object["area_name"]?.textValue])
        watchedText = firstNonBlankDynamicText([
            watchedShow?.firstText("text_large", "text_small", "text", "watched_show_text"),
            source["watched_show"]?.textValue, ])
        liveStatus = source.firstInt("live_status", "status") ?? object["live_status"]?.intValueForDynamicParsing
        badgeText = firstNonBlankDynamicText([
            source["badge_text"]?.textValue, object["badge_text"]?.textValue,
            pendants?.values.compactMap(\.objectValueForDynamicParsing).compactMap { $0.firstText("text", "content", "name") }.first,
        ])
    }
    private static func roomID(from link: String?) -> Int? {
        guard let link, !link.isEmpty else { return nil }
        if let components = URLComponents(string: link) {
            for key in ["room_id", "roomid"] {
                if let roomID = components.queryItems?.first(where: { $0.name == key })?.value.flatMap(Int.init) {
                    return roomID
                }
            }
            if let roomID = components.path.split(separator: "/").reversed().compactMap({ Int($0) }).first {
                return roomID
            }
        }
        var searchStart = link.startIndex
        while let hostRange = link.range(of: "live.bilibili.com/", range: searchStart..<link.endIndex) {
            var rest = link[hostRange.upperBound...]
            if rest.hasPrefix("h5/") { rest = rest.dropFirst(3) }
            var digitsEnd = rest.startIndex
            while digitsEnd < rest.endIndex, rest[digitsEnd].isASCII, rest[digitsEnd].isNumber {
                digitsEnd = rest.index(after: digitsEnd)
            }
            if digitsEnd > rest.startIndex, let roomID = Int(rest[..<digitsEnd]) {
                return roomID
            }
            searchStart = hostRange.upperBound
        }
        return nil
    }
    private static func embeddedContentObject(from object: [String: DynamicJSONValue]) -> [String: DynamicJSONValue]? {
        for key in ["content", "card", "live_play_info"] {
            guard let value = object[key] else { continue }
            if let nested = value.objectValueForDynamicParsing { return nested }
            if let text = value.textValueForDynamicParsing, looksLikeJSONContainer(text),
                let data = text.data(using: .utf8),
                let nested = (try? JSONDecoder.bili.decode(DynamicJSONValue.self,
                    from: data))?.objectValueForDynamicParsing
            { return nested }
        }
        return nil
    }
    private static func looksLikeJSONContainer(_ text: String) -> Bool {
        for byte in text.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { continue }
            return byte == 0x7B || byte == 0x5B  // '{' or '['
        }
        return false
    }
    private static func firstImageURL(from objects: [[String: DynamicJSONValue]]) -> String? {
        let keys = ["cover", "cover_url", "keyframe", "live_cover", "room_cover", "user_cover", "system_cover", "pic",
            "image", "image_url", "img_src", "thumbnail", "thumb"]
        for object in objects {
            for key in keys { if let url = imageURL(from: object[key]) { return url } }
        }
        for object in objects {
            for key in ["cover_info", "image", "pic", "room_info", "live_play_info"] {
                if let nested = object[key]?.objectValueForDynamicParsing, let url = firstImageURL(from: [nested]) {
                    return url
                }
            }
        }
        return nil
    }
    private static func imageURL(from value: DynamicJSONValue?) -> String? {
        if let normalized = value?.textValueForDynamicParsing?.trimmedNil?.normalizedBiliURL(),
            normalized.hasPrefix("https://") || normalized.hasPrefix("http://"), let url = URL(string: normalized),
            normalized.contains("hdslb.com") || normalized.contains("biliimg.com")
                || ["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(url.pathExtension.lowercased())
        { return normalized }
        return value?.objectValueForDynamicParsing.flatMap { firstImageURL(from: [$0]) }
    }
    var normalizedCoverURL: String? { cover?.normalizedBiliURL() }
    var normalizedLinkURL: URL? { link?.emptyToNil.flatMap { URL(string: $0.normalizedBiliURL()) } }
    var displayTitle: String { title?.trimmedNil != nil ? title! : "直播中" }
    var statusText: String { badgeText?.emptyToNil ?? ((liveStatus == 1 || liveStatus == nil) ? "直播中" : "直播") }
    var viewerText: String? {
        if let watched = watchedText?.emptyToNil { return watched }
        return (online ?? 0) > 0 ? "\(BiliFormatters.compactCount(online!)) 人看过" : nil
    }
    var hasLiveIdentity: Bool {
        roomID != nil || uid != nil || normalizedLinkURL != nil || normalizedCoverURL != nil || title?.trimmedNil != nil
    }
    func asLiveRoom(author: DynamicAuthor?) -> LiveRoom? {
        let parsedRoomID = roomID ?? Self.roomID(from: link)
        let anchorUID = uid ?? author?.mid
        guard (parsedRoomID ?? 0) > 0 || (anchorUID ?? 0) > 0 else { return nil }
        return LiveRoom(roomID: parsedRoomID ?? 0, title: displayTitle, uname: author?.name ?? "Unknown",
            uid: anchorUID, face: author?.face, cover: cover, keyframe: cover, online: online, areaName: areaName,
            parentAreaName: nil, liveStatus: liveStatus)
    }
}

nonisolated struct DynamicOpus: Decodable, Hashable {
    let opusID, jumpURL, title: String?
    let summary, content, desc: DynamicText?
    let pics: [DynamicImageItem]?
    enum CodingKeys: String, CodingKey {
        case title, summary, content, desc, pics, images, items, opusID = "opus_id", jumpURL = "jump_url"
    }
    var displayText: String? { firstNonBlankDynamicText([summary?.displayText, content?.displayText, desc?.displayText,
        title]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([
            summary?.segments ?? [], content?.segments ?? [], desc?.segments ?? [], dynamicPlainTextSegments(title),
        ])
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opusID = c.lossyStr(.opusID)
        jumpURL = c.lossyStr(.jumpURL)
        title = c.lossyStr(.title)
        summary = c.soft(.summary)
        content = c.soft(.content)
        desc = c.soft(.desc)
        pics = c.soft(.pics, .images, .items)
    }
    var containsGoodsPromotion: Bool {
        summary?.containsGoodsPromotion == true || content?.containsGoodsPromotion == true
            || desc?.containsGoodsPromotion == true
    }
    var containsLotteryMetadata: Bool {
        summary?.containsLotteryMetadata == true || content?.containsLotteryMetadata == true
            || desc?.containsLotteryMetadata == true
            || title.map(BiliContentFilter.isLotteryMetadataText) == true
    }
    var containsDynamicAdPromotion: Bool {
        summary?.containsDynamicAdPromotion == true || content?.containsDynamicAdPromotion == true
            || desc?.containsDynamicAdPromotion == true || BiliContentFilter.isDynamicAdText(title)
    }
}

nonisolated struct DynamicDraw: Decodable, Hashable {
    let items: [DynamicImageItem]?
    let title: String?
    let summary, desc: DynamicText?
    var displayText: String? { firstNonBlankDynamicText([summary?.displayText, desc?.displayText, title]) }
    var segments: [DynamicTextSegment] {
        firstNonEmptyDynamicSegments([summary?.segments ?? [], desc?.segments ?? [], dynamicPlainTextSegments(title)])
    }
    enum CodingKeys: String, CodingKey { case items, title, summary, desc, pics, images }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.soft(.items, .pics, .images)
        title = c.lossyStr(.title)
        summary = c.soft(.summary)
        desc = c.soft(.desc)
    }
    var containsGoodsPromotion: Bool { summary?.containsGoodsPromotion == true || desc?.containsGoodsPromotion == true }
    var containsLotteryMetadata: Bool {
        summary?.containsLotteryMetadata == true || desc?.containsLotteryMetadata == true
            || title.map(BiliContentFilter.isLotteryMetadataText) == true
    }
    var containsDynamicAdPromotion: Bool {
        summary?.containsDynamicAdPromotion == true || desc?.containsDynamicAdPromotion == true
            || BiliContentFilter.isDynamicAdText(title)
    }
}

nonisolated struct DynamicImageItem: Decodable, Hashable, Sendable {
    var originalPixelSize: CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
    let url: String
    let width, height: Int?
    let size: Double?
    let mediaType: String?
    let isLivePhotoFlag: Bool
    let liveVideoURL: String?
    let isAnimatedGIFFlag: Bool
    let animatedImageURL: String?
    enum CodingKeys: String, CodingKey {
        case src, url, width, height, size, type, format, mediaType = "media_type", mimeType = "mime_type"
        case imageType = "image_type", imgType = "img_type", pictureType = "picture_type", livePhoto = "live_photo"
        case livePhotoCamel = "livePhoto", isLivePhoto = "is_live_photo", isLivePhotoCamel = "isLivePhoto"
        case liveVideoURL = "live_video_url", liveVideoURLCamel = "liveVideoUrl", videoURL = "video_url"
        case videoURLCamel = "videoUrl", videoSrc = "video_src", videoSrcCamel = "videoSrc", gifURL = "gif_url"
        case gifURLCamel = "gifUrl", animatedURL = "animated_url", animatedURLCamel = "animatedUrl", isGIF = "is_gif"
        case isGIFCamel = "isGif", imgSrc = "img_src", imgWidth = "img_width", imgHeight = "img_height"
        case imgSize = "img_size", rawURL = "raw_url", imageURL = "image_url", imageWidth = "image_width"
        case imageHeight = "image_height", originalWidth = "orig_width", originalHeight = "orig_height"
        case widthShort = "w", heightShort = "h"
    }
    init(url: String, width: Int?, height: Int?, size: Double?, mediaType: String? = nil, isLivePhoto: Bool = false,
        liveVideoURL: String? = nil, isAnimatedGIF: Bool = false, animatedImageURL: String? = nil) {
        self.url = url
        self.width = width
        self.height = height
        self.size = size
        self.mediaType = mediaType
        self.isLivePhotoFlag = isLivePhoto
        self.liveVideoURL = liveVideoURL
        self.isAnimatedGIFFlag = isAnimatedGIF
        self.animatedImageURL = animatedImageURL
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.lossyStr(.src, .url, .imgSrc, .rawURL, .imageURL) ?? ""
        width = c.lossyInt(.width, .imgWidth, .imageWidth, .originalWidth, .widthShort)
        height = c.lossyInt(.height, .imgHeight, .imageHeight, .originalHeight, .heightShort)
        size = c.soft(.size, .imgSize) ?? c.lossyStr(.size).flatMap(Double.init)
            ?? c.lossyStr(.imgSize).flatMap(Double.init)
        let decodedMediaType = ([.mediaType, .mimeType, .imageType, .imgType, .pictureType, .type,
            .format] as [CodingKeys])
            .compactMap { c.lossyStr($0)?.trimmedNil }.first
        let livePhotoValue: DynamicJSONValue? = c.soft(.livePhoto, .livePhotoCamel)
        let isLivePhoto = c.lossyBool(.isLivePhoto) == true || c.lossyBool(.isLivePhotoCamel) == true
        let isGIF = c.lossyBool(.isGIF) == true || c.lossyBool(.isGIFCamel) == true
        animatedImageURL = c.lossyStr(.gifURL, .gifURLCamel, .animatedURL, .animatedURLCamel)
        let liveObject = livePhotoValue?.objectValueForDynamicParsing
        let hasLivePhotoObject = liveObject?.isEmpty == false
        liveVideoURL = c.lossyStr(.liveVideoURL, .liveVideoURLCamel, .videoURL, .videoURLCamel, .videoSrc,
            .videoSrcCamel)
            ?? liveObject?.firstText("video_url", "video_src", "live_video_url", "liveVideoUrl", "videoUrl", "url", "src")
        let liveFlag = c.lossyStr(.livePhoto, .livePhotoCamel)
        let liveFlagValue = c.lossyBool(.livePhoto, .livePhotoCamel) == true
        mediaType = decodedMediaType ?? liveFlag ?? ((isLivePhoto || liveFlagValue || hasLivePhotoObject) ? "live-photo" : nil)
        isLivePhotoFlag = isLivePhoto || liveFlagValue || hasLivePhotoObject || liveVideoURL != nil
        isAnimatedGIFFlag = isGIF || animatedImageURL != nil
    }
    var normalizedURL: String? { url.trimmedNil?.normalizedBiliURL().emptyToNil }
    var aspectRatio: Double {
        if let width, let height, width > 0, height > 0 { return Double(width) / Double(height) }
        return normalizedURL?.biliImageURLAspectRatio ?? 1
    }
    var normalizedLiveVideoURL: String? { liveVideoURL?.trimmedNil?.normalizedBiliURL().emptyToNil }
    var normalizedAnimatedImageURL: String? { animatedImageURL?.trimmedNil?.normalizedBiliURL().emptyToNil }
    var isLongImage: Bool {
        let text = (mediaType ?? "").lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        return text.contains("long") || text.contains("长图") || aspectRatio < 0.62
    }
    var isAnimatedGIF: Bool {
        let raw = "\(mediaType ?? "") \(normalizedAnimatedImageURL ?? "") \(normalizedURL ?? url)".lowercased()
        let text = raw.removingPercentEncoding ?? raw
        return isAnimatedGIFFlag || text.contains("gif") || text.contains("image/gif")
    }
    var isLiveImage: Bool {
        let text = (mediaType ?? "").lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
        return isLivePhotoFlag || text.contains("live") || text.contains("实况") || normalizedLiveVideoURL != nil
    }
    var mediaBadgeText: String? { isLiveImage ? "LIVE" : (isAnimatedGIF ? "GIF" : nil) }
}

nonisolated struct DynamicModuleStat: Decodable, Hashable {
    let like, reply, comment, comments, repost, forward: DynamicStatItem?
}

nonisolated struct DynamicStatItem: Decodable, Hashable {
    let count: Int?
    let status: Bool?
    enum CodingKeys: String, CodingKey { case count, status, text, countText = "count_text", countStr = "count_str" }
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let value = try? single.decode(Int.self) {
                count = value
                status = nil
                return
            }
            if let value = try? single.decode(String.self), let parsed = Self.parseCount(value) {
                count = parsed
                status = nil
                return
            }
            if let value = try? single.decode(Bool.self) {
                count = nil
                status = value
                return
            }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lossyInt(.count)
            ?? ([.countText, .countStr,
                .text] as [CodingKeys]).lazy.compactMap { Self.parseCount(c.lossyStr($0)) }.first
        status = c.lossyBool(.status)
    }
    private static func parseCount(_ value: String?) -> Int? {
        guard let text = value?.trimmedNil?.replacingOccurrences(of: ",", with: "") else { return nil }
        if let value = Int(text) { return value }
        for (suffix, multiplier) in [("亿", 100_000_000.0), ("万", 10_000.0)] where text.hasSuffix(suffix) {
            if let number = Double(text.dropLast(suffix.count)) { return Int(number * multiplier) }
        }
        return nil
    }
}

nonisolated struct DynamicArchive: Decodable, Hashable {
    let aid: Int?
    let bvid, title, cover, desc, durationText: String?
    let duration: Int?
    let stat: DynamicArchiveStat?
    let isChargingExclusive: Bool
    enum CodingKeys: String, CodingKey {
        case aid, bvid, title, cover, desc, stat, duration, length, badge, type, durationText, coverRightText
        case badgeText = "badge_text", isUpowerExclusive = "is_upower_exclusive", isUpowerPlay = "is_upower_play"
        case isChargeVideo = "is_charge_video", chargingPay = "charging_pay", elecArcType = "elec_arc_type"
        case durationTextSnake = "duration_text", durationStr = "duration_str", durationString = "duration_string"
        case durationSecond = "duration_second", durationSeconds = "duration_seconds", durationTime = "duration_time"
        case durationMS = "duration_ms", durationMillis = "duration_millis", coverRightTextSnake = "cover_right_text"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aid = c.lossyInt(.aid)
        bvid = try c.opt(.bvid)
        title = try c.opt(.title)
        cover = try c.opt(.cover)
        desc = try c.opt(.desc)
        durationText = firstNonBlankDynamicText(
            ([
                .durationTextSnake, .durationText, .durationStr, .durationString,
                .length, .coverRightTextSnake, .coverRightText, .duration,
            ] as [CodingKeys]).map { c.lossyStr($0) })
        duration = Self.durationSeconds(text: durationText,
            seconds: c.lossyInt(.duration, .durationSecond, .durationSeconds, .durationTime),
            milliseconds: c.lossyInt(.durationMS, .durationMillis))
        stat = try c.opt(.stat)
        let badgeStr = (c.soft(.badge) as RecommendFeedReason?)?.content ?? c.lossyStr(.badge, .badgeText)
        isChargingExclusive = c.anyTruthy(.isUpowerExclusive, .isUpowerPlay, .isChargeVideo, .chargingPay)
            || (c.lossyInt(.elecArcType) ?? 0) > 0
            || c.lossyInt(.type) == 2 || VideoItem.isChargingBadgeText(badgeStr)
    }
    init?(fallbackObject object: [String: DynamicJSONValue]) {
        let jumpURL = object.firstText("jump_url", "url", "uri", "link", "jumpUrl")
        guard let bvid = firstNonBlankDynamicText([object.firstText("bvid", "bvid_str"), extractLooseBVID(jumpURL)])?.emptyToNil
        else { return nil }
        let durationText = object.firstText("duration_text", "durationText", "duration_str", "duration_string",
            "length", "cover_right_text", "coverRightText", "duration")
        self.aid = object.firstInt("aid", "id", "rid")
        self.bvid = bvid
        self.title = object.firstText("title", "long_title", "name", "desc")
        self.cover = object.firstText("cover", "cover_url", "pic", "image_url", "thumbnail", "thumb")?.normalizedBiliURL()
        self.desc = object["desc"]?.textValueForDynamicParsing
        self.durationText = durationText
        self.duration = Self.durationSeconds(text: durationText,
            seconds: object.firstInt("duration", "duration_second", "duration_seconds", "duration_time"),
            milliseconds: object.firstInt("duration_ms", "duration_millis"))
        self.stat = DynamicArchiveStat(fallbackObject: object.firstObject("stat", "cnt_info"))
        let badgeStr = firstNonBlankDynamicText([
            object["badge"]?.objectValueForDynamicParsing?["text"]?.textValue,
            object.firstText("badge", "badge_text"), ])
        let flagKeys = ["is_upower_exclusive", "is_upower_play", "is_charge_video", "charging_pay", "elec_arc_type"]
        self.isChargingExclusive = flagKeys.contains { (object[$0]?.intValueForDynamicParsing ?? 0) > 0 }
            || object["type"]?.intValueForDynamicParsing == 2 || VideoItem.isChargingBadgeText(badgeStr)
    }
    func asVideoItem(author: DynamicAuthor?) -> VideoItem? {
        guard let bvid, !bvid.isEmpty else { return nil }
        return VideoItem(
            bvid: bvid, aid: aid, title: title ?? "视频", pic: cover?.normalizedBiliURL(), desc: desc, duration: duration,
            pubdate: author?.pubTS, owner: author?.owner, stat: VideoStat(
                view: stat?.play, danmaku: stat?.danmaku, reply: stat?.reply, like: stat?.like, coin: stat?.coin,
                favorite: stat?.favorite),
            cid: nil, pages: nil, dimension: nil, isChargingExclusive: isChargingExclusive)
    }
    nonisolated private static func durationSeconds(text: String?, seconds: Int?, milliseconds: Int?) -> Int? {
        if let parsed = text.flatMap(durationSeconds) { return parsed }
        if let normalized = normalizedSeconds(seconds) { return normalized }
        return (milliseconds ?? 0) > 0 ? max(milliseconds! / 1000, 1) : nil
    }
    nonisolated private static func durationSeconds(_ value: String) -> Int? {
        guard let trimmed = value.trimmedNil, trimmed != "--:--" else { return nil }
        if let seconds = Int(trimmed), let normalized = normalizedSeconds(seconds) { return normalized }
        let normalizedText = trimmed.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: " ", with: "")
        if let colon = parseColonDurationSeconds(normalizedText), colon > 0 { return colon }
        guard let regex = BiliModelCompiledRegex.chineseDurationRegex,
            let match = regex.firstMatch(in: normalizedText, range: NSRange(normalizedText.startIndex...,
                in: normalizedText)),
            match.range.length > 0
        else { return nil }
        func part(_ index: Int) -> Int {
            guard match.range(at: index).location != NSNotFound,
                let range = Range(match.range(at: index), in: normalizedText)
            else { return 0 }
            return Int(normalizedText[range]) ?? 0
        }
        let total = part(1) * 3600 + part(2) * 60 + part(3)
        return total > 0 ? total : nil
    }
    nonisolated private static func normalizedSeconds(_ value: Int?) -> Int? {
        guard let value, value > 0 else { return nil }
        return value > 100_000 ? max(value / 1000, 1) : value
    }
}

nonisolated struct DynamicArchiveStat: Decodable, Hashable {
    let play, danmaku, reply, like, coin, favorite: Int?
    enum CodingKeys: String, CodingKey { case play, danmaku, reply, like, coin, favorite }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        play = VideoStat.parseCoverCount(c.lossyStr(.play))
        danmaku = VideoStat.parseCoverCount(c.lossyStr(.danmaku))
        reply = c.lossyInt(.reply)
        like = c.lossyInt(.like)
        coin = c.lossyInt(.coin)
        favorite = c.lossyInt(.favorite)
    }
    init?(fallbackObject object: [String: DynamicJSONValue]?) {
        guard let object else { return nil }
        play = object.firstInt("play", "view", "view_count")
            ?? VideoStat.parseCoverCount(object["play"]?.textValueForDynamicParsing)
        danmaku = VideoStat.parseCoverCount(object["danmaku"]?.textValueForDynamicParsing)
        reply = object.firstInt("reply", "comment")
        like = object["like"]?.intValueForDynamicParsing
        coin = object["coin"]?.intValueForDynamicParsing
        favorite = object.firstInt("favorite", "collect")
    }
}

nonisolated extension Dictionary where Key == String, Value == DynamicJSONValue {
    func firstText(_ keys: String...) -> String? { firstNonBlankDynamicText(keys.map { self[$0]?.textValue }) }
    func firstDisplayText(_ keys: String...) -> String? {
        firstNonBlankDynamicText(keys.map { self[$0]?.dynamicDisplayText })
    }
    func firstInt(_ keys: String...) -> Int? {
        for key in keys { if let value = self[key]?.intValueForDynamicParsing { return value } }
        return nil
    }
    func firstObject(_ keys: String...) -> [String: DynamicJSONValue]? {
        for key in keys { if let value = self[key]?.objectValueForDynamicParsing { return value } }
        return nil
    }
}
