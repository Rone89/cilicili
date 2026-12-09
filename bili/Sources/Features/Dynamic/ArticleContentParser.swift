import CoreGraphics
import Foundation

nonisolated struct ArticleRoute: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case cv(id: Int)
        case opus(id: String)
        case url(URL)
    }
    let source: Source
    let title: String
    let coverURL: URL?
    let authorName: String?
    let authorMID: Int?
    let authorAvatarURL: URL?
    let commentOID: String?
    let commentType: Int?
    let webURL: URL?
    let dynamicID: String?
    let initialIsLiked: Bool
    let initialLikeCount: Int?
    init(
        source: Source, title: String, coverURL: URL? = nil, authorName: String? = nil, authorMID: Int? = nil,
        authorAvatarURL: URL? = nil, commentOID: String? = nil, commentType: Int? = nil, webURL: URL? = nil,
        dynamicID: String? = nil, initialIsLiked: Bool = false, initialLikeCount: Int? = nil
    ) {
        self.source = source
        self.title = title
        self.coverURL = coverURL
        self.authorName = authorName
        self.authorMID = authorMID
        self.authorAvatarURL = authorAvatarURL
        self.commentOID = commentOID
        self.commentType = commentType
        self.webURL = webURL
        self.dynamicID = dynamicID
        self.initialIsLiked = initialIsLiked
        self.initialLikeCount = initialLikeCount
    }
    var id: String {
        switch source {
        case .cv(let id): "cv:\(id)"
        case .opus(let id): "opus:\(id)"
        case .url(let url): "url:\(url.absoluteString)"
        }
    }
    var supportsNativeReader: Bool {
        switch source {
        case .cv, .opus: return true
        case .url(let url):
            if case .url = Self.parseSource(from: url) { return false }
            return true
        }
    }
    var canonicalWebURL: URL? {
        if let webURL { return webURL }
        return switch source {
        case .cv(let id): URL(string: "https://www.bilibili.com/read/cv\(id)")
        case .opus(let id): URL(string: "https://www.bilibili.com/opus/\(id)")
        case .url(let url): url
        }
    }
    private static let cvSourceRegex = try? NSRegularExpression(
        pattern: #"/read/(?:mobile/)?cv(\d+)"#, options: [.caseInsensitive])
    private static let opusSourceRegex = try? NSRegularExpression(pattern: #"/opus/(\d+)"#, options: [.caseInsensitive])
    static func parseSource(from url: URL) -> Source {
        let absolute = url.absoluteString
        if let cvID = extractMatch(using: cvSourceRegex, in: absolute).flatMap(Int.init), cvID > 0 {
            return .cv(id: cvID)
        }
        if let opusID = extractMatch(using: opusSourceRegex, in: absolute), !opusID.isEmpty { return .opus(id: opusID) }
        return .url(url)
    }
    private static func extractMatch(using regex: NSRegularExpression?, in text: String) -> String? {
        guard let regex,
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
            match.numberOfRanges > 1, let captureRange = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[captureRange])
    }
}

nonisolated enum ArticleTextAlignment: Hashable, Sendable { case leading, center, trailing }

nonisolated struct ArticleTextRun: Hashable, Sendable {
    let text: String
    let isBold, isItalic, isStrikethrough, isCode: Bool
    let linkURL: URL?
    init(
        text: String, isBold: Bool = false, isItalic: Bool = false, isStrikethrough: Bool = false, isCode: Bool = false,
        linkURL: URL? = nil
    ) {
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isStrikethrough = isStrikethrough
        self.isCode = isCode
        self.linkURL = linkURL
    }
}

