import Foundation
import zlib

// MARK: - Danmaku Settings & Models

struct DanmakuSettings: Codable, Equatable, Sendable {
    var loadFactor: Double
    var hidesInPortrait: Bool
    var danmakuKit: DanmakuKitRenderSettings
    nonisolated init(loadFactor: Double = 1.0, hidesInPortrait: Bool = false,
        danmakuKit: DanmakuKitRenderSettings = .default) {
        self.loadFactor = loadFactor
        self.hidesInPortrait = hidesInPortrait
        self.danmakuKit = danmakuKit
    }
    nonisolated init(fontScale: Double, opacity: Double, displayArea: DanmakuDisplayArea,
        fontWeight: DanmakuFontWeightOption, loadFactor: Double = 1.0, hidesInPortrait: Bool = false,
        allowsDanmakuOverlap: Bool = false, danmakuKit: DanmakuKitRenderSettings? = nil) {
        self.init(
            loadFactor: loadFactor, hidesInPortrait: hidesInPortrait, danmakuKit: danmakuKit
                ?? DanmakuKitRenderSettings(
                    displayArea: displayArea, allowsDanmakuOverlap: allowsDanmakuOverlap, fontScale: fontScale,
                    fontWeight: fontWeight, opacity: opacity))
    }
    private enum CodingKeys: String, CodingKey {
        case fontScale, opacity, displayArea, fontWeight, loadFactor, hidesInPortrait, allowsDanmakuOverlap
        case danmakuKit
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        loadFactor = try c.opt(.loadFactor) ?? 1.0
        hidesInPortrait = try c.opt(.hidesInPortrait) ?? false
        var kit = try c.opt(.danmakuKit) ?? DanmakuKitRenderSettings.default
        let kc = (try? c.superDecoder(forKey: .danmakuKit)).flatMap {
            try? $0.container(keyedBy: DanmakuKitRenderSettings.CodingKeys.self)
        }
        if kc?.contains(.displayArea) != true, let v: DanmakuDisplayArea = try c.opt(.displayArea) {
            kit.displayArea = v
        }
        if kc?.contains(.allowsDanmakuOverlap) != true, let v: Bool = try c.opt(.allowsDanmakuOverlap) {
            kit.allowsDanmakuOverlap = v
        }
        if kc?.contains(.fontScale) != true, let v: Double = try c.opt(.fontScale) { kit.fontScale = v }
        if kc?.contains(.fontWeight) != true, let v: DanmakuFontWeightOption = try c.opt(.fontWeight) {
            kit.fontWeight = v
        }
        if kc?.contains(.opacity) != true, let v: Double = try c.opt(.opacity) { kit.opacity = v }
        danmakuKit = kit
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(loadFactor, forKey: .loadFactor)
        try c.encode(hidesInPortrait, forKey: .hidesInPortrait)
        try c.encode(danmakuKit, forKey: .danmakuKit)
    }
    static let `default` = DanmakuSettings(loadFactor: 1.0, hidesInPortrait: false, danmakuKit: .default)
    nonisolated var normalized: DanmakuSettings {
        DanmakuSettings(loadFactor: min(max(loadFactor, 0.35), 1.0), hidesInPortrait: hidesInPortrait,
            danmakuKit: danmakuKit.normalized)
    }
}

nonisolated enum DanmakuFrameRateOption: Int, CaseIterable, Codable, Identifiable, Sendable {
    case auto = 0
    case fps60 = 60
    case fps90 = 90
    case fps120 = 120
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .auto: "跟随屏幕"
        case .fps60: "60 fps"
        case .fps90: "90 fps"
        case .fps120: "120 fps"
        }
    }
    static func resolve(_ raw: Int) -> DanmakuFrameRateOption {
        DanmakuFrameRateOption(rawValue: raw) ?? .fps60
    }
}

nonisolated struct DanmakuKitRenderSettings: Codable, Equatable, Sendable {
    static let minimumVisibleCount = 20
    static let maximumFiniteVisibleCount = 200
    static let unlimitedVisibleCountValue = 210
    static let defaultMaxVisibleCount = 80
    static let unlimitedProtectionCeiling = 450
    var displayArea: DanmakuDisplayArea
    var allowsDanmakuOverlap: Bool
    var fontScale: Double
    var fontWeight: DanmakuFontWeightOption
    var opacity, trackHeight, topPadding, bottomPadding: Double
    var enablesFloating, enablesTop, enablesBottom, blocksColorful: Bool
    var enablesSmartMask, mergesDuplicateDanmaku: Bool
    var preferredFrameRate: DanmakuFrameRateOption
    var maxVisibleCount: Int
    nonisolated init(displayArea: DanmakuDisplayArea = .topHalf, allowsDanmakuOverlap: Bool = false,
        fontScale: Double = 1.0, fontWeight: DanmakuFontWeightOption = .semibold, opacity: Double = 0.92,
        trackHeight: Double = 30, topPadding: Double = 0, bottomPadding: Double = 0, enablesFloating: Bool = true,
        enablesTop: Bool = true, enablesBottom: Bool = true, blocksColorful: Bool = false,
        enablesSmartMask: Bool = false, mergesDuplicateDanmaku: Bool = false,
        preferredFrameRate: DanmakuFrameRateOption = .fps60,
        maxVisibleCount: Int = DanmakuKitRenderSettings.defaultMaxVisibleCount) {
        self.displayArea = displayArea
        self.allowsDanmakuOverlap = allowsDanmakuOverlap
        self.fontScale = fontScale
        self.fontWeight = fontWeight
        self.opacity = opacity
        self.trackHeight = trackHeight
        self.topPadding = topPadding
        self.bottomPadding = bottomPadding
        self.enablesFloating = enablesFloating
        self.enablesTop = enablesTop
        self.enablesBottom = enablesBottom
        self.blocksColorful = blocksColorful
        self.enablesSmartMask = enablesSmartMask
        self.mergesDuplicateDanmaku = mergesDuplicateDanmaku
        self.preferredFrameRate = preferredFrameRate
        self.maxVisibleCount = maxVisibleCount
    }
    enum CodingKeys: String, CodingKey {
        case displayArea, allowsDanmakuOverlap, fontScale, fontWeight, opacity, trackHeight, topPadding, bottomPadding
        case enablesFloating, enablesTop, enablesBottom, blocksColorful
        case enablesSmartMask, mergesDuplicateDanmaku, preferredFrameRate
        case maxVisibleCount
    }
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(displayArea: try c.opt(.displayArea) ?? .topHalf,
            allowsDanmakuOverlap: try c.opt(.allowsDanmakuOverlap) ?? false, fontScale: try c.opt(.fontScale) ?? 1.0,
            fontWeight: try c.opt(.fontWeight) ?? .semibold, opacity: try c.opt(.opacity) ?? 0.92,
            trackHeight: try c.opt(.trackHeight) ?? 30, topPadding: try c.opt(.topPadding) ?? 0,
            bottomPadding: try c.opt(.bottomPadding) ?? 0, enablesFloating: try c.opt(.enablesFloating) ?? true,
            enablesTop: try c.opt(.enablesTop) ?? true, enablesBottom: try c.opt(.enablesBottom) ?? true,
            blocksColorful: try c.opt(.blocksColorful) ?? false,
            enablesSmartMask: try c.opt(.enablesSmartMask) ?? false,
            mergesDuplicateDanmaku: try c.opt(.mergesDuplicateDanmaku) ?? false,
            preferredFrameRate: try c.opt(.preferredFrameRate) ?? .fps60,
            maxVisibleCount: try c.opt(.maxVisibleCount) ?? Self.defaultMaxVisibleCount)
    }
    nonisolated static let `default` = DanmakuKitRenderSettings()
    nonisolated static func clampedMaxVisibleCount(_ value: Int) -> Int {
        value >= unlimitedVisibleCountValue
            ? unlimitedVisibleCountValue : min(max(value, minimumVisibleCount), maximumFiniteVisibleCount)
    }
    nonisolated var normalizedMaxVisibleCount: Int { Self.clampedMaxVisibleCount(maxVisibleCount) }
    nonisolated var isUnlimitedVisibleCount: Bool { normalizedMaxVisibleCount >= Self.unlimitedVisibleCountValue }
    nonisolated var maxVisibleCountTitle: String { isUnlimitedVisibleCount ? "不限" : "\(normalizedMaxVisibleCount) 条" }
    nonisolated var summaryDescription: String {
        "当前使用 \(displayArea.title)，上限 \(maxVisibleCountTitle)，字号 \(Int((fontScale * 100).rounded()))%，不透明度 \(Int((opacity * 100).rounded()))%\(blocksColorful ? "，已屏蔽彩色" : "")。"
    }
    nonisolated var normalized: DanmakuKitRenderSettings {
        func clamp(_ v: Double, fallback: Double, _ lo: Double, _ hi: Double) -> Double {
            min(max(v.isFinite ? v : fallback, lo), hi)
        }
        return DanmakuKitRenderSettings(displayArea: displayArea.normalized,
            allowsDanmakuOverlap: allowsDanmakuOverlap, fontScale: clamp(fontScale, fallback: 1.0, 0.7, 1.45),
            fontWeight: fontWeight, opacity: clamp(opacity, fallback: 0.92, 0.25, 1.0),
            trackHeight: clamp(trackHeight, fallback: 30, 22, 60), topPadding: clamp(topPadding, fallback: 0, 0, 100),
            bottomPadding: clamp(bottomPadding, fallback: 0, 0, 100), enablesFloating: enablesFloating,
            enablesTop: enablesTop, enablesBottom: enablesBottom, blocksColorful: blocksColorful,
            enablesSmartMask: enablesSmartMask, mergesDuplicateDanmaku: mergesDuplicateDanmaku,
            preferredFrameRate: preferredFrameRate, maxVisibleCount: normalizedMaxVisibleCount)
    }
}

nonisolated struct BiliInlineEmote: Hashable, Sendable {
    let token, url: String
    let width, height: Double?
    let size: Int?
    let jumpURL, jumpTitle: String?
    init(token: String, url: String, width: Double? = nil, height: Double? = nil, size: Int? = nil,
        jumpURL: String? = nil, jumpTitle: String? = nil) {
        self.token = token
        self.url = url
        self.width = width
        self.height = height
        self.size = size
        self.jumpURL = jumpURL
        self.jumpTitle = jumpTitle
    }
    var displayURL: String? { url.normalizedBiliURL() }
    var effectiveSizeScale: Int { max(size ?? 1, 1) }
}

nonisolated struct DanmakuDisplayArea: Codable, Equatable, Hashable, Identifiable, Sendable {
    let fraction: Double
    init(fraction: Double) { self.fraction = min(max(fraction.isFinite ? fraction : 0.5, 0.1), 1.0) }
    static let topQuarter = DanmakuDisplayArea(fraction: 0.25)
    static let topHalf = DanmakuDisplayArea(fraction: 0.5)
    static let topThreeQuarters = DanmakuDisplayArea(fraction: 0.75)
    static let center = DanmakuDisplayArea(fraction: 0.5)
    static let full = DanmakuDisplayArea(fraction: 1.0)
    var id: Int { Int((fraction * 100).rounded()) }
    var title: String { "\(id)%" }
    nonisolated var normalized: DanmakuDisplayArea { self }
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let fraction = try? container.decode(Double.self) {
            self.init(fraction: fraction)
            return
        }
        let legacyValue = try container.decode(String.self)
        let fraction: Double
        switch legacyValue {
        case "topQuarter": fraction = 0.25
        case "topHalf", "center": fraction = 0.5
        case "topThreeQuarters": fraction = 0.75
        case "full": fraction = 1.0
        default:
            guard let decoded = Double(legacyValue) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Unknown danmaku display area: \(legacyValue)")
            }
            fraction = decoded
        }
        self.init(fraction: fraction)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fraction)
    }
}

