import Foundation
import SwiftUI
import UIKit
import os

enum AppLiquidGlassStylePreference: String, CaseIterable, Identifiable {
    case current
    static let storageKey = "cc.bili.display.liquidGlassStylePreference.v1"
    static let defaultValue: AppLiquidGlassStylePreference = .current
    var id: String { rawValue }
    init(storedRawValue: String?) { self = Self(rawValue: storedRawValue ?? "") ?? Self.defaultValue }
    var title: String { "这才叫液态玻璃" }
    var detail: String { "保留偏透明、轻着色和播放器清透玻璃效果。" }
}

enum AppThemeTintColor {
    nonisolated struct TonePreset: Identifiable, Hashable, Sendable {
        let hex: String
        let name: String
        let lightHex: String
        let lightHighContrastHex: String
        let darkHex: String
        let darkHighContrastHex: String
        let filledSurfaceHex: String
        let filledSurfaceHighContrastHex: String
        let softChipLightTextHex: String
        let darkFilledSurfaceHex: String?
        init(
            hex: String, name: String, lightHex: String, lightHighContrastHex: String,
            darkHex: String, darkHighContrastHex: String, filledSurfaceHex: String,
            filledSurfaceHighContrastHex: String, softChipLightTextHex: String,
            darkFilledSurfaceHex: String? = nil
        ) {
            self.hex = hex
            self.name = name
            self.lightHex = lightHex
            self.lightHighContrastHex = lightHighContrastHex
            self.darkHex = darkHex
            self.darkHighContrastHex = darkHighContrastHex
            self.filledSurfaceHex = filledSurfaceHex
            self.filledSurfaceHighContrastHex = filledSurfaceHighContrastHex
            self.softChipLightTextHex = softChipLightTextHex
            self.darkFilledSurfaceHex = darkFilledSurfaceHex
        }
        var id: String { hex }
    }

    nonisolated static let defaultHex = "#FB7299"
    nonisolated static let previousDefaultHex = "#EE719E"
    nonisolated static let legacyDefaultHexes = ["#007AFF", "#FF2D55"]
    nonisolated static let tonePresets: [TonePreset] = [
        TonePreset(
            hex: "#FB7299", name: "樱花粉", lightHex: "#C82860", lightHighContrastHex: "#A6184C",
            darkHex: "#FF6B98", darkHighContrastHex: "#FF94B5", filledSurfaceHex: "#D6336B",
            filledSurfaceHighContrastHex: "#B01E52", softChipLightTextHex: "#B01E52",
            darkFilledSurfaceHex: "#D6336B"),
        TonePreset(
            hex: "#FF2D55", name: "绯红", lightHex: "#E8254E", lightHighContrastHex: "#C91E45",
            darkHex: "#F03E62", darkHighContrastHex: "#FF7A94", filledSurfaceHex: "#E8254E",
            filledSurfaceHighContrastHex: "#C91E45", softChipLightTextHex: "#A81738"),
        TonePreset(
            hex: "#AF52DE", name: "紫罗兰", lightHex: "#AF52DE", lightHighContrastHex: "#8932B8",
            darkHex: "#BF5AF2", darkHighContrastHex: "#DF9CFF", filledSurfaceHex: "#AF52DE",
            filledSurfaceHighContrastHex: "#8932B8", softChipLightTextHex: "#72269C"),
        TonePreset(
            hex: "#5856D6", name: "靛青", lightHex: "#5856D6", lightHighContrastHex: "#4644B8",
            darkHex: "#7876F0", darkHighContrastHex: "#A5A3FF", filledSurfaceHex: "#5856D6",
            filledSurfaceHighContrastHex: "#4644B8", softChipLightTextHex: "#37359E"),
        TonePreset(
            hex: "#007AFF", name: "湛蓝", lightHex: "#007AFF", lightHighContrastHex: "#0062CC",
            darkHex: "#0A84FF", darkHighContrastHex: "#64B5FF", filledSurfaceHex: "#007AFF",
            filledSurfaceHighContrastHex: "#0062CC", softChipLightTextHex: "#0050A8"),
        TonePreset(
            hex: "#5AC8FA", name: "青碧", lightHex: "#00889B", lightHighContrastHex: "#006A78",
            darkHex: "#0099AD", darkHighContrastHex: "#5AD4F0", filledSurfaceHex: "#00889B",
            filledSurfaceHighContrastHex: "#006A78", softChipLightTextHex: "#005662"),
        TonePreset(
            hex: "#34C759", name: "翠绿", lightHex: "#249A47", lightHighContrastHex: "#1B7A37",
            darkHex: "#28A745", darkHighContrastHex: "#5CE076", filledSurfaceHex: "#249A47",
            filledSurfaceHighContrastHex: "#1B7A37", softChipLightTextHex: "#14622B"),
        TonePreset(
            hex: "#FF9500", name: "琥珀", lightHex: "#C96A00", lightHighContrastHex: "#A65300",
            darkHex: "#D97706", darkHighContrastHex: "#FFB340", filledSurfaceHex: "#C96A00",
            filledSurfaceHighContrastHex: "#A65300", softChipLightTextHex: "#8C4500"),
    ]
    nonisolated static let toneHexes = tonePresets.map(\.hex)
    nonisolated private struct ColorCache: Sendable {
        var uiColors: [String: UIColor] = [:]
        var colors: [String: Color] = [:]
        var filledSurfaceUIColors: [String: UIColor] = [:]
        var filledSurfaceColors: [String: Color] = [:]
        var softBadgeTextUIColors: [String: UIColor] = [:]
        var softBadgeTextColors: [String: Color] = [:]
        var swatchCheckmarkUIColors: [String: UIColor] = [:]
        var swatchCheckmarkColors: [String: Color] = [:]
    }

