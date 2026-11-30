import SwiftUI
import UIKit

struct CommentTimestampJumpContext {
    let videoDurationSeconds: Int
    let onSeek: @MainActor (TimeInterval, String) -> Void

    init?(
        videoDurationSeconds: Int?,
        onSeek: @escaping @MainActor (TimeInterval, String) -> Void
    ) {
        guard let videoDurationSeconds, videoDurationSeconds > 0 else { return nil }
        self.videoDurationSeconds = videoDurationSeconds
        self.onSeek = onSeek
    }
}

nonisolated struct BiliEmotePreviewItem: Identifiable, Hashable, Sendable {
    let token: String
    let imageURL: URL
    let animatedURL: URL?
    let jumpURL: URL?
    let jumpTitle: String?
    let sizeScale: Int

    var id: String { "\(token)|\(imageURL.absoluteString)" }
}

private struct CommentTimestampJumpContextKey: EnvironmentKey {
    static let defaultValue: CommentTimestampJumpContext? = nil
}

private struct CommentBodyCollapseLineLimitKey: EnvironmentKey {
    static let defaultValue: Int = 6
}

private struct CommentEmoteTapHandlerKey: EnvironmentKey {
    static let defaultValue: ((BiliEmotePreviewItem) -> Void)? = nil
}

extension EnvironmentValues {
    var commentTimestampJumpContext: CommentTimestampJumpContext? {
        get { self[CommentTimestampJumpContextKey.self] }
        set { self[CommentTimestampJumpContextKey.self] = newValue }
    }

    var commentBodyCollapseLineLimit: Int {
        get { self[CommentBodyCollapseLineLimitKey.self] }
        set { self[CommentBodyCollapseLineLimitKey.self] = newValue }
    }

    var commentEmoteTapHandler: ((BiliEmotePreviewItem) -> Void)? {
        get { self[CommentEmoteTapHandlerKey.self] }
        set { self[CommentEmoteTapHandlerKey.self] = newValue }
    }
}

