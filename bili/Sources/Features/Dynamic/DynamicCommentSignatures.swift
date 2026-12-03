nonisolated struct DynamicCommentListSignature: Equatable {
    let items: [DynamicCommentSignature]
    init(_ comments: [Comment]) { items = comments.map(DynamicCommentSignature.init) }
}

nonisolated struct DynamicCommentSignature: Equatable {
    let id: Int
    let parentID, dialogID: Int?
    let authorName, avatar, message: String?
    let like, ctime, replyCount, likeState: Int?
    let pictureURLs: [String]
    let replyPreviews: [DynamicCommentReplyPreviewSignature]
    init(_ comment: Comment) {
        id = comment.id
        parentID = comment.parentID
        dialogID = comment.dialogID
        authorName = comment.member?.uname
        avatar = comment.member?.avatar
        message = comment.content?.message
        like = comment.like
        ctime = comment.ctime
        replyCount = comment.replyCount
        likeState = comment.likeState
        pictureURLs = (comment.content?.pictures ?? []).map(\.url)
        replyPreviews = (comment.replies ?? []).prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount).map(
            DynamicCommentReplyPreviewSignature.init)
    }
}

nonisolated struct DynamicCommentReplyPreviewSignature: Equatable {
    let id: Int
    let authorName, message: String?
    init(_ comment: Comment) {
        id = comment.id
        authorName = comment.member?.uname
        message = comment.content?.message
    }
}
