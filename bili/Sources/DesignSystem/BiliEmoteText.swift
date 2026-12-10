import SwiftUI
import UIKit

struct CommentTimestampJumpContext {
    let videoDurationSeconds: Int
    let onSeek: @MainActor (TimeInterval, String) -> Void
    init?(videoDurationSeconds: Int?, onSeek: @escaping @MainActor (TimeInterval, String) -> Void) {
        guard let videoDurationSeconds, videoDurationSeconds > 0 else { return nil }
        self.videoDurationSeconds = videoDurationSeconds
        self.onSeek = onSeek
    }
}

nonisolated struct BiliEmotePreviewItem: Identifiable, Hashable, Sendable {
    let token: String
    let imageURL: URL
    let animatedURL, jumpURL: URL?
    let jumpTitle: String?
    let sizeScale: Int
    var id: String { "\(token)|\(imageURL.absoluteString)" }
}

extension EnvironmentValues {
    @Entry var commentTimestampJumpContext: CommentTimestampJumpContext? = nil
    @Entry var commentBodyCollapseLineLimit: Int = 6
    @Entry var commentEmoteTapHandler: ((BiliEmotePreviewItem) -> Void)? = nil
    @Entry var isOffscreenCommentHeightMeasurement = false
}

nonisolated enum BiliCommentTimestampExtractor {
    struct Match: Hashable, Sendable {
        let range: NSRange
        let seconds: Int
        let normalizedLabel: String
    }
    static let linkScheme = "cilicili-comment-seek"
    private static let timestampRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z:：])(?:(\d{1,2})[:：])?(\d{1,2})[:：](\d{2})(?![0-9A-Za-z:：])"#)
    static func matches(in text: String, maxDurationSeconds: Int) -> [Match] {
        guard maxDurationSeconds > 0, !text.isEmpty, text.contains(":") || text.contains("："),
            let regex = timestampRegex
        else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).compactMap { match in
            guard match.numberOfRanges == 4, match.range(at: 2).location != NSNotFound,
                match.range(at: 3).location != NSNotFound
            else { return nil }
            let hours =
                match.range(at: 1).location != NSNotFound ? Int(nsText.substring(with: match.range(at: 1))) : nil
            guard let minutes = Int(nsText.substring(with: match.range(at: 2))),
                let seconds = Int(nsText.substring(with: match.range(at: 3))), seconds >= 0, seconds < 60, minutes >= 0
            else { return nil }
            let totalSeconds: Int
            if let hours {
                guard hours >= 0, minutes < 60 else { return nil }
                totalSeconds = hours * 3600 + minutes * 60 + seconds
            } else {
                totalSeconds = minutes * 60 + seconds
            }
            guard totalSeconds >= 0, totalSeconds <= maxDurationSeconds else { return nil }
            return Match(
                range: match.range, seconds: totalSeconds,
                normalizedLabel: nsText.substring(with: match.range).replacingOccurrences(of: "：", with: ":"))
        }
    }
    static func linkURL(seconds: Int, label: String) -> URL? {
        guard seconds >= 0 else { return nil }
        if !label.isEmpty, label.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x3A }) {
            return URL(string: "\(linkScheme)://jump?s=\(seconds)&label=\(label)")
        }
        var components = URLComponents()
        components.scheme = linkScheme
        components.host = "jump"
        components.queryItems = [
            URLQueryItem(name: "s", value: String(seconds)), URLQueryItem(name: "label", value: label),
        ]
        return components.url
    }
    static func parseLinkURL(_ url: URL) -> (seconds: Int, label: String)? {
        guard let scheme = url.scheme, scheme == linkScheme || scheme.lowercased() == linkScheme else { return nil }
        let raw = url.absoluteString
        if let qIndex = raw.firstIndex(of: "?") {
            let query = raw[raw.index(after: qIndex)...]
            if !query.utf8.contains(where: { $0 == 0x25 || $0 == 0x2B || $0 == 0x23 }) {
                var seconds: Int?
                var label: Substring?
                var cursor = query.startIndex
                while cursor < query.endIndex {
                    let nextAmp = query[cursor...].firstIndex(of: "&") ?? query.endIndex
                    let pair = query[cursor..<nextAmp]
                    if let eq = pair.firstIndex(of: "=") {
                        let key = pair[..<eq]
                        let val = pair[pair.index(after: eq)...]
                        if key == "s", seconds == nil {
                            seconds = Int(val)
                        } else if key == "label", label == nil {
                            label = val
                        }
                    }
                    cursor = nextAmp < query.endIndex ? query.index(after: nextAmp) : query.endIndex
                }
                guard let resolvedSeconds = seconds, resolvedSeconds >= 0 else { return nil }
                let resolvedLabel = label.map(String.init) ?? formatSeconds(resolvedSeconds)
                return (resolvedSeconds, resolvedLabel)
            }
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let secondsString = components.queryItems?.first(where: { $0.name == "s" })?.value,
            let seconds = Int(secondsString), seconds >= 0
        else { return nil }
        let label = components.queryItems?.first(where: { $0.name == "label" })?.value ?? formatSeconds(seconds)
        return (seconds, label)
    }
    static func formatSeconds(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        let mText = m < 10 ? "0\(m)" : "\(m)"
        let sText = s < 10 ? "0\(s)" : "\(s)"
        return h > 0 ? "\(h):\(mText):\(sText)" : "\(mText):\(sText)"
    }
}