    nonisolated private static let maxCustomCacheEntries = 128
    nonisolated private static let presetHexSet: Set<String> = Set(tonePresets.map(\.hex))
    nonisolated private static let colorCache = OSAllocatedUnfairLock(initialState: ColorCache())

    nonisolated static let liveSenderTealUI = UIColor { traits in
        let isHigh = traits.accessibilityContrast == .high
        if traits.userInterfaceStyle == .dark {
            return staticUIColor(hex: isHigh ? "#7CE4F5" : "#40C8E0")
        }
        return staticUIColor(hex: isHigh ? "#004F5A" : "#006A78")
    }
    nonisolated static let liveSenderTeal = Color(uiColor: liveSenderTealUI)

    nonisolated private static func pruneNonPresetEntriesIfNeeded<Value>(_ dictionary: inout [String: Value]) {
        guard dictionary.count >= maxCustomCacheEntries else { return }
        dictionary = dictionary.filter { presetHexSet.contains($0.key) }
    }

    nonisolated static func preset(for hex: String) -> TonePreset? {
        guard let normalized = normalizedHex(hex) else { return nil }
        return tonePresets.first { $0.hex == normalized }
    }

    nonisolated static func displayName(for hex: String) -> String {
        if let preset = preset(for: hex) { return preset.name }
        return normalizedHex(hex) ?? hex
    }

    nonisolated static func normalizedHex(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard trimmed.count == 6, trimmed.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(trimmed.uppercased())"
    }

