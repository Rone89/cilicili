import Foundation

@MainActor
struct CommentRepliesFooterActions {
    let rootComment: Comment
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void

    init(
        rootComment: Comment,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in }
    ) {
        self.rootComment = rootComment
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
    }

    func performLoadMoreReplies() {
        Task { await loadMoreReplies(rootComment) }
    }

    func performLoadFoldedReplies() {
        Task { await loadFoldedReplies(rootComment) }
    }
}
