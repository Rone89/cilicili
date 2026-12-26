import Foundation

nonisolated struct DailyPicksProfileRenderSnapshot: Equatable, Sendable {
    let window: DailyPicksProfileWindow
    let summary: DailyPicksProfileSummary
    let trackedGrowthSnapshotCount: Int
    let personaTitle: String
    let personaSubtitle: String
}

nonisolated enum DailyPicksProfilePersona {
    static func describe(summary: DailyPicksProfileSummary) -> (title: String, subtitle: String) {
        guard summary.totalSignalCount > 0 else {
            return (
                "本机观看画像建立中",
                "仅在本机分析你的观看历史、收藏、稍后再看与关注列表，数据不出设备"
            )
        }

        let topRegions = summary.insights?.regionBreakdown.prefix(2).map(\.title) ?? summary.topRegionTitles.prefix(2).map { $0 }
        let peakHour = summary.insights?.peakHourRangeLabel
        let timeAdjective: String = {
            guard let peakHour else { return "" }
            if peakHour.contains("21") || peakHour.contains("22") || peakHour.contains("23") || peakHour.contains("00") || peakHour.contains("01") {
                return "深夜"
            }
            if peakHour.contains("06") || peakHour.contains("07") || peakHour.contains("08") || peakHour.contains("09") {
                return "晨间"
            }
            if peakHour.contains("12") || peakHour.contains("13") {
                return "午间"
            }
            if peakHour.contains("18") || peakHour.contains("19") || peakHour.contains("20") {
                return "晚间"
            }
            return ""
        }()

        let title: String
        if topRegions.count >= 2 {
            title = "\(timeAdjective)\(topRegions[0])与\(topRegions[1])探索者"
        } else if let first = topRegions.first {
            title = "\(timeAdjective)\(first)偏好观众"
        } else {
            title = "\(timeAdjective)多元内容观众"
        }

        var detailParts: [String] = []
        if let duration = summary.preferredDurationSeconds, duration > 0 {
            let mins = max(1, Int((Double(duration) / 60.0).rounded()))
            detailParts.append(duration < 60 ? "偏好 \(duration) 秒短视频" : "偏好约 \(mins) 分钟内容")
        }
        if let completion = summary.insights?.averageCompletionRate {
            let pct = Int((completion * 100).rounded())
            detailParts.append("平均完播率 \(pct)%")
        }
        if let peakHour, !peakHour.isEmpty {
            detailParts.append("活跃于 \(peakHour)")
        }
        let subtitle = detailParts.isEmpty ? "基于本机观看记录实时生成" : detailParts.joined(separator: " · ")
        return (title, subtitle)
    }
}