    nonisolated static func color(for hex: String) -> Color {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.colors[normalized] }) {
            return cached
        }
        let created = Color(uiColor: uiColor(for: normalized))
        return colorCache.withLock { cache in
            if let existing = cache.colors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.colors)
            cache.colors[normalized] = created
            return created
        }
    }

    nonisolated static func relativeLuminance(of color: UIColor) -> CGFloat {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        func linearize(_ channel: CGFloat) -> CGFloat {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    nonisolated static func swatchCheckmarkUIColor(for hex: String) -> UIColor {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.swatchCheckmarkUIColors[normalized] }) {
            return cached
        }
        let base = uiColor(for: normalized)
        let created = UIColor { traits in
            let resolved = base.resolvedColor(with: traits)
            return relativeLuminance(of: resolved) > 0.45 ? .black : .white
        }
        return colorCache.withLock { cache in
            if let existing = cache.swatchCheckmarkUIColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.swatchCheckmarkUIColors)
            cache.swatchCheckmarkUIColors[normalized] = created
            return created
        }
    }

    nonisolated static func swatchCheckmarkColor(for hex: String) -> Color {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.swatchCheckmarkColors[normalized] }) {
            return cached
        }
        let created = Color(uiColor: swatchCheckmarkUIColor(for: normalized))
        return colorCache.withLock { cache in
            if let existing = cache.swatchCheckmarkColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.swatchCheckmarkColors)
            cache.swatchCheckmarkColors[normalized] = created
            return created
        }
    }

    nonisolated static func uiColor(for hex: String) -> UIColor {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.uiColors[normalized] }) {
            return cached
        }
        let created: UIColor
        if let preset = preset(for: normalized) {
            created = UIColor { traits in
                let isHigh = traits.accessibilityContrast == .high
                if traits.userInterfaceStyle == .dark {
                    return staticUIColor(hex: isHigh ? preset.darkHighContrastHex : preset.darkHex)
                }
                return staticUIColor(hex: isHigh ? preset.lightHighContrastHex : preset.lightHex)
            }
        } else {
            let base = staticUIColor(hex: normalized)
            created = UIColor { traits in
                let isHigh = traits.accessibilityContrast == .high
                if traits.userInterfaceStyle == .dark {
                    return calibratedColor(base, against: staticUIColor(hex: "#1C1C1E"), minimumRatio: isHigh ? 6.5 : 4.8, lighten: true)
                }
                return calibratedColor(base, against: staticUIColor(hex: "#F2F2F7"), minimumRatio: isHigh ? 4.8 : 3.2, lighten: false)
            }
        }
        return colorCache.withLock { cache in
            if let existing = cache.uiColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.uiColors)
            cache.uiColors[normalized] = created
            return created
        }
    }

    nonisolated static func filledSurfaceColor(for hex: String) -> Color {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.filledSurfaceColors[normalized] }) {
            return cached
        }
        let created = Color(uiColor: filledSurfaceUIColor(for: normalized))
        return colorCache.withLock { cache in
            if let existing = cache.filledSurfaceColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.filledSurfaceColors)
            cache.filledSurfaceColors[normalized] = created
            return created
        }
    }

    nonisolated static func filledSurfaceUIColor(for hex: String) -> UIColor {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.filledSurfaceUIColors[normalized] }) {
            return cached
        }
        let created: UIColor
        if let preset = preset(for: normalized) {
            created = UIColor { traits in
                if traits.accessibilityContrast == .high {
                    return staticUIColor(hex: preset.filledSurfaceHighContrastHex)
                }
                if traits.userInterfaceStyle == .dark {
                    return staticUIColor(hex: preset.darkFilledSurfaceHex ?? preset.darkHex)
                }
                return staticUIColor(hex: preset.filledSurfaceHex)
            }
        } else {
            let base = staticUIColor(hex: normalized)
            created = UIColor { traits in
                let isHigh = traits.accessibilityContrast == .high
                return calibratedColor(base, against: .white, minimumRatio: isHigh ? 5.2 : 3.5, lighten: false)
            }
        }
        return colorCache.withLock { cache in
            if let existing = cache.filledSurfaceUIColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.filledSurfaceUIColors)
            cache.filledSurfaceUIColors[normalized] = created
            return created
        }
    }

    nonisolated static func softBadgeTextColor(for hex: String) -> Color {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.softBadgeTextColors[normalized] }) {
            return cached
        }
        let created = Color(uiColor: softBadgeTextUIColor(for: normalized))
        return colorCache.withLock { cache in
            if let existing = cache.softBadgeTextColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.softBadgeTextColors)
            cache.softBadgeTextColors[normalized] = created
            return created
        }
    }

    nonisolated static func softBadgeTextUIColor(for hex: String) -> UIColor {
        let normalized = normalizedHex(hex) ?? defaultHex
        if let cached = colorCache.withLock({ $0.softBadgeTextUIColors[normalized] }) {
            return cached
        }
        let created: UIColor
        if let preset = preset(for: normalized) {
            created = UIColor { traits in
                let isHigh = traits.accessibilityContrast == .high
                if traits.userInterfaceStyle == .dark {
                    return staticUIColor(hex: isHigh ? preset.darkHighContrastHex : preset.darkHex)
                }
                return staticUIColor(hex: isHigh ? preset.lightHighContrastHex : preset.softChipLightTextHex)
            }
        } else {
            created = uiColor(for: normalized)
        }
        return colorCache.withLock { cache in
            if let existing = cache.softBadgeTextUIColors[normalized] { return existing }
            pruneNonPresetEntriesIfNeeded(&cache.softBadgeTextUIColors)
            cache.softBadgeTextUIColors[normalized] = created
            return created
        }
    }

    static func hexString(from color: Color) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return String(format: "#%02X%02X%02X", Int(round(red * 255)), Int(round(green * 255)), Int(round(blue * 255)))
    }

    nonisolated static func srgbComponents(hex: String) -> (r: Double, g: Double, b: Double)? {
        guard let normalized = normalizedHex(hex), let value = Int(String(normalized.dropFirst()), radix: 16) else {
            return nil
        }
        return (
            Double((value >> 16) & 0xff) / 255.0,
            Double((value >> 8) & 0xff) / 255.0,
            Double(value & 0xff) / 255.0
        )
    }

    nonisolated static func staticUIColor(hex: String) -> UIColor {
        guard let c = srgbComponents(hex: hex) else { return .systemPink }
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    nonisolated static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? (v / 12.92) : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    nonisolated static func wcagContrastRatio(between first: UIColor, and second: UIColor) -> Double {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard first.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
            second.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        else { return 1 }
        let l1 = relativeLuminance(r: Double(r1), g: Double(g1), b: Double(b1))
        let l2 = relativeLuminance(r: Double(r2), g: Double(g2), b: Double(b2))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    nonisolated private static func calibratedColor(
        _ base: UIColor, against background: UIColor, minimumRatio: Double, lighten: Bool
    ) -> UIColor {
        if wcagContrastRatio(between: base, and: background) >= minimumRatio { return base }
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 1
        guard base.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha) else { return base }
        var current = base
        for step in 1...24 {
            let progress = CGFloat(step) / 24.0
            let candidate: UIColor
            if lighten {
                let targetBri = min(1.0, bri + (1.0 - bri) * progress)
                let targetSat = max(0.28, sat * (1.0 - 0.35 * progress))
                candidate = UIColor(hue: hue, saturation: targetSat, brightness: targetBri, alpha: 1)
            } else {
                let targetBri = max(0.18, bri * (1.0 - 0.72 * progress))
                let targetSat = min(1.0, sat + (1.0 - sat) * 0.25 * progress)
                candidate = UIColor(hue: hue, saturation: targetSat, brightness: targetBri, alpha: 1)
            }
            current = candidate
            if wcagContrastRatio(between: candidate, and: background) >= minimumRatio { return candidate }
        }
        return current
    }
}

