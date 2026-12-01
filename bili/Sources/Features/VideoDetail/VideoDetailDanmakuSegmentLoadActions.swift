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
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation)
                else { return }
                let sortedSegment = await Task.detached(priority: .utility) {
                    VideoDetailViewModel.sortedDanmakuItems(result.items)
                }.value
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation)
                else { return }

                if result.isClosedByOwner {
                    self.isDanmakuClosedByOwner = true
                }
                // Read the current segments and local sends only after the last suspension.
                let selfSent = (self.danmakuSegmentItems[segmentIndex] ?? []).filter(\.isSelfSent)
                self.danmakuSegmentItems[segmentIndex] = selfSent.isEmpty
                    ? sortedSegment
                    : Self.sortedDanmakuItems(sortedSegment + selfSent)
                self.loadedDanmakuSegments.insert(segmentIndex)
                self.refreshDanmakuItemsFromSegments()
                self.danmakuState = .loaded
            } catch {
                guard self.canApplyDanmakuSegment(cid: cid, segmentIndex: segmentIndex, generation: generation)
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

    private func canApplyDanmakuSegment(cid: Int, segmentIndex: Int, generation: Int) -> Bool {
        guard !Task.isCancelled,
              !isPlaybackInvalidatedForNavigation,
              selectedCID == cid,
              isDanmakuEnabled,
              !didFallbackToFullDanmakuLoad,
              danmakuLoadGeneration == generation
        else { return false }

        guard let currentSegment = lastDanmakuScheduleKey?.segmentIndex else { return true }
        return retainedDanmakuSegmentRange(around: currentSegment).contains(segmentIndex)
    }
}