struct BiliEmoteText: View {
    let content: CommentContent?
    var plainText: String? = nil
    var inlineEmotes: [String: BiliInlineEmote] = [:]
    var font: Font = .subheadline
    var textColor: Color = .primary
    var emoteSize: CGFloat = 22
    var leadingName: String? = nil
    var leadingNameColor: Color = .pink
    var linkColor: Color? = nil
    var showsLeadingUPBadge = false
    var lineSpacing: CGFloat = 0
    var showsLinkButtons = true
    var fillsAvailableWidth = true
    var typographyRole: AppTypography.Role? = nil
    var leadingNameTypographyRole: AppTypography.Role? = nil
    var onEmoteTap: ((BiliEmotePreviewItem) -> Void)? = nil
    var onNonLinkTap: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    @Environment(\.lineLimit) private var lineLimit
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.commentTimestampJumpContext) private var timestampJumpContext
    @Environment(\.commentBodyCollapseLineLimit) private var commentBodyCollapseLineLimit
    @Environment(\.commentEmoteTapHandler) private var commentEmoteTapHandler
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        let resolvedFont =
            typographyRole?.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
            ?? UIFont.preferredFont(forTextStyle: emoteSize <= 18 ? .caption1 : .subheadline)
        let resolvedEmote = typographyRole.map { emoteSize * resolvedFont.pointSize / $0.pointSize } ?? emoteSize
        BiliAttributedEmoteLabel(
            input: BiliEmoteRenderInput(
                content: content, inlineEmotes: inlineEmotes, plainText: plainText, baseFont: resolvedFont,
                textColor: UIColor(textColor), accentColor: UIColor(appTintColor),
                linkColor: linkColor.map(UIColor.init) ?? BiliMentionTextRenderer.mentionColor,
                expandTintColor: linkColor.map(UIColor.init) ?? UIColor(appTintColor), leadingName: leadingName,
                leadingNameColor: UIColor(leadingNameColor),
                leadingNameFont: leadingNameTypographyRole?.uiFont(
                    contentSizeCategory: dynamicTypeSize.uiContentSizeCategory),
                showsLeadingUPBadge: showsLeadingUPBadge, emoteSize: resolvedEmote,
                lineLimit: lineLimit
                    ?? ((onExpand != nil && commentBodyCollapseLineLimit > 0) ? commentBodyCollapseLineLimit : nil),
                lineSpacing: lineSpacing, timestampDurationLimitSeconds: timestampJumpContext?.videoDurationSeconds),
            onURLTap: { url in
                if let jump = BiliCommentTimestampExtractor.parseLinkURL(url), let timestampJumpContext {
                    Haptics.light()
                    timestampJumpContext.onSeek(TimeInterval(jump.seconds), jump.label)
                } else {
                    openAppURL?(Self.normalizedActionURL(url))
                }
            }, onEmoteTap: onEmoteTap ?? commentEmoteTapHandler, onNonLinkTap: onNonLinkTap, onExpand: onExpand
        ).frame(maxWidth: fillsAvailableWidth ? .infinity : nil, alignment: .leading)
    }
    private static func normalizedActionURL(_ url: URL) -> URL {
        if url.path.lowercased().contains("note-app/view"),
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let cvid = components.queryItems?.first(where: { $0.name == "cvid" })?.value, !cvid.isEmpty,
            let normalized = URL(string: "https://www.bilibili.com/read/cv\(cvid)")
        {
            return normalized
        }
        return url
    }
}

