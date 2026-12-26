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

final class StableTitleTextKitView: UIView {
    private(set) var text: String = ""
    private(set) var numberOfLines: Int = 0
    private(set) var lineBreakMode: NSLineBreakMode = .byTruncatingTail
    private(set) var lineBreakStrategy: NSParagraphStyle.LineBreakStrategy = []
    private(set) var resolvedForegroundColor: UIColor = .label
    private var font: UIFont = .preferredFont(forTextStyle: .headline)
    private var rawTextColor: UIColor = .label
    private var colorScheme: ColorScheme = .light
    private var lineSpacing: CGFloat = 0
    private var lastMeasuredWidth: CGFloat?
    private var lastMeasuredHeight: CGFloat?

    private let textStorage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let textContainer = NSTextContainer(size: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: StableTitleTextKitView, _) in
            view.refreshResolvedColorAndRedraw()
        }
    }

    func apply(
        title: String,
        font: UIFont,
        textColor: UIColor,
        colorScheme: ColorScheme,
        lineLimit: Int?,
        lineBreakMode: NSLineBreakMode,
        lineBreakStrategy: NSParagraphStyle.LineBreakStrategy,
        lineSpacing: CGFloat
    ) {
        self.text = title
        self.font = font
        self.rawTextColor = textColor
        self.colorScheme = colorScheme
        self.numberOfLines = lineLimit ?? 0
        self.lineBreakMode = lineBreakMode
        self.lineBreakStrategy = lineBreakStrategy
        self.lineSpacing = lineSpacing
        self.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        self.accessibilityLabel = title
        self.lastMeasuredWidth = nil
        self.lastMeasuredHeight = nil
        rebuildAttributedText()
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }

    override var intrinsicContentSize: CGSize {
        guard bounds.width > 1 else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        return measuredSize(fittingWidth: bounds.width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 1, lastMeasuredWidth != ceil(bounds.width) {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard textStorage.length > 0, bounds.width > 1 else { return }
        configureTextContainer(width: bounds.width)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: .zero)
    }

    func measuredSize(fittingWidth width: CGFloat) -> CGSize {
        let clampedWidth = max(ceil(width), 0)
        guard width.isFinite, width > 1, textStorage.length > 0 else {
            return CGSize(width: clampedWidth, height: 0)
        }
        if let cachedWidth = lastMeasuredWidth, let cachedHeight = lastMeasuredHeight, cachedWidth == clampedWidth {
            return CGSize(width: clampedWidth, height: cachedHeight)
        }
        configureTextContainer(width: clampedWidth)
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let measuredHeight = ceil(max(usedRect.height, 0))
        lastMeasuredWidth = clampedWidth
        lastMeasuredHeight = measuredHeight
        return CGSize(width: clampedWidth, height: measuredHeight)
    }

    func renderedLines(fittingWidth width: CGFloat) -> [String] {
        guard width.isFinite, width > 1, textStorage.length > 0 else { return [] }
        configureTextContainer(width: ceil(width))
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        let nsText = textStorage.string as NSString
        var lines: [String] = []
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, lineGlyphRange, _ in
            let charRange = self.layoutManager.characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
            if charRange.location != NSNotFound, NSMaxRange(charRange) <= nsText.length {
                lines.append(nsText.substring(with: charRange))
            }
        }
        return lines
    }

    func isTruncated(fittingWidth width: CGFloat) -> Bool {
        guard width.isFinite, width > 1, textStorage.length > 0 else { return false }
        configureTextContainer(width: ceil(width))
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        var truncated = false
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, lineGlyphRange, stop in
            let range = self.layoutManager.truncatedGlyphRange(inLineFragmentForGlyphAt: lineGlyphRange.location)
            if range.location != NSNotFound, range.length > 0 {
                truncated = true
                stop.pointee = true
            }
        }
        return truncated
    }

    private func configureTextContainer(width: CGFloat) {
        textContainer.size = CGSize(width: max(width, 0), height: .greatestFiniteMagnitude)
        textContainer.maximumNumberOfLines = numberOfLines
        textContainer.lineBreakMode = lineBreakMode
    }

    private func refreshResolvedColorAndRedraw() {
        let nextColor = resolveForegroundColor()
        guard nextColor != resolvedForegroundColor else { return }
        resolvedForegroundColor = nextColor
        if textStorage.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: nextColor, range: NSRange(location: 0, length: textStorage.length))
        }
        setNeedsDisplay()
    }

    private func resolveForegroundColor() -> UIColor {
        let targetStyle: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        let effectiveTraits = traitCollection.modifyingTraits { traits in
            traits.userInterfaceStyle = targetStyle
        }
        return rawTextColor.resolvedColor(with: effectiveTraits)
    }

    private func rebuildAttributedText() {
        let resolvedColor = resolveForegroundColor()
        resolvedForegroundColor = resolvedColor
        let paragraphStyle = Self.cachedParagraphStyle(
            lineBreakStrategy: lineBreakStrategy, lineSpacing: lineSpacing)
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: resolvedColor,
                .paragraphStyle: paragraphStyle,
            ]
        )
        textStorage.setAttributedString(attributed)
    }

    private struct ParagraphStyleCacheKey: Hashable {
        let lineBreakStrategyRawValue: UInt
        let lineSpacing: CGFloat
    }

    private static var paragraphStyleCache: [ParagraphStyleCacheKey: NSParagraphStyle] = [:]

    private static func cachedParagraphStyle(
        lineBreakStrategy: NSParagraphStyle.LineBreakStrategy,
        lineSpacing: CGFloat
    ) -> NSParagraphStyle {
        let key = ParagraphStyleCacheKey(
            lineBreakStrategyRawValue: lineBreakStrategy.rawValue,
            lineSpacing: lineSpacing
        )
        if let cached = paragraphStyleCache[key] { return cached }
        let style = NSMutableParagraphStyle()
        // TextKit 1 的段落断行模式必须保持 .byWordWrapping，尾部省略交由 textContainer.lineBreakMode 处理；
        // 若段落本身设为 .byTruncatingTail，NSLayoutManager 会在第一行就提前截断。
        style.lineBreakMode = .byWordWrapping
        style.alignment = .natural
        style.hyphenationFactor = 0
        style.lineBreakStrategy = lineBreakStrategy
        if lineSpacing > 0 { style.lineSpacing = lineSpacing }
        let immutable = style.copy() as? NSParagraphStyle ?? style
        paragraphStyleCache[key] = immutable
        return immutable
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
    func makeUIView(context: Context) -> StableTitleTextKitView {
        let view = StableTitleTextKitView()
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ view: StableTitleTextKitView, context: Context) {
        let isDarkMode = colorScheme == .dark
        let signature = Signature(
            title: title, fontName: font.fontName, pointSize: font.pointSize, textColor: textColor,
            isDarkMode: isDarkMode, lineLimit: lineLimit, lineSpacing: lineSpacing, preferredWidth: preferredWidth,
            adjustsFontForContentSizeCategory: adjustsFontForContentSizeCategory,
            allowsNaturalHeight: allowsNaturalHeight)
        guard context.coordinator.lastSignature != signature else { return }
        context.coordinator.lastSignature = signature
        view.apply(
            title: title,
            font: font,
            textColor: textColor,
            colorScheme: colorScheme,
            lineLimit: lineLimit,
            lineBreakMode: titleLineBreakMode,
            lineBreakStrategy: titleLineBreakStrategy,
            lineSpacing: lineSpacing
        )
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: StableTitleTextKitView, context: Context) -> CGSize? {
        guard
            let width = context.coordinator.measuredWidth(
                proposedWidth: proposal.width, preferredWidth: preferredWidth, boundsWidth: uiView.bounds.width)
        else {
            context.coordinator.lastMeasuredWidth = nil
            return nil
        }
        context.coordinator.lastMeasuredWidth = width
        let measured = uiView.measuredSize(fittingWidth: width)
        if let lineLimit, !allowsNaturalHeight {
            let maxHeight = ceil(
                font.lineHeight * CGFloat(max(lineLimit, 1)) + lineSpacing * CGFloat(max(lineLimit - 1, 0)) + 2)
            return CGSize(width: width, height: min(ceil(measured.height), maxHeight))
        }
        return CGSize(width: width, height: ceil(measured.height))
    }
    private var titleLineBreakMode: NSLineBreakMode {
        StableVideoTitleText.lineBreakMode(for: lineLimit)
    }
    private var titleLineBreakStrategy: NSParagraphStyle.LineBreakStrategy {
        StableVideoTitleText.lineBreakStrategy(for: title)
    }
}