nonisolated enum DanmakuFontWeightOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case light, regular, medium, semibold, bold, heavy, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: "细体"
        case .regular: "常规"
        case .medium: "中等"
        case .semibold: "中粗"
        case .bold: "粗体"
        case .heavy: "重体"
        case .black: "特粗"
        }
    }
}

nonisolated enum DanmakuSendMode: Int, Codable, CaseIterable, Identifiable, Sendable {
    case scroll = 1
    case top = 5
    case bottom = 4
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .scroll: "滚动"
        case .top: "顶部"
        case .bottom: "底部"
        }
    }
}

nonisolated enum DanmakuSendFontSize: Int, Codable, CaseIterable, Identifiable, Sendable {
    case small = 18
    case standard = 25
    var id: Int { rawValue }
    var title: String { self == .small ? "小" : "标准" }
}

nonisolated struct DanmakuSendStylePreference: Codable, Equatable, Sendable {
    static let maxMessageLength = 100
    static let defaultColorRGB: UInt32 = 0xFF_FF_FF
    static let presetColors: [UInt32] = [0xFF_FF_FF, 0xFE_03_02, 0xFF_72_04, 0xFF_AA_02, 0xFF_D3_02, 0xFF_FF_00,
        0xA0_EE_00, 0x00_CD_00, 0x01_98_99, 0x42_66_BE, 0x89_D5_FF, 0xCC_02_73, 0x22_22_22, 0x9B_9B_9B]
    var mode: DanmakuSendMode
    var fontSize: DanmakuSendFontSize
    var colorRGB: UInt32
    var isVIPColorful: Bool
    static let `default` = DanmakuSendStylePreference(
        mode: .scroll, fontSize: .standard, colorRGB: defaultColorRGB, isVIPColorful: false)
    nonisolated init(mode: DanmakuSendMode = .scroll, fontSize: DanmakuSendFontSize = .standard,
        colorRGB: UInt32 = defaultColorRGB, isVIPColorful: Bool = false) {
        self.mode = mode
        self.fontSize = fontSize
        self.colorRGB = colorRGB & 0xFF_FF_FF
        self.isVIPColorful = isVIPColorful
    }
    nonisolated var normalized: DanmakuSendStylePreference {
        DanmakuSendStylePreference(
            mode: mode, fontSize: fontSize, colorRGB: colorRGB & 0xFF_FF_FF, isVIPColorful: isVIPColorful)
    }
}

nonisolated struct DanmakuItem: Identifiable, Hashable, Sendable {
    static let vipGradualColorType = 60_001
    let id: String
    let time: TimeInterval
    let mode: Int
    let fontSize: Double
    let color: UInt32
    let colorful: Int
    let text: String
    let senderName: String?
    let inlineEmotes: [String: BiliInlineEmote]
    let isSelfSent: Bool
    let mergedCount: Int
    init(id: String, time: TimeInterval, mode: Int, fontSize: Double, color: UInt32, colorful: Int = 0, text: String,
        senderName: String? = nil, inlineEmotes: [String: BiliInlineEmote] = [:], isSelfSent: Bool = false,
        mergedCount: Int = 1) {
        self.id = id
        self.time = time
        self.mode = mode
        self.fontSize = fontSize
        self.color = color
        self.colorful = colorful
        self.text = text
        self.senderName = senderName
        self.inlineEmotes = inlineEmotes
        self.isSelfSent = isSelfSent
        self.mergedCount = max(1, mergedCount)
    }
    nonisolated var displayText: String { mergedCount > 1 ? "\(text) ×\(mergedCount)" : text }
    nonisolated func withMergedCount(_ count: Int) -> DanmakuItem {
        DanmakuItem(
            id: id, time: time, mode: mode, fontSize: fontSize, color: color, colorful: colorful, text: text,
            senderName: senderName, inlineEmotes: inlineEmotes, isSelfSent: isSelfSent, mergedCount: max(1, count))
    }
    nonisolated var isVIPGradientColorful: Bool { colorful == Self.vipGradualColorType }
    nonisolated var isColorful: Bool {
        colorful != 0 || (color & 0xFF_FF_FF) != DanmakuSendStylePreference.defaultColorRGB
    }
    nonisolated var isScrolling: Bool { (1...3).contains(mode) }
    nonisolated var isBottomAnchored: Bool { mode == 4 }
    nonisolated var isTopAnchored: Bool { mode == 5 }
    nonisolated var isSupported: Bool { (1...5).contains(mode) }
}

nonisolated enum DanmakuDuplicateMerger {
    static let defaultWindowSeconds: TimeInterval = 12.0

    @inline(__always)
    private static func isTrailingPunctuation(_ ch: Character) -> Bool {
        switch ch {
        case "!", "！", "?", "？", "~", "～", ".", "。", ",", "，", "…", " ":
            return true
        default:
            return false
        }
    }

    static func normalizedMergeKey(for text: String) -> String {
        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start].isWhitespace { start = text.index(after: start) }
        while end > start {
            let prev = text.index(before: end)
            if text[prev].isWhitespace { end = prev } else { break }
        }
        guard start < end else { return "" }
        var coreEnd = end
        while coreEnd > start {
            let prev = text.index(before: coreEnd)
            if isTrailingPunctuation(text[prev]) { coreEnd = prev } else { break }
        }
        let slice = coreEnd > start ? text[start..<coreEnd] : text[start..<end]
        let hasASCIIUpper = slice.utf8.contains { $0 >= 0x41 && $0 <= 0x5A }
        let normalizedSource: Substring = hasASCIIUpper ? Substring(slice.lowercased()) : slice
        if let firstByte = normalizedSource.utf8.first, firstByte == 0x36 || firstByte == 0x32,
            normalizedSource.utf8.count >= 3
        {
            var isAllSixes = (firstByte == 0x36)
            var isTwoThrees = (firstByte == 0x32)
            var idx = normalizedSource.utf8.startIndex
            normalizedSource.utf8.formIndex(after: &idx)
            while idx < normalizedSource.utf8.endIndex && (isAllSixes || isTwoThrees) {
                let b = normalizedSource.utf8[idx]
                if b != 0x36 { isAllSixes = false }
                if b != 0x33 { isTwoThrees = false }
                normalizedSource.utf8.formIndex(after: &idx)
            }
            if isAllSixes { return "666" }
            if isTwoThrees { return "233" }
        }
        // Single-pass check: avoid building a new string when no collapsing or whitespace normalization is needed.
        var needsTransform = false
        var lastChar: Character?
        var repeatCount = 0
        for ch in normalizedSource {
            if ch.isWhitespace {
                if ch != " " || lastChar == " " {
                    needsTransform = true
                    break
                }
                lastChar = " "
                repeatCount = 1
            } else if ch == lastChar {
                repeatCount += 1
                if !ch.isNumber, repeatCount > 3 {
                    needsTransform = true
                    break
                }
            } else {
                lastChar = ch
                repeatCount = 1
            }
        }
        if !needsTransform { return String(normalizedSource) }
        var collapsed = ""
        collapsed.reserveCapacity(normalizedSource.utf8.count)
        lastChar = nil
        repeatCount = 0
        for ch in normalizedSource {
            let normalizedCh: Character = ch.isWhitespace ? " " : ch
            if normalizedCh == lastChar {
                repeatCount += 1
                if normalizedCh == " " { continue }
                if !normalizedCh.isNumber, repeatCount > 3 { continue }
            } else {
                lastChar = normalizedCh
                repeatCount = 1
            }
            collapsed.append(normalizedCh)
        }
        return collapsed
    }

    private enum ModeBucket: Hashable { case scroll, top, bottom }
    private struct ClusterKey: Hashable {
        let mode: ModeBucket
        let normalizedText: String
    }

    private static func cachedNormalizedKey(for text: String, cache: inout [String: String]) -> String {
        if let existing = cache[text] { return existing }
        let computed = normalizedMergeKey(for: text)
        cache[text] = computed
        return computed
    }

    static func merge(_ items: [DanmakuItem], windowSeconds: TimeInterval = defaultWindowSeconds) -> [DanmakuItem] {
        guard items.count > 1 else { return items }
        let window = max(0.5, windowSeconds)
        var output: [DanmakuItem] = []
        output.reserveCapacity(items.count)
        var activeClusterIndexByKey: [ClusterKey: Int] = [:]
        activeClusterIndexByKey.reserveCapacity(min(items.count, 256))
        var keyCache: [String: String] = [:]
        keyCache.reserveCapacity(min(items.count, 256))

        for item in items {
            if item.isSelfSent {
                output.append(item)
                continue
            }
            let keyText = cachedNormalizedKey(for: item.text, cache: &keyCache)
            guard !keyText.isEmpty else {
                output.append(item)
                continue
            }
            let bucket: ModeBucket = item.isTopAnchored ? .top : (item.isBottomAnchored ? .bottom : .scroll)
            let clusterKey = ClusterKey(mode: bucket, normalizedText: keyText)
            if let existingIndex = activeClusterIndexByKey[clusterKey] {
                let existing = output[existingIndex]
                if item.time - existing.time <= window, item.time >= existing.time - 0.001 {
                    output[existingIndex] = existing.withMergedCount(existing.mergedCount + max(1, item.mergedCount))
                    continue
                }
            }
            activeClusterIndexByKey[clusterKey] = output.count
            output.append(item)
        }
        return output
    }

    static func mergeAppendingTail(
        existingMerged: [DanmakuItem],
        tail: ArraySlice<DanmakuItem>,
        windowSeconds: TimeInterval = defaultWindowSeconds
    ) -> [DanmakuItem] {
        guard !tail.isEmpty else { return existingMerged }
        guard !existingMerged.isEmpty else { return merge(Array(tail), windowSeconds: windowSeconds) }
        let window = max(0.5, windowSeconds)
        let firstTailTime = tail.first!.time
        let seedCutoff = firstTailTime - window - 0.001
        var low = 0
        var high = existingMerged.count
        while low < high {
            let mid = (low + high) / 2
            if existingMerged[mid].time < seedCutoff { low = mid + 1 } else { high = mid }
        }
        let seedStart = low
        var output = existingMerged
        output.reserveCapacity(existingMerged.count + tail.count)
        var activeClusterIndexByKey: [ClusterKey: Int] = [:]
        activeClusterIndexByKey.reserveCapacity(min((output.count - seedStart) + tail.count, 256))
        var keyCache: [String: String] = [:]
        keyCache.reserveCapacity(min((output.count - seedStart) + tail.count, 256))

        for idx in seedStart..<output.count {
            let existing = output[idx]
            if existing.isSelfSent { continue }
            let keyText = cachedNormalizedKey(for: existing.text, cache: &keyCache)
            guard !keyText.isEmpty else { continue }
            let bucket: ModeBucket = existing.isTopAnchored ? .top : (existing.isBottomAnchored ? .bottom : .scroll)
            activeClusterIndexByKey[ClusterKey(mode: bucket, normalizedText: keyText)] = idx
        }

        for item in tail {
            if item.isSelfSent {
                output.append(item)
                continue
            }
            let keyText = cachedNormalizedKey(for: item.text, cache: &keyCache)
            guard !keyText.isEmpty else {
                output.append(item)
                continue
            }
            let bucket: ModeBucket = item.isTopAnchored ? .top : (item.isBottomAnchored ? .bottom : .scroll)
            let clusterKey = ClusterKey(mode: bucket, normalizedText: keyText)
            if let existingIndex = activeClusterIndexByKey[clusterKey] {
                let existing = output[existingIndex]
                if item.time - existing.time <= window, item.time >= existing.time - 0.001 {
                    output[existingIndex] = existing.withMergedCount(existing.mergedCount + max(1, item.mergedCount))
                    continue
                }
            }
            activeClusterIndexByKey[clusterKey] = output.count
            output.append(item)
        }
        return output
    }
}

