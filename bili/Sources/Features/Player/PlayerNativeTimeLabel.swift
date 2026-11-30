import SwiftUI

struct PlayerNativeTimeLabel: View {
    @ObservedObject var clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(fullTimeText)
            Text(currentText)
        }
        .font(metrics.timeFont)
        .biliLiquidGlassForeground(shadowOpacity: 0.20)
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .accessibilityLabel("播放时间 \(fullTimeText)")
    }

    private var currentText: String {
        BiliFormatters.duration(Int(clock.displayCurrentTime.rounded()))
    }

    private var fullTimeText: String {
        guard let duration = clock.duration, duration > 0 else {
            return "\(currentText) / --:--"
        }
        return "\(currentText) / \(BiliFormatters.duration(Int(duration.rounded())))"
    }
}

struct PlayerNativeEdgeTimestampLabel: View {
    enum Kind {
        case current
        case duration
    }

    @ObservedObject var clock: PlayerPlaybackClock
    let metrics: PlayerNativeControlMetrics
    let kind: Kind
    let isEmphasized: Bool

    var body: some View {
        Text(displayText)
            .font(metrics.timeFont.weight(isEmphasized ? .semibold : .medium))
            .foregroundStyle(Color.white.opacity(isEmphasized ? 1.0 : 0.88))
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .allowsHitTesting(false)
            .accessibilityLabel(kind == .current ? "当前时间 \(displayText)" : "总时长 \(displayText)")
    }

    private var displayText: String {
        switch kind {
        case .current:
            return BiliFormatters.duration(Int(clock.displayCurrentTime.rounded()))
        case .duration:
            guard let duration = clock.duration, duration > 0 else {
                return "--:--"
            }
            return BiliFormatters.duration(Int(duration.rounded()))
        }
    }
}