extension Color {
    init?(hexRGB: String) {
        guard let c = AppThemeTintColor.srgbComponents(hex: hexRGB) else { return nil }
        self.init(red: c.r, green: c.g, blue: c.b)
    }
}

private struct AppThemeTintColorKey: EnvironmentKey {
    static let defaultValue: Color = AppThemeTintColor.color(for: AppThemeTintColor.defaultHex)
}

private struct AppThemeTintFillColorKey: EnvironmentKey {
    static let defaultValue: Color = AppThemeTintColor.filledSurfaceColor(for: AppThemeTintColor.defaultHex)
}

private struct AppThemeSoftBadgeTextColorKey: EnvironmentKey {
    static let defaultValue: Color = AppThemeTintColor.softBadgeTextColor(for: AppThemeTintColor.defaultHex)
}

extension EnvironmentValues {
    var appThemeTintColor: Color {
        get { self[AppThemeTintColorKey.self] }
        set { self[AppThemeTintColorKey.self] = newValue }
    }
    var appThemeTintFillColor: Color {
        get { self[AppThemeTintFillColorKey.self] }
        set { self[AppThemeTintFillColorKey.self] = newValue }
    }
    var appThemeSoftBadgeTextColor: Color {
        get { self[AppThemeSoftBadgeTextColorKey.self] }
        set { self[AppThemeSoftBadgeTextColorKey.self] = newValue }
    }
}