// MARK: - Danmaku XML & Protobuf Parsers

nonisolated final class DanmakuXMLParser: NSObject, XMLParserDelegate {
    private let cid, maxItems: Int
    private var items: [DanmakuItem] = []
    private var currentAttributes: [String: String]?
    private var currentText = ""
    private var elementIndex = 0
    private var parseError: Error?
    init(cid: Int, maxItems: Int = 6_000) {
        self.cid = cid
        self.maxItems = maxItems
    }
    func parse(data: Data) throws -> [DanmakuItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else { throw parser.parserError ?? parseError ?? BiliAPIError.emptyData }
        return items
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard elementName == "d", items.count < maxItems else { return }
        currentAttributes = attributeDict
        currentText = ""
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentAttributes != nil { currentText += string }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?) {
        guard elementName == "d", let attributes = currentAttributes else { return }
        defer {
            currentAttributes = nil
            currentText = ""
        }
        guard items.count < maxItems, let parameter = attributes["p"],
            let item = Self.makeItem(cid: cid, elementIndex: elementIndex, parameter: parameter, text: currentText)
        else {
            elementIndex += 1
            return
        }
        elementIndex += 1
        if item.isSupported { items.append(item) }
    }
    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { self.parseError = parseError }
    private static func makeItem(cid: Int, elementIndex: Int, parameter: String, text: String) -> DanmakuItem? {
        let parts = parameter.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count >= 4, let time = TimeInterval(String(parts[0])), let mode = Int(String(parts[1])),
            let trimmedText = text.trimmedNil
        else { return nil }
        let id = (parts.count > 7 && !parts[7].isEmpty) ? "\(cid)-\(parts[7])-\(elementIndex)" : "\(cid)-\(elementIndex)"
        return DanmakuItem(id: id, time: max(0, time), mode: mode, fontSize: Double(String(parts[2])) ?? 25,
            color: UInt32(String(parts[3])) ?? 0xFF_FF_FF, text: trimmedText)
    }
}

nonisolated struct DanmakuSegmentParseResult: Sendable {
    let items: [DanmakuItem]
    let state: Int
    var isClosedByOwner: Bool { state == 1 }
}

private nonisolated struct DanmakuProtoBufferCursor {
    let base: UnsafePointer<UInt8>
    var index: Int
    let endIndex: Int
    var isAtEnd: Bool { index >= endIndex }
    mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64 {
            guard index < endIndex else { throw BiliAPIError.emptyData }
            let byte = base[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw BiliAPIError.emptyData
    }
    mutating func readLengthDelimitedRange() throws -> Range<Int> {
        let rawLength = try readVarint()
        guard rawLength <= UInt64(Int.max) else { throw BiliAPIError.emptyData }
        let length = Int(rawLength)
        guard length >= 0, index + length <= endIndex else { throw BiliAPIError.emptyData }
        let range = index..<(index + length)
        index += length
        return range
    }
    mutating func skipField(wire: BiliProtoWire) throws {
        switch wire {
        case .varint: _ = try readVarint()
        case .fixed64: try skip(8)
        case .lengthDelimited:
            let rawLength = try readVarint()
            guard rawLength <= UInt64(Int.max) else { throw BiliAPIError.emptyData }
            try skip(Int(rawLength))
        case .fixed32: try skip(4)
        }
    }
    private mutating func skip(_ count: Int) throws {
        guard count >= 0, index + count <= endIndex else { throw BiliAPIError.emptyData }
        index += count
    }
}

nonisolated struct DanmakuSegmentProtobufParser {
    private let cid, segmentIndex, maxItems: Int
    init(cid: Int, segmentIndex: Int, maxItems: Int = 6_000) {
        self.cid = cid
        self.segmentIndex = segmentIndex
        self.maxItems = maxItems
    }
    func parse(data: Data) throws -> [DanmakuItem] { try parseResult(data: data).items }
    func parseResult(data: Data) throws -> DanmakuSegmentParseResult {
        guard !data.isEmpty else { return DanmakuSegmentParseResult(items: [], state: 0) }
        do {
            return try data.withUnsafeBytes { rawBuffer -> DanmakuSegmentParseResult in
                guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return DanmakuSegmentParseResult(items: [], state: 0)
                }
                var cursor = DanmakuProtoBufferCursor(base: base, index: 0, endIndex: rawBuffer.count)
                var items = [DanmakuItem]()
                var state = 0
                var elementIndex = 0
                let idPrefix = "\(cid)-seg\(segmentIndex)-"
                items.reserveCapacity(min(maxItems, 1_200))
                while !cursor.isAtEnd {
                    let rawKey = try cursor.readVarint()
                    let fieldNumber = Int(rawKey >> 3)
                    guard let wire = BiliProtoWire(rawValue: Int(rawKey & 0x7)) else { throw BiliAPIError.emptyData }
                    if fieldNumber == 1, wire == .lengthDelimited {
                        if items.count < maxItems {
                            let range = try cursor.readLengthDelimitedRange()
                            if let item = try parseElement(
                                base: base, range: range, idPrefix: idPrefix, elementIndex: elementIndex) {
                                items.append(item)
                            }
                            elementIndex += 1
                        } else { try cursor.skipField(wire: wire) }
                    } else if fieldNumber == 2, wire == .varint {
                        state = Int(try cursor.readVarint())
                    } else { try cursor.skipField(wire: wire) }
                }
                return DanmakuSegmentParseResult(items: items, state: state)
            }
        } catch { throw BiliAPIError.emptyData }
    }
    private func parseElement(
        base: UnsafePointer<UInt8>, range: Range<Int>, idPrefix: String, elementIndex: Int
    ) throws -> DanmakuItem? {
        var cursor = DanmakuProtoBufferCursor(base: base, index: range.lowerBound, endIndex: range.upperBound)
        var numericID, progressMilliseconds: UInt64?
        var idStringRange: Range<Int>?
        var contentRange: Range<Int>?
        var mode = 1
        var fontSize = 25.0
        var color: UInt32 = 0xFF_FF_FF
        var colorful = 0
        while !cursor.isAtEnd {
            let rawKey = try cursor.readVarint()
            let fieldNumber = Int(rawKey >> 3)
            guard let wire = BiliProtoWire(rawValue: Int(rawKey & 0x7)) else { throw BiliAPIError.emptyData }
            switch (fieldNumber, wire) {
            case (1, .varint): numericID = try cursor.readVarint()
            case (2, .varint): progressMilliseconds = try cursor.readVarint()
            case (3, .varint): mode = Int(try cursor.readVarint())
            case (4, .varint): fontSize = Double(try cursor.readVarint())
            case (5, .varint): color = UInt32(truncatingIfNeeded: try cursor.readVarint())
            case (7, .lengthDelimited): contentRange = try cursor.readLengthDelimitedRange()
            case (12, .lengthDelimited): idStringRange = try cursor.readLengthDelimitedRange()
            case (24, .varint): colorful = Int(try cursor.readVarint())
            default: try cursor.skipField(wire: wire)
            }
        }
        guard (1...5).contains(mode), let progressMilliseconds, let contentRange, !contentRange.isEmpty else {
            return nil
        }
        let content = String(
            decoding: UnsafeBufferPointer(start: base.advanced(by: contentRange.lowerBound), count: contentRange.count),
            as: UTF8.self)
        guard let text = Self.trimWhitespaceZeroBridge(content) else { return nil }
        let idString = idStringRange.flatMap { range -> String? in
            guard !range.isEmpty else { return nil }
            let decoded = String(
                decoding: UnsafeBufferPointer(start: base.advanced(by: range.lowerBound), count: range.count),
                as: UTF8.self)
            return decoded.isEmpty ? nil : decoded
        }
        let suffix = idString ?? numericID.map(String.init) ?? String(elementIndex)
        return DanmakuItem(
            id: idPrefix + suffix, time: TimeInterval(progressMilliseconds) / 1000, mode: mode,
            fontSize: fontSize, color: color, colorful: colorful, text: text)
    }
    static func trimWhitespaceZeroBridge(_ value: String) -> String? {
        var start = value.startIndex
        var end = value.endIndex
        while start < end, value[start].isWhitespace { start = value.index(after: start) }
        while end > start {
            let prev = value.index(before: end)
            if value[prev].isWhitespace { end = prev } else { break }
        }
        guard start < end else { return nil }
        if start == value.startIndex && end == value.endIndex { return value }
        return String(value[start..<end])
    }
}

// MARK: - Protobuf Wire Primitives & Listener Playlist Codec

nonisolated enum BiliProtoWire: Int {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5
}

nonisolated struct BiliProtoWriter {
    private(set) var data = Data()
    mutating func appendVarint(field: Int, value: UInt64) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.varint.rawValue))
        appendRawVarint(value)
    }
    mutating func appendDouble(field: Int, value: Double) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.fixed64.rawValue))
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    mutating func appendString(field: Int, value: String) { appendMessage(field: field, data: Data(value.utf8)) }
    mutating func appendMessage(field: Int, data: Data) {
        appendRawVarint(UInt64(field << 3) | UInt64(BiliProtoWire.lengthDelimited.rawValue))
        appendRawVarint(UInt64(data.count))
        self.data.append(data)
    }
    mutating func appendMessage(field: Int, build: (inout BiliProtoWriter) -> Void) {
        var nested = BiliProtoWriter()
        build(&nested)
        appendMessage(field: field, data: nested.data)
    }
    private mutating func appendRawVarint(_ value: UInt64) {
        var value = value
        while value >= 0x80 {
            data.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        data.append(UInt8(value))
    }
}

nonisolated struct BiliProtoReader {
    private let storage: Data
    private var index: Data.Index
    private let endIndex: Data.Index
    init(data: Data) {
        self.storage = data
        self.index = data.startIndex
        self.endIndex = data.endIndex
    }
    init(bytes: [UInt8]) {
        self.storage = Data(bytes)
        self.index = 0
        self.endIndex = bytes.count
    }
    init(bytes: [UInt8], range: Range<Int>) {
        self.storage = Data(bytes[range])
        self.index = 0
        self.endIndex = range.count
    }
    private init(storage: Data, range: Range<Data.Index>) {
        self.storage = storage
        self.index = range.lowerBound
        self.endIndex = range.upperBound
    }
    var isAtEnd: Bool { index >= endIndex }
    mutating func readKey() throws -> (field: Int, wire: BiliProtoWire) {
        let rawKey = try readVarint()
        guard let wire = BiliProtoWire(rawValue: Int(rawKey & 0x7)), Int(rawKey >> 3) > 0 else {
            throw BiliListenerPlaylistError.invalidResponse
        }
        return (Int(rawKey >> 3), wire)
    }
    mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64 {
            guard index < endIndex else { throw BiliListenerPlaylistError.invalidResponse }
            let byte = storage[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw BiliListenerPlaylistError.invalidResponse
    }
    mutating func readLengthDelimitedRange() throws -> Range<Data.Index> {
        let rawLength = try readVarint()
        guard rawLength <= UInt64(endIndex - index) else { throw BiliListenerPlaylistError.invalidResponse }
        let length = Int(rawLength)
        let range = index..<(index + length)
        index += length
        return range
    }
    mutating func readSubmessage() throws -> BiliProtoReader {
        BiliProtoReader(storage: storage, range: try readLengthDelimitedRange())
    }
    mutating func readLengthDelimited() throws -> [UInt8] { Array(storage[try readLengthDelimitedRange()]) }
    mutating func readString() throws -> String {
        String(decoding: storage[try readLengthDelimitedRange()], as: UTF8.self)
    }
    mutating func readFixed64() throws -> UInt64 {
        guard endIndex - index >= 8 else { throw BiliListenerPlaylistError.invalidResponse }
        var result: UInt64 = 0
        for offset in 0..<8 { result |= UInt64(storage[index + offset]) << UInt64(offset * 8) }
        index += 8
        return result
    }
    mutating func readDouble() throws -> Double { Double(bitPattern: try readFixed64()) }
    mutating func skipField(wire: BiliProtoWire) throws {
        switch wire {
        case .varint: _ = try readVarint()
        case .fixed64: try skip(8)
        case .lengthDelimited:
            let rawLength = try readVarint()
            guard rawLength <= UInt64(endIndex - index) else { throw BiliListenerPlaylistError.invalidResponse }
            try skip(Int(rawLength))
        case .fixed32: try skip(4)
        }
    }
    private mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= endIndex - index else { throw BiliListenerPlaylistError.invalidResponse }
        index += count
    }
}