struct BiliLinkedText: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.commentTimestampJumpContext) private var timestampJumpContext
    let text: String
    let font: UIFont
    let textColor: Color
    let lineLimit: Int?
    let lineSpacing: CGFloat
    init(
        _ text: String, font: UIFont = UIFont.preferredFont(forTextStyle: .body), textColor: Color = .primary,
        lineLimit: Int? = nil, lineSpacing: CGFloat = 0
    ) {
        self.text = text
        self.font = font
        self.textColor = textColor
        self.lineLimit = lineLimit
        self.lineSpacing = lineSpacing
    }
    var body: some View {
        BiliAttributedEmoteLabel(
            input: BiliEmoteRenderInput(
                content: nil, inlineEmotes: [:], plainText: text, baseFont: font, textColor: UIColor(textColor),
                accentColor: UIColor(appTintColor), linkColor: UIColor(appTintColor), leadingName: nil,
                leadingNameColor: .secondaryLabel, leadingNameFont: nil, emoteSize: font.lineHeight,
                lineLimit: lineLimit, lineSpacing: lineSpacing,
                timestampDurationLimitSeconds: timestampJumpContext?.videoDurationSeconds),
            onURLTap: { url in
                if let jump = BiliCommentTimestampExtractor.parseLinkURL(url), let timestampJumpContext {
                    Haptics.light()
                    timestampJumpContext.onSeek(TimeInterval(jump.seconds), jump.label)
                } else {
                    openAppURL?(url)
                }
            }, onNonLinkTap: nil
        ).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BiliAttributedEmoteLabel: UIViewRepresentable {
    let input: BiliEmoteRenderInput
    let onURLTap: (URL) -> Void
    var onEmoteTap: ((BiliEmotePreviewItem) -> Void)? = nil
    let onNonLinkTap: (() -> Void)?
    var onExpand: (() -> Void)? = nil
    private static let sharedRenderCache = BiliEmoteRenderCache()
    static func clearRenderCache() { sharedRenderCache.clear() }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> BiliInteractiveAttributedLabel {
        let label = BiliInteractiveAttributedLabel()
        label.backgroundColor = .clear
        label.lineBreakStrategy = input.lineBreakStrategy
        label.adjustsFontForContentSizeCategory = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .vertical)
        return label
    }
    func updateUIView(_ label: BiliInteractiveAttributedLabel, context: Context) {
        label.onLinkTap = { url in
            if url == InlineTextExpansion.link, let onExpand { onExpand() } else { onURLTap(url) }
        }
        label.onEmoteTap = onEmoteTap
        label.onNonLinkTap = onNonLinkTap
        label.numberOfLines = input.lineLimit ?? 0
        label.lineBreakMode = input.lineBreakMode
        label.lineBreakStrategy = input.lineBreakStrategy
        let renderResult = context.coordinator.render(input)
        if context.coordinator.appliedRenderKey != renderResult.key {
            label.attributedText = renderResult.attributedString
            label.invalidateIntrinsicContentSize()
            context.coordinator.appliedRenderKey = renderResult.key
        }
        if onExpand == nil { label.accessibilityCustomActions = nil }
        context.coordinator.currentInput = input
        if !context.environment.isOffscreenCommentHeightMeasurement {
            context.coordinator.loadMissingImages(renderResult.missingImageURLs, into: label)
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BiliInteractiveAttributedLabel, context: Context) -> CGSize?
    {
        guard
            let width = context.coordinator.measuredWidth(
                proposedWidth: proposal.width, boundsWidth: uiView.bounds.width)
        else {
            context.coordinator.lastMeasuredWidth = nil
            uiView.preferredMaxLayoutWidth = 0
            return nil
        }
        context.coordinator.lastMeasuredWidth = width
        uiView.preferredMaxLayoutWidth = width
        if let onExpand, let limit = input.lineLimit {
            let source = context.coordinator.render(input)
            let preview = context.coordinator.inlinePreview(
                source, width: width, limit: limit, tint: input.expandTintColor)
            let displayText = preview ?? source.attributedString
            if uiView.attributedText != displayText { uiView.attributedText = displayText }
            uiView.accessibilityCustomActions =
                preview == nil
                ? nil
                : [
                    UIAccessibilityCustomAction(name: InlineTextExpansion.title) { _ in
                        onExpand()
                        return true
                    }
                ]
        }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
    final class Coordinator {
        var currentInput: BiliEmoteRenderInput?
        var appliedRenderKey: String?
        var lastMeasuredWidth: CGFloat?
        private var cachedInputKey: String?
        private var cachedRenderResult: BiliEmoteRenderResult?
        private var imageTasks: [URL: Task<Void, Never>] = [:]
        private var previewKey: String?
        private var preview: NSAttributedString?
        func inlinePreview(_ source: BiliEmoteRenderResult, width: CGFloat, limit: Int, tint: UIColor)
            -> NSAttributedString?
        {
            let key = source.key + "|\(width)|\(limit)|\(tint.rgbaCacheKey)"
            if previewKey != key {
                previewKey = key
                preview = InlineTextExpansion.preview(
                    source.attributedString, width: width, lineLimit: limit, tint: tint, cacheKey: key)
            }
            return preview
        }
        func measuredWidth(proposedWidth: CGFloat?, boundsWidth: CGFloat) -> CGFloat? {
            if let proposedWidth, proposedWidth.isFinite, proposedWidth > 1 { return ceil(proposedWidth) }
            if boundsWidth.isFinite, boundsWidth > 1 { return ceil(boundsWidth) }
            if let lastMeasuredWidth, lastMeasuredWidth.isFinite, lastMeasuredWidth > 1 {
                return ceil(lastMeasuredWidth)
            }
            return nil
        }
        func render(_ input: BiliEmoteRenderInput) -> BiliEmoteRenderResult {
            let inputKey = input.cacheKey
            if cachedInputKey == inputKey, let cachedRenderResult { return cachedRenderResult }
            if let result = BiliAttributedEmoteLabel.sharedRenderCache.result(for: inputKey) {
                cachedInputKey = inputKey
                cachedRenderResult = result
                return result
            }
            let result = input.render(baseCacheKey: inputKey)
            if result.missingImageURLs.isEmpty { BiliAttributedEmoteLabel.sharedRenderCache.set(result, for: inputKey) }
            cachedInputKey = inputKey
            cachedRenderResult = result
            return result
        }
        func loadMissingImages(_ urls: [URL], into label: BiliInteractiveAttributedLabel) {
            let urlSet = Set(urls)
            for (existingURL, task) in imageTasks where !urlSet.contains(existingURL) {
                task.cancel()
                imageTasks[existingURL] = nil
            }
            for url in urls where imageTasks[url] == nil {
                imageTasks[url] = Task { [weak self, weak label] in
                    _ = await BiliEmoteImageStore.shared.image(for: url)
                    await MainActor.run {
                        guard !Task.isCancelled, let self else { return }
                        self.imageTasks[url] = nil
                        guard let label, let currentInput = self.currentInput else { return }
                        self.cachedInputKey = nil
                        let renderResult = self.render(currentInput)
                        if renderResult.missingImageURLs.isEmpty {
                            BiliAttributedEmoteLabel.sharedRenderCache.set(renderResult, for: currentInput.cacheKey)
                        }
                        self.appliedRenderKey = renderResult.key
                        label.attributedText = renderResult.attributedString
                        label.invalidateIntrinsicContentSize()
                    }
                }
            }
        }
        deinit { imageTasks.values.forEach { $0.cancel() } }
    }
}

extension NSAttributedString.Key {
    static let biliMentionURL = NSAttributedString.Key("BiliMentionURL")
    static let biliTimestampLeadURL = NSAttributedString.Key("BiliTimestampLeadURL")
    static let biliEmotePreview = NSAttributedString.Key("BiliEmotePreview")
}

final class BiliInteractiveAttributedLabel: UILabel {
    var onLinkTap: ((URL) -> Void)?
    var onEmoteTap: ((BiliEmotePreviewItem) -> Void)?
    var onNonLinkTap: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        installTapRecognizer()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installTapRecognizer()
    }
    private func installTapRecognizer() {
        isUserInteractionEnabled = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
    }
    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else {
            onNonLinkTap?()
            return
        }
        handleTap(at: recognizer.location(in: self))
    }
    func handleTap(at point: CGPoint) {
        guard let attributedText, attributedText.length > 0, let characterIndex = characterIndex(at: point),
            characterIndex >= 0, characterIndex < attributedText.length
        else {
            onNonLinkTap?()
            return
        }
        if let emotePreview = attributedText.attribute(.biliEmotePreview, at: characterIndex, effectiveRange: nil)
            as? BiliEmotePreviewItem, let onEmoteTap
        {
            onEmoteTap(emotePreview)
            return
        }
        let attribute =
            attributedText.attribute(.biliMentionURL, at: characterIndex, effectiveRange: nil)
            ?? attributedText.attribute(.biliTimestampLeadURL, at: characterIndex, effectiveRange: nil)
        let url = (attribute as? URL) ?? (attribute as? String).flatMap(URL.init(string:))
        if let url { onLinkTap?(url) } else { onNonLinkTap?() }
    }
    private func characterIndex(at point: CGPoint) -> Int? {
        guard let attributedText, attributedText.length > 0, bounds.width > 0 else { return nil }
        let textStorage = NSTextStorage(attributedString: attributedText)
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: bounds.size)
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = numberOfLines
        textContainer.lineBreakMode = lineBreakMode
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let xOffset: CGFloat =
            switch textAlignment {
            case .center: max((bounds.width - usedRect.width) / 2 - usedRect.minX, 0)
            case .right: max(bounds.width - usedRect.width - usedRect.minX, 0)
            default: -usedRect.minX
            }
        let yOffset = max((bounds.height - usedRect.height) / 2 - usedRect.minY, 0)
        let textPoint = CGPoint(x: point.x - xOffset, y: point.y - yOffset)
        guard usedRect.insetBy(dx: -8, dy: -8).contains(textPoint) else { return nil }
        let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
        guard glyphRect.insetBy(dx: -10, dy: -8).contains(textPoint) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyphIndex)
    }
}

