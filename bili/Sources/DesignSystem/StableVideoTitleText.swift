import SwiftUI
import UIKit

struct StableVideoTitleText: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    enum Style {
        case feedStory, feedHeadline, compactCard, related, homeCompact, homeHeadline
        var typographyRole: AppTypography.Role {
            switch self {
            case .feedStory, .feedHeadline: .feedVideoTitle
            case .compactCard: .compactVideoTitle
            case .related: .relatedVideoTitle
            case .homeCompact: .homeCardTitle
            case .homeHeadline: .homeSingleTitle
            }
        }
        var defaultLineSpacing: CGFloat {
            switch self {
            case .homeCompact, .homeHeadline: 1.5
            case .feedStory, .feedHeadline, .compactCard, .related: 0
            }
        }
        var textColorUI: UIColor {
            switch self {
            case .homeCompact, .homeHeadline: CommentPalette.bodyTextUI
            case .feedStory, .feedHeadline, .compactCard, .related: .label
            }
        }
        var uiFont: UIFont {
            switch self {
            case .feedStory, .feedHeadline: FeedTypography.titleUIFont
            case .compactCard:
                UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14.5, weight: .semibold))
            case .related:
                UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .medium))
            case .homeCompact: AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .large)
            case .homeHeadline: AppTypography.Role.homeSingleTitle.uiFont(contentSizeCategory: .large)
            }
        }
    }
    let title: String
    let typographyRole: AppTypography.Role
    let textColor: UIColor
    let lineLimit: Int?
    let preferredWidth: CGFloat?
    let lineSpacing: CGFloat
    init(_ title: String, style: Style, lineLimit: Int = 2, preferredWidth: CGFloat? = nil, lineSpacing: CGFloat? = nil)
    {
        self.title = title
        self.typographyRole = style.typographyRole
        self.textColor = style.textColorUI
        self.lineLimit = lineLimit
        self.preferredWidth = preferredWidth
        self.lineSpacing = lineSpacing ?? style.defaultLineSpacing
    }
    init(
        _ title: String,
        typographyRole: AppTypography.Role,
        textColor: UIColor = .label,
        lineLimit: Int? = 2,
        preferredWidth: CGFloat? = nil,
        lineSpacing: CGFloat = 0
    ) {
        self.title = title
        self.typographyRole = typographyRole
        self.textColor = textColor
        self.lineLimit = lineLimit
        self.preferredWidth = preferredWidth
        self.lineSpacing = lineSpacing
    }
    nonisolated static func lineBreakStrategy(for title: String) -> NSParagraphStyle.LineBreakStrategy {
        title.prefersCharacterWrappingForCJKText ? [] : .standard
    }
    nonisolated static func lineBreakMode(for lineLimit: Int?) -> NSLineBreakMode {
        lineLimit == nil ? .byWordWrapping : .byTruncatingTail
    }
    var body: some View {
        StableVideoTitleLabel(
            title: title, font: typographyRole.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory),
            textColor: textColor, colorScheme: colorScheme, lineLimit: lineLimit, lineSpacing: lineSpacing,
            preferredWidth: preferredWidth, adjustsFontForContentSizeCategory: true, allowsNaturalHeight: true
        ).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(title)
    }
    static func minimumTwoLineHeight(for style: Style, dynamicTypeSize: DynamicTypeSize, lineSpacing: CGFloat? = nil)
        -> CGFloat
    {
        let font = style.typographyRole.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
        return ceil(font.lineHeight * 2 + (lineSpacing ?? style.defaultLineSpacing))
    }
}

