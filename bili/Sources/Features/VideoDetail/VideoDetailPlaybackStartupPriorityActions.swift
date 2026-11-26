import Foundation

extension VideoDetailViewModel {
    func prioritizeCurrentPlaybackForStartup() async {
        let preferredQuality = adaptiveStartupPreferredQuality
        let targetPreferredQuality = targetPlaybackPreferredQuality
        let cdnPreference = libraryStore.effectivePlaybackCDNPreference
        let currentDetail = detail

        await VideoPreloadCenter.shared.updatePlaybackPreferences(
            preferredQuality: preferredQuality,
            targetPreferredQuality: targetPreferredQuality,
            cdnPreference: cdnPreference
        )
        await VideoPreloadCenter.shared.prioritizePlayback(for: currentDetail)
    }
}