enum BiliMentionTextRenderer {
    static let mentionColor = UIColor.systemBlue
    private static let bareBiliIdentifierRegex = try? NSRegularExpression(
        pattern:
            #"(?<![0-9A-Za-z/_=-])(?:(BV1[0-9A-Za-z]{9})|(?:[aA][vV](\d{4,12}))|(?:[cC][vV](\d{3,12})))(?![0-9A-Za-z])"#
    )
    private static let inlineVoteRegex = try? NSRegularExpression(pattern: #"\{vote:(\d+)\}"#)
    private static let fallbackMentionRegex = try? NSRegularExpression(pattern: #"@[^@\s\[\]：:，。！？!?；;、()（）]+"#)
    static func attributedString(
        for text: String, baseColor: UIColor, font: UIFont, mentions: [BiliMention], linkColor: UIColor = mentionColor
    ) -> NSAttributedString {
        inlineAttributedString(for: text, baseColor: baseColor, font: font, mentions: mentions, linkColor: linkColor)
    }
    static func inlineAttributedString(
        for text: String, baseColor: UIColor, font: UIFont, mentions: [BiliMention],
        timestampDurationLimitSeconds: Int? = nil, topics: [String: CommentTopic] = [:], vote: CommentVoteRef? = nil,
        linkColor: UIColor = mentionColor
    ) -> NSAttributedString {
        guard !text.isEmpty else { return NSAttributedString(string: "") }
        let runs = inlineRuns(
            in: text, mentions: mentions, timestampDurationLimitSeconds: timestampDurationLimitSeconds, topics: topics,
            vote: vote)
        guard !runs.isEmpty else { return plain(text, color: baseColor, font: font) }
        let nsText = text as NSString
        let result = NSMutableAttributedString()
        var cursor = 0
        for run in runs where run.range.location >= cursor {
            if run.range.location > cursor {
                result.append(
                    plain(
                        nsText.substring(with: NSRange(location: cursor, length: run.range.location - cursor)),
                        color: baseColor, font: font))
            }
            switch run.kind {
            case .mention(let url):
                result.append(
                    linkStyledText(nsText.substring(with: run.range), url: url, font: font, linkColor: linkColor))
            case .link(let url):
                result.append(
                    linkAttributedString(
                        title: nsText.substring(with: run.range), url: url, font: font, linkColor: linkColor))
            case .directTokenLink(let url, let displayText):
                result.append(linkStyledText(displayText, url: url, font: font, linkColor: linkColor))
            case .timestamp(let url, let displayText):
                result.append(timestampAttributedString(displayText: displayText, url: url, font: font, linkColor: linkColor))
            }
            cursor = run.range.location + run.range.length
        }
        if cursor < nsText.length { result.append(plain(nsText.substring(from: cursor), color: baseColor, font: font)) }
        return result
    }
    static func linkAttributedString(title rawTitle: String, url: URL, font: UIFont, linkColor: UIColor = mentionColor)
        -> NSAttributedString
    { linkStyledText(AppLinkRouter.inlineTitle(for: url, title: rawTitle), url: url, font: font, linkColor: linkColor) }
    static func timestampAttributedString(
        displayText: String, url: URL, font: UIFont, linkColor: UIColor = mentionColor
    ) -> NSAttributedString {
        let background = linkColor.withAlphaComponent(0.11)
        let glyphFont = UIFont.systemFont(ofSize: max(round(font.pointSize * 0.78), 10), weight: .semibold)
        let digitFont = UIFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .medium)
        let combined = NSMutableAttributedString(
            string: "▶\u{FE0E}\u{2009}",
            attributes: [
                .font: glyphFont,
                .foregroundColor: linkColor,
                .backgroundColor: background,
                .biliTimestampLeadURL: url,
            ])
        combined.append(
            NSAttributedString(
                string: displayText,
                attributes: [
                    .font: digitFont,
                    .foregroundColor: linkColor,
                    .backgroundColor: background,
                    .biliMentionURL: url,
                ]))
        return combined
    }
    private static func plain(_ text: String, color: UIColor, font: UIFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }
    private static func linkStyledText(_ text: String, url: URL?, font: UIFont, linkColor: UIColor = mentionColor)
        -> NSAttributedString
    {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: linkColor]
        if let url { attributes[.biliMentionURL] = url }
        return NSAttributedString(string: text, attributes: attributes)
    }
    private static func inlineRuns(
        in text: String, mentions: [BiliMention], timestampDurationLimitSeconds: Int?, topics: [String: CommentTopic],
        vote: CommentVoteRef?
    ) -> [BiliInlineTextRun] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var runs = mentionRanges(in: text, nsText: nsText, fullRange: fullRange, mentions: mentions).map {
            BiliInlineTextRun(range: $0.range, kind: .mention($0.url))
        }
        func appendIfDisjoint(_ range: NSRange, _ kind: BiliInlineTextRun.Kind) {
            guard !runs.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { return }
            runs.append(BiliInlineTextRun(range: range, kind: kind))
        }
        for match in BiliTextLinkExtractor.matches(in: text) { appendIfDisjoint(match.range, .link(match.url)) }
        if !topics.isEmpty, text.contains("#") {
            for (title, topic) in topics where !title.isEmpty {
                let tagToken = "#\(title)#"
                let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
                let resolvedURL =
                    topic.link.flatMap { URL(string: $0.normalizedBiliURL()) }
                    ?? URL(string: "https://search.bilibili.com/all?keyword=\(encoded)")
                guard let resolvedURL else { continue }
                for matchRange in literalRanges(of: tagToken, in: nsText) {
                    appendIfDisjoint(matchRange, .directTokenLink(resolvedURL, tagToken))
                }
            }
        }
        if let voteRegex = inlineVoteRegex, text.contains("{vote:") {
            for match in voteRegex.matches(in: text, range: fullRange) where match.range(at: 1).location != NSNotFound {
                let voteIDText = nsText.substring(with: match.range(at: 1))
                let targetVoteID = (vote?.id ?? 0) > 0 ? (vote?.id ?? 0) : (Int(voteIDText) ?? 0)
                if targetVoteID > 0,
                    let voteURL = URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(targetVoteID)")
                {
                    let title = (vote?.title.isEmpty == false) ? "投票：\(vote!.title)" : "查看投票"
                    appendIfDisjoint(match.range, .directTokenLink(voteURL, title))
                }
            }
        }
        if let regex = bareBiliIdentifierRegex,
            text.contains("BV") || text.contains("av") || text.contains("AV") || text.contains("cv")
                || text.contains("CV")
        {
            for match in regex.matches(in: text, range: fullRange) {
                let rawToken = nsText.substring(with: match.range)
                let urlString: String? =
                    if match.range(at: 1).location != NSNotFound {
                        "https://www.bilibili.com/video/\(rawToken)"
                    } else if match.range(at: 2).location != NSNotFound {
                        "https://www.bilibili.com/video/av\(nsText.substring(with: match.range(at: 2)))"
                    } else if match.range(at: 3).location != NSNotFound {
                        "https://www.bilibili.com/read/cv\(nsText.substring(with: match.range(at: 3)))"
                    } else { nil }
                if let urlString, let url = URL(string: urlString) {
                    appendIfDisjoint(match.range, .directTokenLink(url, rawToken))
                }
            }
        }
        if let maxDuration = timestampDurationLimitSeconds, maxDuration > 0 {
            for match in BiliCommentTimestampExtractor.matches(in: text, maxDurationSeconds: maxDuration) {
                if let url = BiliCommentTimestampExtractor.linkURL(seconds: match.seconds, label: match.normalizedLabel)
                {
                    appendIfDisjoint(match.range, .timestamp(url, match.normalizedLabel))
                }
            }
        }
        return runs.sorted {
            $0.range.location == $1.range.location
                ? $0.range.length > $1.range.length : $0.range.location < $1.range.location
        }
    }
    private static func mentionRanges(in text: String, nsText: NSString, fullRange: NSRange, mentions: [BiliMention])
        -> [(range: NSRange, url: URL?)]
    {
        var result = [(range: NSRange, url: URL?)]()
        func add(_ range: NSRange, _ url: URL?) {
            guard range.location != NSNotFound, range.length > 1,
                !result.contains(where: { NSIntersectionRange($0.range, range).length > 0 })
            else { return }
            result.append((range, url))
        }
        for mention in mentions {
            for range in literalRanges(of: mention.text, in: nsText) { add(range, mention.destinationURL) }
        }
        if text.contains("@"), let regex = fallbackMentionRegex {
            for match in regex.matches(in: text, range: fullRange) { add(match.range, nil) }
        }
        return result.sorted {
            $0.range.location == $1.range.location
                ? $0.range.length > $1.range.length : $0.range.location < $1.range.location
        }
    }
    private static func literalRanges(of token: String, in nsText: NSString) -> [NSRange] {
        var ranges = [NSRange]()
        var searchRange = NSRange(location: 0, length: nsText.length)
        while searchRange.length > 0 {
            let found = nsText.range(of: token, options: [], range: searchRange)
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            let next = found.location + max(found.length, 1)
            searchRange = NSRange(location: next, length: max(nsText.length - next, 0))
        }
        return ranges
    }
    private struct BiliInlineTextRun {
        let range: NSRange
        let kind: Kind
        enum Kind {
            case mention(URL?)
            case link(URL)
            case directTokenLink(URL, String)
            case timestamp(URL, String)
        }
    }
}