nonisolated enum BiliCommentTimestampExtractor {
    struct Match: Hashable, Sendable {
        let range: NSRange
        let seconds: Int
        let normalizedLabel: String
    }

    static let linkScheme = "cilicili-comment-seek"

    private static let timestampRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z:：])(?:(\d{1,2})[:：])?(\d{1,2})[:：](\d{2})(?![0-9A-Za-z:：])"#
    )

    static func matches(in text: String, maxDurationSeconds: Int) -> [Match] {
        guard maxDurationSeconds > 0,
              !text.isEmpty,
              text.contains(":") || text.contains("："),
              let regex = timestampRegex
        else { return [] }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        return regex.matches(in: text, range: fullRange).compactMap { match in
            guard match.numberOfRanges == 4,
                  match.range(at: 2).location != NSNotFound,
                  match.range(at: 3).location != NSNotFound
            else { return nil }

            let hours: Int?
            if match.range(at: 1).location != NSNotFound {
                hours = Int(nsText.substring(with: match.range(at: 1)))
            } else {
                hours = nil
            }
            guard let minutes = Int(nsText.substring(with: match.range(at: 2))),
                  let seconds = Int(nsText.substring(with: match.range(at: 3))),
                  seconds >= 0, seconds < 60, minutes >= 0
            else { return nil }

            let totalSeconds: Int
            if let hours {
                guard hours >= 0, minutes < 60 else { return nil }
                totalSeconds = hours * 3600 + minutes * 60 + seconds
            } else {
                totalSeconds = minutes * 60 + seconds
            }

            guard totalSeconds >= 0, totalSeconds <= maxDurationSeconds else { return nil }
            let raw = nsText.substring(with: match.range)
            let normalizedLabel = raw.replacingOccurrences(of: "：", with: ":")
            return Match(
                range: match.range,
                seconds: totalSeconds,
                normalizedLabel: normalizedLabel
            )
        }
    }

    static func linkURL(seconds: Int, label: String) -> URL? {
        guard seconds >= 0 else { return nil }
        var components = URLComponents()
        components.scheme = linkScheme
        components.host = "jump"
        components.queryItems = [
            URLQueryItem(name: "s", value: String(seconds)),
            URLQueryItem(name: "label", value: label),
        ]
        return components.url
    }

    static func parseLinkURL(_ url: URL) -> (seconds: Int, label: String)? {
        guard url.scheme?.lowercased() == linkScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let secondsString = components.queryItems?.first(where: { $0.name == "s" })?.value,
              let seconds = Int(secondsString),
              seconds >= 0
        else { return nil }
        let label = components.queryItems?.first(where: { $0.name == "label" })?.value
            ?? formatSeconds(seconds)
        return (seconds, label)
    }

    static func formatSeconds(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

struct BiliEmoteText: View {
    let content: CommentContent?
    let plainText: String?
    let inlineEmotes: [String: BiliInlineEmote]
    let font: Font
    let textColor: Color
    let emoteSize: CGFloat
    let leadingName: String?
    let leadingNameColor: Color
    let linkColor: Color?
    let showsLeadingUPBadge: Bool
    let lineSpacing: CGFloat
    let showsLinkButtons: Bool
    let fillsAvailableWidth: Bool
    let typographyRole: AppTypography.Role?
    let leadingNameTypographyRole: AppTypography.Role?
    let onEmoteTap: ((BiliEmotePreviewItem) -> Void)?
    let onNonLinkTap: (() -> Void)?
    let onExpand: (() -> Void)?

    @Environment(\.lineLimit) private var lineLimit
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.commentTimestampJumpContext) private var timestampJumpContext
    @Environment(\.commentBodyCollapseLineLimit) private var commentBodyCollapseLineLimit
    @Environment(\.commentEmoteTapHandler) private var commentEmoteTapHandler
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        content: CommentContent?,
        plainText: String? = nil,
        inlineEmotes: [String: BiliInlineEmote] = [:],
        font: Font = .subheadline,
        textColor: Color = .primary,
        emoteSize: CGFloat = 22,
        leadingName: String? = nil,
        leadingNameColor: Color = .pink,
        linkColor: Color? = nil,
        showsLeadingUPBadge: Bool = false,
        lineSpacing: CGFloat = 0,
        showsLinkButtons: Bool = true,
        fillsAvailableWidth: Bool = true,
        typographyRole: AppTypography.Role? = nil,
        leadingNameTypographyRole: AppTypography.Role? = nil,
        onEmoteTap: ((BiliEmotePreviewItem) -> Void)? = nil,
        onNonLinkTap: (() -> Void)? = nil,
        onExpand: (() -> Void)? = nil
    ) {
        self.content = content
        self.plainText = plainText
        self.inlineEmotes = inlineEmotes
        self.font = font
        self.textColor = textColor
        self.emoteSize = emoteSize
        self.leadingName = leadingName
        self.leadingNameColor = leadingNameColor
        self.linkColor = linkColor
        self.showsLeadingUPBadge = showsLeadingUPBadge
        self.lineSpacing = lineSpacing
        self.showsLinkButtons = showsLinkButtons
        self.fillsAvailableWidth = fillsAvailableWidth
        self.typographyRole = typographyRole
        self.leadingNameTypographyRole = leadingNameTypographyRole
        self.onEmoteTap = onEmoteTap
        self.onNonLinkTap = onNonLinkTap
        self.onExpand = onExpand
    }

    var body: some View {
        BiliAttributedEmoteLabel(
            input: BiliEmoteRenderInput(
                content: content,
                inlineEmotes: inlineEmotes,
                plainText: plainText,
                baseFont: resolvedUIFont,
                textColor: UIColor(textColor),
                accentColor: UIColor(appTintColor),
                linkColor: linkColor.map(UIColor.init) ?? BiliMentionTextRenderer.mentionColor,
                expandTintColor: linkColor.map(UIColor.init) ?? UIColor(appTintColor),
                leadingName: leadingName,
                leadingNameColor: UIColor(leadingNameColor),
                leadingNameFont: resolvedLeadingNameUIFont,
                showsLeadingUPBadge: showsLeadingUPBadge,
                emoteSize: resolvedEmoteSize,
                lineLimit: resolvedLineLimit,
                lineSpacing: lineSpacing,
                timestampDurationLimitSeconds: timestampJumpContext?.videoDurationSeconds
            ),
            onURLTap: { url in
                if let jump = BiliCommentTimestampExtractor.parseLinkURL(url),
                   let timestampJumpContext {
                    timestampJumpContext.onSeek(TimeInterval(jump.seconds), jump.label)
                } else {
                    openAppURL?(Self.normalizedActionURL(url))
                }
            },
            onEmoteTap: onEmoteTap ?? commentEmoteTapHandler,
            onNonLinkTap: onNonLinkTap,
            onExpand: onExpand
        )
        .frame(maxWidth: fillsAvailableWidth ? .infinity : nil, alignment: .leading)
    }

    private static func normalizedActionURL(_ url: URL) -> URL {
        let lowerPath = url.path.lowercased()
        if lowerPath.contains("note-app/view"),
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let cvid = components.queryItems?.first(where: { $0.name == "cvid" })?.value,
           !cvid.isEmpty,
           let normalized = URL(string: "https://www.bilibili.com/read/cv\(cvid)") {
            return normalized
        }
        return url
    }

    private var resolvedLineLimit: Int? {
        if let lineLimit {
            return lineLimit
        }
        guard onExpand != nil, commentBodyCollapseLineLimit > 0 else {
            return nil
        }
        return commentBodyCollapseLineLimit
    }

    private var resolvedUIFont: UIFont {
        if let typographyRole {
            return typographyRole.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
        }
        let textStyle: UIFont.TextStyle = emoteSize <= 18 ? .caption1 : .subheadline
        return UIFont.preferredFont(forTextStyle: textStyle)
    }

    private var resolvedLeadingNameUIFont: UIFont? {
        guard let leadingNameTypographyRole else {
            return nil
        }
        return leadingNameTypographyRole.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
    }

    private var resolvedEmoteSize: CGFloat {
        guard let typographyRole else {
            return emoteSize
        }
        return emoteSize * resolvedUIFont.pointSize / typographyRole.pointSize
    }
}