nonisolated enum VideoListenPlaylistSortOrder: String, CaseIterable, Identifiable, Sendable {
    case normal, reverse, random
    var id: String { rawValue }
    private var meta: (title: String, icon: String, val: UInt64) {
        switch self {
        case .normal: ("正序", "arrow.down", 1)
        case .reverse: ("倒序", "arrow.up", 2)
        case .random: ("随机", "shuffle", 3)
        }
    }
    var title: String { meta.title }
    var systemImage: String { meta.icon }
    var listenerValue: UInt64 { meta.val }
}

nonisolated struct BiliListenerPlaylistPage: Equatable, Sendable {
    let videos: [VideoItem]
    let totalCount: Int?
    let previousToken, nextToken: String?
    let reachedStart, reachedEnd: Bool
}

nonisolated enum BiliListenerPlaylistError: LocalizedError, Equatable {
    case invalidAnchor, missingAccessKey, emptyPlaylist, invalidResponse, decompressionFailed
    case invalidHTTPStatus(Int)
    case grpcStatus(Int, String?)
    var errorDescription: String? {
        switch self {
        case .invalidAnchor: return "当前视频缺少官方播放列表所需的信息"
        case .missingAccessKey: return "当前播放账号没有可用的 App 登录凭据"
        case .invalidHTTPStatus(let status): return "官方听视频接口 HTTP \(status)"
        case .grpcStatus(let status, let message):
            let detail = message?.trimmedNil
            return detail.map { "官方听视频接口 gRPC \(status)：\($0)" } ?? "官方听视频接口 gRPC \(status)"
        case .emptyPlaylist: return "官方听视频接口没有返回其他可播放内容"
        case .invalidResponse: return "官方听视频接口返回了无法识别的数据"
        case .decompressionFailed: return "官方听视频接口返回的数据解压失败"
        }
    }
    var diagnosticReason: String {
        switch self {
        case .invalidAnchor: "invalidAnchor"
        case .missingAccessKey: "missingAccessKey"
        case .invalidHTTPStatus(let status): "http\(status)"
        case .grpcStatus(let status, _): "grpc\(status)"
        case .emptyPlaylist: "emptyPlaylist"
        case .invalidResponse: "invalidResponse"
        case .decompressionFailed: "decompressionFailed"
        }
    }
}

nonisolated enum BiliListenerPlaylistCodec {
    static let endpointPath = "/bilibili.app.listener.v1.Listener/Playlist"
    static func encodeRequest(aid: Int, cid: Int?, cursor: String?, sortOrder: VideoListenPlaylistSortOrder,
        pageSize: Int = 20) throws -> Data {
        guard aid > 0 else { throw BiliListenerPlaylistError.invalidAnchor }
        let normalizedCursor = cursor?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isInitialRequest = normalizedCursor?.isEmpty != false
        if isInitialRequest, (cid ?? 0) <= 0 { throw BiliListenerPlaylistError.invalidAnchor }
        var request = BiliProtoWriter()
        if isInitialRequest { request.appendVarint(field: 1, value: 5) }
        request.appendVarint(field: 2, value: UInt64(aid))
        if isInitialRequest, let cid, cid > 0 {
            request.appendMessage(field: 3) { anchor in
                anchor.appendVarint(field: 1, value: 1)
                anchor.appendVarint(field: 3, value: UInt64(aid))
                anchor.appendVarint(field: 4, value: UInt64(cid))
            }
        }
        request.appendMessage(field: 5) { playerArgs in
            playerArgs.appendVarint(field: 1, value: 80)
            playerArgs.appendVarint(field: 3, value: 4_048)
            playerArgs.appendVarint(field: 4, value: 2)
            playerArgs.appendVarint(field: 5, value: 1)
        }
        request.appendMessage(field: 7) { $0.appendVarint(field: 1, value: sortOrder.listenerValue) }
        request.appendMessage(field: 8) { pagination in
            pagination.appendVarint(field: 1, value: UInt64(max(pageSize, 1)))
            if let normalizedCursor, !normalizedCursor.isEmpty {
                pagination.appendString(field: 2, value: normalizedCursor)
            }
        }
        return request.data
    }
    static func decodeResponse(_ data: Data) throws -> BiliListenerPlaylistPage {
        var reader = BiliProtoReader(data: data)
        var totalCount: Int?
        var reachedStart = false
        var reachedEnd = false
        var items = [BiliListenerDetailItem]()
        var previous: String?
        var next: String?
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .varint): totalCount = Int(clamping: try reader.readVarint())
            case (2, .varint): reachedStart = try reader.readVarint() != 0
            case (3, .varint): reachedEnd = try reader.readVarint() != 0
            case (4, .lengthDelimited): items.append(try decodeDetailItem(reader.readSubmessage()))
            case (7, .lengthDelimited):
                var pag = try reader.readSubmessage()
                while !pag.isAtEnd {
                    let pk = try pag.readKey()
                    switch (pk.field, pk.wire) {
                    case (1, .lengthDelimited): next = try pag.readString()
                    case (2, .lengthDelimited): previous = try pag.readString()
                    default: try pag.skipField(wire: pk.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return BiliListenerPlaylistPage(videos: items.compactMap(\.videoItem), totalCount: totalCount,
            previousToken: reachedStart ? nil : previous?.trimmedNil, nextToken: reachedEnd ? nil : next?.trimmedNil,
            reachedStart: reachedStart, reachedEnd: reachedEnd)
    }
    static func frame(_ message: Data) -> Data {
        var framed = Data([0])
        var beLen = UInt32(clamping: message.count).bigEndian
        withUnsafeBytes(of: &beLen) { framed.append(contentsOf: $0) }
        framed.append(message)
        return framed
    }
    static func unframe(_ data: Data) throws -> Data {
        let count = data.count
        guard count >= 5 else { throw BiliListenerPlaylistError.invalidResponse }
        let frameHeader: (compressed: UInt8, startOffset: Int, endOffset: Int)? = try data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            var index = 0
            while index + 5 <= count {
                let compressed = bytes[index]
                let length = Int(bytes[index + 1]) << 24 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 8
                    | Int(bytes[index + 4])
                let payloadStart = index + 5
                guard length >= 0, length <= count - payloadStart else {
                    throw BiliListenerPlaylistError.invalidResponse
                }
                let payloadEnd = payloadStart + length
                if length > 0 { return (compressed, payloadStart, payloadEnd) }
                index = payloadEnd
            }
            return nil
        }
        guard let (compressed, startOffset, endOffset) = frameHeader else {
            throw BiliListenerPlaylistError.invalidResponse
        }
        let base = data.startIndex
        let payload = data[(base + startOffset)..<(base + endOffset)]
        switch compressed {
        case 0: return payload
        case 1: return try inflateGZIP(payload)
        default: throw BiliListenerPlaylistError.invalidResponse
        }
    }
    static func grpcHeaders(accessKey: String, buvid: String, networkClass: PlaybackEnvironment.NetworkClass,
        traceID: String) -> [String: String] {
        let profile = BiliAppSigner.Profile.androidHD
        let sessionID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        let build = UInt64(profile.build) ?? 2_001_100
        let resolvedBuvid = buvid.isEmpty ? "11111111111111111111111111111111" : buvid
        var device = BiliProtoWriter()
        device.appendVarint(field: 1, value: 5)
        device.appendVarint(field: 2, value: build)
        for (f, v) in [(3, resolvedBuvid), (4, profile.mobiApp), (5, profile.platform), (6, "android"),
            (7, profile.channel), (8, "android"), (9, "android"), (10, "15"), (13, profile.appVersion)] {
            device.appendString(field: f, value: v)
        }
        var network = BiliProtoWriter()
        network.appendVarint(field: 1,
            value: networkClass == .wifi ? 1 : ((networkClass == .cellular || networkClass == .constrained) ? 2 : 0))
        var localeID = BiliProtoWriter()
        localeID.appendString(field: 1, value: "zh")
        localeID.appendString(field: 2, value: "Hans")
        localeID.appendString(field: 3, value: "CN")
        var locale = BiliProtoWriter()
        locale.appendMessage(field: 1, data: localeID.data)
        locale.appendMessage(field: 2, data: localeID.data)
        locale.appendString(field: 4, value: "Asia/Shanghai")
        var fawkes = BiliProtoWriter()
        fawkes.appendString(field: 1, value: profile.mobiApp)
        fawkes.appendString(field: 2, value: "prod")
        fawkes.appendString(field: 3, value: sessionID)
        var metadata = BiliProtoWriter()
        if !accessKey.isEmpty { metadata.appendString(field: 1, value: accessKey) }
        metadata.appendString(field: 2, value: profile.mobiApp)
        metadata.appendString(field: 3, value: "android")
        metadata.appendVarint(field: 4, value: build)
        metadata.appendString(field: 5, value: profile.channel)
        metadata.appendString(field: 6, value: resolvedBuvid)
        metadata.appendString(field: 7, value: profile.platform)
        var headers: [String: String] = ["Accept": "application/grpc", "Content-Type": "application/grpc",
            "grpc-encoding": "gzip", "grpc-accept-encoding": "gzip,identity", "gzip-accept-encoding": "gzip,identity",
            "grpc-timeout": "15S", "buvid": resolvedBuvid, "bili-http-engine": "cronet", "x-bili-gaia-vtoken": "",
            "x-bili-aurora-zone": "", "x-bili-trace-id": traceID, "x-bili-exps-bin": "",
            "x-bili-device-bin": device.data.base64EncodedString(),
            "x-bili-network-bin": network.data.base64EncodedString(),
            "x-bili-locale-bin": locale.data.base64EncodedString(),
            "x-bili-fawkes-req-bin": fawkes.data.base64EncodedString(),
            "x-bili-metadata-bin": metadata.data.base64EncodedString()]
        if !accessKey.isEmpty { headers["authorization"] = "identify_v1 \(accessKey)" }
        return headers
    }
    private static func decodeDetailItem(_ initialReader: BiliProtoReader) throws -> BiliListenerDetailItem {
        var reader = initialReader
        var result = BiliListenerDetailItem()
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var item = try reader.readSubmessage()
                while !item.isAtEnd {
                    let ik = try item.readKey()
                    switch (ik.field, ik.wire) {
                    case (3, .varint): result.itemAID = try item.readVarint()
                    case (4, .varint): result.cids.append(try item.readVarint())
                    case (4, .lengthDelimited):
                        var packed = try item.readSubmessage()
                        while !packed.isAtEnd { result.cids.append(try packed.readVarint()) }
                    default: try item.skipField(wire: ik.wire)
                    }
                }
            case (2, .lengthDelimited):
                var arc = try reader.readSubmessage()
                while !arc.isAtEnd {
                    let ak = try arc.readKey()
                    switch (ak.field, ak.wire) {
                    case (1, .varint): result.archiveAID = try arc.readVarint()
                    case (2, .lengthDelimited): result.title = try arc.readString()
                    case (3, .lengthDelimited): result.cover = try arc.readString()
                    case (4, .lengthDelimited): result.desc = try arc.readString()
                    case (5, .varint): result.duration = try arc.readVarint()
                    case (8, .varint): result.publishTimestamp = try arc.readVarint()
                    case (9, .lengthDelimited): result.displayedOID = try arc.readString()
                    default: try arc.skipField(wire: ak.wire)
                    }
                }
            case (3, .lengthDelimited):
                var pr = try reader.readSubmessage()
                var cid: UInt64 = 0
                var title = ""
                var duration: UInt64 = 0
                var page = 0
                while !pr.isAtEnd {
                    let pk = try pr.readKey()
                    switch (pk.field, pk.wire) {
                    case (2, .varint): cid = try pr.readVarint()
                    case (3, .lengthDelimited): title = try pr.readString()
                    case (4, .varint): duration = try pr.readVarint()
                    case (5, .varint): page = Int(clamping: try pr.readVarint())
                    default: try pr.skipField(wire: pk.wire)
                    }
                }
                result.parts.append((cid, title, duration, page))
            case (4, .lengthDelimited):
                var ow = try reader.readSubmessage()
                while !ow.isAtEnd {
                    let ok = try ow.readKey()
                    switch (ok.field, ok.wire) {
                    case (1, .varint): result.ownerMID = try ow.readVarint()
                    case (2, .lengthDelimited): result.ownerName = try ow.readString()
                    case (3, .lengthDelimited): result.ownerAvatar = try ow.readString()
                    default: try ow.skipField(wire: ok.wire)
                    }
                }
            default: try reader.skipField(wire: key.wire)
            }
        }
        return result
    }
    private static func inflateGZIP(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw BiliListenerPlaylistError.decompressionFailed
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { sourceBuffer in
            guard let source = sourceBuffer.bindMemory(to: Bytef.self).baseAddress else {
                throw BiliListenerPlaylistError.decompressionFailed
            }
            stream.next_in = UnsafeMutablePointer(mutating: source)
            stream.avail_in = uInt(data.count)
            let chunkSize = 32 * 1_024
            let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { destination.deallocate() }
            var output = Data()
            while true {
                stream.next_out = destination
                stream.avail_out = uInt(chunkSize)
                let status = inflate(&stream, Z_NO_FLUSH)
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 { output.append(destination, count: produced) }
                switch status {
                case Z_STREAM_END: return output
                case Z_OK: continue
                default: throw BiliListenerPlaylistError.decompressionFailed
                }
            }
        }
    }
}