nonisolated enum ArticleBlock: Identifiable, Hashable, Sendable {
    case heading(id: String, level: Int, text: String)
    case paragraph(id: String, runs: [ArticleTextRun], alignment: ArticleTextAlignment)
    case blockquote(id: String, runs: [ArticleTextRun])
    case list(id: String, ordered: Bool, items: [[ArticleTextRun]])
    case code(id: String, language: String?, text: String)
    case image(id: String, url: URL, caption: String?, width: CGFloat?, height: CGFloat?)
    case divider(id: String)
    case linkCard(id: String, title: String, subtitle: String?, coverURL: URL?, url: URL?)
    var id: String {
        switch self {
        case .heading(let id, _, _), .paragraph(let id, _, _), .blockquote(let id, _), .list(let id, _, _),
            .code(let id, _, _), .image(let id, _, _, _, _), .divider(let id), .linkCard(let id, _, _, _, _):
            id
        }
    }
}

nonisolated struct ArticleStats: Hashable, Sendable {
    let viewCount, likeCount, favoriteCount, replyCount, coinCount: Int?
}

nonisolated struct ArticleDetail: Hashable, Sendable {
    let title: String
    let summary: String?
    let coverURL: URL?
    let authorName: String?
    let authorMID: Int?
    let authorAvatarURL: URL?
    let publishTime: Int?
    let categoryName: String?
    let wordCount: Int?
    let stats: ArticleStats?
    let commentOID: String?
    let commentType: Int?
    let webURL: URL?
    let dynamicID: String?
    let cvID: Int?
    let isLiked: Bool
    let blocks: [ArticleBlock]
    var imageURLs: [URL] {
        var urls = coverURL.map { [$0] } ?? []
        for case .image(_, let url, _, _, _) in blocks where !urls.contains(url) { urls.append(url) }
        return urls
    }
}

nonisolated struct DynamicArticle: Hashable {
    let title: String
    let summary, cover: String?
    let url: URL?
    let articleID: Int?
    let opusID: String?
    init?(raw: DynamicJSONValue?) {
        guard let object = raw?.objectValueForDynamicParsing, !object.isEmpty else { return nil }
        title = object["title"]?.textValueForDynamicParsing ?? "专栏"
        summary = object["desc"]?.textValueForDynamicParsing
        let covers: [DynamicJSONValue] = if case .array(let values) = object["covers"] { values } else { [] }
        cover =
            (object["cover"]?.textValueForDynamicParsing ?? covers.first?.textValueForDynamicParsing
            ?? object["covers"]?.dynamicImageItems.first?.normalizedURL)?.normalizedBiliURL()
        let parsedID = object["id"]?.intValueForDynamicParsing
        articleID = (parsedID ?? 0) > 0 ? parsedID : nil
        opusID = nil
        if let rawURL = object["jump_url"]?.textValueForDynamicParsing,
            let normalizedURL = ArticleContentParser.normalizedWebURL(rawURL)
        {
            url = normalizedURL
        } else if let id = parsedID, id > 0 {
            url = URL(string: "https://www.bilibili.com/read/cv\(id)")
        } else {
            url = nil
        }
    }
    init(opus: DynamicOpus, dynamicID: String) {
        title = opus.title ?? "专栏"
        summary = opus.displayText
        cover = opus.pics?.first?.normalizedURL
        articleID = nil
        let resolvedOpusID = opus.opusID?.trimmingCharacters(in: .whitespacesAndNewlines)
        opusID = (resolvedOpusID?.isEmpty == false ? resolvedOpusID : nil) ?? dynamicID
        url =
            opus.jumpURL.flatMap(ArticleContentParser.normalizedWebURL)
            ?? URL(string: "https://www.bilibili.com/opus/\(opus.opusID ?? dynamicID)")
    }
    func route(from item: DynamicFeedItem? = nil) -> ArticleRoute? {
        let source: ArticleRoute.Source
        if let articleID, articleID > 0 {
            source = .cv(id: articleID)
        } else if let url {
            let parsed = ArticleRoute.parseSource(from: url)
            if case .url = parsed, let opusID, !opusID.isEmpty { source = .opus(id: opusID) } else { source = parsed }
        } else if let opusID, !opusID.isEmpty {
            source = .opus(id: opusID)
        } else if let item, !item.id.isEmpty {
            source = .opus(id: item.id)
        } else {
            return nil
        }
        return ArticleRoute(
            source: source, title: title, coverURL: cover.flatMap(URL.init(string:)), authorName: item?.author?.name,
            authorMID: item?.author?.mid,
            authorAvatarURL: item?.author?.face.map { $0.normalizedBiliURL() }.flatMap(URL.init(string:)),
            commentOID: item?.commentOID, commentType: item?.commentType, webURL: url, dynamicID: item?.idStr,
            initialIsLiked: item?.isLiked ?? false, initialLikeCount: item?.likeCount)
    }
}