struct BiliLinkedText: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    let text: String
    let font: UIFont
    let textColor: Color
    let lineLimit: Int?
    let lineSpacing: CGFloat

    @Environment(\.openAppURLAction) private var openAppURL

    init(
        _ text: String,
        font: UIFont = UIFont.preferredFont(forTextStyle: .body),
        textColor: Color = .primary,
        lineLimit: Int? = nil,
        lineSpacing: CGFloat = 0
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
                content: nil,
                inlineEmotes: [:],
                plainText: text,
                baseFont: font,
                textColor: UIColor(textColor),
                accentColor: UIColor(appTintColor),
                leadingName: nil,
                leadingNameColor: .secondaryLabel,
                leadingNameFont: nil,
                emoteSize: font.lineHeight,
                lineLimit: lineLimit,
                lineSpacing: lineSpacing
            ),
            onURLTap: { url in
                openAppURL?(url)
            },
            onNonLinkTap: nil
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BiliAttributedEmoteLabel: UIViewRepresentable {
    let input: BiliEmoteRenderInput
    let onURLTap: (URL) -> Void
    var onEmoteTap: ((BiliEmotePreviewItem) -> Void)? = nil
    let onNonLinkTap: (() -> Void)?
    var onExpand: (() -> Void)? = nil
    private static let sharedRenderCache = BiliEmoteRenderCache()

    static func clearRenderCache() {
        sharedRenderCache.clear()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> BiliInteractiveAttributedLabel {
        let label = BiliInteractiveAttributedLabel()
        label.backgroundColor = .clear
        if #available(iOS 14.0, *) {
            label.lineBreakStrategy = input.lineBreakStrategy
        }
        label.adjustsFontForContentSizeCategory = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .vertical)
        return label
    }

    func updateUIView(_ label: BiliInteractiveAttributedLabel, context: Context) {
        label.onLinkTap = { url in
            if url == InlineTextExpansion.link, let onExpand {
                onExpand()
            } else {
                onURLTap(url)
            }
        }
        label.onEmoteTap = onEmoteTap
        label.onNonLinkTap = onNonLinkTap
        label.numberOfLines = input.lineLimit ?? 0
        label.lineBreakMode = input.lineBreakMode
        if #available(iOS 14.0, *) {
            label.lineBreakStrategy = input.lineBreakStrategy
        }

        let renderResult = context.coordinator.render(input)
        if context.coordinator.appliedRenderKey != renderResult.key {
            label.attributedText = renderResult.attributedString
            label.invalidateIntrinsicContentSize()
            context.coordinator.appliedRenderKey = renderResult.key
        }
        if onExpand == nil {
            label.accessibilityCustomActions = nil
        }

        context.coordinator.currentInput = input
        if !context.environment.isOffscreenCommentHeightMeasurement {
            context.coordinator.loadMissingImages(renderResult.missingImageURLs, into: label)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BiliInteractiveAttributedLabel, context: Context) -> CGSize? {
        guard let width = context.coordinator.measuredWidth(
            proposedWidth: proposal.width,
            boundsWidth: uiView.bounds.width
        ) else {
            context.coordinator.lastMeasuredWidth = nil
            uiView.preferredMaxLayoutWidth = 0
            return nil
        }

        context.coordinator.lastMeasuredWidth = width
        uiView.preferredMaxLayoutWidth = width
        if let onExpand, let limit = input.lineLimit {
            let source = context.coordinator.render(input)
            let preview = context.coordinator.inlinePreview(source, width: width, limit: limit, tint: input.expandTintColor)
            let displayText = preview ?? source.attributedString
            if uiView.attributedText != displayText {
                uiView.attributedText = displayText
            }
            uiView.accessibilityCustomActions = preview == nil ? nil : [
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

        func inlinePreview(_ source: BiliEmoteRenderResult, width: CGFloat, limit: Int, tint: UIColor) -> NSAttributedString? {
            let key = source.key + "|\(width)|\(limit)|\(tint.rgbaCacheKey)"
            if previewKey != key {
                previewKey = key
                preview = InlineTextExpansion.preview(
                    source.attributedString,
                    width: width,
                    lineLimit: limit,
                    tint: tint,
                    cacheKey: key
                )
            }
            return preview
        }

        func measuredWidth(proposedWidth: CGFloat?, boundsWidth: CGFloat) -> CGFloat? {
            if let proposedWidth, proposedWidth.isFinite, proposedWidth > 1 {
                return ceil(proposedWidth)
            }

            if boundsWidth.isFinite, boundsWidth > 1 {
                return ceil(boundsWidth)
            }

            if let lastMeasuredWidth, lastMeasuredWidth.isFinite, lastMeasuredWidth > 1 {
                return ceil(lastMeasuredWidth)
            }

            return nil
        }

        func render(_ input: BiliEmoteRenderInput) -> BiliEmoteRenderResult {
            let inputKey = input.cacheKey
            if cachedInputKey == inputKey, let cachedRenderResult {
                return cachedRenderResult
            }

            if let result = BiliAttributedEmoteLabel.sharedRenderCache.result(for: inputKey) {
                cachedInputKey = inputKey
                cachedRenderResult = result
                return result
            }

            let result = input.render(baseCacheKey: inputKey)
            if result.missingImageURLs.isEmpty {
                BiliAttributedEmoteLabel.sharedRenderCache.set(result, for: inputKey)
            }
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
            guard !urls.isEmpty else { return }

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

        deinit {
            imageTasks.values.forEach { $0.cancel() }
        }
    }
}

extension NSAttributedString.Key {
    static let biliMentionURL = NSAttributedString.Key("BiliMentionURL")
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
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(recognizer)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else {
            onNonLinkTap?()
            return
        }
        handleTap(at: recognizer.location(in: self))
    }

    func handleTap(at point: CGPoint) {
        guard let attributedText,
              attributedText.length > 0,
              let characterIndex = characterIndex(at: point),
              characterIndex >= 0,
              characterIndex < attributedText.length
        else {
            onNonLinkTap?()
            return
        }

        if let emotePreview = attributedText.attribute(.biliEmotePreview, at: characterIndex, effectiveRange: nil) as? BiliEmotePreviewItem,
           let onEmoteTap {
            onEmoteTap(emotePreview)
            return
        }

        let attribute = attributedText.attribute(.biliMentionURL, at: characterIndex, effectiveRange: nil)
        let url: URL?
        if let directURL = attribute as? URL {
            url = directURL
        } else if let string = attribute as? String {
            url = URL(string: string)
        } else {
            url = nil
        }

        if let url {
            onLinkTap?(url)
        } else {
            onNonLinkTap?()
        }
    }

    private func characterIndex(at point: CGPoint) -> Int? {
        guard let attributedText, attributedText.length > 0, bounds.width > 0 else {
            return nil
        }

        let textStorage = NSTextStorage(attributedString: attributedText)
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: bounds.size)
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = numberOfLines
        textContainer.lineBreakMode = lineBreakMode
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)

        let usedRect = layoutManager.usedRect(for: textContainer)
        let xOffset: CGFloat
        switch textAlignment {
        case .center:
            xOffset = max((bounds.width - usedRect.width) / 2 - usedRect.minX, 0)
        case .right:
            xOffset = max(bounds.width - usedRect.width - usedRect.minX, 0)
        default:
            xOffset = -usedRect.minX
        }
        let yOffset = max((bounds.height - usedRect.height) / 2 - usedRect.minY, 0)
        let textPoint = CGPoint(x: point.x - xOffset, y: point.y - yOffset)
        guard usedRect.insetBy(dx: -8, dy: -8).contains(textPoint) else {
            return nil
        }

        let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
        guard glyphRect.insetBy(dx: -10, dy: -8).contains(textPoint) else {
            return nil
        }
        return layoutManager.characterIndexForGlyph(at: glyphIndex)
    }
}