nonisolated private struct BiliListenerDetailItem {
    var itemAID: UInt64 = 0
    var cids = [UInt64]()
    var archiveAID: UInt64 = 0
    var title = ""
    var cover = ""
    var desc = ""
    var duration: UInt64 = 0
    var publishTimestamp: UInt64 = 0
    var displayedOID = ""
    var parts = [(cid: UInt64, title: String, duration: UInt64, page: Int)]()
    var ownerMID: UInt64 = 0
    var ownerName = ""
    var ownerAvatar = ""
    var videoItem: VideoItem? {
        let resolvedAID = archiveAID > 0 ? archiveAID : itemAID
        guard resolvedAID > 0, resolvedAID <= UInt64(Int.max) else { return nil }
        let aid = Int(resolvedAID)
        let oid = displayedOID.trimmingCharacters(in: .whitespacesAndNewlines)
        let bvid = oid.hasPrefix("BV") || oid.hasPrefix("av") ? oid : "av\(aid)"
        let resolvedParts = parts.compactMap { part -> VideoPage? in
            guard part.cid > 0, part.cid <= UInt64(Int.max) else { return nil }
            return VideoPage(cid: Int(part.cid), page: part.page > 0 ? part.page : nil, part: part.title.emptyToNil,
                duration: part.duration > 0 ? Int(clamping: part.duration) : nil, dimension: nil)
        }
        let firstCID = cids.first ?? parts.first?.cid
        let owner: VideoOwner? = (ownerMID > 0 || !ownerName.isEmpty)
            ? VideoOwner(mid: Int(clamping: ownerMID), name: ownerName.emptyToNil ?? "Unknown", face: ownerAvatar.emptyToNil)
            : nil
        return VideoItem(
            bvid: bvid, aid: aid, title: title.trimmedNil ?? "视频 \(aid)", pic: cover.emptyToNil, desc: desc.emptyToNil,
            duration: duration > 0 ? Int(clamping: duration) : nil,
            pubdate: publishTimestamp > 0 ? Int(clamping: publishTimestamp) : nil, owner: owner, stat: nil,
            cid: firstCID.flatMap { $0 > 0 ? Int(clamping: $0) : nil },
            pages: resolvedParts.isEmpty ? nil : resolvedParts, dimension: nil)
    }
}

// MARK: - SponsorBlock Service

nonisolated enum SponsorBlockDataSourceMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case hybrid, remoteOnly, localOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hybrid: "混合模式（推荐）"
        case .remoteOnly: "仅远程社区"
        case .localOnly: "仅本地识别"
        }
    }
    var subtitle: String {
        switch self {
        case .hybrid: "优先社区片段，未覆盖区间由本地识别补全"
        case .remoteOnly: "只从空降助手服务器获取社区片段"
        case .localOnly: "不请求外部服务器，按章节/评论/弹幕/字幕识别"
        }
    }
}

nonisolated enum SponsorBlockCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case sponsor, selfpromo, intro, outro, interaction, preview, filler
    static let defaultEnabledCategories: Set<SponsorBlockCategory> = [
        .sponsor, .selfpromo, .intro, .outro, .interaction, .preview,
    ]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sponsor: "恰饭 / 商业推广"
        case .selfpromo: "自我推广"
        case .intro: "开场 / 片头动画"
        case .outro: "片尾 / 鸣谢画面"
        case .interaction: "一键三连 / 互动提醒"
        case .preview: "预告 / 内容回顾"
        case .filler: "离题 / 无关片段"
        }
    }
    var subtitle: String {
        switch self {
        case .sponsor: "付费赞助口播、商单推广片段"
        case .selfpromo: "个人店铺、关注点赞引导、公众号等自我宣传"
        case .intro: "无正片内容的开场动画或过场"
        case .outro: "鸣谢名单、片尾黑屏或结束画面"
        case .interaction: "求三连、点赞投币收藏等互动提示"
        case .preview: "下期预告、本集精华前置或回顾"
        case .filler: "与主题无关的闲聊或跑题片段"
        }
    }
}

nonisolated enum SponsorBlockSegmentSource: String, Codable, Equatable, Sendable {
    case remote, localChapter, localComment, localDanmaku, localSubtitle
    var priority: Int {
        switch self {
        case .remote: 80
        case .localChapter: 70
        case .localComment: 55
        case .localDanmaku: 50
        case .localSubtitle: 45
        }
    }
    var displayLabel: String {
        switch self {
        case .remote: "社区"
        case .localChapter: "章节"
        case .localComment: "评论"
        case .localDanmaku: "弹幕"
        case .localSubtitle: "字幕"
        }
    }
}

nonisolated struct SponsorBlockConfig: Equatable, Sendable {
    var isEnabled: Bool
    var dataSourceMode: SponsorBlockDataSourceMode
    var customServerURL: String
    var enabledCategories: Set<SponsorBlockCategory>
    var localChaptersEnabled, localCommentsEnabled, localDanmakuEnabled, localSubtitlesEnabled: Bool
    var resolvedServerURL: URL { SponsorBlockServerPolicy.resolveServerURL(customServerURL) }
    var usesCustomServer: Bool { SponsorBlockServerPolicy.isCustomServerURL(customServerURL) }
    var sortedEnabledCategoryRawValues: [String] { enabledCategories.map(\.rawValue).sorted() }
}

nonisolated struct SponsorBlockServerStatus: Equatable, Sendable {
    let reachable: Bool
    let latencyMilliseconds: Int?
    let message: String
}

nonisolated enum SponsorBlockServerPolicy {
    static let defaultBaseURL = URL(string: "https://bsb.prts.cc/api")!
    static let backupBaseURL = URL(string: "https://bsb.mugendaimewtype.com/api")!
    private static let retiredServerURLs: Set<String> = ["https://bsbsb.top/api", "https://www.bsbsb.top/api"]

    static func normalizeServerURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var withoutTrailingSlash = trimmed
        while withoutTrailingSlash.last == "/" { withoutTrailingSlash.removeLast() }
        guard var components = URLComponents(string: withoutTrailingSlash),
            let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = components.host, !host.isEmpty,
            components.query == nil, components.fragment == nil, components.user == nil, components.password == nil
        else { return nil }
        let cleanedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanedPath.isEmpty { components.path = "/api" }
        return components.url
    }

    static func resolveServerURL(_ raw: String?) -> URL {
        if let raw, let normalized = normalizeServerURL(raw),
            !retiredServerURLs.contains(normalized.absoluteString.lowercased())
        {
            return normalized
        }
        return defaultBaseURL
    }

    static func isCustomServerURL(_ raw: String?) -> Bool {
        resolveServerURL(raw) != defaultBaseURL
    }

    static func endpointURL(baseURL: URL, endpoint: String) -> URL? {
        let cleanEndpoint = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        let existingPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if existingPath.isEmpty {
            components.path = "/api/\(cleanEndpoint)"
        } else {
            components.path = "/\(existingPath)/\(cleanEndpoint)"
        }
        return components.url
    }
}

nonisolated struct SponsorBlockSegment: Identifiable, Codable, Equatable, Sendable {
    private static let titles: [String: String] = ["sponsor": "赞助", "selfpromo": "推广", "interaction": "互动提醒",
        "intro": "开场", "outro": "片尾", "preview": "预览", "padding": "填充", "filler": "离题", "music_offtopic": "非音乐"]
    var id: String { uuid }
    let uuid, category, actionType: String
    let startTime, endTime: TimeInterval
    let videoDuration: TimeInterval?
    let votes: Int?
    let source: SponsorBlockSegmentSource
    let confidence: Double
    let note: String?
    let remoteServerBaseURL: URL?
    init(uuid: String, category: String, actionType: String, startTime: TimeInterval, endTime: TimeInterval,
        videoDuration: TimeInterval? = nil, votes: Int? = nil, source: SponsorBlockSegmentSource = .remote,
        confidence: Double = 1.0, note: String? = nil, remoteServerBaseURL: URL? = nil) {
        self.uuid = uuid
        self.category = category
        self.actionType = actionType
        self.startTime = startTime
        self.endTime = endTime
        self.videoDuration = videoDuration
        self.votes = votes
        self.source = source
        self.confidence = confidence
        self.note = note
        self.remoteServerBaseURL = remoteServerBaseURL
    }
    var isSkippable: Bool { actionType.lowercased() == "skip" && endTime > startTime }
    var title: String { Self.titles[category.lowercased()] ?? "空降片段" }
}

nonisolated struct SponsorBlockSkipEvent: Equatable, Sendable {
    let segment: SponsorBlockSegment
    let fromTime: TimeInterval
    let skippedAt: Date
}

private nonisolated struct SponsorBlockSegmentResponse: Decodable {
    let cid: String?
    let category: String
    let actionType: String?
    let segment: [Double]
    let uuid: String
    let videoDuration: Double?
    let votes: Int?
    enum CodingKeys: String, CodingKey {
        case cid, category, actionType, segment, videoDuration, votes, uuid = "UUID"
    }
}