struct BilibiliUPBadge: View {
    let size: CGFloat
    var color: Color = .secondary
    var body: some View {
        Image("BilibiliUPBadge").resizable().renderingMode(.template).scaledToFit().foregroundStyle(color).frame(
            width: size, height: size
        ).accessibilityHidden(true)
    }
}

struct DetailToolbarFollowButton: View {
    @Environment(\.appThemeSoftBadgeTextColor) private var badgeTextColor
    @Environment(\.appThemeTintColor) private var appTintColor
    let isFollowing, isLoading, canFollow: Bool
    let action: () -> Void
    var body: some View {
        let fill = isFollowing ? Color(.tertiarySystemFill) : appTintColor.opacity(0.12)
        let stroke = isFollowing ? Color.secondary.opacity(0.16) : appTintColor.opacity(0.24)
        Button(action: action) {
            Text(isFollowing ? "已关注" : "关注").font(.caption.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, isFollowing ? 10 : 12).frame(minWidth: 58, minHeight: 30)
        }.buttonStyle(.plain).disabled(!canFollow || isLoading).opacity((canFollow && !isLoading) ? 1 : 0.58)
            .foregroundStyle(isFollowing ? Color.secondary : badgeTextColor).background {
                Capsule(style: .continuous).fill(fill)
            }.overlay { Capsule(style: .continuous).stroke(stroke, lineWidth: 0.7) }.contentShape(Capsule())
            .accessibilityLabel(isFollowing ? "已关注" : "关注")
    }
}

