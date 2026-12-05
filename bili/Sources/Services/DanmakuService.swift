import Foundation
import zlib

// MARK: - Danmaku Settings & Models

struct DanmakuSettings: Codable, Equatable, Sendable {
    var loadFactor: Double
    var hidesInPortrait: Bool
    var danmakuKit: DanmakuKitRenderSettings
    nonisolated init(loadFactor: Double = 1.0, hidesInPortrait: Bool = true,
        danmakuKit: DanmakuKitRenderSettings = .default) {
        self.loadFactor = loadFactor
        self.hidesInPortrait = hidesInPortrait
        self.danmakuKit = danmakuKit
    }
    nonisolated init(fontScale: Double, opacity: Double, displayArea: DanmakuDisplayArea,
        fontWeight: DanmakuFontWeightOption, loadFactor: Double = 1.0, hidesInPortrait: Bool = true,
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
        hidesInPortrait = try c.opt(.hidesInPortrait) ?? true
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
    static let `default` = DanmakuSettings(loadFactor: 1.0, hidesInPortrait: true, danmakuKit: .default)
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
        DanmakuFrameRateOption(rawValue: raw) ?? .auto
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
    var enablesSmartMask, enablesLocalVisionMaskFallback, mergesDuplicateDanmaku: Bool
    var preferredFrameRate: DanmakuFrameRateOption
    var maxVisibleCount: Int
    nonisolated init(displayArea: DanmakuDisplayArea = .topHalf, allowsDanmakuOverlap: Bool = false,
        fontScale: Double = 1.0, fontWeight: DanmakuFontWeightOption = .semibold, opacity: Double = 0.92,
        trackHeight: Double = 30, topPadding: Double = 0, bottomPadding: Double = 0, enablesFloating: Bool = true,
        enablesTop: Bool = true, enablesBottom: Bool = true, blocksColorful: Bool = false,
        enablesSmartMask: Bool = false, enablesLocalVisionMaskFallback: Bool = false,
        mergesDuplicateDanmaku: Bool = false, preferredFrameRate: DanmakuFrameRateOption = .auto,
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
        self.enablesLocalVisionMaskFallback = enablesLocalVisionMaskFallback
        self.mergesDuplicateDanmaku = mergesDuplicateDanmaku
        self.preferredFrameRate = preferredFrameRate
        self.maxVisibleCount = maxVisibleCount
    }
    enum CodingKeys: String, CodingKey {
        case displayArea, allowsDanmakuOverlap, fontScale, fontWeight, opacity, trackHeight, topPadding, bottomPadding
        case enablesFloating, enablesTop, enablesBottom, blocksColorful
        case enablesSmartMask, enablesLocalVisionMaskFallback, mergesDuplicateDanmaku, preferredFrameRate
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
            enablesLocalVisionMaskFallback: try c.opt(.enablesLocalVisionMaskFallback) ?? false,
            mergesDuplicateDanmaku: try c.opt(.mergesDuplicateDanmaku) ?? false,
            preferredFrameRate: try c.opt(.preferredFrameRate) ?? .auto,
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
            enablesSmartMask: enablesSmartMask, enablesLocalVisionMaskFallback: enablesLocalVisionMaskFallback,
            mergesDuplicateDanmaku: mergesDuplicateDanmaku, preferredFrameRate: preferredFrameRate,
            maxVisibleCount: normalizedMaxVisibleCount)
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
        let lowered = slice.lowercased()
        var charCount = 0
        var isAllSixes = true
        var firstIsTwo = false
        var restAllThrees = true
        for ch in lowered {
            if charCount == 0 { firstIsTwo = (ch == "2") } else if ch != "3" { restAllThrees = false }
            if ch != "6" { isAllSixes = false }
            charCount += 1
        }
        if charCount >= 3 && isAllSixes { return "666" }
        if charCount >= 3 && firstIsTwo && restAllThrees { return "233" }
        var collapsed = ""
        collapsed.reserveCapacity(lowered.utf8.count)
        var lastChar: Character?
        var repeatCount = 0
        for ch in lowered {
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
        guard let text = content.trimmedNil else { return nil }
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
    fileprivate let storageBytes: [UInt8]
    private var index: Int
    private let endIndex: Int
    init(data: Data) {
        let buf = [UInt8](data)
        self.storageBytes = buf
        self.index = 0
        self.endIndex = buf.count
    }
    init(bytes: [UInt8]) {
        self.storageBytes = bytes
        self.index = 0
        self.endIndex = bytes.count
    }
    init(bytes: [UInt8], range: Range<Int>) {
        self.storageBytes = bytes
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
            let byte = storageBytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw BiliListenerPlaylistError.invalidResponse
    }
    mutating func readLengthDelimitedRange() throws -> Range<Int> {
        let rawLength = try readVarint()
        guard rawLength <= UInt64(Int.max) else { throw BiliListenerPlaylistError.invalidResponse }
        let length = Int(rawLength)
        guard length >= 0, index + length <= endIndex else { throw BiliListenerPlaylistError.invalidResponse }
        let range = index..<(index + length)
        index += length
        return range
    }
    mutating func readLengthDelimited() throws -> [UInt8] { Array(storageBytes[try readLengthDelimitedRange()]) }
    mutating func readString() throws -> String {
        String(decoding: storageBytes[try readLengthDelimitedRange()], as: UTF8.self)
    }
    mutating func readFixed64() throws -> UInt64 {
        guard index + 8 <= endIndex else { throw BiliListenerPlaylistError.invalidResponse }
        var result: UInt64 = 0
        for offset in 0..<8 { result |= UInt64(storageBytes[index + offset]) << UInt64(offset * 8) }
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
            guard rawLength <= UInt64(Int.max) else { throw BiliListenerPlaylistError.invalidResponse }
            try skip(Int(rawLength))
        case .fixed32: try skip(4)
        }
    }
    private mutating func skip(_ count: Int) throws {
        guard count >= 0, index + count <= endIndex else { throw BiliListenerPlaylistError.invalidResponse }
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
            case (4, .lengthDelimited): items.append(try decodeDetailItem(reader.readLengthDelimited()))
            case (7, .lengthDelimited):
                var pag = BiliProtoReader(bytes: try reader.readLengthDelimited())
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
        let bytes = [UInt8](data)
        guard bytes.count >= 5 else { throw BiliListenerPlaylistError.invalidResponse }
        var index = 0
        while index + 5 <= bytes.count {
            let compressed = bytes[index]
            let length = Int(bytes[index + 1]) << 24 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 8
                | Int(bytes[index + 4])
            let payloadStart = index + 5
            let payloadEnd = payloadStart + length
            guard length >= 0, payloadEnd <= bytes.count else { throw BiliListenerPlaylistError.invalidResponse }
            let payload = Data(bytes[payloadStart..<payloadEnd])
            if !payload.isEmpty {
                switch compressed {
                case 0: return payload
                case 1: return try inflateGZIP(payload)
                default: throw BiliListenerPlaylistError.invalidResponse
                }
            }
            index = payloadEnd
        }
        throw BiliListenerPlaylistError.invalidResponse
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
    private static func decodeDetailItem(_ bytes: [UInt8]) throws -> BiliListenerDetailItem {
        var reader = BiliProtoReader(bytes: bytes)
        var result = BiliListenerDetailItem()
        while !reader.isAtEnd {
            let key = try reader.readKey()
            switch (key.field, key.wire) {
            case (1, .lengthDelimited):
                var item = BiliProtoReader(bytes: try reader.readLengthDelimited())
                while !item.isAtEnd {
                    let ik = try item.readKey()
                    switch (ik.field, ik.wire) {
                    case (3, .varint): result.itemAID = try item.readVarint()
                    case (4, .varint): result.cids.append(try item.readVarint())
                    case (4, .lengthDelimited):
                        var packed = BiliProtoReader(bytes: try item.readLengthDelimited())
                        while !packed.isAtEnd { result.cids.append(try packed.readVarint()) }
                    default: try item.skipField(wire: ik.wire)
                    }
                }
            case (2, .lengthDelimited):
                var arc = BiliProtoReader(bytes: try reader.readLengthDelimited())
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
                var pr = BiliProtoReader(bytes: try reader.readLengthDelimited())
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
                var ow = BiliProtoReader(bytes: try reader.readLengthDelimited())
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

struct SponsorBlockSegment: Identifiable, Codable, Equatable, Sendable {
    private static let titles: [String: String] = ["sponsor": "赞助", "selfpromo": "推广", "interaction": "互动提醒",
        "intro": "开场", "outro": "片尾", "preview": "预览", "padding": "填充", "filler": "离题", "music_offtopic": "非音乐"]
    var id: String { uuid }
    let uuid, category, actionType: String
    let startTime, endTime: TimeInterval
    let videoDuration: TimeInterval?
    let votes: Int?
    var isSkippable: Bool { actionType.lowercased() == "skip" && endTime > startTime }
    var title: String { Self.titles[category.lowercased()] ?? "空降片段" }
}

struct SponsorBlockSkipEvent: Equatable, Sendable {
    let segment: SponsorBlockSegment
    let fromTime: TimeInterval
    let skippedAt: Date
}

private struct SponsorBlockSegmentResponse: Decodable {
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

final class SponsorBlockService: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession
    private let retryDelay: Duration
    init(baseURL: URL = URL(string: "https://www.bsbsb.top")!, session: URLSession = .shared,
        retryDelay: Duration = .seconds(1)) {
        self.baseURL = baseURL
        self.session = session
        self.retryDelay = retryDelay
    }
    func fetchSkipSegments(bvid: String, cid: Int) async throws -> [SponsorBlockSegment] {
        for attempt in 0..<3 {
            try Task.checkCancellation()
            do { return try await fetchSkipSegmentsOnce(bvid: bvid, cid: cid) } catch {
                try Task.checkCancellation()
                let retryable: Bool
                if let error = error as? URLError {
                    retryable = error.code != .cancelled
                } else if let apiError = error as? BiliAPIError, case .api(let code, _) = apiError {
                    retryable = (500...599).contains(code)
                } else { retryable = false }
                guard retryable, attempt < 2 else { throw error }
                try await Task.sleep(for: retryDelay)
            }
        }
        throw URLError(.unknown)
    }
    private func fetchSkipSegmentsOnce(bvid: String, cid: Int) async throws -> [SponsorBlockSegment] {
        guard
            var components = URLComponents(
                url: baseURL.appendingPathComponent("/api/skipSegments"), resolvingAgainstBaseURL: false)
        else { throw BiliAPIError.invalidURL }
        components.queryItems = [URLQueryItem(name: "videoID", value: bvid),
            URLQueryItem(name: "cid", value: String(cid))]
        guard let url = components.url else { throw BiliAPIError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("cc.bili", forHTTPHeaderField: "Origin")
        request.setValue("cc.bili/1.0", forHTTPHeaderField: "X-Ext-Version")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if httpResponse.statusCode == 404 { return [] }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw BiliAPIError.api(code: httpResponse.statusCode,
                message: HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode))
        }
        return try JSONDecoder().decode([SponsorBlockSegmentResponse].self, from: data).compactMap { r in
            guard r.segment.count >= 2, r.segment[0].isFinite, r.segment[1].isFinite, r.segment[0] >= 0,
                r.segment[1] > r.segment[0]
            else { return nil }
            return SponsorBlockSegment(uuid: r.uuid, category: r.category, actionType: r.actionType ?? "skip",
                startTime: r.segment[0], endTime: r.segment[1], videoDuration: r.videoDuration, votes: r.votes)
        }.filter(\.isSkippable).sorted { $0.startTime < $1.startTime }
    }
    func reportViewed(uuid: String) async {
        guard
            let url = URLComponents(
                url: baseURL.appendingPathComponent("/api/viewedVideoSponsorTime"), resolvingAgainstBaseURL: false)?.url
        else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("cc.bili", forHTTPHeaderField: "Origin")
        request.setValue("cc.bili/1.0", forHTTPHeaderField: "X-Ext-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONEncoder().encode(["UUID": uuid])
        _ = try? await session.data(for: request)
    }
}