nonisolated final class SponsorBlockSegmentCache: @unchecked Sendable {
    static let shared = SponsorBlockSegmentCache()
    private static let maxEntries = 64
    private static let nonEmptyTTLSeconds: TimeInterval = 300
    private static let emptyTTLSeconds: TimeInterval = 30
    private struct Entry {
        let segments: [SponsorBlockSegment]
        let expiresAt: Date
    }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    func get(key: String) -> [SponsorBlockSegment]? {
        lock.withLock {
            guard let entry = entries[key] else { return nil }
            if entry.expiresAt > Date() { return entry.segments }
            entries.removeValue(forKey: key)
            return nil
        }
    }
    func set(key: String, segments: [SponsorBlockSegment]) {
        let ttl = segments.isEmpty ? Self.emptyTTLSeconds : Self.nonEmptyTTLSeconds
        lock.withLock {
            if entries.count >= Self.maxEntries { entries.removeAll(keepingCapacity: true) }
            entries[key] = Entry(segments: segments, expiresAt: Date().addingTimeInterval(ttl))
        }
    }
    func clear() {
        lock.withLock { entries.removeAll() }
    }
}

nonisolated final class SponsorBlockService: @unchecked Sendable {
    static let shared = SponsorBlockService(cache: .shared)
    private let baseURL: URL
    private let backupBaseURLs: [URL]
    private let session: URLSession
    private let retryDelay: Duration
    private let cache: SponsorBlockSegmentCache
    private static let appVersion: String =
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?.trimmedNil ?? "2.0.1"
    init(baseURL: URL = SponsorBlockServerPolicy.defaultBaseURL, backupBaseURLs: [URL]? = nil,
        session: URLSession = .shared, retryDelay: Duration = .seconds(1),
        cache: SponsorBlockSegmentCache = SponsorBlockSegmentCache()) {
        self.baseURL = baseURL
        self.backupBaseURLs = backupBaseURLs
            ?? (baseURL == SponsorBlockServerPolicy.defaultBaseURL ? [SponsorBlockServerPolicy.backupBaseURL] : [])
        self.session = session
        self.retryDelay = retryDelay
        self.cache = cache
    }
    func clearCache() { cache.clear() }
    func fetchSkipSegments(bvid: String, cid: Int) async throws -> [SponsorBlockSegment] {
        try await fetchSkipSegments(
            bvid: bvid, cid: cid,
            categories: SponsorBlockCategory.defaultEnabledCategories.map(\.rawValue).sorted(),
            serverURL: nil, useCache: true)
    }
    func fetchSkipSegments(
        bvid: String,
        cid: Int,
        categories: [String] = SponsorBlockCategory.defaultEnabledCategories.map(\.rawValue).sorted(),
        serverURL: URL? = nil,
        useCache: Bool = true
    ) async throws -> [SponsorBlockSegment] {
        let normalizedCategories = Array(Set(categories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })).sorted()
        guard !normalizedCategories.isEmpty else { return [] }
        let primaryServer = serverURL ?? baseURL
        let cacheKey = "\(primaryServer.absoluteString)|\(bvid)|\(cid)|\(normalizedCategories.joined(separator: ","))"
        if useCache, let cached = cache.get(key: cacheKey) { return cached }
        let serverChain: [URL]
        if primaryServer == SponsorBlockServerPolicy.defaultBaseURL {
            let backups = backupBaseURLs.isEmpty ? [SponsorBlockServerPolicy.backupBaseURL] : backupBaseURLs
            serverChain = [primaryServer] + backups.filter { $0 != primaryServer }
        } else if serverURL == nil {
            serverChain = [baseURL] + backupBaseURLs.filter { $0 != baseURL }
        } else {
            serverChain = [primaryServer]
        }
        var lastError: Error = URLError(.unknown)
        for (index, server) in serverChain.enumerated() {
            let isLastServer = index == serverChain.count - 1
            let maxAttempts = (serverChain.count == 1) ? 3 : (isLastServer ? 2 : 2)
            for attempt in 0..<maxAttempts {
                try Task.checkCancellation()
                do {
                    let segments = try await fetchSkipSegmentsOnce(
                        serverBaseURL: server, bvid: bvid, cid: cid, categories: normalizedCategories)
                    if useCache { cache.set(key: cacheKey, segments: segments) }
                    return segments
                } catch {
                    try Task.checkCancellation()
                    lastError = error
                    let shouldRetrySameServer: Bool
                    let shouldFailover: Bool
                    if let urlError = error as? URLError {
                        let nonCancel = urlError.code != .cancelled
                        shouldRetrySameServer = nonCancel
                        shouldFailover = nonCancel
                    } else if let apiError = error as? BiliAPIError, case .api(let code, _) = apiError {
                        shouldRetrySameServer = (500...599).contains(code) && !(code == 502 && serverChain.count > 1)
                        shouldFailover = (500...599).contains(code)
                    } else if error is DecodingError {
                        shouldRetrySameServer = false
                        shouldFailover = serverChain.count > 1
                    } else {
                        shouldRetrySameServer = false
                        shouldFailover = false
                    }
                    if shouldRetrySameServer, attempt + 1 < maxAttempts {
                        if retryDelay > .zero { try await Task.sleep(for: retryDelay) }
                        continue
                    }
                    if !isLastServer && shouldFailover { break }
                    throw error
                }
            }
        }
        throw lastError
    }
    private func fetchSkipSegmentsOnce(
        serverBaseURL: URL, bvid: String, cid: Int, categories: [String]
    ) async throws -> [SponsorBlockSegment] {
        guard let endpoint = SponsorBlockServerPolicy.endpointURL(baseURL: serverBaseURL, endpoint: "skipSegments"),
            var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        else { throw BiliAPIError.invalidURL }
        var queryItems = [URLQueryItem(name: "videoID", value: bvid)]
        if cid > 0 { queryItems.append(URLQueryItem(name: "cid", value: String(cid))) }
        for category in categories { queryItems.append(URLQueryItem(name: "category", value: category)) }
        components.queryItems = queryItems
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        applySponsorBlockHeaders(to: &request)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if httpResponse.statusCode == 404 {
            if Self.isHTML404Response(httpResponse, data: data) {
                throw BiliAPIError.api(code: 502, message: "空降服务器返回异常 404 页面")
            }
            return []
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw BiliAPIError.api(code: httpResponse.statusCode,
                message: HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))
        }
        return try JSONDecoder.bili.decode([SponsorBlockSegmentResponse].self, from: data).compactMap { r in
            guard r.segment.count >= 2, r.segment[0].isFinite, r.segment[1].isFinite, r.segment[0] >= 0,
                r.segment[1] > r.segment[0]
            else { return nil }
            return SponsorBlockSegment(uuid: r.uuid, category: r.category, actionType: r.actionType ?? "skip",
                startTime: r.segment[0], endTime: r.segment[1], videoDuration: r.videoDuration, votes: r.votes,
                source: .remote, confidence: 1.0, note: nil, remoteServerBaseURL: serverBaseURL)
        }.filter(\.isSkippable).sorted { $0.startTime < $1.startTime }
    }
    func checkServerStatus(baseURL: URL) async -> SponsorBlockServerStatus {
        let start = CFAbsoluteTimeGetCurrent()
        for endpointName in ["status", "status/uptime"] {
            guard let url = SponsorBlockServerPolicy.endpointURL(baseURL: baseURL, endpoint: endpointName) else {
                return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "服务器地址无效")
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            applySponsorBlockHeaders(to: &request)
            do {
                let (data, response) = try await session.data(for: request)
                let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded()))
                guard let httpResponse = response as? HTTPURLResponse else {
                    return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "响应无效")
                }
                if httpResponse.statusCode == 404 {
                    if Self.isHTML404Response(httpResponse, data: data) {
                        return SponsorBlockServerStatus(
                            reachable: false, latencyMilliseconds: elapsedMs, message: "服务器返回异常 404")
                    }
                    if endpointName == "status" { continue }
                    return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: elapsedMs, message: "HTTP 404")
                }
                if (200...299).contains(httpResponse.statusCode) && !Self.isHTML404Response(httpResponse, data: data) {
                    return SponsorBlockServerStatus(
                        reachable: true, latencyMilliseconds: elapsedMs, message: "连接正常（\(elapsedMs) ms）")
                }
                return SponsorBlockServerStatus(
                    reachable: false, latencyMilliseconds: elapsedMs, message: "HTTP \(httpResponse.statusCode)")
            } catch {
                return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "无法连接")
            }
        }
        return SponsorBlockServerStatus(reachable: false, latencyMilliseconds: nil, message: "无法连接")
    }
    func reportViewed(uuid: String, serverBaseURL: URL? = nil) async {
        let targetBase = serverBaseURL ?? baseURL
        guard let url = SponsorBlockServerPolicy.endpointURL(baseURL: targetBase, endpoint: "viewedVideoSponsorTime")
        else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        applySponsorBlockHeaders(to: &request)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder.bili.encode(["UUID": uuid])
        _ = try? await session.data(for: request)
    }
    private func applySponsorBlockHeaders(to request: inout URLRequest) {
        request.setValue("https://github.com/Rone89/cilicili", forHTTPHeaderField: "Origin")
        request.setValue(Self.appVersion, forHTTPHeaderField: "x-ext-version")
        request.setValue("cilicili/\(Self.appVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
    }
    static func isHTML404Response(_ response: HTTPURLResponse, data: Data) -> Bool {
        let contentType = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/html") { return true }
        guard !data.isEmpty else { return false }
        let prefix = String(data: data.prefix(256), encoding: .utf8)?.lowercased() ?? ""
        return prefix.contains("<html") || prefix.contains("<!doctype html")
    }
}

// MARK: - Local Multi-Signal SponsorBlock Detector

nonisolated struct LocalSponsorDetectionInput: Sendable {
    let viewPoints: [VideoViewPoint]
    let comments: [Comment]
    let subtitleCues: [VideoSubtitleCue]
    let danmakuItems: [DanmakuItem]
    let videoDurationSeconds: Double
    let enableChapters, enableComments, enableSubtitles, enableDanmaku: Bool
}