nonisolated enum BiliFormatters {
    private struct CalendarState: Sendable {
        let calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .autoupdatingCurrent
            return calendar
        }()
        var cachedCurrentYear: Int?
        var cachedCurrentYearTimestamp: TimeInterval = -.infinity
    }
    private static let calendarState = OSAllocatedUnfairLock(initialState: CalendarState())
    private static let twoDigitTable: [String] = (0..<60).map { $0 < 10 ? "0\($0)" : "\($0)" }
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
    static func lowercaseHex<B: ContiguousBytes>(_ bytes: B) -> String {
        bytes.withUnsafeBytes { rawBuffer in
            let count = rawBuffer.count
            guard count > 0 else { return "" }
            let src = rawBuffer.bindMemory(to: UInt8.self)
            return String(unsafeUninitializedCapacity: count * 2) { dst in
                var writeIndex = 0
                for i in 0..<count {
                    let byte = src[i]
                    dst[writeIndex] = hexDigits[Int(byte >> 4)]
                    dst[writeIndex + 1] = hexDigits[Int(byte & 0x0F)]
                    writeIndex += 2
                }
                return writeIndex
            }
        }
    }
    @inline(__always) private static func twoDigits(_ value: Int) -> String {
        if value >= 0 && value < 60 { return twoDigitTable[value] }
        if value >= 0 && value < 10 { return "0\(value)" }
        return String(value)
    }
    @inline(__always) private static func fourDigits(_ value: Int) -> String {
        if value >= 1000 { return String(value) }
        if value >= 100 { return "0\(value)" }
        if value >= 10 { return "00\(value)" }
        if value >= 0 { return "000\(value)" }
        return String(value)
    }
    static func compactCount(_ value: Int?) -> String {
        guard let value else { return "-" }
        if value >= 100_000_000 {
            let tenths = Int((Double(value) / 10_000_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)亿"
        }
        if value >= 10_000 {
            let tenths = Int((Double(value) / 1_000.0).rounded(.toNearestOrEven))
            return "\(tenths / 10).\(tenths % 10)万"
        }
        return String(value)
    }
    static func duration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "--:--" }
        return clockDuration(seconds, padLeadingMinutes: true)
    }
    static func clockDuration(_ seconds: Int, padLeadingMinutes: Bool = true) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 { return "\(h):\(twoDigits(m)):\(twoDigits(s))" }
        return padLeadingMinutes ? "\(twoDigits(m)):\(twoDigits(s))" : "\(m):\(twoDigits(s))"
    }
    static func fixedDecimal(_ value: Double, fractionDigits: Int) -> String {
        guard value.isFinite else {
            return String(format: "%.\(max(fractionDigits, 0))f", value)
        }
        let scale: Double
        let divisor: Int64
        switch fractionDigits {
        case 1:
            scale = 10
            divisor = 10
        case 2:
            scale = 100
            divisor = 100
        case 3:
            scale = 1_000
            divisor = 1_000
        default:
            return String(format: "%.\(max(fractionDigits, 0))f", value)
        }
        let absScaled = (abs(value) * scale).rounded()
        guard absScaled < Double(Int64.max / 2) else {
            return String(format: "%.\(fractionDigits)f", value)
        }
        let total = Int64(absScaled)
        let integerPart = total / divisor
        let fractionPart = total % divisor
        let signPrefix = value.sign == .minus ? "-" : ""
        switch fractionDigits {
        case 1:
            return "\(signPrefix)\(integerPart).\(fractionPart)"
        case 2:
            let frac = fractionPart < 10 ? "0\(fractionPart)" : "\(fractionPart)"
            return "\(signPrefix)\(integerPart).\(frac)"
        default:
            let frac: String =
                if fractionPart < 10 {
                    "00\(fractionPart)"
                } else if fractionPart < 100 {
                    "0\(fractionPart)"
                } else {
                    "\(fractionPart)"
                }
            return "\(signPrefix)\(integerPart).\(frac)"
        }
    }
    static func relativeTime(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let now = Date()
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60)分钟前" }
        if seconds < 86_400 { return "\(seconds / 3600)小时前" }
        if seconds < 604_800 { return "\(seconds / 86_400)天前" }
        return formatDate(date, relativeTo: now)
    }
    static func publishDate(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "-" }
        return formatDate(Date(timeIntervalSince1970: TimeInterval(timestamp)), relativeTo: Date())
    }
    static func accountMessageDateTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        let comps = calendarState.withLock { state in
            state.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        }
        guard let y = comps.year, let m = comps.month, let d = comps.day, let h = comps.hour, let min = comps.minute
        else { return nil }
        return "\(fourDigits(y))-\(twoDigits(m))-\(twoDigits(d)) \(twoDigits(h)):\(twoDigits(min))"
    }
    private static func formatDate(_ date: Date, relativeTo now: Date) -> String {
        let nowReference = now.timeIntervalSinceReferenceDate
        let (comps, nowYear) = calendarState.withLock { state in
            let comps = state.calendar.dateComponents([.year, .month, .day], from: date)
            let currentYear: Int
            if let cached = state.cachedCurrentYear, abs(nowReference - state.cachedCurrentYearTimestamp) < 60 {
                currentYear = cached
            } else {
                let resolved = state.calendar.component(.year, from: now)
                state.cachedCurrentYear = resolved
                state.cachedCurrentYearTimestamp = nowReference
                currentYear = resolved
            }
            return (comps, currentYear)
        }
        guard let year = comps.year, let month = comps.month, let day = comps.day else { return "-" }
        return year == nowYear ? "\(month)月\(day)日" : "\(year)年\(month)月\(day)日"
    }
}

// MARK: - Dynamic Alpha Multiplication Helper

extension UIColor {
    /// Multiplies the resolved dynamic color's intrinsic alpha (e.g. `separator` ~0.29, `tertiarySystemFill` ~0.12)
    /// to match SwiftUI's `Color(.separator).opacity(factor)` instead of overwriting alpha with `withAlphaComponent`.
    nonisolated func biliMultipliedAlpha(_ factor: CGFloat, traits: UITraitCollection) -> UIColor {
        let resolved = resolvedColor(with: traits)
        let clamped = min(max(factor, 0), 1)
        return resolved.withAlphaComponent(resolved.cgColor.alpha * clamped)
    }
}

// MARK: - Unified Pure UIKit Remote Image Loader

