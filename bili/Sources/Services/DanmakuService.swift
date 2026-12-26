import Foundation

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
        if let fastItems = Self.parseFastUTF8(data: data, cid: cid, maxItems: maxItems) {
            return fastItems
        }
        items.removeAll(keepingCapacity: false)
        currentAttributes = nil
        currentText = ""
        elementIndex = 0
        parseError = nil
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

    @inline(__always) private static func isXMLWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }
    @inline(__always) private static func isXMLNameChar(_ b: UInt8) -> Bool {
        (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || (b >= 0x30 && b <= 0x39)
            || b == 0x5F || b == 0x2D || b == 0x3A || b == 0x2E
    }
    private static func parseFastUTF8(data: Data, cid: Int, maxItems: Int) -> [DanmakuItem]? {
        guard !data.isEmpty, maxItems >= 0 else { return nil }
        return data.withUnsafeBytes { rawBuffer -> [DanmakuItem]? in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return nil }
            let count = rawBuffer.count
            var i = 0
            // Skip optional UTF-8 BOM
            if count >= 3, base[0] == 0xEF, base[1] == 0xBB, base[2] == 0xBF { i = 3 }
            while i < count, isXMLWhitespace(base[i]) { i += 1 }
            // Skip optional <?xml ... ?> declaration
            if i + 2 <= count, base[i] == 0x3C, base[i + 1] == 0x3F {
                i += 2
                var closedPI = false
                while i + 1 < count {
                    if base[i] == 0x3F && base[i + 1] == 0x3E {
                        i += 2
                        closedPI = true
                        break
                    }
                    i += 1
                }
                guard closedPI else { return nil }
                while i < count, isXMLWhitespace(base[i]) { i += 1 }
            }
            // Require standard Bilibili root <i> (or <i ...>)
            guard i + 2 < count, base[i] == 0x3C, base[i + 1] == 0x69 else { return nil }
            if base[i + 2] == 0x3E {
                i += 3
            } else if isXMLWhitespace(base[i + 2]) {
                i += 3
                while i < count, base[i] != 0x3E {
                    if base[i] == 0x3C || base[i] == 0x2F { return nil }
                    i += 1
                }
                guard i < count else { return nil }
                i += 1
            } else {
                return nil
            }

            var items = [DanmakuItem]()
            items.reserveCapacity(min(maxItems, 1_024))
            var entityScratch = [UInt8]()
            var elementIndex = 0
            let cidPrefix = "\(cid)-"
            var sawClosingRoot = false

            while i < count {
                while i < count, base[i] != 0x3C { i += 1 }
                guard i < count else { break }
                guard i + 1 < count else { return nil }
                let next = base[i + 1]
                // Any comment / DOCTYPE / CDATA / PI inside body -> fallback to Foundation XMLParser
                if next == 0x21 || next == 0x3F { return nil }
                // Closing tag </...>
                if next == 0x2F {
                    if i + 3 < count, base[i + 2] == 0x69 {
                        var closePos = i + 3
                        while closePos < count, isXMLWhitespace(base[closePos]) { closePos += 1 }
                        if closePos < count, base[closePos] == 0x3E {
                            i = closePos + 1
                            while i < count, isXMLWhitespace(base[i]) { i += 1 }
                            guard i == count else { return nil }
                            sawClosingRoot = true
                            break
                        }
                    }
                    // Skip other metadata closing tags like </chatserver>, </source>
                    i += 2
                    while i < count, base[i] != 0x3E {
                        if base[i] == 0x3C { return nil }
                        i += 1
                    }
                    guard i < count else { return nil }
                    i += 1
                    continue
                }
                // Check for <d ...> or <d>
                let isDTag = next == 0x64
                    && (i + 2 < count)
                    && (isXMLWhitespace(base[i + 2]) || base[i + 2] == 0x3E || base[i + 2] == 0x2F)
                if !isDTag {
                    // Metadata opening tag (e.g. <chatserver>, <maxlimit>, <source>)
                    i += 1
                    while i < count, base[i] != 0x3E {
                        if base[i] == 0x3C { return nil }
                        i += 1
                    }
                    guard i < count else { return nil }
                    i += 1
                    continue
                }

                // Parse <d ...> attributes
                i += 2
                var pRange: Range<Int>?
                var isSelfClosing = false
                while i < count {
                    while i < count, isXMLWhitespace(base[i]) { i += 1 }
                    guard i < count else { return nil }
                    let ch = base[i]
                    if ch == 0x3E {
                        i += 1
                        break
                    }
                    if ch == 0x2F {
                        guard i + 1 < count, base[i + 1] == 0x3E else { return nil }
                        isSelfClosing = true
                        i += 2
                        break
                    }
                    let attrStart = i
                    while i < count, isXMLNameChar(base[i]) { i += 1 }
                    let attrLen = i - attrStart
                    guard attrLen > 0 else { return nil }
                    let isPAttr = attrLen == 1 && base[attrStart] == 0x70 // 'p'
                    while i < count, isXMLWhitespace(base[i]) { i += 1 }
                    guard i < count, base[i] == 0x3D else { return nil } // '='
                    i += 1
                    while i < count, isXMLWhitespace(base[i]) { i += 1 }
                    guard i < count, base[i] == 0x22 || base[i] == 0x27 else { return nil }
                    let quote = base[i]
                    i += 1
                    let valStart = i
                    while i < count, base[i] != quote {
                        let vb = base[i]
                        if vb == 0x3C || (isPAttr && vb == 0x26) { return nil }
                        i += 1
                    }
                    guard i < count else { return nil }
                    let valEnd = i
                    i += 1
                    if isPAttr { pRange = valStart..<valEnd }
                }

                if isSelfClosing {
                    if items.count < maxItems { elementIndex += 1 }
                    continue
                }

                // Scan <d> text content until </d>
                let textStart = i
                var hasAmpersand = false
                while i < count, base[i] != 0x3C {
                    if base[i] == 0x26 { hasAmpersand = true }
                    i += 1
                }
                let textEnd = i
                // Expect </d>
                guard i + 3 < count, base[i] == 0x3C, base[i + 1] == 0x2F, base[i + 2] == 0x64 else {
                    return nil
                }
                var endTagPos = i + 3
                while endTagPos < count, isXMLWhitespace(base[endTagPos]) { endTagPos += 1 }
                guard endTagPos < count, base[endTagPos] == 0x3E else { return nil }
                i = endTagPos + 1

                guard items.count < maxItems else { continue }
                guard let pRange else {
                    elementIndex += 1
                    continue
                }
                let decodedText: String?
                if hasAmpersand {
                    guard let unescaped = decodeXMLEntitiesUTF8(
                        base: base, start: textStart, end: textEnd, scratch: &entityScratch)
                    else { return nil }
                    decodedText = unescaped
                } else if textStart == textEnd {
                    decodedText = nil
                } else {
                    let rawTextData = Data(
                        bytesNoCopy: UnsafeMutableRawPointer(mutating: base.advanced(by: textStart)),
                        count: textEnd - textStart, deallocator: .none)
                    guard let utf8Text = String(data: rawTextData, encoding: .utf8) else { return nil }
                    decodedText = utf8Text
                }
                if let decodedText,
                    let item = makeItemFromUTF8Bytes(
                        cidPrefix: cidPrefix, elementIndex: elementIndex,
                        base: base, pRange: pRange, text: decodedText)
                {
                    if item.isSupported { items.append(item) }
                }
                elementIndex += 1
            }

            return sawClosingRoot ? items : nil
        }
    }

    private static func makeItemFromUTF8Bytes(
        cidPrefix: String, elementIndex: Int, base: UnsafePointer<UInt8>, pRange: Range<Int>, text: String
    ) -> DanmakuItem? {
        guard let trimmedText = text.trimmedNil else { return nil }
        let start = pRange.lowerBound
        let end = pRange.upperBound
        // Extract comma-separated ranges for indices 0, 1, 2, 3 and optional 7 without allocating [Substring]
        var f0s = start, f0e = start
        var f1s = start, f1e = start
        var f2s = start, f2e = start
        var f3s = start, f3e = start
        var f7s = start, f7e = start
        var fieldIdx = 0
        var curStart = start
        var pos = start
        while pos <= end {
            if pos == end || base[pos] == 0x2C {
                switch fieldIdx {
                case 0: f0s = curStart; f0e = pos
                case 1: f1s = curStart; f1e = pos
                case 2: f2s = curStart; f2e = pos
                case 3: f3s = curStart; f3e = pos
                case 7: f7s = curStart; f7e = pos
                default: break
                }
                fieldIdx += 1
                curStart = pos + 1
                if fieldIdx > 7 { break }
            }
            pos += 1
        }
        guard fieldIdx >= 4,
            let time = parseASCIIDouble(base: base, start: f0s, end: f0e),
            let mode = parseASCIIInt(base: base, start: f1s, end: f1e)
        else { return nil }
        let fontSize = parseASCIIDouble(base: base, start: f2s, end: f2e) ?? 25
        let color = parseASCIIUInt32(base: base, start: f3s, end: f3e) ?? 0xFF_FF_FF
        let id: String
        if fieldIdx > 7 && f7e > f7s {
            let part7 = String(
                decoding: UnsafeBufferPointer(start: base.advanced(by: f7s), count: f7e - f7s), as: UTF8.self)
            id = "\(cidPrefix)\(part7)-\(elementIndex)"
        } else {
            id = "\(cidPrefix)\(elementIndex)"
        }
        return DanmakuItem(id: id, time: max(0, time), mode: mode, fontSize: fontSize, color: color, text: trimmedText)
    }

    private static func parseASCIIInt(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        var i = start
        var negative = false
        if base[i] == 0x2D {
            negative = true
            i += 1
        } else if base[i] == 0x2B {
            i += 1
        }
        guard i < end else { return nil }
        var value: Int = 0
        while i < end {
            let b = base[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            let digit = Int(b - 0x30)
            let (mul, overflow1) = value.multipliedReportingOverflow(by: 10)
            let (next, overflow2) = negative ? mul.subtractingReportingOverflow(digit) : mul.addingReportingOverflow(digit)
            if overflow1 || overflow2 { return nil }
            value = next
            i += 1
        }
        return value
    }

    private static func parseASCIIUInt32(base: UnsafePointer<UInt8>, start: Int, end: Int) -> UInt32? {
        guard start < end else { return nil }
        var i = start
        if base[i] == 0x2B { i += 1 }
        guard i < end else { return nil }
        var value: UInt32 = 0
        while i < end {
            let b = base[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            let (mul, overflow1) = value.multipliedReportingOverflow(by: 10)
            let (next, overflow2) = mul.addingReportingOverflow(UInt32(b - 0x30))
            if overflow1 || overflow2 { return nil }
            value = next
            i += 1
        }
        return value
    }

    private static let fastPow10: [Double] = [
        1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12,
    ]
    private static func parseASCIIDouble(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Double? {
        guard start < end else { return nil }
        var i = start
        var negative = false
        if base[i] == 0x2D {
            negative = true
            i += 1
        } else if base[i] == 0x2B {
            i += 1
        }
        guard i < end else { return nil }
        var mantissa: UInt64 = 0
        var digits = 0
        var fracDigits = 0
        var sawDot = false
        var needsFallback = false
        while i < end {
            let b = base[i]
            if b >= 0x30 && b <= 0x39 {
                digits += 1
                if digits <= 15 {
                    mantissa = mantissa * 10 + UInt64(b - 0x30)
                    if sawDot { fracDigits += 1 }
                } else {
                    needsFallback = true
                    break
                }
            } else if b == 0x2E && !sawDot {
                sawDot = true
            } else {
                needsFallback = true
                break
            }
            i += 1
        }
        if !needsFallback && digits > 0 && fracDigits < fastPow10.count {
            let val = Double(mantissa) / fastPow10[fracDigits]
            return negative ? -val : val
        }
        return Double(String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: end - start), as: UTF8.self))
    }

    private static func decodeXMLEntitiesUTF8(
        base: UnsafePointer<UInt8>, start: Int, end: Int, scratch: inout [UInt8]
    ) -> String? {
        scratch.removeAll(keepingCapacity: true)
        scratch.reserveCapacity(end - start)
        var i = start
        while i < end {
            let b = base[i]
            if b != 0x26 {
                scratch.append(b)
                i += 1
                continue
            }
            var semi = i + 1
            let maxSemi = min(end, i + 12)
            while semi < maxSemi, base[semi] != 0x3B { semi += 1 }
            guard semi < maxSemi, base[semi] == 0x3B else { return nil }
            let entityStart = i + 1
            let entityLen = semi - entityStart
            if entityLen == 3, base[entityStart] == 0x61, base[entityStart + 1] == 0x6D, base[entityStart + 2] == 0x70 {
                scratch.append(0x26) // &amp;
            } else if entityLen == 2, base[entityStart] == 0x6C, base[entityStart + 1] == 0x74 {
                scratch.append(0x3C) // &lt;
            } else if entityLen == 2, base[entityStart] == 0x67, base[entityStart + 1] == 0x74 {
                scratch.append(0x3E) // &gt;
            } else if entityLen == 4, base[entityStart] == 0x71, base[entityStart + 1] == 0x75,
                base[entityStart + 2] == 0x6F, base[entityStart + 3] == 0x74
            {
                scratch.append(0x22) // &quot;
            } else if entityLen == 4, base[entityStart] == 0x61, base[entityStart + 1] == 0x70,
                base[entityStart + 2] == 0x6F, base[entityStart + 3] == 0x73
            {
                scratch.append(0x27) // &apos;
            } else if entityLen >= 2, base[entityStart] == 0x23 { // &#...; or &#x...;
                var codePoint: UInt32 = 0
                if base[entityStart + 1] == 0x78 || base[entityStart + 1] == 0x58 {
                    guard entityLen >= 3 else { return nil }
                    for p in (entityStart + 2)..<semi {
                        let hb = base[p]
                        let nibble: UInt32
                        if hb >= 0x30 && hb <= 0x39 { nibble = UInt32(hb - 0x30) }
                        else if hb >= 0x41 && hb <= 0x46 { nibble = UInt32(hb - 0x41 + 10) }
                        else if hb >= 0x61 && hb <= 0x66 { nibble = UInt32(hb - 0x61 + 10) }
                        else { return nil }
                        codePoint = (codePoint << 4) | nibble
                        if codePoint > 0x10_FFFF { return nil }
                    }
                } else {
                    for p in (entityStart + 1)..<semi {
                        let db = base[p]
                        guard db >= 0x30 && db <= 0x39 else { return nil }
                        codePoint = codePoint * 10 + UInt32(db - 0x30)
                        if codePoint > 0x10_FFFF { return nil }
                    }
                }
                guard let scalar = Unicode.Scalar(codePoint) else { return nil }
                for u8 in scalar.utf8 { scratch.append(u8) }
            } else {
                return nil
            }
            i = semi + 1
        }
        return scratch.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return "" }
            let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr), count: raw.count, deallocator: .none)
            return String(data: view, encoding: .utf8)
        }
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
