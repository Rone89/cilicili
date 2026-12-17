import Foundation
import SwiftUI

/// Flow layout with `Layout.Cache` so tag clouds measure each chip once per layout pass.
struct DailyPicksCachedFlowLayout: Layout {
    struct Cache {
        var sizes: [CGSize] = []
    }

    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        if cache.sizes.count != subviews.count {
            updateCache(&cache, subviews: subviews)
        }
        let maxWidth = proposal.width ?? 320
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for size in cache.sizes {
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
        return CGSize(width: maxWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if cache.sizes.count != subviews.count {
            updateCache(&cache, subviews: subviews)
        }
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = cache.sizes[index]
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

/// Zero-`GeometryReader` proportional bar rendered with `Canvas` for 120Hz scrolling in lists.
struct DailyPicksProportionalBar: View {
    let share: Double
    let fillColor: Color
    var trackColor: Color = Color(.tertiarySystemFill)
    var height: CGFloat = 6

    var body: some View {
        let clamped = min(max(share, 0), 1)
        Canvas { context, size in
            let radius = size.height / 2
            let trackRect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(roundedRect: trackRect, cornerRadius: radius),
                with: .color(trackColor))
            guard clamped > 0 else { return }
            let fillWidth = max(size.height, size.width * CGFloat(clamped))
            let fillRect = CGRect(x: 0, y: 0, width: min(fillWidth, size.width), height: size.height)
            context.fill(
                Path(roundedRect: fillRect, cornerRadius: radius),
                with: .color(fillColor))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Inclusive trend badge pairing an explicit directional SF Symbol with accessible semantic color.
struct DailyPicksTrendBadge: View {
    enum Trend {
        case up, down, flat, new
    }

    let trend: Trend
    let text: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
                .font(.caption2.weight(.bold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(backgroundColor, in: Capsule())
    }

    private var symbolName: String {
        switch trend {
        case .up: "arrow.up.right"
        case .down: "arrow.down.right"
        case .flat: "minus"
        case .new: "sparkles"
        }
    }

    private var foregroundColor: Color {
        switch trend {
        case .up:
            colorScheme == .dark
                ? Color(red: 0.20, green: 0.78, blue: 0.35)
                : Color(red: 0.12, green: 0.56, blue: 0.24)
        case .down:
            colorScheme == .dark
                ? Color(red: 1.00, green: 0.62, blue: 0.04)
                : Color(red: 0.76, green: 0.35, blue: 0.00)
        case .flat:
            .secondary
        case .new:
            softBadgeTextColor
        }
    }

    private var backgroundColor: Color {
        switch trend {
        case .up:
            colorScheme == .dark
                ? Color(red: 0.20, green: 0.78, blue: 0.35).opacity(0.16)
                : Color(red: 0.12, green: 0.56, blue: 0.24).opacity(0.11)
        case .down:
            colorScheme == .dark
                ? Color(red: 1.00, green: 0.62, blue: 0.04).opacity(0.16)
                : Color(red: 0.76, green: 0.35, blue: 0.00).opacity(0.11)
        case .flat:
            Color(.tertiarySystemFill)
        case .new:
            appTintColor.opacity(0.14)
        }
    }
}

/// Interactive 24-hour distribution bar chart supporting tap/drag scrub and VoiceOver summaries.
struct DailyPicksInteractiveHourlyChart: View {
    let distribution: [Int]
    let peakLabel: String?
    let accentColor: Color
    let softBadgeTextColor: Color

    @State private var selectedHour: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var normalizedCounts: [Int] {
        if distribution.count == 24 { return distribution }
        return (0..<24).map { $0 < distribution.count ? distribution[$0] : 0 }
    }

    var body: some View {
        let counts = normalizedCounts
        let maxCount = max(counts.max() ?? 1, 1)
        let average = Double(counts.reduce(0, +)) / 24.0
        let barAreaHeight: CGFloat = 68

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("观看时段分布", systemImage: "chart.bar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let selectedHour {
                    let count = counts[selectedHour]
                    Text(String(format: "%02d:00–%02d:00 · %d 条", selectedHour, (selectedHour + 1) % 24, count))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(softBadgeTextColor)
                        .monospacedDigit()
                } else if let peakLabel, !peakLabel.isEmpty {
                    Text("高峰 \(peakLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("轻点柱条查看")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            GeometryReader { geo in
                let totalWidth = max(geo.size.width, 1)
                let avgY = average > 0 ? barAreaHeight - max(5, CGFloat(average / Double(maxCount)) * barAreaHeight) : nil

                ZStack(alignment: .bottomLeading) {
                    if let avgY {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: avgY))
                            path.addLine(to: CGPoint(x: totalWidth, y: avgY))
                        }
                        .stroke(Color.secondary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }

                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<24, id: \.self) { hour in
                            let count = counts[hour]
                            let ratio = Double(count) / Double(maxCount)
                            let isSelected = selectedHour == hour
                            let isPeak = ratio >= 0.72 && count > 0
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(
                                    isSelected
                                        ? accentColor
                                        : (isPeak
                                            ? accentColor.opacity(0.82)
                                            : (count > 0 ? accentColor.opacity(0.32) : Color(.tertiarySystemFill)))
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: max(5, CGFloat(ratio) * barAreaHeight))
                                .overlay {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .strokeBorder(accentColor, lineWidth: 1)
                                    }
                                }
                        }
                    }
                    .frame(height: barAreaHeight, alignment: .bottom)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = min(max(value.location.x / totalWidth, 0), 0.999)
                            let hour = min(max(Int(fraction * 24.0), 0), 23)
                            if selectedHour != hour {
                                Haptics.light()
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                    selectedHour = hour
                                }
                            }
                        }
                )
                .onTapGesture { location in
                    let fraction = min(max(location.x / totalWidth, 0), 0.999)
                    let hour = min(max(Int(fraction * 24.0), 0), 23)
                    Haptics.light()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        selectedHour = (selectedHour == hour) ? nil : hour
                    }
                }
            }
            .frame(height: barAreaHeight)

