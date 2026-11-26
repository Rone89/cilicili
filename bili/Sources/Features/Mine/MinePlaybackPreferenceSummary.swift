import SwiftUI

extension MinePlaybackSettingsView {
    var playbackPreferenceSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            MineSettingsLabel("当前配置", systemImage: "play.rectangle")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                MinePlaybackPreferenceChip(
                    title: LibraryStore.videoQualityTitle(libraryStore.preferredVideoQuality),
                    systemImage: "play.rectangle"
                )
                MinePlaybackPreferenceChip(
                    title: libraryStore.videoCodecPreference.title,
                    systemImage: "film.stack"
                )
                if libraryStore.forceHardwareDecodeEnabled {
                    MinePlaybackPreferenceChip(
                        title: "硬解优先",
                        systemImage: "cpu"
                    )
                }
                MinePlaybackPreferenceChip(
                    title: BiliPlaybackRate(rawValue: libraryStore.defaultPlaybackRate)?.title ?? "\(libraryStore.defaultPlaybackRate)x",
                    systemImage: "speedometer"
                )
            }
        }
        .padding(.vertical, 4)
    }
}
