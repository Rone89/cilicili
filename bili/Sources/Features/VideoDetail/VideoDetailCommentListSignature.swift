import Foundation

nonisolated struct VideoDetailCommentListSignature: Equatable {
    private(set) var items: [VideoDetailCommentSignature]

    init(_ comments: [Comment]) {
        items = comments.map(VideoDetailCommentSignature.init)
    }

    init(items: [VideoDetailCommentSignature]) {
        self.items = items
    }

    mutating func append(_ comments: [Comment]) {
        guard !comments.isEmpty else { return }
        items.append(contentsOf: comments.map(VideoDetailCommentSignature.init))
    }

    mutating func replace(at index: Int, with comment: Comment) {
        guard items.indices.contains(index) else { return }
        items[index] = VideoDetailCommentSignature(comment)
    }
}