enum BiliMentionTextRenderer {
    static let mentionColor = UIColor.systemBlue

    static func attributedString(
        for text: String,
        baseColor: UIColor,
        font: UIFont,
        mentions: [BiliMention],
        linkColor: UIColor = mentionColor
    ) -> NSAttributedString {
        inlineAttributedString(
            for: text,
            baseColor: baseColor,
            font: font,
            mentions: mentions,
            linkColor: linkColor
        )
    }

    static func inlineAttributedString(
        for text: String,
        baseColor: UIColor,
        font: UIFont,
        mentions: [BiliMention],
        timestampDurationLimitSeconds: Int? = nil,
        topics: [String: CommentTopic] = [:],
        vote: CommentVoteRef? = nil,
        linkColor: UIColor = mentionColor
    ) -> NSAttributedString {
        guard !text.isEmpty else { return NSAttributedString(string: "") }

        let runs = inlineRuns(
            in: text,
            mentions: mentions,
            timestampDurationLimitSeconds: timestampDurationLimitSeconds,
            topics: topics,
            vote: vote
        )
        guard !runs.isEmpty else {
            return plain(text, color: baseColor, font: font)
        }

        let nsText = text as NSString
        let result = NSMutableAttributedString()
        var cursor = 0
        for run in runs {
            guard run.range.location >= cursor else { continue }
            if run.range.location > cursor {
                let plainText = nsText.substring(with: NSRange(location: cursor, length: run.range.location - cursor))
                result.append(plain(plainText, color: baseColor, font: font))
            }

            switch run.kind {
            case .mention(let url):
                let displayText = nsText.substring(with: run.range)
                result.append(linkStyledText(displayText, url: url, font: font, linkColor: linkColor))
            case .link(let url):
                let rawTitle = nsText.substring(with: run.range)
                let displayTitle = AppLinkRouter.inlineTitle(for: url, title: rawTitle)
                result.append(linkStyledText(displayTitle, url: url, font: font, linkColor: linkColor))
            case .directTokenLink(let url, let displayText):
                result.append(linkStyledText(displayText, url: url, font: font, linkColor: linkColor))
            }
            cursor = run.range.location + run.range.length
        }

        if cursor < nsText.length {
            result.append(plain(nsText.substring(from: cursor), color: baseColor, font: font))
        }
        return result
    }

    static func linkAttributedString(title rawTitle: String, url: URL, font: UIFont, linkColor: UIColor = mentionColor) -> NSAttributedString {
        linkStyledText(AppLinkRouter.inlineTitle(for: url, title: rawTitle), url: url, font: font, linkColor: linkColor)
    }

