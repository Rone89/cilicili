import Foundation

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
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000)
        }
        return String(value)
    }

    static func duration(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "--:--" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func relativeTime(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let now = Date()
        let seconds = max(0, Int(now.timeIntervalSince(date)))

        if seconds < 60 {
            return "刚刚"
        }
        if seconds < 3600 {
            return "\(seconds / 60)分钟前"
        }
        if seconds < 86_400 {
            return "\(seconds / 3600)小时前"
        }
        if seconds < 604_800 {
            return "\(seconds / 86_400)天前"
        }

        return formatDate(date, relativeTo: now)
    }

    static func publishDate(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "-" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return formatDate(date, relativeTo: Date())
    }

    static func accountMessageDateTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        let components = dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let year = components.year,
            let month = components.month,
            let day = components.day,
            let hour = components.hour,
            let minute = components.minute
        else {
            return nil
        }
        return String(format: "%04d-%02d-%02d %02d:%02d", year, month, day, hour, minute)
    }

    private static func formatDate(_ date: Date, relativeTo now: Date) -> String {
        let nowReference = now.timeIntervalSinceReferenceDate
        let (dateComponents, nowYear) = calendarLock.withLock {
            let comps = gregorianCalendar.dateComponents([.year, .month, .day], from: date)
            let currentYear: Int
            if let cachedCurrentYear, abs(nowReference - cachedCurrentYearTimestamp) < 60 {
                currentYear = cachedCurrentYear
            } else {
                let resolvedYear = gregorianCalendar.component(.year, from: now)
                cachedCurrentYear = resolvedYear
                cachedCurrentYearTimestamp = nowReference
                currentYear = resolvedYear
            }
            return (comps, currentYear)
        }
        guard let year = dateComponents.year,
            let month = dateComponents.month,
            let day = dateComponents.day
        else {
            return "-"
        }
        return year == nowYear ? "\(month)月\(day)日" : "\(year)年\(month)月\(day)日"
    }

    private static func dateComponents(_ components: Set<Calendar.Component>, from date: Date) -> DateComponents {
        calendarLock.withLock {
            gregorianCalendar.dateComponents(components, from: date)
        }
    }
}
