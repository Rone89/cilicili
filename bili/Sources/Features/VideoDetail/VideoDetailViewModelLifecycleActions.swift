import Combine
import Foundation

extension VideoDetailViewModel {
    func configureLifecycleBindings() {
        let goodsAndMentionFilter = Publishers.CombineLatest3(
            libraryStore.$blocksGoodsComments,
            libraryStore.$blocksAtOnlyComments,
            libraryStore.$blockedCommentAtLimit
        )
        let keywordAndBlacklistFilter = Publishers.CombineLatest(
            libraryStore.$blockedCommentKeywords,
            libraryStore.$blockedCommentAuthorMIDs
        )
        filterCancellable = Publishers.CombineLatest(goodsAndMentionFilter, keywordAndBlacklistFilter)
            .map { left, right in
                BiliCommentFilterPolicy(
                    blocksGoodsComments: left.0,
                    blocksAtOnlyComments: left.1,
                    blockedAtMentionLimit: left.2,
                    blockedKeywords: right.0,
                    blockedAuthorMIDs: right.1
                )
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] policy in
                guard self?.isPlaybackInvalidatedForNavigation != true else { return }
                self?.refilterLoadedComments(policy: policy)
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