    private static func plain(_ text: String, color: UIColor, font: UIFont) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color
            ]
        )
    }

    private static func linkStyledText(_ text: String, url: URL?, font: UIFont, linkColor: UIColor = mentionColor) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: linkColor
        ]
        if let url {
            attributes[.biliMentionURL] = url
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static let bareBiliIdentifierRegex = try? NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z/_=-])(?:(BV1[0-9A-Za-z]{9})|(?:[aA][vV](\d{4,12}))|(?:[cC][vV](\d{3,12})))(?![0-9A-Za-z])"#
    )

    private static let inlineVoteRegex = try? NSRegularExpression(
        pattern: #"\{vote:(\d+)\}"#
    )

    private static func inlineRuns(
        in text: String,
        mentions: [BiliMention],
        timestampDurationLimitSeconds: Int?,
        topics: [String: CommentTopic],
        vote: CommentVoteRef?
    ) -> [BiliInlineTextRun] {
        var runs = mentionRanges(in: text, mentions: mentions).map {
            BiliInlineTextRun(range: $0.range, kind: .mention($0.url))
        }

        for match in BiliTextLinkExtractor.matches(in: text) {
            guard !runs.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }) else {
                continue
            }
            runs.append(BiliInlineTextRun(range: match.range, kind: .link(match.url)))
        }

        if !topics.isEmpty, text.contains("#") {
            let nsText = text as NSString
            let fullRange = NSRange(location: 0, length: nsText.length)
            for (title, topic) in topics where !title.isEmpty {
                let tagToken = "#\(title)#"
                var searchRange = fullRange
                while searchRange.length > 0 {
                    let matchRange = nsText.range(of: tagToken, options: [], range: searchRange)
                    guard matchRange.location != NSNotFound else { break }
                    if !runs.contains(where: { NSIntersectionRange($0.range, matchRange).length > 0 }) {
                        let resolvedURL: URL? = {
                            if let raw = topic.link,
                               let linkURL = URL(string: raw.normalizedBiliURL()) {
                                return linkURL
                            }
                            let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
                            return URL(string: "https://search.bilibili.com/all?keyword=\(encoded)")
                        }()
                        if let resolvedURL {
                            runs.append(BiliInlineTextRun(
                                range: matchRange,
                                kind: .directTokenLink(resolvedURL, tagToken)
                            ))
                        }
                    }
                    let nextLocation = matchRange.location + max(matchRange.length, 1)
                    searchRange = NSRange(location: nextLocation, length: max(nsText.length - nextLocation, 0))
                }
            }
        }

        if let voteRegex = inlineVoteRegex, text.contains("{vote:") {
            let nsText = text as NSString
            let fullRange = NSRange(location: 0, length: nsText.length)
            for match in voteRegex.matches(in: text, range: fullRange) {
                guard !runs.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                      match.range(at: 1).location != NSNotFound
                else { continue }
                let voteIDText = nsText.substring(with: match.range(at: 1))
                let targetVoteID = (vote?.id ?? 0) > 0 ? (vote?.id ?? 0) : (Int(voteIDText) ?? 0)
                if targetVoteID > 0,
                   let voteURL = URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(targetVoteID)") {
                    let title = (vote?.title.isEmpty == false) ? "投票：\(vote!.title)" : "查看投票"
                    runs.append(BiliInlineTextRun(
                        range: match.range,
                        kind: .directTokenLink(voteURL, title)
                    ))
                }
            }
        }

        if let regex = bareBiliIdentifierRegex,
           text.contains("BV") || text.contains("av") || text.contains("AV") || text.contains("cv") || text.contains("CV") {
            let nsText = text as NSString
            let fullRange = NSRange(location: 0, length: nsText.length)
            for match in regex.matches(in: text, range: fullRange) {
                guard !runs.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }) else {
                    continue
                }
                let rawToken = nsText.substring(with: match.range)
                let urlString: String?
                if match.range(at: 1).location != NSNotFound {
                    urlString = "https://www.bilibili.com/video/\(rawToken)"
                } else if match.range(at: 2).location != NSNotFound {
                    let aid = nsText.substring(with: match.range(at: 2))
                    urlString = "https://www.bilibili.com/video/av\(aid)"
                } else if match.range(at: 3).location != NSNotFound {
                    let cvid = nsText.substring(with: match.range(at: 3))
                    urlString = "https://www.bilibili.com/read/cv\(cvid)"
                } else {
                    urlString = nil
                }
                if let urlString, let url = URL(string: urlString) {
                    runs.append(BiliInlineTextRun(
                        range: match.range,
                        kind: .directTokenLink(url, rawToken)
                    ))
                }
            }
        }

        if let maxDuration = timestampDurationLimitSeconds, maxDuration > 0 {
            for match in BiliCommentTimestampExtractor.matches(in: text, maxDurationSeconds: maxDuration) {
                guard !runs.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                      let url = BiliCommentTimestampExtractor.linkURL(
                          seconds: match.seconds,
                          label: match.normalizedLabel
                      )
                else { continue }
                runs.append(BiliInlineTextRun(
                    range: match.range,
                    kind: .directTokenLink(url, match.normalizedLabel)
                ))
            }
        }

        return runs.sorted { lhs, rhs in
            if lhs.range.location == rhs.range.location {
                return lhs.range.length > rhs.range.length
            }
            return lhs.range.location < rhs.range.location
        }
    }

    private static func mentionRanges(
        in text: String,
        mentions: [BiliMention]
    ) -> [(range: NSRange, url: URL?)] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var result = [(range: NSRange, url: URL?)]()

        for mention in mentions {
            var searchRange = fullRange
            while searchRange.length > 0 {
                let range = nsText.range(of: mention.text, options: [], range: searchRange)
                guard range.location != NSNotFound else { break }
                append(range: range, url: mention.destinationURL, to: &result)
                let nextLocation = range.location + max(range.length, 1)
                searchRange = NSRange(location: nextLocation, length: max(nsText.length - nextLocation, 0))
            }
        }

        if text.contains("@"), let regex = Self.fallbackMentionRegex {
            for match in regex.matches(in: text, range: fullRange) {
                append(range: match.range, url: nil, to: &result)
            }
        }

        return result.sorted { lhs, rhs in
            if lhs.range.location == rhs.range.location {
                return lhs.range.length > rhs.range.length
            }
            return lhs.range.location < rhs.range.location
        }
    }

    private static let fallbackMentionRegex = try? NSRegularExpression(
        pattern: #"@[^@\s\[\]：:，。！？!?；;、()（）]+"#
    )

    private static func append(
        range: NSRange,
        url: URL?,
        to result: inout [(range: NSRange, url: URL?)]
    ) {
        guard range.location != NSNotFound, range.length > 1 else { return }
        guard !result.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else {
            return
        }
        result.append((range, url))
    }

    private struct BiliInlineTextRun {
        let range: NSRange
        let kind: Kind

        enum Kind {
            case mention(URL?)
            case link(URL)
            case directTokenLink(URL, String)
        }
    }
}

private final class BiliEmoteRenderCache {
    private let cache = NSCache<NSString, BiliEmoteRenderCacheEntry>()

    init() {
        cache.countLimit = BiliEmoteCacheBudget.renderCountLimit
        cache.totalCostLimit = BiliEmoteCacheBudget.renderCostLimit
    }

    func result(for key: String) -> BiliEmoteRenderResult? {
        cache.object(forKey: key as NSString)?.result
    }