extension DynamicFeedItem {
    var article: DynamicArticle? {
        if let article = modules?.moduleDynamic?.major?.article { return article }
        return type == "DYNAMIC_TYPE_ARTICLE" ? opusArticle : nil
    }
    var opusArticle: DynamicArticle? {
        modules?.moduleDynamic?.major?.opus.map { DynamicArticle(opus: $0, dynamicID: idStr) }
    }
}

nonisolated enum ArticleContentParser {
    static func parseOpusParagraphs(_ paragraphs: [DynamicJSONValue]) -> [ArticleBlock] {
        var blocks: [ArticleBlock] = []
        for (index, rawParagraph) in paragraphs.enumerated() {
            guard let object = rawParagraph.objectValueForDynamicParsing else { continue }
            let paraType = object["para_type"]?.intValueForDynamicParsing ?? 1
            let alignment: ArticleTextAlignment =
                switch object["align"]?.intValueForDynamicParsing {
                case 1: .center
                case 2: .trailing
                default: .leading
                }
            switch paraType {
            case 1:
                let runs = parseOpusTextRuns(object["text"])
                guard !runs.isEmpty else { continue }
                if isOpusHeadingParagraph(object["text"], runs: runs) {
                    let combined = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !combined.isEmpty { blocks.append(.heading(id: "opus-h-\(index)", level: 2, text: combined)) }
                } else {
                    blocks.append(.paragraph(id: "opus-p-\(index)", runs: runs, alignment: alignment))
                }
            case 2:
                for (picIndex, pic) in opusPics(from: object["pic"]).enumerated() {
                    blocks.append(
                        .image(
                            id: "opus-img-\(index)-\(picIndex)", url: pic.url, caption: pic.caption, width: pic.width,
                            height: pic.height))
                }
            case 3: blocks.append(.divider(id: "opus-div-\(index)"))
            case 4:
                let runs = parseOpusTextRuns(object["text"])
                if !runs.isEmpty { blocks.append(.blockquote(id: "opus-q-\(index)", runs: runs)) }
            case 5:
                if let listObj = object["list"]?.objectValueForDynamicParsing,
                    case .array(let rawItems)? = listObj["items"]
                {
                    let ordered = (listObj["style"]?.intValueForDynamicParsing ?? 0) == 1
                    let items = rawItems.compactMap { item -> [ArticleTextRun]? in
                        let runs =
                            item.objectValueForDynamicParsing?["nodes"].map(parseOpusTextNodes)
                            ?? parseOpusTextRuns(item)
                        return runs.isEmpty ? nil : runs
                    }
                    if !items.isEmpty { blocks.append(.list(id: "opus-list-\(index)", ordered: ordered, items: items)) }
                }
            case 6:
                if let cardObj = object["link_card"]?.objectValueForDynamicParsing?["card"]?
                    .objectValueForDynamicParsing ?? object["link_card"]?.objectValueForDynamicParsing
                {
                    let common =
                        cardObj["common"]?.objectValueForDynamicParsing ?? cardObj["ugc"]?.objectValueForDynamicParsing
                        ?? cardObj["opus"]?.objectValueForDynamicParsing ?? cardObj["goods"]?
                        .objectValueForDynamicParsing ?? cardObj
                    let title =
                        common["title"]?.textValueForDynamicParsing ?? common["head_text"]?.textValueForDynamicParsing
                        ?? common["desc"]?.textValueForDynamicParsing ?? "相关内容"
                    let subtitle =
                        common["desc_first"]?.textValueForDynamicParsing ?? common["desc_second"]?
                        .textValueForDynamicParsing ?? common["sub_title"]?.textValueForDynamicParsing
                        ?? cardObj["type"]?.textValueForDynamicParsing
                    let cover = common["cover"]?.textValueForDynamicParsing.map { $0.normalizedBiliURL() }.flatMap(
                        URL.init(string:))
                    let url =
                        (common["jump_url"]?.textValueForDynamicParsing ?? common["uri"]?.textValueForDynamicParsing
                        ?? cardObj["jump_url"]?.textValueForDynamicParsing).flatMap(normalizedWebURL)
                    blocks.append(
                        .linkCard(id: "opus-card-\(index)", title: title, subtitle: subtitle, coverURL: cover, url: url)
                    )
                }
            case 7:
                if let codeObj = object["code"]?.objectValueForDynamicParsing,
                    let content = codeObj["content"]?.textValueForDynamicParsing, !content.isEmpty
                {
                    blocks.append(
                        .code(
                            id: "opus-code-\(index)", language: codeObj["lang"]?.textValueForDynamicParsing,
                            text: content))
                }
            default:
                let runs = parseOpusTextRuns(object["text"])
                if !runs.isEmpty { blocks.append(.paragraph(id: "opus-p-\(index)", runs: runs, alignment: alignment)) }
            }
        }
        return blocks
    }
    private static func isOpusHeadingParagraph(_ rawText: DynamicJSONValue?, runs: [ArticleTextRun]) -> Bool {
        guard case .array(let array)? = rawText?.objectValueForDynamicParsing?["nodes"], !array.isEmpty else {
            return false
        }
        let hasLargeWord = array.contains {
            ($0.objectValueForDynamicParsing?["word"]?.objectValueForDynamicParsing?["font_size"]?
                .intValueForDynamicParsing ?? 0) >= 20
        }
        return hasLargeWord && runs.map(\.text).joined().count <= 80
    }
    private static func parseOpusTextRuns(_ rawText: DynamicJSONValue?) -> [ArticleTextRun] {
        parseOpusTextNodes(rawText?.objectValueForDynamicParsing?["nodes"])
    }
    private static func parseOpusTextNodes(_ rawNodes: DynamicJSONValue?) -> [ArticleTextRun] {
        guard case .array(let nodes)? = rawNodes else { return [] }
        var runs: [ArticleTextRun] = []
        for node in nodes {
            guard let obj = node.objectValueForDynamicParsing else { continue }
            let nodeType = obj["type"]?.textValueForDynamicParsing ?? ""
            if nodeType == "TEXT_NODE_TYPE_WORD" || obj["word"] != nil {
                guard let word = obj["word"]?.objectValueForDynamicParsing,
                    let words = word["words"]?.textValueForDynamicParsing, !words.isEmpty
                else { continue }
                let style = word["style"]?.objectValueForDynamicParsing
                runs.append(
                    ArticleTextRun(
                        text: words, isBold: boolFlag(style?["bold"]), isItalic: boolFlag(style?["italic"]),
                        isStrikethrough: boolFlag(style?["strikethrough"]), linkURL: nil))
            } else if nodeType == "TEXT_NODE_TYPE_RICH" || obj["rich"] != nil {
                guard let rich = obj["rich"]?.objectValueForDynamicParsing else { continue }
                let text =
                    rich["orig_text"]?.textValueForDynamicParsing ?? rich["text"]?.textValueForDynamicParsing ?? ""
                guard !text.isEmpty else { continue }
                let style = rich["style"]?.objectValueForDynamicParsing
                runs.append(
                    ArticleTextRun(
                        text: text, isBold: boolFlag(style?["bold"]), isItalic: boolFlag(style?["italic"]),
                        isStrikethrough: boolFlag(style?["strikethrough"]),
                        linkURL: rich["jump_url"]?.textValueForDynamicParsing.flatMap(normalizedWebURL)))
            } else if nodeType == "TEXT_NODE_TYPE_EMOJI" || obj["emoji"] != nil,
                let emojiText = obj["emoji"]?.objectValueForDynamicParsing?["text"]?.textValueForDynamicParsing,
                !emojiText.isEmpty
            {
                runs.append(ArticleTextRun(text: emojiText))
            }
        }
        return runs
    }
    private static func opusPics(from rawPic: DynamicJSONValue?) -> [(
        url: URL, caption: String?, width: CGFloat?, height: CGFloat?
    )] {
        guard case .array(let rawPics)? = rawPic?.objectValueForDynamicParsing?["pics"] else { return [] }
        return rawPics.compactMap { entry in
            guard let obj = entry.objectValueForDynamicParsing,
                let rawURL = obj["url"]?.textValueForDynamicParsing?.normalizedBiliURL(), let url = URL(string: rawURL)
            else { return nil }
            let caption = obj["caption"]?.textValueForDynamicParsing?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                url, caption?.isEmpty == true ? nil : caption,
                obj["width"]?.intValueForDynamicParsing.map(CGFloat.init),
                obj["height"]?.intValueForDynamicParsing.map(CGFloat.init)
            )
        }
    }
    private static func boolFlag(_ value: DynamicJSONValue?) -> Bool {
        guard let value else { return false }
        if case .bool(let flag) = value { return flag }
        return (value.intValueForDynamicParsing ?? 0) != 0
    }
    static func parseHTML(_ html: String) -> [ArticleBlock] {
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var blocks: [ArticleBlock] = []
        var blockCounter = 0
        func nextID(_ prefix: String) -> String {
            blockCounter += 1
            return "\(prefix)-\(blockCounter)"
        }
        let tokens = tokenizeHTML(html)
        var index = 0
        func appendParagraphRuns(_ runs: [ArticleTextRun], alignment: ArticleTextAlignment = .leading) {
            let trimmedRuns = trimBoundaryWhitespace(runs)
            if !trimmedRuns.isEmpty {
                blocks.append(.paragraph(id: nextID("html-p"), runs: trimmedRuns, alignment: alignment))
            }
        }
        while index < tokens.count {
            switch tokens[index] {
            case .text(let rawText):
                let decoded = decodeHTMLEntities(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
                if !decoded.isEmpty { appendParagraphRuns([ArticleTextRun(text: decoded)]) }
                index += 1
            case .tag(let name, let attrs, let isClosing, let isSelfClosing):
                guard !isClosing else {
                    index += 1
                    continue
                }
                switch name {
                case "hr":
                    blocks.append(.divider(id: nextID("html-hr")))
                    index += 1
                case "img":
                    if let imgBlock = makeImageBlock(id: nextID("html-img"), attrs: attrs, caption: nil) {
                        blocks.append(imgBlock)
                    }
                    index += 1
                case "figure":
                    let (inner, nextIdx) = collectUntilClosing("figure", tokens: tokens, from: index + 1)
                    let imgTag = inner.first {
                        if case .tag("img", _, false, _) = $0 { return true }
                        return false
                    }
                    let captionText = extractPlainText(from: inner, insideTag: "figcaption")
                    if case .tag(_, let imgAttrs, _, _) = imgTag,
                        let imgBlock = makeImageBlock(id: nextID("html-fig"), attrs: imgAttrs, caption: captionText)
                    {
                        blocks.append(imgBlock)
                    }
                    index = nextIdx
                case "h1", "h2", "h3", "h4":
                    let level = Int(String(name.dropFirst())) ?? 2
                    let (inner, nextIdx) =
                        isSelfClosing ? ([], index + 1) : collectUntilClosing(name, tokens: tokens, from: index + 1)
                    let text = extractPlainText(from: inner).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { blocks.append(.heading(id: nextID("html-h"), level: level, text: text)) }
                    index = nextIdx
                case "blockquote":
                    let (inner, nextIdx) =
                        isSelfClosing
                        ? ([], index + 1) : collectUntilClosing("blockquote", tokens: tokens, from: index + 1)
                    let runs = trimBoundaryWhitespace(parseInlineTokens(inner))
                    if !runs.isEmpty { blocks.append(.blockquote(id: nextID("html-q"), runs: runs)) }
                    index = nextIdx
                case "pre":
                    let (inner, nextIdx) =
                        isSelfClosing ? ([], index + 1) : collectUntilClosing("pre", tokens: tokens, from: index + 1)
                    let text = extractPlainText(from: inner, preservesLineBreaks: true).trimmingCharacters(
                        in: .newlines)
                    if !text.isEmpty {
                        blocks.append(.code(id: nextID("html-code"), language: attrs["data-lang"], text: text))
                    }
                    index = nextIdx
                case "ul", "ol":
                    let (inner, nextIdx) =
                        isSelfClosing ? ([], index + 1) : collectUntilClosing(name, tokens: tokens, from: index + 1)
                    let listItems = extractListItems(from: inner)
                    if !listItems.isEmpty {
                        blocks.append(.list(id: nextID("html-list"), ordered: name == "ol", items: listItems))
                    }
                    index = nextIdx
                case "p":
                    let (inner, nextIdx) =
                        isSelfClosing ? ([], index + 1) : collectUntilClosing("p", tokens: tokens, from: index + 1)
                    let alignment = htmlAlignment(from: attrs["style"])
                    var currentInline: [HTMLToken] = []
                    for item in inner {
                        if case .tag("img", let imgAttrs, false, _) = item {
                            appendParagraphRuns(parseInlineTokens(currentInline), alignment: alignment)
                            currentInline.removeAll()
                            if let imgBlock = makeImageBlock(id: nextID("html-pimg"), attrs: imgAttrs, caption: nil) {
                                blocks.append(imgBlock)
                            }
                        } else {
                            currentInline.append(item)
                        }
                    }
                    appendParagraphRuns(parseInlineTokens(currentInline), alignment: alignment)
                    index = nextIdx
                default:
                    if isSelfClosing {
                        index += 1
                    } else {
                        let (inner, nextIdx) = collectUntilClosing(name, tokens: tokens, from: index + 1)
                        let hasBlockChild = inner.contains {
                            if case .tag(let child, _, false, _) = $0 {
                                return [
                                    "p", "figure", "img", "h1", "h2", "h3", "h4", "blockquote", "pre", "ul", "ol", "hr",
                                    "div",
                                ].contains(child)
                            }
                            return false
                        }
                        if hasBlockChild {
                            index += 1
                        } else {
                            appendParagraphRuns(parseInlineTokens(inner))
                            index = nextIdx
                        }
                    }
                }
            }
        }
        return blocks
    }
    private enum HTMLToken {
        case text(String)
        case tag(name: String, attributes: [String: String], isClosing: Bool, isSelfClosing: Bool)
    }
    private static func tokenizeHTML(_ html: String) -> [HTMLToken] {
        var tokens: [HTMLToken] = []
        var cursor = html.startIndex
        let selfClosingTags: Set<String> = ["img", "br", "hr", "meta", "link", "input", "source"]
        while cursor < html.endIndex {
            guard let ltIndex = html[cursor...].firstIndex(of: "<") else {
                let tail = String(html[cursor...])
                if !tail.isEmpty { tokens.append(.text(tail)) }
                break
            }
            if ltIndex > cursor { tokens.append(.text(String(html[cursor..<ltIndex]))) }
            guard let gtIndex = html[ltIndex...].firstIndex(of: ">") else {
                tokens.append(.text(String(html[ltIndex...])))
                break
            }
            let rawTag = String(html[html.index(after: ltIndex)..<gtIndex]).trimmingCharacters(
                in: .whitespacesAndNewlines)
            cursor = html.index(after: gtIndex)
            if rawTag.isEmpty || rawTag.hasPrefix("!") || rawTag.hasPrefix("?") { continue }
            let isClosing = rawTag.hasPrefix("/")
            let body = isClosing ? String(rawTag.dropFirst()).trimmingCharacters(in: .whitespaces) : rawTag
            let isExplicitSelfClosing = body.hasSuffix("/")
            let cleanBody = isExplicitSelfClosing ? String(body.dropLast()).trimmingCharacters(in: .whitespaces) : body
            let parts = cleanBody.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let tagNameRaw = parts.first else { continue }
            let tagName = tagNameRaw.lowercased()
            tokens.append(
                .tag(
                    name: tagName, attributes: parts.count > 1 ? parseHTMLAttributes(String(parts[1])) : [:],
                    isClosing: isClosing, isSelfClosing: isExplicitSelfClosing || selfClosingTags.contains(tagName)))
        }
        return tokens
    }
    private static let htmlAttributeRegex = try? NSRegularExpression(
        pattern: #"([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
    private static let htmlNumericEntityRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#)
    private static func parseHTMLAttributes(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        guard raw.contains("="), let regex = htmlAttributeRegex else { return result }
        for match in regex.matches(in: raw, range: NSRange(raw.startIndex..<raw.endIndex, in: raw)) {
            guard let keyRange = Range(match.range(at: 1), in: raw) else { continue }
            let valueRange = [2, 3, 4].compactMap { Range(match.range(at: $0), in: raw) }.first
            result[raw[keyRange].lowercased()] = valueRange.map { decodeHTMLEntities(String(raw[$0])) } ?? ""
        }
        return result
    }
    private static func collectUntilClosing(_ tagName: String, tokens: [HTMLToken], from startIndex: Int) -> (
        [HTMLToken], Int
    ) {
        var depth = 1
        var collected: [HTMLToken] = []
        var idx = startIndex
        while idx < tokens.count {
            let token = tokens[idx]
            if case .tag(let name, _, let isClosing, let isSelfClosing) = token, name == tagName {
                if isClosing {
                    depth -= 1
                    if depth == 0 { return (collected, idx + 1) }
                } else if !isSelfClosing {
                    depth += 1
                }
            }
            collected.append(token)
            idx += 1
        }
        return (collected, idx)
    }
    private static func makeImageBlock(id: String, attrs: [String: String], caption: String?) -> ArticleBlock? {
        let rawSource =
            attrs["data-src"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? attrs["src"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard let rawSource, let url = URL(string: rawSource.normalizedBiliURL()),
            ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else { return nil }
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return .image(
            id: id, url: url, caption: cleanCaption, width: attrs["width"].flatMap(Double.init).map { CGFloat($0) },
            height: attrs["height"].flatMap(Double.init).map { CGFloat($0) })
    }
    private static func extractListItems(from tokens: [HTMLToken]) -> [[ArticleTextRun]] {
        var items: [[ArticleTextRun]] = []
        var idx = 0
        while idx < tokens.count {
            if case .tag("li", _, false, let isSelfClosing) = tokens[idx] {
                let (inner, nextIdx) =
                    isSelfClosing ? ([], idx + 1) : collectUntilClosing("li", tokens: tokens, from: idx + 1)
                let runs = trimBoundaryWhitespace(parseInlineTokens(inner))
                if !runs.isEmpty { items.append(runs) }
                idx = nextIdx
            } else {
                idx += 1
            }
        }
        return items
    }
    private static func extractPlainText(
        from tokens: [HTMLToken], insideTag targetTag: String? = nil, preservesLineBreaks: Bool = false
    ) -> String {
        if let targetTag {
            for (idx, token) in tokens.enumerated() {
                if case .tag(let name, _, false, let isSelfClosing) = token, name == targetTag {
                    let (inner, _) =
                        isSelfClosing ? ([], idx + 1) : collectUntilClosing(name, tokens: tokens, from: idx + 1)
                    return extractPlainText(from: inner, preservesLineBreaks: preservesLineBreaks)
                }
            }
            return ""
        }
        var buffer = ""
        for token in tokens {
            switch token {
            case .text(let text): buffer += decodeHTMLEntities(text)
            case .tag(let name, _, let isClosing, _):
                if !isClosing && name == "br" {
                    buffer += "\n"
                } else if preservesLineBreaks && isClosing && (name == "p" || name == "div") {
                    buffer += "\n"
                }
            }
        }
        return buffer
    }
    private static func parseInlineTokens(_ tokens: [HTMLToken]) -> [ArticleTextRun] {
        var runs: [ArticleTextRun] = []
        var boldDepth = 0
        var italicDepth = 0
        var strikeDepth = 0
        var codeDepth = 0
        var linkStack: [URL?] = []
        for token in tokens {
            switch token {
            case .text(let raw):
                let decoded = decodeHTMLEntities(raw)
                if !decoded.isEmpty {
                    runs.append(
                        ArticleTextRun(
                            text: decoded, isBold: boldDepth > 0, isItalic: italicDepth > 0,
                            isStrikethrough: strikeDepth > 0, isCode: codeDepth > 0, linkURL: linkStack.last ?? nil))
                }
            case .tag(let name, let attrs, let isClosing, _):
                switch name {
                case "br": if !isClosing { runs.append(ArticleTextRun(text: "\n")) }
                case "strong", "b": boldDepth = max(0, boldDepth + (isClosing ? -1 : 1))
                case "em", "i": italicDepth = max(0, italicDepth + (isClosing ? -1 : 1))
                case "del", "s", "strike": strikeDepth = max(0, strikeDepth + (isClosing ? -1 : 1))
                case "code": codeDepth = max(0, codeDepth + (isClosing ? -1 : 1))
                case "a":
                    if isClosing {
                        if !linkStack.isEmpty { linkStack.removeLast() }
                    } else {
                        linkStack.append(attrs["href"].flatMap(normalizedWebURL))
                    }
                default: break
                }
            }
        }
        return runs
    }
    private static func trimBoundaryWhitespace(_ runs: [ArticleTextRun]) -> [ArticleTextRun] {
        var result = runs
        while let first = result.first {
            let trimmed = String(first.text.drop(while: \.isWhitespace))
            guard !trimmed.isEmpty else {
                result.removeFirst()
                continue
            }
            result[0] = ArticleTextRun(
                text: trimmed, isBold: first.isBold, isItalic: first.isItalic, isStrikethrough: first.isStrikethrough,
                isCode: first.isCode, linkURL: first.linkURL)
            break
        }
        while let last = result.last {
            var end = last.text.endIndex
            while end > last.text.startIndex {
                let prev = last.text.index(before: end)
                if last.text[prev].isWhitespace { end = prev } else { break }
            }
            let trimmed = String(last.text[..<end])
            guard !trimmed.isEmpty else {
                result.removeLast()
                continue
            }
            result[result.count - 1] = ArticleTextRun(
                text: trimmed, isBold: last.isBold, isItalic: last.isItalic, isStrikethrough: last.isStrikethrough,
                isCode: last.isCode, linkURL: last.linkURL)
            break
        }
        return result
    }
    private static func htmlAlignment(from style: String?) -> ArticleTextAlignment {
        guard let lower = style?.lowercased() else { return .leading }
        if lower.contains("text-align:center") || lower.contains("text-align: center") { return .center }
        if lower.contains("text-align:right") || lower.contains("text-align: right") { return .trailing }
        return .leading
    }
    static func normalizedWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("//") ? "https:" + trimmed : trimmed
        guard let url = URL(string: normalized), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            url.host != nil
        else { return nil }
        return url
    }
    static func decodeHTMLEntities(_ text: String) -> String {
        var output = text.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
        guard output.contains("&#"), let regex = htmlNumericEntityRegex else { return output }
        for match in regex.matches(in: output, range: NSRange(output.startIndex..<output.endIndex, in: output))
            .reversed()
        {
            guard let fullRange = Range(match.range(at: 0), in: output),
                let codeRange = Range(match.range(at: 1), in: output)
            else { continue }
            let rawCode = String(output[codeRange])
            let scalarValue =
                rawCode.lowercased().hasPrefix("x")
                ? UInt32(rawCode.dropFirst(), radix: 16) : UInt32(rawCode, radix: 10)
            if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                output.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return output
    }
}