nonisolated extension String {
    var prefersCharacterWrappingForCJKText: Bool {
        let utf8 = self.utf8
        let end = utf8.endIndex
        var idx = utf8.startIndex
        while idx < end {
            let b0 = utf8[idx]
            if b0 < 0x80 {
                utf8.formIndex(after: &idx)
                continue
            }
            if b0 < 0xE0 {
                // 2-byte UTF-8 (U+0080...U+07FF): never CJK
                utf8.formIndex(after: &idx)
                if idx < end { utf8.formIndex(after: &idx) }
                continue
            }
            if b0 < 0xF0 {
                // 3-byte UTF-8
                if b0 >= 0xE5 && b0 <= 0xE9 { return true } // U+5000...U+9FFF (most CJK hits immediately)
                if b0 == 0xEB || b0 == 0xEC { return true } // U+B000...U+CFFF (Hangul)
                let i1 = utf8.index(after: idx)
                guard i1 < end else { return false }
                let b1 = utf8[i1]
                let i2 = utf8.index(after: i1)
                guard i2 < end else { return false }
                let b2 = utf8[i2]
                switch b0 {
                case 0xE3:
                    // U+3040...U+30FF (b1 in 0x81...0x83) or U+3400...U+3FFF (b1 >= 0x90)
                    if (b1 >= 0x81 && b1 <= 0x83) || b1 >= 0x90 { return true }
                case 0xE4:
                    // U+4000...U+4DBF (b1 <= 0xB6) or U+4E00...U+4FFF (b1 >= 0xB8)
                    if b1 <= 0xB6 || b1 >= 0xB8 { return true }
                case 0xEA:
                    // U+AC00...U+AFFF (b1 >= 0xB0)
                    if b1 >= 0xB0 { return true }
                case 0xED:
                    // U+D000...U+D7AF
                    if b1 < 0x9E || (b1 == 0x9E && b2 <= 0xAF) { return true }
                case 0xEF:
                    // U+F900...U+FAFF
                    if b1 >= 0xA4 && b1 <= 0xAB { return true }
                default:
                    break
                }
                idx = utf8.index(after: i2)
                continue
            }
            // 4-byte UTF-8 (U+10000...U+10FFFF)
            let i1 = utf8.index(after: idx)
            guard i1 < end else { return false }
            let i2 = utf8.index(after: i1)
            guard i2 < end else { return false }
            let i3 = utf8.index(after: i2)
            guard i3 < end else { return false }
            if b0 == 0xF0 {
                let scalar =
                    (UInt32(b0 & 0x07) << 18) | (UInt32(utf8[i1] & 0x3F) << 12)
                    | (UInt32(utf8[i2] & 0x3F) << 6) | UInt32(utf8[i3] & 0x3F)
                switch scalar {
                case 0x20000...0x2A6DF, 0x2A700...0x2B73F, 0x2B740...0x2B81F, 0x2B820...0x2CEAF:
                    return true
                default:
                    break
                }
            }
            idx = utf8.index(after: i3)
        }
        return false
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
            if next <= initialEnd, !isWhitespaceSequence(seq, in: characters) {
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
    @inline(__always) private static func isWhitespaceSequence(_ seq: NSRange, in characters: NSString) -> Bool {
        if seq.length == 1 {
            let unit = characters.character(at: seq.location)
            if (unit >= 0x21 && unit <= 0x7E) || (unit >= 0x4E00 && unit <= 0x9FFF) { return false }
            if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0x0B || unit == 0x0C
                || unit == 0x00A0 || unit == 0x3000 || unit == 0x2028 || unit == 0x2029
            {
                return true
            }
            if let scalar = UnicodeScalar(unit) {
                return CharacterSet.whitespacesAndNewlines.contains(scalar)
            }
            return false
        }
        return characters.substring(with: seq).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static func fastFitsWithinLineLimit(_ text: NSAttributedString, width: CGFloat, lineLimit: Int) -> Bool {
        let rawString = text.string
        var newlineCount = 0
        var prev2: UInt8 = 0
        var prev1: UInt8 = 0
        for byte in rawString.utf8 {
            if byte == 0x0A || byte == 0x0D {
                newlineCount += 1
                if newlineCount >= lineLimit { return false }
            } else if byte == 0xBC, prev2 == 0xEF, prev1 == 0xBF {
                // U+FFFC (NSAttachmentCharacter): defer to TextKit layout
                return false
            }
            prev2 = prev1
            prev1 = byte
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