nonisolated enum LocalSponsorBlockDetector {
    struct CommentJumpHint: Equatable, Sendable {
        let targetSec: Double
        let likes: Int
        let isTop: Bool
        let categoryHint: SponsorBlockCategory?
        let snippet: String
    }

    private nonisolated static let timestampTokenRegex = try? NSRegularExpression(
        pattern: #"(?<![\d:])(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?(?![\d:])"#)
    private nonisolated static let rangeSeparatorRegex = try? NSRegularExpression(
        pattern: #"(?<![\d:])(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?\s*(?:-|~|～|—|–|至|到|->|→)\s*(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?(?![\d:])"#)
    private nonisolated static let sponsorLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(恰饭|硬广|软广|商单|金主|赞助|商业推广|品牌合作|广告时间|推广时间|好物推荐|带货|sponsor|paid\s*promotion|ad\s*break)"#)
    private nonisolated static let shortSponsorLabelRegex = try? NSRegularExpression(pattern: #"(?i)(广告|推广)"#)
    private nonisolated static let introLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(片头|片头动画|开场动画|开场白|前情提要|intro|opening|\bop\b)"#)
    private nonisolated static let outroLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(片尾|片尾动画|结束画面|鸣谢|致谢|尾声|outro|ending|\bed\b)"#)
    private nonisolated static let interactionLabelKeywords = ["一键三连", "求三连", "求关注", "求点赞", "互动提醒", "三连提示"]
    private nonisolated static let previewLabelKeywords = ["下期预告", "本集预告", "前情回顾", "内容回顾", "精彩回顾"]
    private nonisolated static let commentJumpKeywords = ["空降", "指路", "正片", "跳过", "恰饭", "广告", "商单", "片头", "片尾", "回来"]
    private nonisolated static let commentIntroContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(片头|op|开场|前戏|正片|废话|片头曲)"#)
    private nonisolated static let commentSponsorContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(恰饭|广告|商单|推广|赞助|金主|硬广|软广)"#)
    private nonisolated static let commentOutroContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(片尾|ed|鸣谢|三连|结尾)"#)
    private nonisolated static let subtitleSponsorOpenerRegex = try? NSRegularExpression(
        pattern: #"(本期视频由|本视频由|感谢.{0,12}(赞助|支持|金主|爸爸)|本[期集].{0,5}(商业合作|品牌合作)|本[期集]的赞助商|本[期集].{0,8}(由|为).{0,12}(赞助|冠名)|插播一条|先给大家安利|先向大家推荐|分享一个好物|来聊聊.{0,8}这款)"#)
    private nonisolated static let subtitleSponsorBodyKeywords = [
        "评论区置顶", "置顶链接", "下方链接", "点击链接", "小程序", "领券", "优惠券", "专属优惠", "优惠码",
        "专属链接", "活动链接", "折扣", "限时", "下单", "旗舰店", "补贴", "好物", "性价比", "官网", "京东",
        "淘宝", "天猫", "拼多多",
    ]
    private nonisolated static let subtitleReturnRegex = try? NSRegularExpression(
        pattern: #"(言归正传|回到正题|回归正题|回到(视频|本期|这期)主题|话不多说|下面正式开始|进入正题|继续正片|我们继续|接着说|接着往下)"#)
    private nonisolated static let subtitleInteractionRegex = try? NSRegularExpression(
        pattern: #"(一键三连|点赞投币收藏|点赞收藏|关注.{0,6}不迷路|记得点个关注|长按点赞)"#)
    private nonisolated static let subtitleOutroRegex = try? NSRegularExpression(
        pattern: #"(下期再见|我们下期|感谢大家.{0,4}观看|谢谢观看|拜拜|下期见)"#)
    private nonisolated static let danmakuAdStartKeywords = [
        "恰饭", "硬广", "软广", "商单", "金主", "广告时间", "防不胜防", "猝不及防", "来了来了", "开始恰饭",
    ]
    private nonisolated static let danmakuAdEndKeywords = [
        "欢迎回来", "空降成功", "感谢指路", "恰完了", "正片开始", "广告结束",
    ]
    private nonisolated static let danmakuJumpHintKeywords = ["空降", "指路", "正片", "回来", "跳过", "恰完"]

    @inline(__always) private static func containsTimestampColon(_ text: String) -> Bool {
        text.utf8.contains(0x3A) || text.contains("：")
    }
    @inline(__always) private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        for keyword in keywords where text.contains(keyword) { return true }
        return false
    }

    static func parseTimestampSeconds(first: String, second: String, third: String?) -> Double? {
        guard let a = Int(first), let b = Int(second) else { return nil }
        let c = (third?.isEmpty == false) ? Int(third!) : nil
        if let c {
            return (0...59).contains(b) && (0...59).contains(c) ? Double(a * 3600 + b * 60 + c) : nil
        }
        return (0...59).contains(b) ? Double(a * 60 + b) : nil
    }

    static func classifyLabel(
        text: String, startSec: Double, durationSec: Double, strictShortKeywords: Bool = true
    ) -> SponsorBlockCategory? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if matches(sponsorLabelRegex, in: normalized) { return .sponsor }
        if !strictShortKeywords, matches(shortSponsorLabelRegex, in: normalized) { return .sponsor }
        if strictShortKeywords, matches(shortSponsorLabelRegex, in: normalized), normalized.count <= 16 { return .sponsor }
        if containsAny(normalized, keywords: interactionLabelKeywords) { return .interaction }
        if containsAny(normalized, keywords: previewLabelKeywords) { return .preview }
        let nearStart = durationSec <= 0 || startSec <= max(240, durationSec * 0.35)
        if nearStart, matches(introLabelRegex, in: normalized) { return .intro }
        let nearEnd = durationSec <= 0 || startSec >= durationSec * 0.55
        if nearEnd, matches(outroLabelRegex, in: normalized) { return .outro }
        return nil
    }

    static func detectFromViewPoints(_ viewPoints: [VideoViewPoint], duration: Double = 0) -> [SponsorBlockSegment] {
        guard !viewPoints.isEmpty else { return [] }
        let effectiveDuration = duration > 0 ? duration : (viewPoints.map(\.to).max() ?? 0)
        return viewPoints.enumerated().compactMap { index, vp in
            let start = max(0, vp.from)
            let end = vp.to
            guard end > start + 1 else { return nil }
            guard let category = classifyLabel(
                text: vp.content, startSec: start, durationSec: effectiveDuration, strictShortKeywords: true)
            else { return nil }
            let snippet = String(vp.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(28))
            return SponsorBlockSegment(
                uuid: "local_chapter_\(index)_\(Int(vp.from))_\(Int(vp.to))", category: category.rawValue,
                actionType: "skip", startTime: start, endTime: end, videoDuration: effectiveDuration, votes: 1,
                source: .localChapter, confidence: 0.74, note: "章节: \(snippet)")
        }
    }

    static func detectFromComments(
        _ comments: [Comment], duration: Double = 0
    ) -> (segments: [SponsorBlockSegment], jumpHints: [CommentJumpHint]) {
        guard !comments.isEmpty else { return ([], []) }
        var seenRPID = Set<Int>()
        let uniqueComments = comments.filter { $0.rpid == 0 || seenRPID.insert($0.rpid).inserted }
        var segments: [SponsorBlockSegment] = []
        var singleHints: [CommentJumpHint] = []

        for comment in uniqueComments {
            guard let rawMessage = comment.content?.message, containsTimestampColon(rawMessage) else { continue }
            let isTop = comment.isPinned || comment.isUpLiked
            let likes = comment.like ?? 0
            for rawLine in rawMessage.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty, containsTimestampColon(line) else { continue }
                let hasKeyword = containsAny(line, keywords: commentJumpKeywords)
                let rangeMatches = allMatches(rangeSeparatorRegex, in: line)
                if !hasKeyword && rangeMatches.isEmpty { continue }
                if !rangeMatches.isEmpty {
                    for match in rangeMatches {
                        guard let startSec = parseTimestampMatch(match, in: line, startGroup: 1),
                            let endSec = parseTimestampMatch(match, in: line, startGroup: 4),
                            endSec > startSec + 3
                        else { continue }
                        if duration > 0 && endSec > duration + 2 { continue }
                        let category: SponsorBlockCategory
                        if let classified = classifyLabel(
                            text: line, startSec: startSec, durationSec: duration, strictShortKeywords: false)
                        {
                            category = classified
                        } else if matches(commentIntroContextRegex, in: line) && startSec <= 30 {
                            category = .intro
                        } else if matches(commentSponsorContextRegex, in: line) || line.contains("跳过") {
                            category = .sponsor
                        } else {
                            continue
                        }
                        let clampedEnd = duration > 0 ? min(endSec, duration) : endSec
                        let confidence = min(0.95, 0.84 + (isTop ? 0.08 : (likes >= 50 ? 0.05 : 0)))
                        segments.append(SponsorBlockSegment(
                            uuid: "local_comment_range_\(comment.rpid)_\(Int(startSec))_\(Int(clampedEnd))",
                            category: category.rawValue, actionType: "skip", startTime: startSec, endTime: clampedEnd,
                            videoDuration: duration, votes: max(1, likes), source: .localComment, confidence: confidence,
                            note: "评论指路: \(String(line.prefix(28)))"))
                    }
                    continue
                }
                guard hasKeyword else { continue }
                let tokens = allMatches(timestampTokenRegex, in: line)
                guard tokens.count == 1, let token = tokens.first,
                    let targetSec = parseTimestampMatch(token, in: line, startGroup: 1),
                    targetSec >= 5
                else { continue }
                if duration > 0 && targetSec >= duration - 2 { continue }
                let categoryHint: SponsorBlockCategory?
                if matches(commentSponsorContextRegex, in: line) { categoryHint = .sponsor }
                else if matches(commentIntroContextRegex, in: line) { categoryHint = .intro }
                else if matches(commentOutroContextRegex, in: line) { categoryHint = .outro }
                else { categoryHint = nil }
                singleHints.append(CommentJumpHint(
                    targetSec: targetSec, likes: likes, isTop: isTop, categoryHint: categoryHint,
                    snippet: String(line.prefix(28))))
            }
        }

        var hintClusters: [[CommentJumpHint]] = []
        for hint in singleHints.sorted(by: { $0.targetSec < $1.targetSec }) {
            if let idx = hintClusters.firstIndex(where: { abs($0[0].targetSec - hint.targetSec) <= 4 }) {
                hintClusters[idx].append(hint)
            } else {
                hintClusters.append([hint])
            }
        }
        for cluster in hintClusters {
            guard let best = cluster.max(by: {
                (($0.isTop ? 10_000 : 0) + $0.likes) < (($1.isTop ? 10_000 : 0) + $1.likes)
            }) else { continue }
            let targetSec = cluster.map(\.targetSec).reduce(0, +) / Double(cluster.count)
            let hasConsensus = cluster.count >= 2 || best.isTop || best.likes >= 50
            let earlyIntroWindow = targetSec <= 150 && (duration <= 0 || targetSec <= duration * 0.35)
            guard hasConsensus && earlyIntroWindow
                && (best.categoryHint == .intro || best.snippet.contains("正片") || best.snippet.contains("空降"))
            else { continue }
            let totalVotes = max(1, cluster.reduce(0) { $0 + max(1, $1.likes) })
            segments.append(SponsorBlockSegment(
                uuid: "local_comment_intro_\(Int(targetSec))",
                category: (best.categoryHint ?? .intro).rawValue, actionType: "skip",
                startTime: 0, endTime: targetSec, videoDuration: duration, votes: totalVotes,
                source: .localComment, confidence: 0.85,
                note: "评论空降(\(cluster.count)条): \(best.snippet)"))
        }
        return (segments, singleHints)
    }

    static func detectFromDanmaku(
        _ items: [DanmakuItem], duration: Double = 0, commentJumpHints: [CommentJumpHint] = []
    ) -> [SponsorBlockSegment] {
        guard !items.isEmpty else { return [] }
        struct JumpCue { let postSec, targetSec: Double; let text: String }
        var jumpCues: [JumpCue] = []
        var adStartTimes: [Double] = []
        var adEndTimes: [Double] = []
        // Single pass over all danmaku items without sorting/copying thousands of DanmakuItem structs
        for item in items {
            let text = item.text
            guard !text.isEmpty else { continue }
            if containsTimestampColon(text), containsAny(text, keywords: danmakuJumpHintKeywords),
                let m = firstMatch(timestampTokenRegex, in: text),
                let targetSec = parseTimestampMatch(m, in: text, startGroup: 1)
            {
                let postSec = item.time
                if targetSec > postSec + 5 && targetSec - postSec <= 180
                    && (duration <= 0 || targetSec <= duration + 1)
                {
                    jumpCues.append(JumpCue(
                        postSec: postSec, targetSec: targetSec,
                        text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
            if containsAny(text, keywords: danmakuAdStartKeywords) { adStartTimes.append(item.time) }
            if containsAny(text, keywords: danmakuAdEndKeywords) { adEndTimes.append(item.time) }
        }
        adStartTimes.sort()
        adEndTimes.sort()
        var targetClusters: [[JumpCue]] = []
        jumpCues.sort { $0.targetSec != $1.targetSec ? $0.targetSec < $1.targetSec : $0.postSec < $1.postSec }
        for jc in jumpCues {
            if let idx = targetClusters.firstIndex(where: { abs($0[0].targetSec - jc.targetSec) <= 4 }) {
                targetClusters[idx].append(jc)
            } else {
                targetClusters.append([jc])
            }
        }
        var results: [SponsorBlockSegment] = []

        for cluster in targetClusters {
            let targetSec = cluster.map(\.targetSec).reduce(0, +) / Double(cluster.count)
            let earliestPost = cluster.map(\.postSec).min() ?? targetSec
            let matchedAdStart = adStartTimes.first { $0 >= targetSec - 165 && $0 <= earliestPost + 4 }
            let startSec = min(earliestPost, matchedAdStart ?? earliestPost)
            let hasSupport = cluster.count >= 2 || matchedAdStart != nil
            guard hasSupport && targetSec - startSec >= 6 else { continue }
            let isIntro = startSec <= 8 && targetSec <= 150
                && cluster.contains { $0.text.contains("片头") || $0.text.localizedCaseInsensitiveContains("OP") }
            let confidence: Double =
                cluster.count >= 3 ? 0.88 : ((cluster.count >= 2 && matchedAdStart != nil) ? 0.86 : 0.76)
            results.append(SponsorBlockSegment(
                uuid: "local_danmaku_jump_\(Int(startSec))_\(Int(targetSec))",
                category: (isIntro ? SponsorBlockCategory.intro : .sponsor).rawValue, actionType: "skip",
                startTime: startSec, endTime: targetSec, videoDuration: duration, votes: cluster.count,
                source: .localDanmaku, confidence: confidence,
                note: "弹幕空降(\(cluster.count)条): \(String(cluster[0].text.prefix(24)))"))
        }

        var startClusters: [[Double]] = []
        for t in adStartTimes {
            if let idx = startClusters.firstIndex(where: { abs($0[0] - t) <= 10 }) {
                startClusters[idx].append(t)
            } else {
                startClusters.append([t])
            }
        }
        for sc in startClusters where sc.count >= 2 {
            let startSec = sc[0]
            let endFromDanmaku = adEndTimes.first { $0 >= startSec + 8 && $0 <= startSec + 160 }
            let endFromComment = commentJumpHints.first { $0.targetSec >= startSec + 8 && $0.targetSec <= startSec + 160 }?
                .targetSec
            guard let endSec = endFromDanmaku ?? endFromComment else { continue }
            if results.contains(where: { abs($0.startTime - startSec) <= 6 && abs($0.endTime - endSec) <= 6 }) { continue }
            let crossValidated = endFromComment != nil
            results.append(SponsorBlockSegment(
                uuid: "local_danmaku_cluster_\(Int(startSec))_\(Int(endSec))",
                category: SponsorBlockCategory.sponsor.rawValue, actionType: "skip",
                startTime: startSec, endTime: endSec, videoDuration: duration, votes: sc.count,
                source: .localDanmaku, confidence: crossValidated ? 0.86 : 0.74,
                note: crossValidated ? "弹幕恰饭簇 + 评论指路" : "弹幕恰饭/欢迎回来簇"))
        }
        return results
    }

    static func detectFromSubtitles(_ cues: [VideoSubtitleCue], duration: Double = 0) -> [SponsorBlockSegment] {
        guard !cues.isEmpty else { return [] }
        var isAlreadySorted = true
        for idx in 1..<cues.count where cues[idx - 1].from > cues[idx].from {
            isAlreadySorted = false
            break
        }
        let sorted = isAlreadySorted ? cues : cues.sorted { $0.from < $1.from }
        let effectiveDuration = duration > 0 ? duration : (sorted.last?.to ?? 0)
        // Memoize per-cue promo classification (0=unknown, bit0=classified, bit1=opener, bit2=body)
        var promoFlags = [UInt8](repeating: 0, count: sorted.count)
        func classifyPromo(at index: Int) -> (opener: Bool, body: Bool) {
            let cached = promoFlags[index]
            if cached != 0 { return ((cached & 2) != 0, (cached & 4) != 0) }
            let content = sorted[index].content
            let opener = matches(subtitleSponsorOpenerRegex, in: content)
            let body = containsAny(content, keywords: subtitleSponsorBodyKeywords)
            promoFlags[index] = 1 | (opener ? 2 : 0) | (body ? 4 : 0)
            return (opener, body)
        }
        var results: [SponsorBlockSegment] = []
        var i = 0
        while i < sorted.count {
            let cue = sorted[i]
            let (hasOpener, hasBody) = classifyPromo(at: i)
            if !hasOpener && !hasBody {
                i += 1
                continue
            }
            let startSec = max(0, cue.from)
            var endSec = max(startSec, cue.to)
            var lastPromoSec = endSec
            var promoCount = 1
            var explicitOpener = hasOpener
            var returnedToTopic = false
            var hasPromotionalFollowup = false
            var nonPromoStreak = 0
            var j = i + 1
            while j < sorted.count {
                let next = sorted[j]
                let nextStart = next.from
                let nextEnd = next.to
                if nextStart - startSec > 165 { break }
                if matches(subtitleReturnRegex, in: next.content) {
                    endSec = nextStart
                    returnedToTopic = true
                    break
                }
                let (nextOpener, nextBody) = classifyPromo(at: j)
                if nextOpener || nextBody {
                    if nextOpener { explicitOpener = true }
                    if nextBody { hasPromotionalFollowup = true }
                    promoCount += 1
                    nonPromoStreak = 0
                    lastPromoSec = nextEnd
                    endSec = nextEnd
                } else {
                    nonPromoStreak += 1
                    if nextStart - lastPromoSec >= 12 || nonPromoStreak >= 4 {
                        endSec = lastPromoSec
                        break
                    }
                }
                j += 1
            }
            let segmentDuration = endSec - startSec
            let minDur: Double = (hasOpener && hasPromotionalFollowup && returnedToTopic) ? 4 : 8
            if segmentDuration >= minDur && segmentDuration <= 165 && (explicitOpener || promoCount >= 2) {
                results.append(SponsorBlockSegment(
                    uuid: "local_subtitle_sponsor_\(Int(startSec))_\(Int(endSec))",
                    category: SponsorBlockCategory.sponsor.rawValue, actionType: "skip",
                    startTime: startSec, endTime: endSec, videoDuration: effectiveDuration, votes: promoCount,
                    source: .localSubtitle, confidence: (explicitOpener && promoCount >= 2) ? 0.78 : 0.68,
                    note: "字幕识别: \(String(cue.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)))"))
                i = j
                continue
            }
            i += 1
        }
        if effectiveDuration > 30 {
            let tailThreshold = effectiveDuration * 0.75
            var interactionStart: VideoSubtitleCue?
            var outroStart: VideoSubtitleCue?
            for cue in sorted where cue.from >= tailThreshold {
                if interactionStart == nil, matches(subtitleInteractionRegex, in: cue.content) {
                    interactionStart = cue
                }
                if outroStart == nil, matches(subtitleOutroRegex, in: cue.content) {
                    outroStart = cue
                }
                if interactionStart != nil && outroStart != nil { break }
            }
            if let anchor = interactionStart ?? outroStart {
                let startSec = anchor.from
                let endSec = effectiveDuration
                if endSec - startSec >= 4 && endSec - startSec <= 60 {
                    let category: SponsorBlockCategory = (interactionStart != nil && outroStart == nil) ? .interaction : .outro
                    results.append(SponsorBlockSegment(
                        uuid: "local_subtitle_tail_\(Int(startSec))", category: category.rawValue, actionType: "skip",
                        startTime: startSec, endTime: endSec, videoDuration: effectiveDuration, votes: 1,
                        source: .localSubtitle, confidence: 0.72,
                        note: "字幕结尾识别: \(String(anchor.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)))"))
                }
            }
        }
        return results
    }

    static func detect(input: LocalSponsorDetectionInput) -> [SponsorBlockSegment] {
        let chapterSegments = input.enableChapters
            ? detectFromViewPoints(input.viewPoints, duration: input.videoDurationSeconds) : []
        let commentOutput: (segments: [SponsorBlockSegment], jumpHints: [CommentJumpHint]) = input.enableComments
            ? detectFromComments(input.comments, duration: input.videoDurationSeconds) : ([], [])
        let subtitleSegments = input.enableSubtitles
            ? detectFromSubtitles(input.subtitleCues, duration: input.videoDurationSeconds) : []
        let danmakuSegments = input.enableDanmaku
            ? detectFromDanmaku(
                input.danmakuItems, duration: input.videoDurationSeconds, commentJumpHints: commentOutput.jumpHints)
            : []
        let all = chapterSegments + commentOutput.segments + subtitleSegments + danmakuSegments
        guard !all.isEmpty else { return [] }
        return all.map { segment in
            var sources: [String] = []
            var seenSources = Set<SponsorBlockSegmentSource>()
            for other in all where other.source != segment.source && other.category == segment.category {
                let overlap = min(other.endTime, segment.endTime) - max(other.startTime, segment.startTime)
                if overlap >= 5, seenSources.insert(other.source).inserted { sources.append(other.source.displayLabel) }
            }
            guard !sources.isEmpty else { return segment }
            let note = [segment.note, "\(sources.joined(separator: "+"))印证"].compactMap { $0 }.joined(separator: " · ")
            return SponsorBlockSegment(
                uuid: segment.uuid, category: segment.category, actionType: segment.actionType,
                startTime: segment.startTime, endTime: segment.endTime, videoDuration: segment.videoDuration,
                votes: segment.votes, source: segment.source, confidence: min(0.95, segment.confidence + 0.12),
                note: note, remoteServerBaseURL: segment.remoteServerBaseURL)
        }
    }

    static func mergeSegments(
        remote: [SponsorBlockSegment],
        local: [SponsorBlockSegment],
        enabledCategories: Set<SponsorBlockCategory>,
        minimumLocalConfidence: Double = 0.72
    ) -> [SponsorBlockSegment] {
        func isCategoryEnabled(_ segment: SponsorBlockSegment) -> Bool {
            guard let cat = SponsorBlockCategory(rawValue: segment.category.lowercased()) else { return true }
            return enabledCategories.contains(cat)
        }
        let validRemote = remote.filter { $0.isSkippable && isCategoryEnabled($0) }
        let validLocal = local.filter { $0.isSkippable && isCategoryEnabled($0) && $0.confidence >= minimumLocalConfidence }
        let sortedCandidates = (validRemote + validLocal).sorted { lhs, rhs in
            if lhs.source.priority != rhs.source.priority { return lhs.source.priority > rhs.source.priority }
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            let lhsVotes = lhs.votes ?? 0
            let rhsVotes = rhs.votes ?? 0
            if lhsVotes != rhsVotes { return lhsVotes > rhsVotes }
            return lhs.startTime < rhs.startTime
        }
        var accepted: [SponsorBlockSegment] = []
        var seenUUIDs = Set<String>()
        var seenBuckets = Set<String>()
        for candidate in sortedCandidates {
            let bucketKey = "\(candidate.category.lowercased())|\(Int(candidate.startTime.rounded()))|\(Int(candidate.endTime.rounded()))"
            guard seenUUIDs.insert(candidate.uuid).inserted, seenBuckets.insert(bucketKey).inserted else { continue }
            let candidateLen = candidate.endTime - candidate.startTime
            let overlaps = accepted.contains { existing in
                let overlap = min(existing.endTime, candidate.endTime) - max(existing.startTime, candidate.startTime)
                guard overlap > 0 else { return false }
                let existingLen = existing.endTime - existing.startTime
                return overlap >= 5 || overlap >= min(existingLen, candidateLen) * 0.35
            }
            if !overlaps { accepted.append(candidate) }
        }
        return accepted.sorted { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.endTime < rhs.endTime
        }
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        firstMatch(regex, in: text) != nil
    }
    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        guard let regex, !text.isEmpty else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }
    private static func allMatches(_ regex: NSRegularExpression?, in text: String) -> [NSTextCheckingResult] {
        guard let regex, !text.isEmpty else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }
    private static func parseTimestampMatch(
        _ match: NSTextCheckingResult, in text: String, startGroup: Int
    ) -> Double? {
        func groupText(_ index: Int) -> String? {
            guard match.numberOfRanges > index, match.range(at: index).location != NSNotFound,
                let range = Range(match.range(at: index), in: text)
            else { return nil }
            return String(text[range])
        }
        guard let first = groupText(startGroup), let second = groupText(startGroup + 1) else { return nil }
        return parseTimestampSeconds(first: first, second: second, third: groupText(startGroup + 2))
    }
}