private final class BiliEmoteRenderCache {
    private let cache = NSCache<NSString, BiliEmoteRenderCacheEntry>()
    init() {
        cache.countLimit = BiliEmoteCacheBudget.renderCountLimit
        cache.totalCostLimit = BiliEmoteCacheBudget.renderCostLimit
    }
    func result(for key: String) -> BiliEmoteRenderResult? { cache.object(forKey: key as NSString)?.result }
    func set(_ result: BiliEmoteRenderResult, for key: String) {
        let entry = BiliEmoteRenderCacheEntry(result: result)
        cache.setObject(entry, forKey: key as NSString, cost: entry.memoryCost)
    }
    func clear() { cache.removeAllObjects() }
}

private final class BiliEmoteRenderCacheEntry {
    let result: BiliEmoteRenderResult
    let memoryCost: Int
    init(result: BiliEmoteRenderResult) {
        self.result = result
        var attachmentImageCost = 0
        result.attributedString.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: result.attributedString.length)
        ) { value, _, _ in
            if let image = (value as? NSTextAttachment)?.image { attachmentImageCost += image.memoryCost }
        }
        memoryCost = BiliEmoteCacheBudget.renderCost(
            textLength: result.attributedString.length, attachmentImageCost: attachmentImageCost)
    }
}

nonisolated enum BiliEmoteCacheBudget {
    static let renderCountLimit = 240
    static let renderCostLimit = 24 * 1024 * 1024
    static let imageCountLimit = 160
    static let imageCostLimit = 16 * 1024 * 1024
    static func renderCost(textLength: Int, attachmentImageCost: Int) -> Int {
        max(max(textLength, 1) * 32 + max(attachmentImageCost, 0), 1)
    }
}

