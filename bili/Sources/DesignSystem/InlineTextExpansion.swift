import UIKit

enum InlineTextExpansion {
    static let link = URL(string: "bili-inline-action://expand")!
    static let title = "展开"

    private final class PreviewCacheEntry {
        let preview: NSAttributedString?
        init(_ preview: NSAttributedString?) {
            self.preview = preview
        }
    }

    private static let previewCache: NSCache<NSString, PreviewCacheEntry> = {
        let cache = NSCache<NSString, PreviewCacheEntry>()
        cache.countLimit = 400
        return cache
    }()

    static func clearCache() {
        previewCache.removeAllObjects()
    }

    static func preview(
        _ text: NSAttributedString,
        width: CGFloat,
        lineLimit: Int,
        tint: UIColor,
        cacheKey: String? = nil
    ) -> NSAttributedString? {
        guard text.length > 0, width > 1, width.isFinite, lineLimit > 0 else { return nil }

        if let cacheKey, let cached = previewCache.object(forKey: cacheKey as NSString) {
            return cached.preview
        }

        if fastFitsWithinLineLimit(text, width: width, lineLimit: lineLimit) {
            if let cacheKey {
                previewCache.setObject(PreviewCacheEntry(nil), forKey: cacheKey as NSString)
            }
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
            let glyphs = manager.glyphRange(for: container)
            var count = 0
            var end: Int?
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, range, stop in
                count += 1
                if count == limit {
                    end = manager.characterIndexForGlyph(at: range.location)
                    stop.pointee = true
                }
            }
            return end
        }

        guard let initialEnd = lineEnd(after: lineLimit + 1), initialEnd > 0 else {
            if let cacheKey {
                previewCache.setObject(PreviewCacheEntry(nil), forKey: cacheKey as NSString)
            }
            return nil
        }
        let characters = text.string as NSString
        let attributes = text.attributes(at: initialEnd - 1, effectiveRange: nil)
        let suffix = NSMutableAttributedString(string: "… " + title, attributes: attributes)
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
            if next <= initialEnd {
                let piece = characters.substring(with: seq)
                if !piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    boundaries.append(next)
                }
            }
            cursor = max(next, cursor + 1)
        }

        func candidateIfFits(end: Int) -> NSAttributedString? {
            let candidate = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: end)))
            candidate.append(suffix)
            storage.setAttributedString(candidate)
            guard lineEnd(after: lineLimit + 1) == nil else { return nil }
            let glyphs = manager.glyphRange(
                forCharacterRange: NSRange(location: end, length: suffix.length),
                actualCharacterRange: nil
            )
            guard glyphs.location != NSNotFound, glyphs.length > 0 else { return nil }
            var line = NSRange()
            manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
            guard NSMaxRange(glyphs) <= NSMaxRange(line) else { return nil }
            return candidate
        }

        var winningCandidate: NSAttributedString?
        var low = 0
        var high = boundaries.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let end = boundaries[mid]
            if let candidate = candidateIfFits(end: end) {
                winningCandidate = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let resolved = winningCandidate ?? suffix
        if let cacheKey {
            previewCache.setObject(PreviewCacheEntry(resolved), forKey: cacheKey as NSString)
        }
        return resolved
    }

    private static func fastFitsWithinLineLimit(
        _ text: NSAttributedString,
        width: CGFloat,
        lineLimit: Int
    ) -> Bool {
        var hasAttachment = false
        text.enumerateAttribute(
            .attachment,
            in: NSRange(location: 0, length: text.length),
            options: .longestEffectiveRangeNotRequired
        ) { value, _, stop in
            if value != nil {
                hasAttachment = true
                stop.pointee = true
            }
        }
        guard !hasAttachment else { return false }

        let string = text.string
        var newlineCount = 0
        for scalar in string.unicodeScalars where scalar == "\n" || scalar == "\r" {
            newlineCount += 1
            if newlineCount >= lineLimit {
                return false
            }
        }

        let attrs = text.attributes(at: 0, effectiveRange: nil)
        let font = attrs[.font] as? UIFont
        let paragraphStyle = attrs[.paragraphStyle] as? NSParagraphStyle
        let baseLineHeight = max(font?.lineHeight ?? 0, paragraphStyle?.minimumLineHeight ?? 0)
        guard baseLineHeight > 0 else { return false }

        let rect = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return rect.height <= baseLineHeight * CGFloat(lineLimit) + 0.5
    }
}
