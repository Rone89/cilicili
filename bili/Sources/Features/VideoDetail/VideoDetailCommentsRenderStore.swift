import Combine
import Foundation

@MainActor
final class VideoDetailCommentsRenderStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailCommentsRenderSnapshot()
    private var deferredSnapshot = VideoDetailDeferredValue<VideoDetailCommentsRenderSnapshot>()

    var detail: VideoItem? { snapshot.detail }
    var comments: [Comment] { snapshot.comments }
    var commentItems: [VideoDetailCommentDisplayItem] { snapshot.commentItems }
    var state: LoadingState { snapshot.state }
    var loadMoreState: LoadingState { snapshot.loadMoreState }
    var selectedSort: CommentSort { snapshot.selectedSort }
    var didCompleteInitialLoad: Bool { snapshot.didCompleteInitialLoad }
    var hasMoreComments: Bool { snapshot.hasMoreComments }
    var foldCard: CommentFoldCard? { snapshot.foldCard }
    var isLoadingFoldedComments: Bool { snapshot.isLoadingFoldedComments }
    var shouldShowEmptyCommentsState: Bool { snapshot.shouldShowEmptyCommentsState }
    var shouldShowCommentReloadPrompt: Bool { snapshot.shouldShowCommentReloadPrompt }
    var replyCountText: String? { snapshot.replyCountText }

    /// 评论区初次加载的 task 标识：切换视频/分集时重新触发加载。
    func commentsLoadTaskID(autoLoads: Bool) -> String {
        [
            detail?.aid.map(String.init) ?? "aid-",
            detail?.bvid ?? "",
            detail?.cid.map(String.init) ?? "cid-",
            detail?.pgcEpisodeID.map { "ep\($0)" } ?? "ep-",
            String(autoLoads)
        ].joined(separator: "|")
    }

    func updateSnapshot(_ transform: (inout VideoDetailCommentsRenderSnapshot) -> Void) {
        var next = deferredSnapshot.pendingOrNil ?? snapshot
        transform(&next)
        setSnapshot(next)
    }

    func setSnapshot(_ next: VideoDetailCommentsRenderSnapshot) {
        guard let next = deferredSnapshot.submit(
            next,
            current: snapshot,
            isEquivalent: { $0.changeSignature == $1.changeSignature }
        ) else { return }
        snapshot = next
    }

    func setUpdatesDeferred(_ deferred: Bool) {
        guard let pending = deferredSnapshot.setDeferred(deferred),
              pending.changeSignature != snapshot.changeSignature
        else { return }
        snapshot = pending
    }
}
