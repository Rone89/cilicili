import SwiftUI

struct PlaybackNetworkBaselineSection: View {
    let session: PlayerPerformanceSession?
    let cacheSummary: ResourceCacheSummary?

    var body: some View {
        Section("性能基线") {
            PlaybackNetworkBaselineSessionRows(session: session)
            PlaybackNetworkBaselineCacheRows(cacheSummary: cacheSummary)
        }
    }
}