nonisolated struct BiliNativeRemoteImageRequest: Equatable, Sendable {
    let cacheKey: String
    let primaryURL: URL?
    let fallbackURL: URL?
    let scale: CGFloat
    let targetPixelSize: Int
    let priority: RemoteImageLoadPriority

    init(
        cacheKey: String,
        primaryURL: URL?,
        fallbackURL: URL? = nil,
        scale: CGFloat,
        targetPixelSize: Int,
        priority: RemoteImageLoadPriority = .visible
    ) {
        self.cacheKey = cacheKey
        self.primaryURL = primaryURL
        self.fallbackURL = fallbackURL
        self.scale = scale
        self.targetPixelSize = targetPixelSize
        self.priority = priority
    }
}

@MainActor final class BiliNativeRemoteImageLoader {
    typealias MemoryLookup = @MainActor (URL, CGFloat, Int) -> UIImage?
    typealias AsyncFetch = @Sendable (URL, CGFloat, Int, RemoteImageLoadPriority) async -> UIImage?

    private let memoryLookup: MemoryLookup
    private let asyncFetch: AsyncFetch

    private(set) var loadedKey: String?
    private(set) var loadingKey: String?
    private var loadGeneration: Int = 0
    private var loadTask: Task<Void, Never>?

    init(
        memoryLookup: @escaping MemoryLookup = { url, scale, targetPixelSize in
            RemoteImageDecodedMemoryStore.shared.image(
                for: url, scale: scale, targetPixelSize: targetPixelSize)
        },
        asyncFetch: @escaping AsyncFetch = { url, scale, targetPixelSize, priority in
            await RemoteImageCache.shared.load(
                url: url, scale: scale, targetPixelSize: targetPixelSize, priority: priority)
        }
    ) {
        self.memoryLookup = memoryLookup
        self.asyncFetch = asyncFetch
    }

    var hasInFlightTask: Bool { loadTask != nil }

    func cancel() {
        loadGeneration &+= 1
        loadTask?.cancel()
        loadTask = nil
        loadedKey = nil
        loadingKey = nil
    }

    /// Loads an image synchronously from the decoded memory store or asynchronously via `asyncFetch`.
    /// Leaves `loadedKey` and `loadingKey` cleared on cancellation or `nil` result so future calls can retry.
    func load(
        _ request: BiliNativeRemoteImageRequest,
        hasDisplayedImage: Bool,
        taskPriority: TaskPriority? = nil,
        onClear: () -> Void,
        onImage: @escaping @MainActor (UIImage) -> Void
    ) {
        if loadedKey == request.cacheKey, hasDisplayedImage {
            return
        }
        if loadingKey == request.cacheKey, loadTask != nil {
            return
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        loadTask?.cancel()
        loadTask = nil
        loadedKey = nil
        loadingKey = nil

        guard let primaryURL = request.primaryURL ?? request.fallbackURL else {
            onClear()
            return
        }

        let syncCached =
            request.primaryURL.flatMap { memoryLookup($0, request.scale, request.targetPixelSize) }
            ?? request.fallbackURL.flatMap { memoryLookup($0, request.scale, request.targetPixelSize) }
        if let syncCached {
            loadedKey = request.cacheKey
            onImage(syncCached)
            return
        }

        onClear()
        loadingKey = request.cacheKey
        let expectedKey = request.cacheKey
        let fallbackURL = request.fallbackURL
        let scale = request.scale
        let targetPixelSize = request.targetPixelSize
        let priority = request.priority
        let fetch = asyncFetch

        loadTask = Task(priority: taskPriority) { @MainActor [weak self] in
            let loaded = await fetch(primaryURL, scale, targetPixelSize, priority)
            let resolved: UIImage?
            if let loaded {
                resolved = loaded
            } else if let fallbackURL, fallbackURL != primaryURL, !Task.isCancelled {
                resolved = await fetch(fallbackURL, scale, targetPixelSize, priority)
            } else {
                resolved = nil
            }
            guard let self, self.loadGeneration == generation else { return }
            self.loadTask = nil
            self.loadingKey = nil
            guard !Task.isCancelled, let resolved else { return }
            self.loadedKey = expectedKey
            onImage(resolved)
        }
    }
}
