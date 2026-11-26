import Combine
import Foundation

extension VideoDetailViewModel {
    func configureLifecycleBindings() {
        filterCancellable = libraryStore.$blocksGoodsComments
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                guard self?.isPlaybackInvalidatedForNavigation != true else { return }
                self?.refilterLoadedComments(blocksGoodsComments: enabled)
            }
        sponsorBlockCancellable = libraryStore.$sponsorBlockEnabled
            .removeDuplicates()
            .sink { [weak self] isEnabled in
                guard self?.isPlaybackInvalidatedForNavigation != true else { return }
                self?.stablePlayerViewModel?.setSponsorBlockEnabled(isEnabled)
                if isEnabled {
                    self?.scheduleSponsorBlockSegmentsAfterFirstFrame()
                } else {
                    self?.resetSponsorBlockSegments()
                }
            }
    }
}