private struct StableVideoTitleLabel: UIViewRepresentable {
    let title: String
    let font: UIFont
    let textColor: UIColor
    let colorScheme: ColorScheme
    let lineLimit: Int?
    let lineSpacing: CGFloat
    let preferredWidth: CGFloat?
    let adjustsFontForContentSizeCategory, allowsNaturalHeight: Bool
    final class Coordinator {
        var lastSignature: Signature?
        var lastMeasuredWidth: CGFloat?
        func measuredWidth(proposedWidth: CGFloat?, preferredWidth: CGFloat?, boundsWidth: CGFloat) -> CGFloat? {
            if let preferred = validWidth(preferredWidth) {
                return ceil(max(preferred, validWidth(proposedWidth) ?? 0))
            }
            if let proposed = validWidth(proposedWidth) { return ceil(proposed) }
            if let bounds = validWidth(boundsWidth) { return ceil(bounds) }
            if let last = validWidth(lastMeasuredWidth) { return ceil(last) }
            return nil
        }
        private func validWidth(_ width: CGFloat?) -> CGFloat? {
            guard let width, width.isFinite, width > 1 else { return nil }
            return width
        }
    }
    struct Signature: Equatable {
        let title, fontName: String
        let pointSize: CGFloat
        let textColor: UIColor
        let isDarkMode: Bool
        let lineLimit: Int?
        let lineSpacing: CGFloat
        let preferredWidth: CGFloat?
        let adjustsFontForContentSizeCategory, allowsNaturalHeight: Bool
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = lineLimit ?? 0
        label.lineBreakMode = titleLineBreakMode
        label.lineBreakStrategy = titleLineBreakStrategy
        label.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        label.adjustsFontForContentSizeCategory = adjustsFontForContentSizeCategory
        label.allowsDefaultTighteningForTruncation = lineLimit != nil
        label.textAlignment = .natural
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        let isDarkMode = colorScheme == .dark
        let signature = Signature(
            title: title, fontName: font.fontName, pointSize: font.pointSize, textColor: textColor,
            isDarkMode: isDarkMode, lineLimit: lineLimit, lineSpacing: lineSpacing, preferredWidth: preferredWidth,
            adjustsFontForContentSizeCategory: adjustsFontForContentSizeCategory,
            allowsNaturalHeight: allowsNaturalHeight)
        guard context.coordinator.lastSignature != signature else { return }
        context.coordinator.lastSignature = signature
        let resolvedBreakMode = titleLineBreakMode
        let resolvedBreakStrategy = titleLineBreakStrategy
        label.overrideUserInterfaceStyle = isDarkMode ? .dark : .light
        label.numberOfLines = lineLimit ?? 0
        label.lineBreakMode = resolvedBreakMode
        label.lineBreakStrategy = resolvedBreakStrategy
        label.adjustsFontForContentSizeCategory = adjustsFontForContentSizeCategory
        label.allowsDefaultTighteningForTruncation = lineLimit != nil
        label.attributedText = NSAttributedString(
            string: title,
            attributes: [
                .font: font, .foregroundColor: textColor,
                .paragraphStyle: Self.cachedParagraphStyle(
                    lineBreakMode: resolvedBreakMode, lineBreakStrategy: resolvedBreakStrategy,
                    lineSpacing: lineSpacing),
            ])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard
            let width = context.coordinator.measuredWidth(
                proposedWidth: proposal.width, preferredWidth: preferredWidth, boundsWidth: uiView.bounds.width)
        else {
            context.coordinator.lastMeasuredWidth = nil
            uiView.preferredMaxLayoutWidth = 0
            return nil
        }
        context.coordinator.lastMeasuredWidth = width
        uiView.preferredMaxLayoutWidth = width
        let measured = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        if let lineLimit, !allowsNaturalHeight {
            let maxHeight = ceil(
                font.lineHeight * CGFloat(max(lineLimit, 1)) + lineSpacing * CGFloat(max(lineLimit - 1, 0)) + 2)
            return CGSize(width: width, height: min(ceil(measured.height), maxHeight))
        }
        return CGSize(width: width, height: ceil(measured.height))
    }
    private struct ParagraphStyleCacheKey: Hashable {
        let lineBreakModeRawValue: Int
        let lineBreakStrategyRawValue: UInt
        let lineSpacing: CGFloat
    }
    private static var paragraphStyleCache: [ParagraphStyleCacheKey: NSParagraphStyle] = [:]
    private static func cachedParagraphStyle(
        lineBreakMode: NSLineBreakMode, lineBreakStrategy: NSParagraphStyle.LineBreakStrategy, lineSpacing: CGFloat
    ) -> NSParagraphStyle {
        let key = ParagraphStyleCacheKey(
            lineBreakModeRawValue: lineBreakMode.rawValue, lineBreakStrategyRawValue: lineBreakStrategy.rawValue,
            lineSpacing: lineSpacing)
        if let cached = paragraphStyleCache[key] { return cached }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lineBreakMode
        style.alignment = .natural
        style.hyphenationFactor = 0
        style.lineBreakStrategy = lineBreakStrategy
        if lineSpacing > 0 { style.lineSpacing = lineSpacing }
        let immutable = style.copy() as? NSParagraphStyle ?? style
        paragraphStyleCache[key] = immutable
        return immutable
    }
    private var titleLineBreakMode: NSLineBreakMode {
        StableVideoTitleText.lineBreakMode(for: lineLimit)
    }
    private var titleLineBreakStrategy: NSParagraphStyle.LineBreakStrategy {
        StableVideoTitleText.lineBreakStrategy(for: title)
    }
}

extension String {
    var prefersCharacterWrappingForCJKText: Bool {
        unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
                0x2B740...0x2B81F, 0x2B820...0x2CEAF, 0x3040...0x309F, 0x30A0...0x30FF, 0xAC00...0xD7AF:
                true
            default: false
            }
        }
    }
}