            HStack {
                Text("00:00")
                Spacer()
                Text("06:00")
                Spacer()
                Text("12:00")
                Spacer()
                Text("18:00")
                Spacer()
                Text("23:00")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("24 小时观看时段分布图表")
        .accessibilityValue(accessibilitySummary(counts: counts))
    }

    private func accessibilitySummary(counts: [Int]) -> String {
        let total = counts.reduce(0, +)
        guard total > 0 else { return "暂无观看记录" }
        let peakHour = counts.enumerated().max(by: { $0.element < $1.element })?.offset ?? 0
        let peakText = peakLabel.map { "，高峰时段 \($0)" } ?? ""
        return "共 \(total) 条观看记录\(peakText)，单小时最高出现在 \(peakHour) 点（\(counts[peakHour]) 条）"
    }
}

/// Interactive Monday-to-Sunday bar chart supporting tap/drag scrub and VoiceOver summaries.
struct DailyPicksInteractiveWeeklyChart: View {
    let dailyCounts: [Int]
    let peakHourRangeLabel: String?
    let accentColor: Color
    let softBadgeTextColor: Color

    @State private var selectedDayIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let dayNames = ["一", "二", "三", "四", "五", "六", "日"]

    private var normalizedCounts: [Int] {
        if dailyCounts.count == 7 { return dailyCounts }
        return (0..<7).map { $0 < dailyCounts.count ? dailyCounts[$0] : 0 }
    }

    var body: some View {
        let counts = normalizedCounts
        let maxCount = max(counts.max() ?? 1, 1)
        let total = counts.reduce(0, +)
        let average = Double(total) / 7.0
        let barAreaHeight: CGFloat = 62

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("每日观看节奏", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let selectedDayIndex {
                    let count = counts[selectedDayIndex]
                    let pct = total > 0 ? Int((Double(count) / Double(total) * 100).rounded()) : 0
                    Text("周\(dayNames[selectedDayIndex]) · \(count) 条（\(pct)%）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(softBadgeTextColor)
                        .monospacedDigit()
                } else if let peakHourRangeLabel, !peakHourRangeLabel.isEmpty {
                    Text("常看 \(peakHourRangeLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            GeometryReader { geo in
                let totalWidth = max(geo.size.width, 1)
                let avgBarHeight = average > 0 ? max(6, CGFloat(average / Double(maxCount)) * barAreaHeight) : nil

                ZStack(alignment: .topLeading) {
                    if let avgBarHeight {
                        // Bars sit above the 16pt day label row and below the 16pt count label row.
                        let baselineY = 16 + barAreaHeight - avgBarHeight
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: baselineY))
                            path.addLine(to: CGPoint(x: totalWidth, y: baselineY))
                        }
                        .stroke(Color.secondary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }

                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(0..<7, id: \.self) { idx in
                            let count = counts[idx]
                            let ratio = Double(count) / Double(maxCount)
                            let isSelected = selectedDayIndex == idx
                            let isPeak = count == maxCount && count > 0
                            VStack(spacing: 4) {
                                Text(count > 0 ? "\(count)" : " ")
                                    .font(.caption2.weight(isSelected || isPeak ? .semibold : .medium))
                                    .foregroundStyle(isSelected || isPeak ? softBadgeTextColor : .secondary)
                                    .monospacedDigit()
                                    .frame(height: 14)

                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? accentColor
                                            : (isPeak
                                                ? accentColor.opacity(0.85)
                                                : (count > 0 ? accentColor.opacity(0.36) : Color(.tertiarySystemFill)))
                                    )
                                    .frame(maxWidth: .infinity)
                                    .frame(height: max(6, CGFloat(ratio) * barAreaHeight))

                                Text("周\(dayNames[idx])")
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? softBadgeTextColor : .secondary)
                                    .frame(height: 14)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = min(max(value.location.x / totalWidth, 0), 0.999)
                            let dayIdx = min(max(Int(fraction * 7.0), 0), 6)
                            if selectedDayIndex != dayIdx {
                                Haptics.light()
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                    selectedDayIndex = dayIdx
                                }
                            }
                        }
                )
                .onTapGesture { location in
                    let fraction = min(max(location.x / totalWidth, 0), 0.999)
                    let dayIdx = min(max(Int(fraction * 7.0), 0), 6)
                    Haptics.light()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        selectedDayIndex = (selectedDayIndex == dayIdx) ? nil : dayIdx
                    }
                }
            }
            .frame(height: 98)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("每日观看节奏柱状图")
        .accessibilityValue(accessibilitySummary(counts: counts, total: total))
    }

    private func accessibilitySummary(counts: [Int], total: Int) -> String {
        guard total > 0 else { return "本周暂无观看记录" }
        let details = (0..<7).map { "周\(dayNames[$0])\(counts[$0])条" }.joined(separator: "，")
        return "共 \(total) 条，\(details)"
    }
}
