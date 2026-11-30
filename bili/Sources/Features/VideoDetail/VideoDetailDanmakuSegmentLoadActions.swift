import Foundation

extension VideoDetailViewModel {
    func loadDanmakuSegment(cid: Int, segmentIndex: Int, generation: Int) {
        guard danmakuLoadGeneration == generation else { return }
        loadingDanmakuSegments.insert(segmentIndex)
        let task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.clearDanmakuSegmentTaskIfCurrent(segmentIndex: segmentIndex, generation: generation)
            }

            do {
                let result = try await self.api.fetchDanmakuSegmentWithState(
                    cid: cid,
                    segmentIndex: segmentIndex
                )
                guard !Task.isCancelled,
                      !self.isPlaybackInvalidatedForNavigation,
                      self.selectedCID == cid,
                      self.isDanmakuEnabled,
                      !self.didFallbackToFullDanmakuLoad,
                      self.danmakuLoadGeneration == generation
                else { return }

                if result.isClosedByOwner {
                    self.isDanmakuClosedByOwner = true
                }
                self.loadedDanmakuSegments.insert(segmentIndex)
                let existingSelfSent = (self.danmakuSegmentItems[segmentIndex] ?? [])
                    .filter(\.isSelfSent)
                var snapshotSegments = self.danmakuSegmentItems
                let rawItems = result.items
                let (sortedSegment, mergedItems) = await Task.detached(priority: .utility) {
                    let combined = existingSelfSent.isEmpty ? rawItems : (rawItems + existingSelfSent)
                    let sortedSegment = VideoDetailViewModel.sortedDanmakuItems(combined)
                    snapshotSegments[segmentIndex] = sortedSegment
                    let merged = VideoDetailViewModel.mergedDanmakuItems(from: snapshotSegments)
                    return (sortedSegment, merged)
                }.value

                guard !Task.isCancelled,
                      !self.isPlaybackInvalidatedForNavigation,
                      self.selectedCID == cid,
                      self.isDanmakuEnabled,
                      !self.didFallbackToFullDanmakuLoad,
                      self.danmakuLoadGeneration == generation
                else { return }

                self.danmakuSegmentItems[segmentIndex] = sortedSegment
                self.updateDanmakuItems(mergedItems)
                self.danmakuState = .loaded
            } catch {
                guard !Task.isCancelled,
                      !self.isPlaybackInvalidatedForNavigation,
                      self.selectedCID == cid,
                      self.isDanmakuEnabled,
                      self.danmakuLoadGeneration == generation
                else { return }

                if segmentIndex == 1, self.danmakuItems.isEmpty, !self.didFallbackToFullDanmakuLoad {
                    await self.loadFullDanmakuFallback(cid: cid, generation: generation)
                } else if self.loadedDanmakuSegments.isEmpty,
                          self.danmakuItems.isEmpty,
                          self.danmakuSegmentTasks.count <= 1 {
                    self.danmakuState = .failed(error.localizedDescription)
                }
            }
        }
        danmakuSegmentTasks[segmentIndex] = task
    }

}
