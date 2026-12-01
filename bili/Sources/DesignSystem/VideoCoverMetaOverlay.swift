import SwiftUI

enum VideoCoverStatsSettings {
    static let storageKey = "cc.bili.display.videoCoverStatsEnabled.v1"
}

extension EnvironmentValues {
    @Entry var showsVideoCoverStats = false
}

struct VideoCoverMetaOverlay: View {
    @Environment(\.showsVideoCoverStats) private var showsVideoCoverStats
    @Environment(\.showsVideoCoverDurationBadges) private var showsVideoCoverDurationBadges
    let viewText: String
    var durationText = ""
    var usesLightweightDuration = false
    var horizontalPadding: CGFloat = 8
    var bottomPadding: CGFloat = 6
    var playBadge: VideoCoverPlayBadge?

    private var showsViewCount: Bool { showsVideoCoverStats && !viewText.isEmpty && !viewText.hasPrefix("-") }
    private var showsDuration: Bool { showsVideoCoverDurationBadges && !durationText.isEmpty }

    var body: some View {
        if showsViewCount || showsDuration || playBadge != nil {
            ZStack(alignment: .bottom) {
                VideoCoverBottomScrim(opacity: showsViewCount ? 0.60 : 0.42)

                if let playBadge {
                    playBadge
                        .padding(horizontalPadding)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: showsViewCount ? .center : .bottomLeading
                        )
                }

                if showsViewCount || showsDuration {
                    HStack(spacing: 5) {
                        if showsViewCount {
                            viewCount
                        }
                        if showsDuration {
                            Spacer(minLength: 0)
                            VideoCoverDurationBadge(
                                durationText,
                                style: usesLightweightDuration || showsViewCount ? .lightweight : .capsule
                            )
                            .layoutPriority(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, bottomPadding)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var viewCount: some View {
        HStack(spacing: 3) {
            Image(systemName: "play.rectangle")
            Text(viewText)
                .minimumScaleFactor(0.75)
        }
        .font(.caption2.monospacedDigit().weight(.medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放量 \(viewText)")
    }
}
