import SwiftUI

struct VideoDetailActionStripModel: Equatable {
    let owner: VideoOwner?
    var aid: Int? = nil
    let canFavorite: Bool
    let shareURL: URL?
    let shareSubject, shareMessage: String
    let contentWidth: CGFloat
    let isFollowing, isLiked, isCoined, isFavorited: Bool
    let coinCount: Int
    let isMutatingLike, isMutatingCoin, isMutatingFavorite, isMutatingFollow: Bool
}
