import Combine
import Foundation

@MainActor
extension VideoDetailDanmakuOverlayState {
    func bindRenderStoreUpdates(
        store: VideoDetailDanmakuRenderStore,
        playerViewModel: PlayerStateViewModel
    ) {
        store.$snapshot
            .dropFirst()
            .sink { [weak self, weak playerViewModel] renderSnapshot in
                guard let self,
                      playerViewModel?.isTerminated != true
                else { return }
                let wasVisible = self.isEffectivelyVisible
                self.updateSnapshot {
                    $0.isEnabled = renderSnapshot.isDanmakuEnabled
                    $0.settings = renderSnapshot.effectiveSettings
                }
                let becameVisible = !wasVisible && self.isEffectivelyVisible
                let revisionChanged = self.sourceItemsRevision != renderSnapshot.itemsRevision
                guard revisionChanged || becameVisible else { return }
                if revisionChanged {
                    self.allItems = renderSnapshot.items
                    self.sourceItemsRevision = renderSnapshot.itemsRevision
                    self.lastWindowCenterBucket = nil
                }
                guard self.isEffectivelyVisible else { return }
                self.updateWindow(
                    around: playerViewModel?.playbackClock.currentTime ?? 0,
                    force: true
                )
            }
            .store(in: &cancellables)
    }

    func bindPlaybackClock(playerViewModel: PlayerStateViewModel) {
        let recenterInterval = windowRecenterInterval
        playerViewModel.playbackClock.$currentTime
            .map { currentTime in
                Int(max(0, currentTime) / max(recenterInterval, 1))
            }
            .removeDuplicates()
            .sink { [weak self, weak playerViewModel] _ in
                guard let self,
                      self.isEffectivelyVisible,
                      let playerViewModel,
                      !playerViewModel.isTerminated
                else { return }
                self.updateWindow(around: playerViewModel.playbackClock.currentTime, force: false)
            }
            .store(in: &cancellables)
    }
}