struct BiliEmoteRenderInput {
    let content: CommentContent?
    let inlineEmotes: [String: BiliInlineEmote]
    let plainText: String?
    let baseFont: UIFont
    let textColor, accentColor, linkColor, expandTintColor: UIColor
    let leadingName: String?
    let leadingNameColor: UIColor
    let leadingNameFont: UIFont?
    let showsLeadingUPBadge: Bool
    let emoteSize: CGFloat
    let lineLimit: Int?
    let lineSpacing: CGFloat
    let timestampDurationLimitSeconds: Int?
    private let trimmedMessage: String
    private let prefersCJKCharacterWrapping: Bool
    private static let upBadgeCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 32
        return cache
    }()
    init(
        content: CommentContent?, inlineEmotes: [String: BiliInlineEmote], plainText: String? = nil, baseFont: UIFont,
        textColor: UIColor, accentColor: UIColor, linkColor: UIColor = BiliMentionTextRenderer.mentionColor,
        expandTintColor: UIColor? = nil, leadingName: String?, leadingNameColor: UIColor, leadingNameFont: UIFont?,
        showsLeadingUPBadge: Bool = false, emoteSize: CGFloat, lineLimit: Int?, lineSpacing: CGFloat,
        timestampDurationLimitSeconds: Int? = nil
    ) {
        self.content = content
        self.inlineEmotes = inlineEmotes
        self.plainText = plainText
        self.baseFont = baseFont
        self.textColor = textColor
        self.accentColor = accentColor
        self.linkColor = linkColor
        self.expandTintColor = expandTintColor ?? accentColor
        self.leadingName = leadingName
        self.leadingNameColor = leadingNameColor
        self.leadingNameFont = leadingNameFont
        self.showsLeadingUPBadge = showsLeadingUPBadge
        self.emoteSize = emoteSize
        self.lineLimit = lineLimit
        self.lineSpacing = lineSpacing
        self.timestampDurationLimitSeconds = timestampDurationLimitSeconds
        let resolvedTrimmed = (plainText ?? content?.message)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.trimmedMessage = resolvedTrimmed
        self.prefersCJKCharacterWrapping = resolvedTrimmed.prefersCharacterWrappingForCJKText
    }
    private var mentions: [BiliMention] { content?.mentions ?? [] }
    private var topics: [String: CommentTopic] { content?.topics ?? [:] }
    private var vote: CommentVoteRef? { content?.vote }
    var cacheKey: String {
        let rawEmotes = content?.emotes
        let commentEmoteKey: String =
            if let rawEmotes, !rawEmotes.isEmpty {
                rawEmotes.map {
                    "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.effectiveSizeScale)"
                }.sorted().joined(separator: "|")
            } else { "" }
        let inlineEmoteKey: String =
            inlineEmotes.isEmpty
            ? ""
            : inlineEmotes.map {
                "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.width ?? 0)x\($0.value.height ?? 0):\($0.value.effectiveSizeScale)"
            }.sorted().joined(separator: "|")
        let mentionKey: String =
            mentions.isEmpty
            ? ""
            : mentions.map { "\($0.text)=\($0.mid.map(String.init) ?? ""):\($0.url ?? "")" }.sorted().joined(
                separator: "|")
        let topicKey: String =
            topics.isEmpty ? "" : topics.map { "\($0.key)=\($0.value.link ?? "")" }.sorted().joined(separator: "|")
        let voteKey = vote.map { "\($0.id):\($0.title)" } ?? ""
        return [
            trimmedMessage, commentEmoteKey, inlineEmoteKey, mentionKey, topicKey, voteKey, leadingName ?? "",
            showsLeadingUPBadge ? "up:\(accentColor.rgbaCacheKey)" : "no-up", baseFont.fontName,
            "\(baseFont.pointSize)", leadingNameFont?.fontName ?? "", "\(leadingNameFont?.pointSize ?? 0)",
            textColor.rgbaCacheKey, linkColor.rgbaCacheKey, expandTintColor.rgbaCacheKey, leadingNameColor.rgbaCacheKey,
            "\(emoteSize)", "\(lineLimit ?? -1)", "\(lineSpacing)", "\(timestampDurationLimitSeconds ?? -1)",
        ].joined(separator: "\u{1f}")
    }
    func render(baseCacheKey: String? = nil) -> BiliEmoteRenderResult {
        let result = NSMutableAttributedString(string: "")
        var missingImageURLs = [URL]()
        var containsBigEmote = false
        if let leadingName, !leadingName.isEmpty {
            let nameFont = leadingNameFont ?? emphasisFont
            if showsLeadingUPBadge {
                result.append(attributedText("\(leadingName) ", color: leadingNameColor, font: nameFont))
                result.append(leadingUPBadgeAttachment(font: nameFont))
                result.append(attributedText("：", color: leadingNameColor, font: nameFont))
            } else {
                result.append(attributedText("\(leadingName)：", color: leadingNameColor, font: nameFont))
            }
        }
        let message = trimmedMessage.isEmpty ? " " : trimmedMessage
        if let emote = inlineEmotes[message] {
            result.append(
                emoteAttachment(
                    for: message, emote: emote,
                    previewItem: previewItem(for: message, commentEmote: nil, inlineEmote: emote),
                    missingImageURLs: &missingImageURLs, containsBigEmote: &containsBigEmote))
        } else {
            for span in styledSpans(message) {
                append(
                    span.text, role: span.role, to: result, missingImageURLs: &missingImageURLs,
                    containsBigEmote: &containsBigEmote)
            }
        }
        result.addAttribute(
            .paragraphStyle, value: paragraphStyle(allowsBigEmoteExpansion: containsBigEmote),
            range: NSRange(location: 0, length: result.length))
        let uniqueURLs = Array(Set(missingImageURLs))
        return BiliEmoteRenderResult(
            key: (baseCacheKey ?? cacheKey) + "|" + uniqueURLs.map(\.absoluteString).sorted().joined(separator: ","),
            attributedString: result, missingImageURLs: uniqueURLs)
    }
    private var emphasisFont: UIFont { UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold) }
    var lineBreakMode: NSLineBreakMode { prefersCJKCharacterWrapping ? .byCharWrapping : .byWordWrapping }
    var lineBreakStrategy: NSParagraphStyle.LineBreakStrategy { prefersCJKCharacterWrapping ? [] : .standard }
    private func leadingUPBadgeAttachment(font: UIFont) -> NSAttributedString {
        let badgeSize = max(round(font.pointSize * 1.15), 13)
        let badgeCacheKey = "\(Int(badgeSize))|\(accentColor.rgbaCacheKey)" as NSString
        let image: UIImage
        if let cached = Self.upBadgeCache.object(forKey: badgeCacheKey) {
            image = cached
        } else {
            let rendered: UIImage
            if let asset = UIImage(named: "BilibiliUPBadge")?.withRenderingMode(.alwaysTemplate) {
                rendered = UIGraphicsImageRenderer(size: CGSize(width: badgeSize, height: badgeSize)).image { _ in
                    accentColor.set()
                    asset.draw(in: CGRect(x: 0, y: 0, width: badgeSize, height: badgeSize))
                }
            } else {
                let pillSize = CGSize(width: round(badgeSize * 1.35), height: badgeSize)
                rendered = UIGraphicsImageRenderer(size: pillSize).image { _ in
                    accentColor.withAlphaComponent(0.16).setFill()
                    UIBezierPath(roundedRect: CGRect(origin: .zero, size: pillSize), cornerRadius: 3).fill()
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: max(round(badgeSize * 0.62), 8), weight: .bold),
                        .foregroundColor: accentColor,
                    ]
                    let label = "UP" as NSString
                    let textSize = label.size(withAttributes: attrs)
                    label.draw(
                        at: CGPoint(
                            x: (pillSize.width - textSize.width) / 2, y: (pillSize.height - textSize.height) / 2),
                        withAttributes: attrs)
                }
            }
            Self.upBadgeCache.setObject(rendered, forKey: badgeCacheKey)
            image = rendered
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(
            x: 0, y: round((font.capHeight - image.size.height) / 2), width: image.size.width, height: image.size.height
        )
        return NSAttributedString(attachment: attachment)
    }
    private func paragraphStyle(allowsBigEmoteExpansion: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let lineHeight = baseFont.lineHeight + max(lineSpacing, 0)
        style.minimumLineHeight = lineHeight
        if !allowsBigEmoteExpansion { style.maximumLineHeight = lineHeight }
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = 0
        style.lineBreakMode = lineBreakMode
        style.lineBreakStrategy = lineBreakStrategy
        return style
    }
    private func append(
        _ text: String, role: BiliEmoteTextRole, to result: NSMutableAttributedString, missingImageURLs: inout [URL],
        containsBigEmote: inout Bool
    ) {
        guard !text.isEmpty else { return }
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let tokenRange = nextEmoteTokenRange(in: text, from: cursor) else {
                result.append(attributedText(String(text[cursor...]), role: role))
                break
            }
            result.append(attributedText(String(text[cursor..<tokenRange.lowerBound]), role: role))
            let token = String(text[tokenRange])
            if let resolved = resolvedEmote(for: token) {
                result.append(
                    emoteAttachment(
                        for: token, emote: resolved.inline, previewItem: resolved.preview,
                        missingImageURLs: &missingImageURLs, containsBigEmote: &containsBigEmote))
            } else {
                result.append(attributedText(token, role: role))
            }
            cursor = tokenRange.upperBound
        }
    }
    private func nextEmoteTokenRange(in text: String, from start: String.Index) -> Range<String.Index>? {
        let bracket: Range<String.Index>? = {
            guard let open = text[start...].firstIndex(of: "["), let close = text[open...].firstIndex(of: "]") else {
                return nil
            }
            return open..<text.index(after: close)
        }()
        let inline = inlineEmotes.keys.filter { !$0.isEmpty }.compactMap {
            text.range(of: $0, options: .literal, range: start..<text.endIndex)
        }.min { lhs, rhs in
            lhs.lowerBound == rhs.lowerBound
                ? text.distance(from: lhs.lowerBound, to: lhs.upperBound)
                    > text.distance(from: rhs.lowerBound, to: rhs.upperBound) : lhs.lowerBound < rhs.lowerBound
        }
        switch (bracket, inline) {
        case (let b?, let i?):
            return b.lowerBound == i.lowerBound
                ? (text.distance(from: b.lowerBound, to: b.upperBound)
                    >= text.distance(from: i.lowerBound, to: i.upperBound) ? b : i)
                : (b.lowerBound < i.lowerBound ? b : i)
        case (let b?, nil): return b
        case (nil, let i?): return i
        case (nil, nil): return nil
        }
    }
    private func attributedText(_ text: String, role: BiliEmoteTextRole) -> NSAttributedString {
        BiliMentionTextRenderer.inlineAttributedString(
            for: text, baseColor: role == .accent ? accentColor : textColor,
            font: role == .accent ? emphasisFont : baseFont, mentions: mentions,
            timestampDurationLimitSeconds: timestampDurationLimitSeconds, topics: topics, vote: vote,
            linkColor: linkColor)
    }
    private func attributedText(_ text: String, color: UIColor, font: UIFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }
    private func emoteAttachment(
        for token: String, emote: BiliInlineEmote, previewItem: BiliEmotePreviewItem?, missingImageURLs: inout [URL],
        containsBigEmote: inout Bool
    ) -> NSAttributedString {
        guard let urlString = emote.displayURL, let url = URL(string: urlString) else {
            return attributedText(token, color: textColor, font: baseFont)
        }
        let fontEnvelopeHeight = baseFont.ascender - baseFont.descender
        let isBigEmote = emote.effectiveSizeScale >= 2
        let resolvedEmoteSize: CGFloat
        if isBigEmote {
            containsBigEmote = true
            resolvedEmoteSize = min(max(round(emoteSize * 1.9), fontEnvelopeHeight * 1.4), 44)
        } else {
            resolvedEmoteSize = min(emoteSize, baseFont.lineHeight, fontEnvelopeHeight)
        }
        let verticalOffset: CGFloat =
            isBigEmote
            ? round((baseFont.capHeight - resolvedEmoteSize) / 2)
            : (baseFont.descender + max((fontEnvelopeHeight - resolvedEmoteSize) / 2, 0))
        let attachment = NSTextAttachment()
        if let image = BiliEmoteImageStore.shared.cachedImage(for: url) {
            attachment.image = image
        } else {
            attachment.image = BiliEmoteImageStore.shared.placeholderImage(size: resolvedEmoteSize)
            missingImageURLs.append(url)
        }
        let aspectRatio = CGFloat(max(emote.width ?? Double(emoteSize), 1) / max(emote.height ?? Double(emoteSize), 1))
        let attachmentWidth = min(max(resolvedEmoteSize * aspectRatio, resolvedEmoteSize * 0.75), resolvedEmoteSize * 4)
        attachment.bounds = CGRect(x: 0, y: verticalOffset, width: attachmentWidth, height: resolvedEmoteSize)
        let result = NSMutableAttributedString(attachment: attachment)
        var attributes: [NSAttributedString.Key: Any] = [.font: baseFont, .foregroundColor: textColor]
        if let previewItem { attributes[.biliEmotePreview] = previewItem }
        result.addAttributes(attributes, range: NSRange(location: 0, length: result.length))
        return result
    }
    private func resolvedEmote(for token: String) -> (inline: BiliInlineEmote, preview: BiliEmotePreviewItem?)? {
        if let inlineEmote = inlineEmotes[token] {
            return (inlineEmote, previewItem(for: token, commentEmote: nil, inlineEmote: inlineEmote))
        }
        guard let commentEmote = content?.emote(for: token), let url = commentEmote.displayURL else { return nil }
        let inline = BiliInlineEmote(
            token: token, url: url, width: commentEmote.width.map(Double.init),
            height: commentEmote.height.map(Double.init), size: commentEmote.size, jumpURL: commentEmote.jumpURL,
            jumpTitle: commentEmote.jumpTitle)
        return (inline, previewItem(for: token, commentEmote: commentEmote, inlineEmote: inline))
    }
    private func previewItem(for token: String, commentEmote: CommentEmote?, inlineEmote: BiliInlineEmote)
        -> BiliEmotePreviewItem?
    {
        guard let urlString = inlineEmote.displayURL, let imageURL = URL(string: urlString) else { return nil }
        let animatedURL = commentEmote?.animatedPreviewURL.flatMap(URL.init(string:))
        let jumpURL = (commentEmote?.jumpURL ?? inlineEmote.jumpURL).flatMap { URL(string: $0.normalizedBiliURL()) }
        return BiliEmotePreviewItem(
            token: token, imageURL: imageURL, animatedURL: animatedURL, jumpURL: jumpURL,
            jumpTitle: commentEmote?.jumpTitle ?? inlineEmote.jumpTitle, sizeScale: inlineEmote.effectiveSizeScale)
    }
    private func styledSpans(_ message: String) -> [(text: String, role: BiliEmoteTextRole)] {
        guard let verb = ["回复", "回覆", "回復"].first(where: { message.hasPrefix($0) }) else { return [(message, .normal)] }
        var cursor = message.index(message.startIndex, offsetBy: verb.count)
        while cursor < message.endIndex, message[cursor].isWhitespace { cursor = message.index(after: cursor) }
        guard cursor < message.endIndex, message[cursor] == "@",
            let colon = message[cursor...].firstIndex(where: { $0 == ":" || $0 == "：" })
        else { return [(message, .normal)] }
        let prefixEnd = message.index(after: colon)
        let target = String(message[cursor..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return [(message, .normal)] }
        let separator = String(message[colon..<prefixEnd])
        let rest = String(message[prefixEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return [("回复 ", .normal), (target, .accent), (separator, .normal), (rest, .normal)].filter { !$0.text.isEmpty }
    }
}

struct BiliEmoteRenderResult {
    let key: String
    let attributedString: NSAttributedString
    let missingImageURLs: [URL]
}

private enum BiliEmoteTextRole { case normal, accent }

extension UIColor {
    private static let biliLightTraits = UITraitCollection(userInterfaceStyle: .light)
    private static let biliDarkTraits = UITraitCollection(userInterfaceStyle: .dark)
    private static let biliRGBAKeyCache: NSCache<UIColor, NSString> = {
        let cache = NSCache<UIColor, NSString>()
        cache.countLimit = 128
        return cache
    }()
    var rgbaCacheKey: String {
        if let cached = Self.biliRGBAKeyCache.object(forKey: self) { return cached as String }
        let computed =
            "\(resolvedColor(with: Self.biliLightTraits).singleResolvedRGBAKey)/\(resolvedColor(with: Self.biliDarkTraits).singleResolvedRGBAKey)"
        Self.biliRGBAKeyCache.setObject(computed as NSString, forKey: self)
        return computed
    }
    private var singleResolvedRGBAKey: String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if getRed(&r, green: &g, blue: &b, alpha: &a) {
            return
                "\(Int((r * 1000).rounded())),\(Int((g * 1000).rounded())),\(Int((b * 1000).rounded())),\(Int((a * 1000).rounded()))"
        }
        return description
    }
}

final class BiliEmoteImageStore {
    static let shared = BiliEmoteImageStore()
    private let cache = NSCache<NSURL, UIImage>()
    private let placeholderCache = NSCache<NSNumber, UIImage>()
    private init() {
        cache.countLimit = BiliEmoteCacheBudget.imageCountLimit
        cache.totalCostLimit = BiliEmoteCacheBudget.imageCostLimit
        placeholderCache.countLimit = 8
    }
    nonisolated static func optimizedEmoteURL(for url: URL, targetPixelSize: Int = 132) -> URL {
        let normalized = url.absoluteString.normalizedBiliURL()
        let resized = normalized.biliImageThumbnailURL(maxSide: targetPixelSize)
        return URL(string: resized) ?? URL(string: normalized) ?? url
    }
    func cachedImage(for url: URL) -> UIImage? {
        if let direct = cache.object(forKey: url as NSURL) { return direct }
        let optimized = Self.optimizedEmoteURL(for: url)
        if let sharedImage = RemoteImageDecodedMemoryStore.shared.image(
            for: optimized, scale: 2, targetPixelSize: 132)
            ?? (optimized != url
                ? RemoteImageDecodedMemoryStore.shared.image(for: url, scale: 2, targetPixelSize: 132) : nil)
        {
            cache.setObject(sharedImage, forKey: url as NSURL, cost: sharedImage.memoryCost)
            return sharedImage
        }
        return nil
    }
    func image(for url: URL) async -> UIImage? {
        if let cachedImage = cachedImage(for: url) { return cachedImage }
        let optimized = Self.optimizedEmoteURL(for: url)
        if let image = await RemoteImageCache.shared.load(url: optimized, scale: 2, targetPixelSize: 132) {
            cache.setObject(image, forKey: url as NSURL, cost: image.memoryCost)
            return image
        }
        if optimized != url,
            let fallback = await RemoteImageCache.shared.load(url: url, scale: 2, targetPixelSize: 132)
        {
            cache.setObject(fallback, forKey: url as NSURL, cost: fallback.memoryCost)
            return fallback
        }
        return nil
    }
    func prefetch(_ urls: [URL], maximumConcurrentLoads: Int = 6) async {
        var seen = Set<String>()
        var sources: [RemoteImageSource] = []
        for url in urls {
            guard cachedImage(for: url) == nil else { continue }
            let identity = url.absoluteString.biliImageCacheIdentityURLString()
            guard seen.insert(identity).inserted else { continue }
            let optimized = Self.optimizedEmoteURL(for: url)
            sources.append(RemoteImageSource(url: optimized, fallbackURL: optimized == url ? nil : url))
        }
        guard !sources.isEmpty else { return }
        await RemoteImageCache.shared.prefetch(
            sources, scale: 2, targetPixelSize: 132, maximumConcurrentLoads: maximumConcurrentLoads)
    }
    func clear() {
        cache.removeAllObjects()
        placeholderCache.removeAllObjects()
    }
    func placeholderImage(size: CGFloat) -> UIImage {
        let key = NSNumber(value: Double(size))
        if let cached = placeholderCache.object(forKey: key) { return cached }
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            let rect = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
            UIColor.systemPink.withAlphaComponent(0.12).setFill()
            UIBezierPath(ovalIn: rect).fill()
            UIColor.systemPink.withAlphaComponent(0.35).setStroke()
            UIBezierPath(ovalIn: rect).stroke()
        }
        placeholderCache.setObject(image, forKey: key)
        return image
    }
}

enum BiliEmoteMemoryCache {
    @MainActor static func clear() {
        BiliAttributedEmoteLabel.clearRenderCache()
        BiliEmoteImageStore.shared.clear()
        DynamicAttributedTextLabel.clearRenderCache()
    }
}
