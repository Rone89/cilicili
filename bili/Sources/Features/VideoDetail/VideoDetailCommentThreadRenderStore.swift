import Combine
import Foundation

@MainActor
final class VideoDetailCommentThreadRenderStore: ObservableObject {
    @Published var snapshot = VideoDetailCommentThreadRenderSnapshot()
    @Published private(set) var contentRevision = 0
    var replyDisplayCache: [Int: VideoDetailCommentReplyDisplayCacheEntry] = [:]
    var dialogDisplayCache: [String: VideoDetailCommentDialogDisplayCacheEntry] = [:]

    func invalidateContent() {
        replyDisplayCache.removeAll()
        dialogDisplayCache.removeAll()
        contentRevision &+= 1
    }

    func update(
        replyThreads: [Int: [Comment]],
        replyThreadStates: [Int: LoadingState],
        replyThreadHasMore: [Int: Bool],
        replyThreadSorts: [Int: CommentSort] = [:],
        replyThreadFoldCards: [Int: CommentFoldCard] = [:],
        replyThreadLoadingFoldIDs: Set<Int> = [],
        dialogThreads: [String: [Comment]],
        dialogThreadStates: [String: LoadingState],
        dialogThreadHasMore: [String: Bool] = [:]
    ) {
        setSnapshot(
            VideoDetailCommentThreadRenderSnapshot(
                replyThreads: replyThreads,
                replyThreadStates: replyThreadStates,
                replyThreadHasMore: replyThreadHasMore,
                replyThreadSorts: replyThreadSorts,
                replyThreadFoldCards: replyThreadFoldCards,
                replyThreadLoadingFoldIDs: replyThreadLoadingFoldIDs,
                dialogThreads: dialogThreads,
                dialogThreadStates: dialogThreadStates,
                dialogThreadHasMore: dialogThreadHasMore
            )
        )
    }

    private func setSnapshot(_ next: VideoDetailCommentThreadRenderSnapshot) {
        guard next.changeSignature != snapshot.changeSignature else { return }
        snapshot = next
    }
}
