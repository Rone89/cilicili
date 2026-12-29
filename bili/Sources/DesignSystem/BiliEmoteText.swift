import os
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
    @Entry var commentEmoteTapHandler: EnvironmentAction<BiliEmotePreviewItem>? = nil
    @Entry var isOffscreenCommentHeightMeasurement = false
}

nonisolated enum BiliCommentTimestampExtractor {
    struct Match: Hashable, Sendable {
        let range: NSRange
        let seconds: Int
        let normalizedLabel: String
    }
    static let linkScheme = "cilicili-comment-seek"
    @inline(__always) private static func isTimestampBoundary(_ unit: UInt16) -> Bool {
        (unit >= 0x30 && unit <= 0x39)
            || (unit >= 0x41 && unit <= 0x5A)
            || (unit >= 0x61 && unit <= 0x7A)
            || unit == 0x3A
            || unit == 0xFF1A
    }
    @inline(__always) private static func isASCIIDigit(_ unit: UInt16) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }
    @inline(__always) private static func isColon(_ unit: UInt16) -> Bool {
        unit == 0x3A || unit == 0xFF1A
    }
    @inline(__always) private static func formatPart(_ value: Int, digitCount: Int) -> String {
        if digitCount == 2, value < 10 { return "0\(value)" }
        return String(value)
    }
    static func matches(in text: String, maxDurationSeconds: Int) -> [Match] {
        guard maxDurationSeconds > 0, !text.isEmpty else { return [] }
        // Fast UTF-8 check: must contain ':' (0x3A) or full-width '：' (EF BC 9A) and at least one digit.
        var hasColonByte = false
        var hasDigitByte = false
        var prev2: UInt8 = 0
        var prev1: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x3A || (prev2 == 0xEF && prev1 == 0xBC && byte == 0x9A) {
                hasColonByte = true
            } else if byte >= 0x30 && byte <= 0x39 {
                hasDigitByte = true
            }
            if hasColonByte && hasDigitByte { break }
            prev2 = prev1
            prev1 = byte
        }
        guard hasColonByte && hasDigitByte else { return [] }

        let units = text.utf16
        let end = units.endIndex
        var results: [Match] = []
        var cursor = units.startIndex
        var offset = 0
        var prevUnit: UInt16?

        while cursor < end {
            let unit = units[cursor]
            if isASCIIDigit(unit), prevUnit.map({ !isTimestampBoundary($0) }) ?? true {
                let startOffset = offset
                var probe = cursor
                var probeOffset = offset

                // Part 1: 1–2 digits
                var part1 = Int(unit - 0x30)
                var len1 = 1
                probe = units.index(after: probe)
                probeOffset += 1
                if probe < end, isASCIIDigit(units[probe]) {
                    part1 = part1 * 10 + Int(units[probe] - 0x30)
                    len1 = 2
                    probe = units.index(after: probe)
                    probeOffset += 1
                }

                if probe < end, isColon(units[probe]) {
                    probe = units.index(after: probe)
                    probeOffset += 1
                    if probe < end, isASCIIDigit(units[probe]) {
                        // Part 2: 1–2 digits
                        var part2 = Int(units[probe] - 0x30)
                        var len2 = 1
                        probe = units.index(after: probe)
                        probeOffset += 1
                        if probe < end, isASCIIDigit(units[probe]) {
                            part2 = part2 * 10 + Int(units[probe] - 0x30)
                            len2 = 2
                            probe = units.index(after: probe)
                            probeOffset += 1
                        }

                        if probe < end, isColon(units[probe]) {
                            // 3-part H:MM:SS — part 3 must be exactly 2 digits followed by non-boundary
                            probe = units.index(after: probe)
                            probeOffset += 1
                            if probe < end, isASCIIDigit(units[probe]) {
                                let d3a = Int(units[probe] - 0x30)
                                probe = units.index(after: probe)
                                probeOffset += 1
                                if probe < end, isASCIIDigit(units[probe]) {
                                    let part3 = d3a * 10 + Int(units[probe] - 0x30)
                                    let afterUnit = units[probe]
                                    probe = units.index(after: probe)
                                    probeOffset += 1
                                    let boundaryOK = probe == end || !isTimestampBoundary(units[probe])
                                    if boundaryOK, part2 < 60, part3 < 60 {
                                        let totalSeconds = part1 * 3600 + part2 * 60 + part3
                                        if totalSeconds >= 0, totalSeconds <= maxDurationSeconds {
                                            let label =
                                                "\(formatPart(part1, digitCount: len1)):\(formatPart(part2, digitCount: len2)):\(formatPart(part3, digitCount: 2))"
                                            results.append(
                                                Match(
                                                    range: NSRange(
                                                        location: startOffset, length: probeOffset - startOffset),
                                                    seconds: totalSeconds, normalizedLabel: label))
                                            cursor = probe
                                            offset = probeOffset
                                            prevUnit = afterUnit
                                            continue
                                        }
                                    }
                                }
                            }
                        } else if len2 == 2 {
                            // 2-part M:SS — must be followed by non-boundary
                            let boundaryOK = probe == end || !isTimestampBoundary(units[probe])
                            if boundaryOK, part2 < 60 {
                                let totalSeconds = part1 * 60 + part2
                                if totalSeconds >= 0, totalSeconds <= maxDurationSeconds {
                                    let label =
                                        "\(formatPart(part1, digitCount: len1)):\(formatPart(part2, digitCount: 2))"
                                    let lastMatchedUnit = units[units.index(before: probe)]
                                    results.append(
                                        Match(
                                            range: NSRange(location: startOffset, length: probeOffset - startOffset),
                                            seconds: totalSeconds, normalizedLabel: label))
                                    cursor = probe
                                    offset = probeOffset
                                    prevUnit = lastMatchedUnit
                                    continue
                                }
                            }
                        }
                    }
                }
            }
            prevUnit = unit
            cursor = units.index(after: cursor)
            offset += 1
        }
        return results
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
            }, onEmoteTap: onEmoteTap ?? commentEmoteTapHandler?.closure, onNonLinkTap: onNonLinkTap, onExpand: onExpand
        ).frame(maxWidth: fillsAvailableWidth ? .infinity : nil, alignment: .leading)
    }
    static func normalizedActionURL(_ url: URL) -> URL {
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
    static func cachedAttributedString(for input: BiliEmoteRenderInput) -> NSAttributedString {
        cachedRenderResult(for: input).attributedString
    }
    static func cachedRenderResult(for input: BiliEmoteRenderInput) -> BiliEmoteRenderResult {
        let key = input.cacheKey
        if let cached = BiliAttributedEmoteLabel.sharedRenderCache.result(for: key) {
            return cached
        }
        let rendered = input.render(baseCacheKey: key)
        if rendered.missingImageURLs.isEmpty {
            BiliAttributedEmoteLabel.sharedRenderCache.set(rendered, for: key)
        }
        return rendered
    }
    static func cacheRenderResultIfComplete(_ result: BiliEmoteRenderResult, for baseKey: String) {
        if result.missingImageURLs.isEmpty {
            BiliAttributedEmoteLabel.sharedRenderCache.set(result, for: baseKey)
        }
    }
    static func cachedInlinePreview(
        _ source: BiliEmoteRenderResult, width: CGFloat, lineLimit: Int, tint: UIColor
    ) -> NSAttributedString? {
        let key = source.key + "|\(ceil(width))|\(lineLimit)|\(tint.rgbaCacheKey)"
        return InlineTextExpansion.preview(
            source.attributedString, width: ceil(width), lineLimit: lineLimit, tint: tint, cacheKey: key)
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
    fileprivate static let sharedRenderCache = BiliEmoteRenderCache()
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
    static func hasPotentialInteractiveTokens(in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let hints = InlineTextScanHints.scan(text)
        return hints.hasAt || hints.hasPotentialLink || hints.hasOpenBrace || hints.hasPotentialBiliID
    }
    private struct InlineTextScanHints {
        var hasAt = false
        var hasHash = false
        var hasOpenBrace = false
        var hasColonWithDigit = false
        var hasPotentialLink = false
        var hasPotentialBiliID = false

        static func scan(_ text: String) -> Self {
            var hints = Self()
            var hasColon = false
            var hasDigit = false
            var prev3: UInt8 = 0
            var prev2: UInt8 = 0
            var prev1: UInt8 = 0
            for byte in text.utf8 {
                switch byte {
                case 0x40: // '@'
                    hints.hasAt = true
                case 0x23: // '#'
                    hints.hasHash = true
                case 0x7B: // '{'
                    hints.hasOpenBrace = true
                case 0x2F: // '/'
                    hints.hasPotentialLink = true
                case 0x3A: // ':'
                    hasColon = true
                case 0x2E: // '.' -> check case-insensitive "www."
                    if (prev3 | 0x20) == 0x77, (prev2 | 0x20) == 0x77, (prev1 | 0x20) == 0x77 {
                        hints.hasPotentialLink = true
                    }
                case 0x30...0x39: // '0'...'9'
                    hasDigit = true
                    if !hints.hasPotentialBiliID {
                        if byte == 0x31, prev2 == 0x42, prev1 == 0x56 {
                            // "BV1"
                            hints.hasPotentialBiliID = true
                        } else {
                            let p2Lower = prev2 | 0x20
                            let p1Lower = prev1 | 0x20
                            if (p2Lower == 0x61 || p2Lower == 0x63) && p1Lower == 0x76 {
                                // "av<digit>" or "cv<digit>"
                                hints.hasPotentialBiliID = true
                            }
                        }
                    }
                case 0x9A: // full-width '：' (EF BC 9A)
                    if prev2 == 0xEF && prev1 == 0xBC { hasColon = true }
                default:
                    break
                }
                prev3 = prev2
                prev2 = prev1
                prev1 = byte
            }
            hints.hasColonWithDigit = hasColon && hasDigit
            return hints
        }
    }
    private static func inlineRuns(
        in text: String, mentions: [BiliMention], timestampDurationLimitSeconds: Int?, topics: [String: CommentTopic],
        vote: CommentVoteRef?
    ) -> [BiliInlineTextRun] {
        let hints = InlineTextScanHints.scan(text)
        let checksTopics = !topics.isEmpty && hints.hasHash
        let checksTimestamp = (timestampDurationLimitSeconds ?? 0) > 0 && hints.hasColonWithDigit
        let checksMentions = !mentions.isEmpty || hints.hasAt
        guard checksMentions || hints.hasPotentialLink || checksTopics || hints.hasOpenBrace
            || hints.hasPotentialBiliID || checksTimestamp
        else { return [] }

        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var runs: [BiliInlineTextRun] =
            checksMentions
            ? mentionRanges(
                in: text, nsText: nsText, fullRange: fullRange, mentions: mentions, hasAt: hints.hasAt
            ).map { BiliInlineTextRun(range: $0.range, kind: .mention($0.url)) }
            : []
        func appendIfDisjoint(_ range: NSRange, _ kind: BiliInlineTextRun.Kind) {
            guard !runs.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { return }
            runs.append(BiliInlineTextRun(range: range, kind: kind))
        }
        if hints.hasPotentialLink {
            for match in BiliTextLinkExtractor.matches(in: text) { appendIfDisjoint(match.range, .link(match.url)) }
        }
        if checksTopics {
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
        if hints.hasOpenBrace, let voteRegex = inlineVoteRegex, text.contains("{vote:") {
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
        if hints.hasPotentialBiliID, let regex = bareBiliIdentifierRegex {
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
        if checksTimestamp, let maxDuration = timestampDurationLimitSeconds {
            for match in BiliCommentTimestampExtractor.matches(in: text, maxDurationSeconds: maxDuration) {
                if let url = BiliCommentTimestampExtractor.linkURL(seconds: match.seconds, label: match.normalizedLabel)
                {
                    appendIfDisjoint(match.range, .timestamp(url, match.normalizedLabel))
                }
            }
        }
        guard runs.count > 1 else { return runs }
        return runs.sorted {
            $0.range.location == $1.range.location
                ? $0.range.length > $1.range.length : $0.range.location < $1.range.location
        }
    }
    private static func mentionRanges(
        in text: String, nsText: NSString, fullRange: NSRange, mentions: [BiliMention], hasAt: Bool
    ) -> [(range: NSRange, url: URL?)] {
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
        if hasAt, let regex = fallbackMentionRegex {
            for match in regex.matches(in: text, range: fullRange) { add(match.range, nil) }
        }
        guard result.count > 1 else { return result }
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
    static let renderCountLimit = 480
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
        let resolvedTrimmed = (plainText ?? content?.message)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.inlineEmotes = Self.filteredInlineEmotes(inlineEmotes, for: resolvedTrimmed)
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
        self.trimmedMessage = resolvedTrimmed
        self.prefersCJKCharacterWrapping = resolvedTrimmed.prefersCharacterWrappingForCJKText
    }
    private static func filteredInlineEmotes(
        _ inlineEmotes: [String: BiliInlineEmote], for text: String
    ) -> [String: BiliInlineEmote] {
        guard !inlineEmotes.isEmpty, text.utf8.contains(0x5B) else { return [:] }
        if let exact = inlineEmotes[text] {
            return [text: exact]
        }
        var matched: [String: BiliInlineEmote] = [:]
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let open = text[cursor...].firstIndex(of: "[") else { break }
            let searchStart = text.index(after: open)
            guard searchStart < text.endIndex, let close = text[searchStart...].firstIndex(of: "]") else { break }
            let effectiveOpen = text[searchStart..<close].lastIndex(of: "[") ?? open
            let tokenEnd = text.index(after: close)
            let token = String(text[effectiveOpen..<tokenEnd])
            if let emote = inlineEmotes[token] {
                matched[token] = emote
                cursor = tokenEnd
            } else {
                cursor = searchStart
            }
        }
        return matched
    }
    private var mentions: [BiliMention] { content?.mentions ?? [] }
    private var topics: [String: CommentTopic] { content?.topics ?? [:] }
    private var vote: CommentVoteRef? { content?.vote }
    var isSimplePlainText: Bool {
        (content?.emotes.isEmpty ?? true) && inlineEmotes.isEmpty && mentions.isEmpty && topics.isEmpty
            && vote == nil && leadingName == nil && !showsLeadingUPBadge
    }
    var cacheKey: String {
        let sep = "\u{1f}"
        let rawEmotes = content?.emotes
        let currentMentions = mentions
        let currentTopics = topics
        if isSimplePlainText {
            var result = String()
            result.reserveCapacity(trimmedMessage.utf8.count + 96)
            result.append("P")
            result.append(sep)
            result.append(trimmedMessage)
            result.append(sep)
            result.append(baseFont.fontName)
            result.append(sep)
            result.append(String(Double(baseFont.pointSize)))
            result.append(sep)
            result.append(textColor.rgbaCacheKey)
            result.append(sep)
            result.append(linkColor.rgbaCacheKey)
            result.append(sep)
            result.append(expandTintColor.rgbaCacheKey)
            result.append(sep)
            result.append(String(Double(emoteSize)))
            result.append(sep)
            result.append(String(lineLimit ?? -1))
            result.append(sep)
            result.append(String(Double(lineSpacing)))
            result.append(sep)
            result.append(String(timestampDurationLimitSeconds ?? -1))
            return result
        }
        var result = String()
        result.reserveCapacity(trimmedMessage.utf8.count + 162)
        result.append("R")
        result.append(sep)
        result.append(trimmedMessage)
        result.append(sep)
        if let rawEmotes, !rawEmotes.isEmpty {
            let sorted = rawEmotes.map {
                "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.effectiveSizeScale)"
            }.sorted()
            for (index, entry) in sorted.enumerated() {
                if index > 0 { result.append("|") }
                result.append(entry)
            }
        }
        result.append(sep)
        if !inlineEmotes.isEmpty {
            let sorted = inlineEmotes.map {
                "\($0.key)=\($0.value.displayURL ?? ""):\($0.value.width ?? 0)x\($0.value.height ?? 0):\($0.value.effectiveSizeScale)"
            }.sorted()
            for (index, entry) in sorted.enumerated() {
                if index > 0 { result.append("|") }
                result.append(entry)
            }
        }
        result.append(sep)
        if !currentMentions.isEmpty {
            let sorted = currentMentions.map {
                "\($0.text)=\($0.mid.map(String.init) ?? ""):\($0.url ?? "")"
            }.sorted()
            for (index, entry) in sorted.enumerated() {
                if index > 0 { result.append("|") }
                result.append(entry)
            }
        }
        result.append(sep)
        if !currentTopics.isEmpty {
            let sorted = currentTopics.map { "\($0.key)=\($0.value.link ?? "")" }.sorted()
            for (index, entry) in sorted.enumerated() {
                if index > 0 { result.append("|") }
                result.append(entry)
            }
        }
        result.append(sep)
        if let vote {
            result.append(String(vote.id))
            result.append(":")
            result.append(vote.title)
        }
        result.append(sep)
        if let leadingName { result.append(leadingName) }
        result.append(sep)
        if showsLeadingUPBadge {
            result.append("up:")
            result.append(accentColor.rgbaCacheKey)
        } else {
            result.append("no-up")
        }
        result.append(sep)
        result.append(baseFont.fontName)
        result.append(sep)
        result.append(String(Double(baseFont.pointSize)))
        result.append(sep)
        if let leadingNameFont {
            result.append(leadingNameFont.fontName)
            result.append(sep)
            result.append(String(Double(leadingNameFont.pointSize)))
        } else {
            result.append(sep)
            result.append("0.0")
        }
        result.append(sep)
        result.append(textColor.rgbaCacheKey)
        result.append(sep)
        result.append(linkColor.rgbaCacheKey)
        result.append(sep)
        result.append(expandTintColor.rgbaCacheKey)
        result.append(sep)
        result.append(leadingNameColor.rgbaCacheKey)
        result.append(sep)
        result.append(String(Double(emoteSize)))
        result.append(sep)
        result.append(String(lineLimit ?? -1))
        result.append(sep)
        result.append(String(Double(lineSpacing)))
        result.append(sep)
        result.append(String(timestampDurationLimitSeconds ?? -1))
        return result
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
        let hasCommentEmotes = content?.emotes.isEmpty == false
        if !hasCommentEmotes && inlineEmotes.isEmpty {
            result.append(attributedText(text, role: role))
            return
        }
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let tokenRange = nextEmoteTokenRange(in: text, from: cursor, hasCommentEmotes: hasCommentEmotes) else {
                result.append(attributedText(String(text[cursor...]), role: role))
                break
            }
            if cursor < tokenRange.lowerBound {
                result.append(attributedText(String(text[cursor..<tokenRange.lowerBound]), role: role))
            }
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
    private func nextEmoteTokenRange(
        in text: String, from start: String.Index, hasCommentEmotes: Bool
    ) -> Range<String.Index>? {
        let bracket: Range<String.Index>? =
            if hasCommentEmotes || !inlineEmotes.isEmpty,
                let open = text[start...].firstIndex(of: "["),
                let close = text[open...].firstIndex(of: "]")
            {
                open..<text.index(after: close)
            } else {
                nil
            }
        guard !inlineEmotes.isEmpty else { return bracket }
        var bestInline: Range<String.Index>?
        for key in inlineEmotes.keys where !key.isEmpty {
            guard let candidate = text.range(of: key, options: .literal, range: start..<text.endIndex) else { continue }
            if let current = bestInline {
                if candidate.lowerBound < current.lowerBound
                    || (candidate.lowerBound == current.lowerBound && candidate.upperBound > current.upperBound)
                {
                    bestInline = candidate
                }
            } else {
                bestInline = candidate
            }
        }
        switch (bracket, bestInline) {
        case (let b?, let i?):
            return b.lowerBound == i.lowerBound
                ? (b.upperBound >= i.upperBound ? b : i)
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
        guard message.utf8.first == 0xE5 else { return [(message, .normal)] }
        let verbCount: Int
        if message.hasPrefix("回复") || message.hasPrefix("回覆") || message.hasPrefix("回復") {
            verbCount = 2
        } else {
            return [(message, .normal)]
        }
        var cursor = message.index(message.startIndex, offsetBy: verbCount)
        while cursor < message.endIndex, message[cursor].isWhitespace { cursor = message.index(after: cursor) }
        guard cursor < message.endIndex, message[cursor] == "@",
            let colon = message[cursor...].firstIndex(where: { $0 == ":" || $0 == "：" })
        else { return [(message, .normal)] }
        let prefixEnd = message.index(after: colon)
        let target = String(message[cursor..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return [(message, .normal)] }
        let separator = String(message[colon..<prefixEnd])
        let rest = String(message[prefixEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        var spans: [(text: String, role: BiliEmoteTextRole)] = [("回复 ", .normal), (target, .accent), (separator, .normal)]
        if !rest.isEmpty { spans.append((rest, .normal)) }
        return spans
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
    private static let biliRGBAKeyStorage = OSAllocatedUnfairLock(initialState: [UIColor: String]())
    var rgbaCacheKey: String {
        if let cached = Self.biliRGBAKeyStorage.withLock({ $0[self] }) { return cached }
        let computed =
            "\(resolvedColor(with: Self.biliLightTraits).singleResolvedRGBAKey)/\(resolvedColor(with: Self.biliDarkTraits).singleResolvedRGBAKey)"
        Self.biliRGBAKeyStorage.withLock { storage in
            if storage.count >= 256 { storage.removeAll(keepingCapacity: true) }
            storage[self] = computed
        }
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
    private static func prepareForDisplay(_ image: UIImage) async -> UIImage {
        await image.byPreparingForDisplay() ?? image
    }
    func image(for url: URL) async -> UIImage? {
        if let cachedImage = cachedImage(for: url) { return cachedImage }
        let optimized = Self.optimizedEmoteURL(for: url)
        if let image = await RemoteImageCache.shared.load(url: optimized, scale: 2, targetPixelSize: 132) {
            let prepared = await Self.prepareForDisplay(image)
            cache.setObject(prepared, forKey: url as NSURL, cost: prepared.memoryCost)
            return prepared
        }
        if optimized != url,
            let fallback = await RemoteImageCache.shared.load(url: url, scale: 2, targetPixelSize: 132)
        {
            let prepared = await Self.prepareForDisplay(fallback)
            cache.setObject(prepared, forKey: url as NSURL, cost: prepared.memoryCost)
            return prepared
        }
        return nil
    }
    func prefetch(_ urls: [URL], maximumConcurrentLoads: Int = 6) async {
        var seen = Set<String>()
        var sources: [RemoteImageSource] = []
        var pendingPairs: [(original: URL, optimized: URL)] = []
        for url in urls {
            guard cachedImage(for: url) == nil else { continue }
            let identity = url.absoluteString.biliImageCacheIdentityURLString()
            guard seen.insert(identity).inserted else { continue }
            let optimized = Self.optimizedEmoteURL(for: url)
            sources.append(RemoteImageSource(url: optimized, fallbackURL: optimized == url ? nil : url))
            pendingPairs.append((original: url, optimized: optimized))
        }
        guard !sources.isEmpty else { return }
        await RemoteImageCache.shared.prefetch(
            sources, scale: 2, targetPixelSize: 132, maximumConcurrentLoads: maximumConcurrentLoads)
        for pair in pendingPairs {
            guard !Task.isCancelled else { return }
            guard cache.object(forKey: pair.original as NSURL) == nil else { continue }
            if let decoded = RemoteImageDecodedMemoryStore.shared.image(
                for: pair.optimized, scale: 2, targetPixelSize: 132)
                ?? (pair.optimized != pair.original
                    ? RemoteImageDecodedMemoryStore.shared.image(for: pair.original, scale: 2, targetPixelSize: 132)
                    : nil)
            {
                let prepared = await Self.prepareForDisplay(decoded)
                cache.setObject(prepared, forKey: pair.original as NSURL, cost: prepared.memoryCost)
            }
        }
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
