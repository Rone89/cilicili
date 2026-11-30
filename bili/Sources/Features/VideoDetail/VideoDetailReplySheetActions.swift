import Foundation

@MainActor
struct VideoDetailReplySheetActions {
    weak var viewModel: VideoDetailViewModel?

    func loadReplies(for comment: Comment, focusReplyID: Int? = nil) async {
        await viewModel?.loadReplies(for: comment, focusReplyID: focusReplyID)
    }

    func reloadReplies(for comment: Comment) async {
        await viewModel?.reloadReplies(for: comment)
    }

    func loadMoreReplies(for comment: Comment) async {
        await viewModel?.loadMoreReplies(for: comment)
    }

    func loadFoldedReplies(for comment: Comment) async {
        await viewModel?.loadFoldedReplies(for: comment)
    }

    func selectReplySort(_ sort: CommentSort, for comment: Comment) async {
        await viewModel?.selectReplySort(sort, for: comment)
    }

    func loadDialog(for rootComment: Comment, reply: Comment) async {
        await viewModel?.loadDialog(for: rootComment, reply: reply)
    }

    func reloadDialog(for rootComment: Comment, reply: Comment) async {
        await viewModel?.reloadDialog(for: rootComment, reply: reply)
    }

    func loadMoreDialog(for rootComment: Comment, reply: Comment) async {
        await viewModel?.loadMoreDialog(for: rootComment, reply: reply)
    }
}
