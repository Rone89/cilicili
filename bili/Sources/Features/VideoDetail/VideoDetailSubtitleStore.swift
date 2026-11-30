import Combine
import SwiftUI

@MainActor
final class VideoDetailSubtitleStore: ObservableObject {
    @MainActor
    final class CueState: ObservableObject {
        @Published fileprivate(set) var currentCue: VideoSubtitleCue?
    }

    @Published private(set) var tracks: [VideoSubtitleTrack] = []
    @Published private(set) var selectableTracksCID: Int?
    @Published private(set) var selectedLan: String?
    @Published private(set) var isLoadingTracks = false
    @Published private(set) var loadErrorMessage: String?

    let cueState = CueState()
    var currentCue: VideoSubtitleCue? { cueState.currentCue }

    private var cuesByLan: [String: [VideoSubtitleCue]] = [:]

    var hasTracks: Bool { !tracks.isEmpty }

    var selectedTrack: VideoSubtitleTrack? {
        tracks.first(where: { $0.lan == selectedLan })
    }

    func setTracks(_ tracks: [VideoSubtitleTrack], forCID cid: Int? = nil) {
        let sortedTracks = VideoSubtitlePreference.sortedTracks(tracks)
        if self.tracks != sortedTracks {
            self.tracks = sortedTracks
        }
        let nextSelectableCID = sortedTracks.isEmpty ? nil : cid
        if selectableTracksCID != nextSelectableCID {
            selectableTracksCID = nextSelectableCID
        }
        if sortedTracks.isEmpty {
            setSelectedLan(nil)
        }
    }

    func setIsLoadingTracks(_ loading: Bool) {
        if isLoadingTracks != loading {
            isLoadingTracks = loading
        }
    }

    func setLoadErrorMessage(_ message: String?) {
        if loadErrorMessage != message {
            loadErrorMessage = message
        }
    }

    func cues(for lan: String) -> [VideoSubtitleCue]? {
        cuesByLan[lan]
    }

    func storeCues(_ cues: [VideoSubtitleCue], for lan: String) {
        let normalizedCues = cues.map { cue in
            guard cue.content.contains("\n") else { return cue }
            return VideoSubtitleCue(
                from: cue.from,
                to: cue.to,
                content: cue.content.replacingOccurrences(of: "\n", with: " ")
            )
        }
        cuesByLan[lan] = normalizedCues
        if selectedLan == lan, cueState.currentCue != nil {
            cueState.currentCue = nil
        }
    }

    func setSelectedLan(_ lan: String?) {
        if selectedLan != lan {
            selectedLan = lan
        }
        if cueState.currentCue != nil {
            cueState.currentCue = nil
        }
    }

    func updateCurrentCue(at time: TimeInterval) {
        guard let lan = selectedLan, let cues = cues(for: lan), !cues.isEmpty else {
            if cueState.currentCue != nil { cueState.currentCue = nil }
            return
        }
        let match = Self.cue(at: time, in: cues)
        if match != cueState.currentCue {
            cueState.currentCue = match
        }
    }

    /// 二分定位当前时间所在的 cue；cue 按 from 升序下发。
    private static func cue(at time: TimeInterval, in cues: [VideoSubtitleCue]) -> VideoSubtitleCue? {
        var low = 0
        var high = cues.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let cue = cues[mid]
            if time < cue.from {
                high = mid - 1
            } else if time >= cue.to {
                low = mid + 1
            } else {
                return cue
            }
        }
        return nil
    }
}
