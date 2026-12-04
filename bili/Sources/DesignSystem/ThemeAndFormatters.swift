import Foundation
import SwiftUI
import UIKit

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
    nonisolated static let defaultHex = "#FB7299"
    nonisolated static let previousDefaultHex = "#EE719E"
    nonisolated static let legacyDefaultHexes = ["#007AFF", "#FF2D55"]
    nonisolated static let toneHexes = [
        "#FB7299", "#FF2D55", "#AF52DE", "#5856D6", "#007AFF", "#5AC8FA", "#34C759", "#FF9500",
    ]
    static func normalizedHex(_ rawValue: String?) -> String? {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard trimmed.count == 6, trimmed.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(trimmed.uppercased())"
    }
    static func color(for hex: String) -> Color { Color(hexRGB: normalizedHex(hex) ?? defaultHex) ?? .pink }
    static func uiColor(for hex: String) -> UIColor { UIColor(color(for: hex)) }
    static func hexString(from color: Color) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return String(format: "#%02X%02X%02X", Int(round(red * 255)), Int(round(green * 255)), Int(round(blue * 255)))
    }
}

extension Color {
    init?(hexRGB: String) {
        guard let normalized = AppThemeTintColor.normalizedHex(hexRGB),
            let value = Int(String(normalized.dropFirst()), radix: 16)
        else { return nil }
        self.init(
            red: Double((value >> 16) & 0xff) / 255.0, green: Double((value >> 8) & 0xff) / 255.0,
            blue: Double(value & 0xff) / 255.0)
    }
}

private struct AppThemeTintColorKey: EnvironmentKey {
    static let defaultValue: Color = AppThemeTintColor.color(for: AppThemeTintColor.defaultHex)
}

extension EnvironmentValues {
    var appThemeTintColor: Color {
        get { self[AppThemeTintColorKey.self] }
        set { self[AppThemeTintColorKey.self] = newValue }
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
    let isFollowing, isLoading, canFollow: Bool
    let action: () -> Void
    private static let accent = Color(red: 0.98, green: 0.22, blue: 0.43)
    var body: some View {
        let fill = isFollowing ? Color(.tertiarySystemFill) : Self.accent.opacity(0.14)
        let stroke = isFollowing ? Color.secondary.opacity(0.16) : Self.accent.opacity(0.20)
        Button(action: action) {
            Text(isFollowing ? "已关注" : "关注").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.86)
                .padding(.horizontal, isFollowing ? 8 : 10).frame(minWidth: 56).frame(height: 28)
        }.buttonStyle(.plain).disabled(!canFollow || isLoading).opacity((canFollow && !isLoading) ? 1 : 0.58)
            .foregroundStyle(isFollowing ? Color.secondary : Self.accent).background {
                Capsule(style: .continuous).fill(fill)
            }.overlay { Capsule(style: .continuous).stroke(stroke, lineWidth: 0.7) }.accessibilityLabel(
                isFollowing ? "已关注" : "关注")
    }
}

nonisolated enum BiliFormatters {
    private static let calendarLock = NSLock()
    private static let gregorianCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }()
    private nonisolated(unsafe) static var cachedCurrentYear: Int?
    private nonisolated(unsafe) static var cachedCurrentYearTimestamp: TimeInterval = -.infinity
    static func compactCount(_ value: Int?) -> String {
        guard let value else { return "-" }
        if value >= 100_000_000 { return String(format: "%.1f亿", Double(value) / 100_000_000) }
        if value >= 10_000 { return String(format: "%.1f万", Double(value) / 10_000) }
        return String(value)
    }
    static func duration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "--:--" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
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
        let comps = calendarLock.withLock {
            gregorianCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        }
        guard let y = comps.year, let m = comps.month, let d = comps.day, let h = comps.hour, let min = comps.minute
        else { return nil }
        return String(format: "%04d-%02d-%02d %02d:%02d", y, m, d, h, min)
    }
    private static func formatDate(_ date: Date, relativeTo now: Date) -> String {
        let nowReference = now.timeIntervalSinceReferenceDate
        let (comps, nowYear) = calendarLock.withLock {
            let comps = gregorianCalendar.dateComponents([.year, .month, .day], from: date)
            let currentYear: Int
            if let cachedCurrentYear, abs(nowReference - cachedCurrentYearTimestamp) < 60 {
                currentYear = cachedCurrentYear
            } else {
                let resolved = gregorianCalendar.component(.year, from: now)
                cachedCurrentYear = resolved
                cachedCurrentYearTimestamp = nowReference
                currentYear = resolved
            }
            return (comps, currentYear)
        }
        guard let year = comps.year, let month = comps.month, let day = comps.day else { return "-" }
        return year == nowYear ? "\(month)月\(day)日" : "\(year)年\(month)月\(day)日"
    }
}