enum InlineTextExpansion {
    static let link = URL(string: "bili-inline-action://expand")!
    static let title = "展开"
    private final class PreviewCacheEntry {
        let preview: NSAttributedString?
        init(_ preview: NSAttributedString?) { self.preview = preview }
    }
    private static let previewCache: NSCache<NSString, PreviewCacheEntry> = {
        let cache = NSCache<NSString, PreviewCacheEntry>()
        cache.countLimit = 400
        return cache
    }()
    static func clearCache() { previewCache.removeAllObjects() }
    static func preview(
        _ text: NSAttributedString, width: CGFloat, lineLimit: Int, tint: UIColor, cacheKey: String? = nil
    ) -> NSAttributedString? {
        guard text.length > 0, width > 1, width.isFinite, lineLimit > 0 else { return nil }
        if let cacheKey, let cached = previewCache.object(forKey: cacheKey as NSString) { return cached.preview }
        if fastFitsWithinLineLimit(text, width: width, lineLimit: lineLimit) {
            if let cacheKey { previewCache.setObject(PreviewCacheEntry(nil), forKey: cacheKey as NSString) }
            return nil
        }
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = lineLimit + 1
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        func lineEnd(after limit: Int) -> Int? {
            var count = 0
            var end: Int?
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, range, stop in
                count += 1
                if count == limit {
                    end = manager.characterIndexForGlyph(at: range.location)
                    stop.pointee = true
                }
            }
            return end
        }
        guard let initialEnd = lineEnd(after: lineLimit + 1), initialEnd > 0 else {
            if let cacheKey { previewCache.setObject(PreviewCacheEntry(nil), forKey: cacheKey as NSString) }
            return nil
        }
        let characters = text.string as NSString
        let suffix = NSMutableAttributedString(
            string: "… " + title, attributes: text.attributes(at: initialEnd - 1, effectiveRange: nil))
        let wholeSuffix = NSRange(location: 0, length: suffix.length)
        suffix.removeAttribute(.attachment, range: wholeSuffix)
        suffix.removeAttribute(.biliMentionURL, range: wholeSuffix)
        let actionRange = NSRange(location: 2, length: (title as NSString).length)
        suffix.addAttribute(.biliMentionURL, value: link, range: actionRange)
        suffix.addAttribute(.foregroundColor, value: tint, range: actionRange)
        var boundaries: [Int] = []
        boundaries.reserveCapacity(initialEnd)
        var cursor = 0
        while cursor < initialEnd {
            let seq = characters.rangeOfComposedCharacterSequence(at: cursor)
            let next = NSMaxRange(seq)
            if next <= initialEnd,
                !characters.substring(with: seq).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                boundaries.append(next)
            }
            cursor = max(next, cursor + 1)
        }
        var winningCandidate: NSAttributedString?
        var low = 0
        var high = boundaries.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let end = boundaries[mid]
            let candidate = NSMutableAttributedString(
                attributedString: text.attributedSubstring(from: NSRange(location: 0, length: end)))
            candidate.append(suffix)
            storage.setAttributedString(candidate)
            let glyphs = manager.glyphRange(
                forCharacterRange: NSRange(location: end, length: suffix.length), actualCharacterRange: nil)
            var line = NSRange()
            if lineEnd(after: lineLimit + 1) == nil, glyphs.location != NSNotFound, glyphs.length > 0 {
                manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
                if NSMaxRange(glyphs) <= NSMaxRange(line) {
                    winningCandidate = candidate
                    low = mid + 1
                    continue
                }
            }
            high = mid - 1
        }
        let resolved = winningCandidate ?? suffix
        if let cacheKey { previewCache.setObject(PreviewCacheEntry(resolved), forKey: cacheKey as NSString) }
        return resolved
    }
    private static func fastFitsWithinLineLimit(_ text: NSAttributedString, width: CGFloat, lineLimit: Int) -> Bool {
        var hasAttachment = false
        text.enumerateAttribute(
            .attachment, in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired
        ) { value, _, stop in
            if value != nil {
                hasAttachment = true
                stop.pointee = true
            }
        }
        guard !hasAttachment else { return false }
        var newlineCount = 0
        for scalar in text.string.unicodeScalars where scalar == "\n" || scalar == "\r" {
            newlineCount += 1
            if newlineCount >= lineLimit { return false }
        }
        let attrs = text.attributes(at: 0, effectiveRange: nil)
        let baseLineHeight = max(
            (attrs[.font] as? UIFont)?.lineHeight ?? 0,
            (attrs[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight ?? 0)
        guard baseLineHeight > 0 else { return false }
        let rect = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return rect.height <= baseLineHeight * CGFloat(lineLimit) + 0.5
    }
}