    func set(_ result: BiliEmoteRenderResult, for key: String) {
        let entry = BiliEmoteRenderCacheEntry(result: result)
        cache.setObject(entry, forKey: key as NSString, cost: entry.memoryCost)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

private final class BiliEmoteRenderCacheEntry {
    let result: BiliEmoteRenderResult
    let memoryCost: Int

    init(result: BiliEmoteRenderResult) {
        self.result = result
        var attachmentImageCost = 0
        result.attributedString.enumerateAttribute(
            .attachment,
            in: NSRange(location: 0, length: result.attributedString.length)
        ) { value, _, _ in
            guard let attachment = value as? NSTextAttachment,
                  let image = attachment.image
            else { return }
            attachmentImageCost += image.memoryCost
        }
        memoryCost = BiliEmoteCacheBudget.renderCost(
            textLength: result.attributedString.length,
            attachmentImageCost: attachmentImageCost
        )
    }
}

nonisolated enum BiliEmoteCacheBudget {
    static let renderCountLimit = 240
    static let renderCostLimit = 24 * 1024 * 1024
    static let imageCountLimit = 160
    static let imageCostLimit = 16 * 1024 * 1024

    static func renderCost(textLength: Int, attachmentImageCost: Int) -> Int {
        let textCost = max(textLength, 1) * 32
        return max(textCost + max(attachmentImageCost, 0), 1)
    }
}

struct BiliEmoteRenderInput {
    let content: CommentContent?
    let inlineEmotes: [String: BiliInlineEmote]
    let plainText: String?
    let baseFont: UIFont
    let textColor: UIColor
    let accentColor: UIColor
    let linkColor: UIColor
    let expandTintColor: UIColor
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
        content: CommentContent?,
        inlineEmotes: [String: BiliInlineEmote],
        plainText: String? = nil,
        baseFont: UIFont,
        textColor: UIColor,
        accentColor: UIColor,
        linkColor: UIColor = BiliMentionTextRenderer.mentionColor,
        expandTintColor: UIColor? = nil,
        leadingName: String?,
        leadingNameColor: UIColor,
        leadingNameFont: UIFont?,
        showsLeadingUPBadge: Bool = false,
        emoteSize: CGFloat,
        lineLimit: Int?,
        lineSpacing: CGFloat,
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
        let resolvedTrimmed = (plainText ?? content?.message)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.trimmedMessage = resolvedTrimmed
        self.prefersCJKCharacterWrapping = resolvedTrimmed.prefersCharacterWrappingForCJKText
    }

    private var message: String {
        trimmedMessage
    }

    private var mentions: [BiliMention] {
        content?.mentions ?? []
    }

    private var topics: [String: CommentTopic] {
        content?.topics ?? [:]
    }

    private var vote: CommentVoteRef? {
        content?.vote
    }

    var cacheKey: String {
        let commentEmoteKey = (content?.emotes ?? [:])
            .map { "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.effectiveSizeScale)" }
            .sorted()
            .joined(separator: "|")
        let inlineEmoteKey = inlineEmotes
            .map { "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.width ?? 0)x\($0.value.height ?? 0):\($0.value.effectiveSizeScale)" }
            .sorted()
            .joined(separator: "|")
        let mentionKey = mentions
            .map { "\($0.text)=\($0.mid.map(String.init) ?? ""):\($0.url ?? "")" }
            .sorted()
            .joined(separator: "|")
        let topicKey = topics
            .map { "\($0.key)=\($0.value.link ?? "")" }
            .sorted()
            .joined(separator: "|")
        let voteKey = vote.map { "\($0.id):\($0.title)" } ?? ""
        return [
            message,
            commentEmoteKey,
            inlineEmoteKey,
            mentionKey,
            topicKey,
            voteKey,
            leadingName ?? "",
            showsLeadingUPBadge ? "up:\(accentColor.rgbaCacheKey)" : "no-up",
            baseFont.fontName,
            "\(baseFont.pointSize)",
            leadingNameFont?.fontName ?? "",
            "\(leadingNameFont?.pointSize ?? 0)",
            "\(textColor.rgbaCacheKey)",
            "\(linkColor.rgbaCacheKey)",
            "\(expandTintColor.rgbaCacheKey)",
            "\(leadingNameColor.rgbaCacheKey)",
            "\(emoteSize)",
            "\(lineLimit ?? -1)",
            "\(lineSpacing)",
            "\(timestampDurationLimitSeconds ?? -1)"
        ].joined(separator: "\u{1f}")
    }

    func render(baseCacheKey: String? = nil) -> BiliEmoteRenderResult {
        let result = NSMutableAttributedString(string: "")
        var missingImageURLs = [URL]()
        var containsBigEmote = false

        if let leadingName, !leadingName.isEmpty {
            let nameFont = leadingNameFont ?? emphasisFont
            if showsLeadingUPBadge {
                result.append(
                    attributedText(
                        leadingName,
                        color: leadingNameColor,
                        font: nameFont
                    )
                )
                result.append(
                    attributedText(
                        " ",
                        color: leadingNameColor,
                        font: nameFont
                    )
                )
                result.append(leadingUPBadgeAttachment(font: nameFont))
                result.append(
                    attributedText(
                        "：",
                        color: leadingNameColor,
                        font: nameFont
                    )
                )
            } else {
                result.append(
                    attributedText(
                        "\(leadingName)：",
                        color: leadingNameColor,
                        font: nameFont
                    )
                )
            }
        }

        let message = message.isEmpty ? " " : message

        if let emote = inlineEmotes[message] {
            result.append(emoteAttachment(
                for: message,
                emote: emote,
                previewItem: previewItem(for: message, commentEmote: nil, inlineEmote: emote),
                missingImageURLs: &missingImageURLs,
                containsBigEmote: &containsBigEmote
            ))
        } else {
            for span in styledSpans(message) {
                append(
                    span.text,
                    role: span.role,
                    to: result,
                    missingImageURLs: &missingImageURLs,
                    containsBigEmote: &containsBigEmote
                )
            }
        }

        result.addAttribute(
            .paragraphStyle,
            value: paragraphStyle(allowsBigEmoteExpansion: containsBigEmote),
            range: NSRange(location: 0, length: result.length)
        )
        let uniqueURLs = Array(Set(missingImageURLs))
        let resolvedBaseKey = baseCacheKey ?? cacheKey
        return BiliEmoteRenderResult(
            key: resolvedBaseKey + "|" + uniqueURLs.map(\.absoluteString).sorted().joined(separator: ","),
            attributedString: result,
            missingImageURLs: uniqueURLs
        )
    }

    private var emphasisFont: UIFont {
        UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
    }

    private func leadingUPBadgeAttachment(font: UIFont) -> NSAttributedString {
        let badgeSize = max(round(font.pointSize * 1.15), 13)
        let badgeCacheKey = "\(Int(badgeSize))|\(accentColor.rgbaCacheKey)" as NSString
        let image: UIImage
        if let cached = Self.upBadgeCache.object(forKey: badgeCacheKey) {
            image = cached
        } else if let asset = UIImage(named: "BilibiliUPBadge")?
            .withRenderingMode(.alwaysTemplate)
        {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: badgeSize, height: badgeSize))
            let rendered = renderer.image { _ in
                accentColor.set()
                asset.draw(in: CGRect(x: 0, y: 0, width: badgeSize, height: badgeSize))
            }
            Self.upBadgeCache.setObject(rendered, forKey: badgeCacheKey)
            image = rendered
        } else {
            let pillSize = CGSize(width: round(badgeSize * 1.35), height: badgeSize)
            let renderer = UIGraphicsImageRenderer(size: pillSize)
            let rendered = renderer.image { _ in
                let rect = CGRect(origin: .zero, size: pillSize)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 3)
                accentColor.withAlphaComponent(0.16).setFill()
                path.fill()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: max(round(badgeSize * 0.62), 8), weight: .bold),
                    .foregroundColor: accentColor,
                ]
                let label = "UP" as NSString
                let textSize = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(
                        x: (pillSize.width - textSize.width) / 2,
                        y: (pillSize.height - textSize.height) / 2
                    ),
                    withAttributes: attrs
                )
            }
            Self.upBadgeCache.setObject(rendered, forKey: badgeCacheKey)
            image = rendered
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        let verticalOffset = round((font.capHeight - image.size.height) / 2)
        attachment.bounds = CGRect(
            x: 0,
            y: verticalOffset,
            width: image.size.width,
            height: image.size.height
        )
        return NSAttributedString(attachment: attachment)
    }

    private func paragraphStyle(allowsBigEmoteExpansion: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        // Keep one line box for regular runs so spacing stays consistent;
        // release maximumLineHeight only when big (size >= 2) emotes are present.
        let lineHeight = baseFont.lineHeight + max(lineSpacing, 0)
        style.minimumLineHeight = lineHeight
        if !allowsBigEmoteExpansion {
            style.maximumLineHeight = lineHeight
        }
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = 0
        style.lineBreakMode = lineBreakMode
        style.lineBreakStrategy = lineBreakStrategy
        return style
    }

    var lineBreakMode: NSLineBreakMode {
        prefersCJKCharacterWrapping ? .byCharWrapping : .byWordWrapping
    }

    var lineBreakStrategy: NSParagraphStyle.LineBreakStrategy {
        prefersCJKCharacterWrapping ? [] : .standard
    }

    private func append(
        _ text: String,
        role: BiliEmoteTextRole,
        to result: NSMutableAttributedString,
        missingImageURLs: inout [URL],
        containsBigEmote: inout Bool
    ) {
        guard !text.isEmpty else { return }

        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let tokenRange = nextEmoteTokenRange(in: text, from: cursor)
            else {
                result.append(attributedText(String(text[cursor...]), role: role))
                break
            }

            result.append(attributedText(String(text[cursor..<tokenRange.lowerBound]), role: role))

            let token = String(text[tokenRange])
            if let resolved = resolvedEmote(for: token) {
                result.append(emoteAttachment(
                    for: token,
                    emote: resolved.inline,
                    previewItem: resolved.preview,
                    missingImageURLs: &missingImageURLs,
                    containsBigEmote: &containsBigEmote
                ))
            } else {
                result.append(attributedText(token, role: role))
            }
            cursor = tokenRange.upperBound
        }
    }

    private func nextEmoteTokenRange(
        in text: String,
        from start: String.Index
    ) -> Range<String.Index>? {
        let bracketTokenRange: Range<String.Index>? = {
            guard let open = text[start...].firstIndex(of: "["),
                  let close = text[open...].firstIndex(of: "]")
            else { return nil }
            return open..<text.index(after: close)
        }()

        let inlineTokenRange = inlineEmotes.keys
            .filter { !$0.isEmpty }
            .compactMap { token in
                text.range(of: token, options: .literal, range: start..<text.endIndex)
            }
            .min { lhs, rhs in
                if lhs.lowerBound == rhs.lowerBound {
                    return text.distance(from: lhs.lowerBound, to: lhs.upperBound)
                        > text.distance(from: rhs.lowerBound, to: rhs.upperBound)
                }
                return lhs.lowerBound < rhs.lowerBound
            }

        switch (bracketTokenRange, inlineTokenRange) {
        case let (bracket?, inline?):
            if bracket.lowerBound == inline.lowerBound {
                return text.distance(from: bracket.lowerBound, to: bracket.upperBound)
                    >= text.distance(from: inline.lowerBound, to: inline.upperBound)
                    ? bracket
                    : inline
            }
            return bracket.lowerBound < inline.lowerBound ? bracket : inline
        case let (bracket?, nil):
            return bracket
        case let (nil, inline?):
            return inline
        case (nil, nil):
            return nil
        }
    }

    private func attributedText(_ text: String, role: BiliEmoteTextRole) -> NSAttributedString {
        BiliMentionTextRenderer.inlineAttributedString(
            for: text,
            baseColor: color(for: role),
            font: font(for: role),
            mentions: mentions,
            timestampDurationLimitSeconds: timestampDurationLimitSeconds,
            topics: topics,
            vote: vote,
            linkColor: linkColor
        )
    }

    private func attributedText(_ text: String, color: UIColor, font: UIFont) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color
            ]
        )
    }

    private func emoteAttachment(
        for token: String,
        emote: BiliInlineEmote,
        previewItem: BiliEmotePreviewItem?,
        missingImageURLs: inout [URL],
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
        let verticalOffset: CGFloat = isBigEmote
            ? round((baseFont.capHeight - resolvedEmoteSize) / 2)
            : (baseFont.descender + max((fontEnvelopeHeight - resolvedEmoteSize) / 2, 0))
        let attachment = NSTextAttachment()
        if let image = BiliEmoteImageStore.shared.cachedImage(for: url) {
            attachment.image = image
        } else {
            attachment.image = BiliEmoteImageStore.shared.placeholderImage(size: resolvedEmoteSize)
            missingImageURLs.append(url)
        }
        let aspectRatio = CGFloat(
            max(emote.width ?? Double(emoteSize), 1) / max(emote.height ?? Double(emoteSize), 1)
        )
        let attachmentWidth = min(
            max(resolvedEmoteSize * aspectRatio, resolvedEmoteSize * 0.75),
            resolvedEmoteSize * 4
        )
        attachment.bounds = CGRect(
            x: 0,
            y: verticalOffset,
            width: attachmentWidth,
            height: resolvedEmoteSize
        )
        let result = NSMutableAttributedString(attachment: attachment)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: textColor
        ]
        if let previewItem {
            attributes[.biliEmotePreview] = previewItem
        }
        result.addAttributes(
            attributes,
            range: NSRange(location: 0, length: result.length)
        )
        return result
    }

    private func resolvedEmote(
        for token: String
    ) -> (inline: BiliInlineEmote, preview: BiliEmotePreviewItem?)? {
        if let inlineEmote = inlineEmotes[token] {
            return (
                inlineEmote,
                previewItem(for: token, commentEmote: nil, inlineEmote: inlineEmote)
            )
        }
        guard let commentEmote = content?.emote(for: token),
              let url = commentEmote.displayURL
        else { return nil }
        let inline = BiliInlineEmote(
            token: token,
            url: url,
            width: commentEmote.width.map(Double.init),
            height: commentEmote.height.map(Double.init),
            size: commentEmote.size,
            jumpURL: commentEmote.jumpURL,
            jumpTitle: commentEmote.jumpTitle
        )
        return (
            inline,
            previewItem(for: token, commentEmote: commentEmote, inlineEmote: inline)
        )
    }

    private func previewItem(
        for token: String,
        commentEmote: CommentEmote?,
        inlineEmote: BiliInlineEmote
    ) -> BiliEmotePreviewItem? {
        guard let urlString = inlineEmote.displayURL, let imageURL = URL(string: urlString) else {
            return nil
        }
        let animatedURL = commentEmote?.animatedPreviewURL.flatMap(URL.init(string:))
        let jumpURL = (commentEmote?.jumpURL ?? inlineEmote.jumpURL).flatMap {
            URL(string: $0.normalizedBiliURL())
        }
        return BiliEmotePreviewItem(
            token: token,
            imageURL: imageURL,
            animatedURL: animatedURL,
            jumpURL: jumpURL,
            jumpTitle: commentEmote?.jumpTitle ?? inlineEmote.jumpTitle,
            sizeScale: inlineEmote.effectiveSizeScale
        )
    }

    private func font(for role: BiliEmoteTextRole) -> UIFont {
        role == .accent ? emphasisFont : baseFont
    }

    private func color(for role: BiliEmoteTextRole) -> UIColor {
        role == .accent ? accentColor : textColor
    }

    private func styledSpans(_ message: String) -> [(text: String, role: BiliEmoteTextRole)] {
        guard let split = replyPrefixSplit(in: message) else {
            return [(message, .normal)]
        }
        return [
            ("回复 ", .normal),
            (split.target, .accent),
            (split.separator, .normal),
            (split.content, .normal)
        ].filter { !$0.text.isEmpty }
    }

    private func replyPrefixSplit(in message: String) -> (target: String, separator: String, content: String)? {
        let supportedVerbs = ["回复", "回覆", "回復"]
        guard let verb = supportedVerbs.first(where: { message.hasPrefix($0) }) else { return nil }

        var cursor = message.index(message.startIndex, offsetBy: verb.count)
        while cursor < message.endIndex, message[cursor].isWhitespace {
            cursor = message.index(after: cursor)
        }

        guard cursor < message.endIndex, message[cursor] == "@" else { return nil }
        guard let colon = message[cursor...].firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }

        let prefixEnd = message.index(after: colon)
        let target = String(message[cursor..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = String(message[colon..<prefixEnd])
        let content = String(message[prefixEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        return (target, separator, content)
    }
}

struct BiliEmoteRenderResult {
    let key: String
    let attributedString: NSAttributedString
    let missingImageURLs: [URL]
}

private enum BiliEmoteTextRole {
    case normal
    case accent
}

private struct IsOffscreenCommentHeightMeasurementKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isOffscreenCommentHeightMeasurement: Bool {
        get { self[IsOffscreenCommentHeightMeasurementKey.self] }
        set { self[IsOffscreenCommentHeightMeasurementKey.self] = newValue }
    }
}

extension UIColor {
    private static let biliLightTraits = UITraitCollection(userInterfaceStyle: .light)
    private static let biliDarkTraits = UITraitCollection(userInterfaceStyle: .dark)

    var rgbaCacheKey: String {
        let light = resolvedColor(with: Self.biliLightTraits).singleResolvedRGBAKey
        let dark = resolvedColor(with: Self.biliDarkTraits).singleResolvedRGBAKey
        return "\(light)/\(dark)"
    }

    private var singleResolvedRGBAKey: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        if getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            return "\(Int((red * 1000).rounded())),\(Int((green * 1000).rounded())),\(Int((blue * 1000).rounded())),\(Int((alpha * 1000).rounded()))"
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

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let cachedImage = cachedImage(for: url) {
            return cachedImage
        }

        if let image = await RemoteImageCache.shared.load(
            url: url,
            scale: 2,
            targetPixelSize: 132
        ) {
            cache.setObject(image, forKey: url as NSURL, cost: image.memoryCost)
            return image
        }

        return nil
    }

    func clear() {
        cache.removeAllObjects()
        placeholderCache.removeAllObjects()
    }

    func placeholderImage(size: CGFloat) -> UIImage {
        let key = NSNumber(value: Double(size))
        if let cachedImage = placeholderCache.object(forKey: key) {
            return cachedImage
        }

        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            UIColor.systemPink.withAlphaComponent(0.12).setFill()
            UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: size - 2, height: size - 2)).fill()
            UIColor.systemPink.withAlphaComponent(0.35).setStroke()
            UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: size - 2, height: size - 2)).stroke()
        }
        placeholderCache.setObject(image, forKey: key)
        return image
    }
}

enum BiliEmoteMemoryCache {
    @MainActor
    static func clear() {
        BiliAttributedEmoteLabel.clearRenderCache()
        BiliEmoteImageStore.shared.clear()
    }
}
