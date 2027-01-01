import Combine
import Foundation
import QuartzCore
import UIKit

nonisolated enum VideoDetailCommentDeepLinkResolution {
    static let repliesPerPage = 20
    static let maximumTargetSearchPages = 8
    static func additionalPageNumbers(replyCount: Int?, knownReplyIDs: Set<Int>, targetReplyID: Int?) -> [Int] {
        guard let targetReplyID, targetReplyID > 0, !knownReplyIDs.contains(targetReplyID) else { return [] }
        let totalPages: Int
        if let replyCount, replyCount > 0 {
            totalPages = max(1, Int(ceil(Double(replyCount) / Double(repliesPerPage))))
        } else {
            totalPages = maximumTargetSearchPages
        }
        let lastPage = min(totalPages, maximumTargetSearchPages)
        guard lastPage >= 2 else { return [] }
        return Array(2...lastPage)
    }
    static func focusedReplyID(requestedReplyID: Int?, rootID: Int, replies: [Comment]) -> Int? {
        guard let requestedReplyID, requestedReplyID > 0, requestedReplyID != rootID,
            replies.contains(where: { $0.id == requestedReplyID })
        else { return nil }
        return requestedReplyID
    }
    static func hasMoreReplies(replyCount: Int?, loadedReplyCount: Int, reachedEmptyPage: Bool) -> Bool {
        guard !reachedEmptyPage else { return false }
        guard let replyCount else { return true }
        return loadedReplyCount < replyCount
    }
}

nonisolated struct VideoDetailCommentDisplayItem: Identifiable, Equatable {
    let id: Int
    let comment: Comment
    let display: VideoDetailCommentDisplayModel
    init(comment: Comment) {
        id = comment.id
        self.comment = comment
        display = VideoDetailCommentDisplayModel(comment: comment)
    }
}

nonisolated struct VideoDetailCommentDisplayModel: Equatable {
    let authorName: String
    let authorOwner: VideoOwner?
    let avatarURLString: String?
    let isVIPAuthor: Bool
    let timeText, likeText: String
    let isLiked, isPinned, isUpLiked, isUpReplied: Bool
    let replyPreviews: [Comment]
    let visibleReplyCount: Int
    let pictures: [DynamicImageItem]
    init(comment: Comment) {
        authorName = Self.displayName(comment.member?.uname)
        authorOwner = comment.member?.videoOwner
        avatarURLString = comment.member?.avatar
        isVIPAuthor = comment.member?.hasVIPNicknameColor ?? false
        timeText = BiliFormatters.relativeTime(comment.ctime)
        likeText = BiliFormatters.compactCount(comment.like)
        isLiked = comment.likeState == 1
        isPinned = comment.isPinned
        isUpLiked = comment.isUpLiked
        isUpReplied = comment.isUpReplied
        replyPreviews = Array(
            (comment.replies ?? []).prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount))
        visibleReplyCount = comment.replyCount ?? comment.replies?.count ?? 0
        pictures = comment.content?.pictures ?? []
    }
    init(from dynamicDisplay: DynamicCommentRowDisplayModel) {
        authorName = dynamicDisplay.authorName
        authorOwner = dynamicDisplay.authorOwner
        avatarURLString = dynamicDisplay.avatarURLString
        isVIPAuthor = dynamicDisplay.isVIPAuthor
        timeText = dynamicDisplay.timeText
        likeText = dynamicDisplay.likeText
        isLiked = dynamicDisplay.isLiked
        isPinned = dynamicDisplay.isPinned
        isUpLiked = dynamicDisplay.isUpLiked
        isUpReplied = dynamicDisplay.isUpReplied
        replyPreviews = dynamicDisplay.replyPreviews
        visibleReplyCount = dynamicDisplay.visibleReplyCount
        pictures = dynamicDisplay.pictures
    }
    nonisolated func isVideoUploader(ownerMID: Int?) -> Bool {
        guard let ownerMID, ownerMID > 0 else { return false }
        return authorOwner?.mid == ownerMID
    }
    private static func displayName(_ name: String?) -> String {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedName.isEmpty ? "Unknown" : trimmedName
    }
}

nonisolated struct VideoDetailCommentListSignature: Equatable {
    private(set) var items: [VideoDetailCommentSignature]
    init(_ comments: [Comment]) { items = comments.map(VideoDetailCommentSignature.init) }
    init(items: [VideoDetailCommentSignature]) { self.items = items }
    mutating func append(_ comments: [Comment]) {
        guard !comments.isEmpty else { return }
        items.append(contentsOf: comments.map(VideoDetailCommentSignature.init))
    }
    mutating func replace(at index: Int, with comment: Comment) {
        guard items.indices.contains(index) else { return }
        items[index] = VideoDetailCommentSignature(comment)
    }
    func sharesStorage(with other: Self) -> Bool {
        guard items.count == other.items.count else { return false }
        return items.withUnsafeBufferPointer { lhs in
            other.items.withUnsafeBufferPointer { rhs in
                lhs.baseAddress == rhs.baseAddress
            }
        }
    }
}

struct VideoDetailCommentListState {
    var comments: [Comment] = []
    var state: LoadingState = .idle
    var loadMoreState: LoadingState = .idle
    var didCompleteInitialLoad = false
    var selectedSort: CommentSort = .hot
    var cursor = ""
    var cursorSource: CommentPageSource?
    var end = false
    var foldCard: CommentFoldCard?
    var isLoadingFoldedComments = false
    var pageLoadGeneration = 0
    var needsThreadReload = false
    var subjectControl: CommentSubjectControl?
    var lastPageLoadStartedAt: CFTimeInterval = 0
    var lastPageLoadCursor: String?
}

struct VideoDetailCommentsRenderSnapshot: Equatable {
    var detail: VideoItem?
    var comments: [Comment]
    var commentItems: [VideoDetailCommentDisplayItem]
    var state, loadMoreState: LoadingState
    var selectedSort: CommentSort
    var didCompleteInitialLoad, hasMoreComments: Bool
    var foldCard: CommentFoldCard?
    var isLoadingFoldedComments: Bool
    var replyCountText: String?
    var inputDisable: Bool
    var inputDisableText: String?
    private(set) var commentsSignature: VideoDetailCommentListSignature
    var shouldShowEmptyCommentsState: Bool {
        guard didCompleteInitialLoad, comments.isEmpty, state == .loaded else { return false }
        if let replyCount = detail?.stat?.reply { return replyCount == 0 && !hasMoreComments }
        return !hasMoreComments
    }
    var shouldShowCommentReloadPrompt: Bool {
        didCompleteInitialLoad && comments.isEmpty && state == .loaded && !shouldShowEmptyCommentsState
    }
    init(
        detail: VideoItem? = nil, comments: [Comment] = [], state: LoadingState = .idle,
        loadMoreState: LoadingState = .idle, selectedSort: CommentSort = .hot, didCompleteInitialLoad: Bool = false,
        hasMoreComments: Bool = false, foldCard: CommentFoldCard? = nil, isLoadingFoldedComments: Bool = false,
        replyCountText: String? = nil, inputDisable: Bool = false, inputDisableText: String? = nil
    ) {
        self.detail = detail
        self.comments = comments
        self.commentItems = Self.makeCommentItems(comments)
        self.commentsSignature = VideoDetailCommentListSignature(comments)
        self.state = state
        self.loadMoreState = loadMoreState
        self.selectedSort = selectedSort
        self.didCompleteInitialLoad = didCompleteInitialLoad
        self.hasMoreComments = hasMoreComments
        self.foldCard = foldCard
        self.isLoadingFoldedComments = isLoadingFoldedComments
        self.replyCountText = replyCountText ?? Self.makeReplyCountText(detail: detail)
        self.inputDisable = inputDisable
        self.inputDisableText = inputDisableText
    }
    var changeSignature: VideoDetailCommentsRenderChangeSignature {
        VideoDetailCommentsRenderChangeSignature(
            detailBVID: detail?.bvid, detailReplyCount: detail?.stat?.reply, commentsSignature: commentsSignature,
            state: state, loadMoreState: loadMoreState, selectedSort: selectedSort,
            didCompleteInitialLoad: didCompleteInitialLoad, hasMoreComments: hasMoreComments, foldCard: foldCard,
            isLoadingFoldedComments: isLoadingFoldedComments, replyCountText: replyCountText,
            inputDisable: inputDisable, inputDisableText: inputDisableText)
    }
    mutating func setComments(_ newComments: [Comment]) {
        let hasMatchingArrays = commentItems.count == comments.count && commentsSignature.items.count == comments.count
        guard !comments.isEmpty, hasMatchingArrays else {
            comments = newComments
            commentItems = Self.makeCommentItems(newComments)
            commentsSignature = VideoDetailCommentListSignature(newComments)
            return
        }
        if comments.count == newComments.count {
            let sameBuffer = comments.withUnsafeBufferPointer { lhs in
                newComments.withUnsafeBufferPointer { rhs in lhs.baseAddress == rhs.baseAddress }
            }
            if sameBuffer { return }
        }
        var sharedPrefix = 0
        let minCount = min(comments.count, newComments.count)
        while sharedPrefix < minCount, comments[sharedPrefix] == newComments[sharedPrefix] {
            sharedPrefix += 1
        }
        if sharedPrefix == comments.count && sharedPrefix == newComments.count {
            return
        }
        if sharedPrefix == comments.count && newComments.count > comments.count {
            let tail = Array(newComments[sharedPrefix...])
            comments.append(contentsOf: tail)
            commentItems.append(contentsOf: Self.makeCommentItems(tail))
            commentsSignature.append(tail)
            return
        }
        var oldIndexByID: [Int: Int] = [:]
        oldIndexByID.reserveCapacity(max(comments.count - sharedPrefix, 0))
        for index in sharedPrefix..<comments.count where oldIndexByID[comments[index].id] == nil {
            oldIndexByID[comments[index].id] = index
        }
        var updatedDisplayItems: [VideoDetailCommentDisplayItem] = []
        var updatedSignatures: [VideoDetailCommentSignature] = []
        updatedDisplayItems.reserveCapacity(newComments.count)
        updatedSignatures.reserveCapacity(newComments.count)
        if sharedPrefix > 0 {
            updatedDisplayItems.append(contentsOf: commentItems[0..<sharedPrefix])
            updatedSignatures.append(contentsOf: commentsSignature.items[0..<sharedPrefix])
        }
        for index in sharedPrefix..<newComments.count {
            let comment = newComments[index]
            if let oldIndex = oldIndexByID[comment.id], comments[oldIndex] == comment {
                updatedDisplayItems.append(commentItems[oldIndex])
                updatedSignatures.append(commentsSignature.items[oldIndex])
            } else {
                updatedDisplayItems.append(VideoDetailCommentDisplayItem(comment: comment))
                updatedSignatures.append(VideoDetailCommentSignature(comment))
            }
        }
        comments = newComments
        commentItems = updatedDisplayItems
        commentsSignature = VideoDetailCommentListSignature(items: updatedSignatures)
    }
    mutating func appendComments(_ newComments: [Comment]) {
        guard !newComments.isEmpty else { return }
        comments.append(contentsOf: newComments)
        commentItems.append(contentsOf: Self.makeCommentItems(newComments))
        commentsSignature.append(newComments)
    }
    mutating func replaceComment(at index: Int, with comment: Comment) {
        guard comments.indices.contains(index), commentItems.indices.contains(index),
            commentsSignature.items.indices.contains(index)
        else { return }
        comments[index] = comment
        commentItems[index] = VideoDetailCommentDisplayItem(comment: comment)
        commentsSignature.replace(at: index, with: comment)
    }
    static func makeCommentItems(_ comments: [Comment]) -> [VideoDetailCommentDisplayItem] {
        comments.map(VideoDetailCommentDisplayItem.init(comment:))
    }
    static func makeReplyCountText(detail: VideoItem?) -> String? {
        detail?.stat?.reply.map { BiliFormatters.compactCount($0) }
    }
}

nonisolated enum VideoDetailCommentReplyDialogEligibility {
    static func opensDialogDirectly(
        for targetReply: Comment?, rootComment: Comment, viewMode: CommentReplySheetViewMode
    ) -> Bool {
        initialDialogReply(for: targetReply, rootComment: rootComment, viewMode: viewMode) != nil
    }
    static func initialDialogReply(
        for targetReply: Comment?, rootComment: Comment, viewMode: CommentReplySheetViewMode
    ) -> Comment? {
        guard viewMode == .linear else { return nil }
        return initialDialogReply(for: targetReply, rootComment: rootComment)
    }
    static func initialDialogReply(for targetReply: Comment?, rootComment: Comment) -> Comment? {
        guard let targetReply, canShowDialog(for: targetReply, rootComment: rootComment) else { return nil }
        return targetReply
    }
    static func canShowDialog(for reply: Comment, rootComment: Comment) -> Bool {
        guard reply.id != rootComment.id else { return false }
        if let dialogID = reply.dialogID, dialogID > 0 { return true }
        if let parentID = reply.parentID, parentID > 0, parentID != rootComment.rpid { return true }
        return hasReplyTarget(in: reply.content?.message)
    }
    private static func hasReplyTarget(in message: String?) -> Bool {
        guard let message else { return false }
        return replyPrefixSplit(in: message.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }
    private static func replyPrefixSplit(in message: String) -> (target: String, separator: String, content: String)? {
        let supportedVerbs = ["回复", "回覆", "回復"]
        guard let verb = supportedVerbs.first(where: { message.hasPrefix($0) }) else { return nil }
        var cursor = message.index(message.startIndex, offsetBy: verb.count)
        while cursor < message.endIndex, message[cursor].isWhitespace { cursor = message.index(after: cursor) }
        guard cursor < message.endIndex, message[cursor] == "@" else { return nil }
        guard let colon = message[cursor...].firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        let prefixEnd = message.index(after: colon)
        let target = String(message[cursor..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = String(message[colon..<prefixEnd])
        let content = String(message[prefixEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        return (target, separator, content)
    }
}

nonisolated struct VideoDetailCommentReplyDisplayItem: Identifiable, Equatable {
    let id: Int
    let reply: Comment
    let display: VideoDetailCommentDisplayModel
    let canShowDialog: Bool
}

nonisolated enum VideoDetailCommentReplyDisplayItems {
    static func make(replies: [Comment], rootComment: Comment) -> [VideoDetailCommentReplyDisplayItem] {
        replies.map { reply in
            VideoDetailCommentReplyDisplayItem(
                id: reply.id, reply: reply, display: VideoDetailCommentDisplayModel(comment: reply),
                canShowDialog: VideoDetailCommentReplyDialogEligibility.canShowDialog(
                    for: reply, rootComment: rootComment))
        }
    }
}

nonisolated struct VideoDetailCommentReplyDisplaySignature: Equatable {
    let rootID: Int
    let replies: [Reply]
    init(rootComment: Comment, replies: [Comment]) {
        rootID = rootComment.id
        self.replies = replies.map(Reply.init)
    }
    struct Reply: Equatable {
        let id: Int
        let parentID, dialogID: Int?
        let message: String?
        init(_ reply: Comment) {
            id = reply.id
            parentID = reply.parentID
            dialogID = reply.dialogID
            message = reply.content?.message
        }
    }
}

nonisolated struct VideoDetailCommentReplyDisplayCacheEntry {
    let signature: VideoDetailCommentReplyDisplaySignature
    let items: [VideoDetailCommentReplyDisplayItem]
}

nonisolated struct VideoDetailCommentDialogDisplayCacheEntry {
    let signature: VideoDetailCommentReplyDisplaySignature
    let items: [VideoDetailCommentDialogDisplayItem]
}

nonisolated struct VideoDetailCommentTarget: Hashable {
    let oid: String
    let type: Int
    let bvid, contextKey: String
    init?(detail: VideoItem) {
        let bvid = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = detail.aid, aid > 0 {
            self.oid = String(aid)
            self.type = 1
        } else if detail.isPGCEpisode, let episodeID = detail.pgcEpisodeID, episodeID > 0 {
            self.oid = String(episodeID)
            self.type = 33
        } else {
            return nil
        }
        self.bvid = bvid
        self.contextKey = [
            bvid, detail.cid.map(String.init) ?? "cid-", detail.pgcSeasonID.map { "ss\($0)" } ?? "ss-",
            detail.pgcEpisodeID.map { "ep\($0)" } ?? "ep-", "oid\(oid)", "type\(type)",
        ].joined(separator: "|")
    }
}

nonisolated struct VideoDetailCommentDeepLinkLoadResult: Equatable {
    let rootComment: Comment
    let focusedReplyID: Int?
}

struct VideoDetailCommentThreadRepliesSnapshot: Equatable {
    let state: LoadingState
    let replies: [Comment]
    let replyDisplays: [VideoDetailCommentReplyDisplayItem]
    let hasMoreReplies: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedReplies: Bool
    var hasLoadedReplies: Bool { !replies.isEmpty }
}

struct VideoDetailCommentThreadDialogSnapshot: Equatable {
    let state: LoadingState
    let items: [VideoDetailCommentDialogDisplayItem]
    let hasMore: Bool
}

struct VideoDetailCommentThreadRenderSnapshot: Equatable {
    var replyThreads: [Int: [Comment]] = [:]
    var replyThreadStates: [Int: LoadingState] = [:]
    var replyThreadHasMore: [Int: Bool] = [:]
    var replyThreadSorts: [Int: CommentSort] = [:]
    var replyThreadFoldCards: [Int: CommentFoldCard] = [:]
    var replyThreadLoadingFoldIDs: Set<Int> = []
    var dialogThreads: [String: [Comment]] = [:]
    var dialogThreadStates: [String: LoadingState] = [:]
    var dialogThreadHasMore: [String: Bool] = [:]
    var stateVersion: Int = 0
}

@MainActor final class VideoDetailCommentThreadRenderStore: ObservableObject {
    @Published var snapshot = VideoDetailCommentThreadRenderSnapshot()
    @Published private(set) var contentRevision = 0
    private(set) var appliedStateVersion: Int?
    var replyDisplayCache: [Int: VideoDetailCommentReplyDisplayCacheEntry] = [:]
    var dialogDisplayCache: [String: VideoDetailCommentDialogDisplayCacheEntry] = [:]
    var replyDisplayBuildItemCountForTesting = 0
    func invalidateContent() {
        replyDisplayCache.removeAll()
        dialogDisplayCache.removeAll()
        contentRevision &+= 1
    }
    func update(
        replyThreads: [Int: [Comment]], replyThreadStates: [Int: LoadingState], replyThreadHasMore: [Int: Bool],
        replyThreadSorts: [Int: CommentSort] = [:], replyThreadFoldCards: [Int: CommentFoldCard] = [:],
        replyThreadLoadingFoldIDs: Set<Int> = [], dialogThreads: [String: [Comment]],
        dialogThreadStates: [String: LoadingState], dialogThreadHasMore: [String: Bool] = [:],
        stateVersion: Int? = nil
    ) {
        if let stateVersion, appliedStateVersion == stateVersion {
            return
        }
        let resolvedVersion = stateVersion ?? (snapshot.stateVersion &+ 1)
        let next = VideoDetailCommentThreadRenderSnapshot(
            replyThreads: replyThreads, replyThreadStates: replyThreadStates,
            replyThreadHasMore: replyThreadHasMore, replyThreadSorts: replyThreadSorts,
            replyThreadFoldCards: replyThreadFoldCards, replyThreadLoadingFoldIDs: replyThreadLoadingFoldIDs,
            dialogThreads: dialogThreads, dialogThreadStates: dialogThreadStates,
            dialogThreadHasMore: dialogThreadHasMore, stateVersion: resolvedVersion)
        if let stateVersion {
            appliedStateVersion = stateVersion
            snapshot = next
        } else {
            let currentWithoutVersion = VideoDetailCommentThreadRenderSnapshot(
                replyThreads: snapshot.replyThreads, replyThreadStates: snapshot.replyThreadStates,
                replyThreadHasMore: snapshot.replyThreadHasMore, replyThreadSorts: snapshot.replyThreadSorts,
                replyThreadFoldCards: snapshot.replyThreadFoldCards,
                replyThreadLoadingFoldIDs: snapshot.replyThreadLoadingFoldIDs,
                dialogThreads: snapshot.dialogThreads, dialogThreadStates: snapshot.dialogThreadStates,
                dialogThreadHasMore: snapshot.dialogThreadHasMore, stateVersion: resolvedVersion)
            guard next != currentWithoutVersion else { return }
            appliedStateVersion = nil
            snapshot = next
        }
    }
}

nonisolated enum VideoDetailCommentThreadResolver {
    static func dialogKey(root: Comment, reply: Comment) -> String {
        if let dialogID = reply.dialogID, dialogID > 0 { return "dialog-\(root.id)-\(dialogID)" }
        if let parentID = reply.parentID, parentID > 0 { return "parent-\(root.id)-\(parentID)" }
        return "reply-\(root.id)-\(reply.id)"
    }
    static func localDialogReplies(_ reply: Comment, siblings: [Comment]) -> [Comment] {
        let dialogID = reply.dialogID
        let parentID = reply.parentID
        let relatedReplies = siblings.filter { sibling in
            if sibling.id == reply.id { return true }
            if sibling.id == parentID || sibling.id == dialogID { return true }
            if let dialogID, dialogID > 0, sibling.dialogID == dialogID { return true }
            if let parentID, parentID > 0, sibling.parentID == parentID { return true }
            return false
        }
        return uniqueComments(relatedReplies.isEmpty ? [reply] : relatedReplies)
    }
    static func uniqueComments(_ comments: [Comment]) -> [Comment] {
        var seen = Set<Int>()
        return comments.filter { comment in seen.insert(comment.id).inserted }
    }
}

nonisolated struct VideoDetailCommentSignature: Equatable {
    let id: Int
    let like, likeState, replyCount: Int?
    let isPinned: Bool
    let message: String?
    let replyIDs: [Int]
    let pictureURLs: [String]
    init(_ comment: Comment) {
        id = comment.id
        like = comment.like
        likeState = comment.likeState
        replyCount = comment.replyCount
        isPinned = comment.isPinned
        message = comment.content?.message
        replyIDs = (comment.replies ?? []).map(\.id)
        pictureURLs = (comment.content?.pictures ?? []).compactMap(\.url)
    }
}

struct VideoDetailCommentThreadAnchor: Equatable {
    let contextKey: String
    let rootID: Int
}

nonisolated struct VideoDetailCommentsRenderChangeSignature: Equatable {
    let detailBVID: String?
    let detailReplyCount: Int?
    let commentsSignature: VideoDetailCommentListSignature
    let state, loadMoreState: LoadingState
    let selectedSort: CommentSort
    let didCompleteInitialLoad, hasMoreComments: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedComments: Bool
    let replyCountText: String?
    let inputDisable: Bool
    let inputDisableText: String?
}

@MainActor final class VideoDetailCommentsRenderStore: ObservableObject {
    @Published private(set) var snapshot = VideoDetailCommentsRenderSnapshot()
    private(set) var itemsRevision: Int = 0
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
    var inputDisable: Bool { snapshot.inputDisable }
    var inputDisableText: String? { snapshot.inputDisableText }
    func commentsLoadTaskID(autoLoads: Bool) -> String {
        let aidPart: String = detail?.aid.map { String($0) } ?? "aid-"
        let bvidPart: String = detail?.bvid ?? ""
        let cidPart: String = detail?.cid.map { String($0) } ?? "cid-"
        let episodePart: String = detail?.pgcEpisodeID.map { "ep\($0)" } ?? "ep-"
        let autoLoadsPart: String = String(autoLoads)
        return [aidPart, bvidPart, cidPart, episodePart, autoLoadsPart].joined(separator: "|")
    }
    func updateSnapshot(_ transform: (inout VideoDetailCommentsRenderSnapshot) -> Void) {
        var next = deferredSnapshot.pendingOrNil ?? snapshot
        transform(&next)
        setSnapshot(next)
    }
    func setSnapshot(_ next: VideoDetailCommentsRenderSnapshot) {
        guard
            let next = deferredSnapshot.submit(
                next, current: snapshot, isEquivalent: { $0.changeSignature == $1.changeSignature })
        else { return }
        commitSnapshot(next)
    }
    func setUpdatesDeferred(_ deferred: Bool) {
        guard let pending = deferredSnapshot.setDeferred(deferred), pending.changeSignature != snapshot.changeSignature
        else { return }
        commitSnapshot(pending)
    }
    private func commitSnapshot(_ next: VideoDetailCommentsRenderSnapshot) {
        let commentsChanged =
            !next.commentsSignature.sharesStorage(with: snapshot.commentsSignature)
            && next.commentsSignature != snapshot.commentsSignature
        if commentsChanged {
            itemsRevision &+= 1
        }
        snapshot = next
    }
}

extension VideoDetailViewModel {
    func scheduleCommentThreadRenderStoreSync() {
        commentThreadStateVersion &+= 1
        guard !isBatchingCommentThreadUpdates else { return }
        guard !commentThreadSyncScheduled else { return }
        commentThreadSyncScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.commentThreadSyncScheduled = false
            self.flushCommentThreadRenderStore()
        }
    }
    func batchCommentThreadUpdates(_ updates: () -> Void) {
        let wasBatching = isBatchingCommentThreadUpdates
        let versionBefore = commentThreadStateVersion
        isBatchingCommentThreadUpdates = true
        updates()
        isBatchingCommentThreadUpdates = wasBatching
        if !wasBatching, commentThreadStateVersion != versionBefore {
            guard !commentThreadSyncScheduled else { return }
            commentThreadSyncScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.commentThreadSyncScheduled = false
                self.flushCommentThreadRenderStore()
            }
        }
    }
    func flushCommentThreadRenderStore() {
        commentThreadRenderStore.update(
            replyThreads: replyThreads, replyThreadStates: replyThreadStates, replyThreadHasMore: replyThreadHasMore,
            replyThreadSorts: replyThreadSorts, replyThreadFoldCards: replyThreadFoldCards,
            replyThreadLoadingFoldIDs: replyThreadLoadingFoldIDs, dialogThreads: dialogThreads,
            dialogThreadStates: dialogThreadStates, dialogThreadHasMore: dialogThreadHasMore,
            stateVersion: commentThreadStateVersion)
    }
    func dialogReplies(for root: Comment, reply: Comment) -> [Comment] {
        let key = dialogKey(root: root, reply: reply)
        return dialogThreads[key] ?? localDialogReplies(root: root, reply: reply)
    }
    func dialogState(for root: Comment, reply: Comment) -> LoadingState {
        dialogThreadStates[dialogKey(root: root, reply: reply)] ?? .idle
    }
    func loadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard !(dialogThreadStates[key]?.isLoading ?? false) else { return }
        if dialogThreads[key] != nil, dialogThreadStates[key] == .loaded { return }
        await loadDialogPage(for: root, reply: reply, reset: true)
    }
    func reloadDialog(for root: Comment, reply: Comment) async {
        await loadDialogPage(for: root, reply: reply, reset: true)
    }
    func loadMoreDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard dialogThreadHasMore[key] == true, !(dialogThreadStates[key]?.isLoading ?? false) else { return }
        await loadDialogPage(for: root, reply: reply, reset: false)
    }
    func loadDialogPage(for root: Comment, reply: Comment, reset: Bool = true) async {
        guard let target = commentTarget else {
            dialogThreadStates[dialogKey(root: root, reply: reply)] = .failed("没有找到评论对象，无法加载对话")
            return
        }
        let key = dialogKey(root: root, reply: reply)
        let token = beginDialogThreadLoad(for: key)
        defer { clearDialogThreadLoadIfCurrent(key: key, token: token) }
        if reset {
            dialogThreadOffsets[key] = nil
            dialogThreadHasMore[key] = false
        }
        let fallbackReplies = filteredComments(localDialogReplies(root: root, reply: reply))
        guard let dialogID = reply.dialogID, dialogID > 0 else {
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else { return }
            batchCommentThreadUpdates {
                dialogThreads[key] = fallbackReplies
                dialogThreadHasMore[key] = false
                dialogThreadStates[key] = .loaded
            }
            return
        }
        dialogThreadStates[key] = .loading
        do {
            let offset = reset ? nil : dialogThreadOffsets[key]
            let page = try await api.fetchCommentDialog(
                oid: target.oid, type: target.type, root: root.rpid, dialog: dialogID, offset: offset)
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else { return }
            let fetchedReplies = filteredComments(page.replies ?? [])
            let existingCount: Int
            let resolvedReplies: [Comment]
            if reset {
                existingCount = 0
                let merged = uniqueComments(fetchedReplies + fallbackReplies)
                resolvedReplies = merged.isEmpty ? fallbackReplies : merged
            } else {
                let existing = dialogThreads[key] ?? fallbackReplies
                existingCount = existing.count
                resolvedReplies = uniqueComments(existing + fetchedReplies)
            }
            let nextOffset = page.cursor?.effectiveNext
            let hasMore = CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: page, requestOffset: offset, reset: reset, existingCount: existingCount,
                mergedCount: resolvedReplies.count)
            batchCommentThreadUpdates {
                dialogThreads[key] = resolvedReplies
                dialogThreadOffsets[key] = hasMore ? nextOffset : nil
                dialogThreadHasMore[key] = hasMore
                dialogThreadStates[key] = .loaded
            }
        } catch {
            if Self.isCommentLoadCancellation(error) {
                if isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target),
                    dialogThreadStates[key]?.isLoading == true
                {
                    dialogThreadStates[key] = .idle
                }
                return
            }
            guard isCurrentDialogThreadLoad(key: key, rootID: root.id, token: token, target: target) else { return }
            dialogThreads[key] = uniqueComments(filteredComments(dialogThreads[key] ?? []) + fallbackReplies)
            dialogThreadStates[key] = .failed(error.localizedDescription)
        }
    }
    func appendUniqueComments(_ more: [Comment]) {
        var seen = Set(comments.map(\.id))
        comments.append(contentsOf: more.filter { seen.insert($0.id).inserted })
    }
    func filteredComments(_ values: [Comment]) -> [Comment] {
        applyCommentFilter(values, policy: libraryStore.commentFilterPolicy)
    }
    func refilterLoadedComments(policy: BiliCommentFilterPolicy) {
        comments = applyCommentFilter(comments, policy: policy)
        replyThreads = replyThreads.mapValues { applyCommentFilter($0, policy: policy) }
        dialogThreads = dialogThreads.mapValues { applyCommentFilter($0, policy: policy) }
        scheduleFilteredCommentsReload()
    }
    private func applyCommentFilter(_ values: [Comment], policy: BiliCommentFilterPolicy) -> [Comment] {
        let filtered = policy.filter(values)
        guard policy.blocksPinnedLotteryComments else { return filtered }
        return filtered.filter { comment in
            !(comment.isPinned && BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: comment) == true)
        }
    }
    func schedulePinnedLotteryDynamicVerificationIfNeeded(for candidates: [Comment], generation: Int) {
        guard libraryStore.blocksPinnedLotteryComments, !isPlaybackInvalidatedForNavigation else { return }
        let pending = candidates.filter { comment in
            comment.isPinned && comment.pinnedDynamicLinkTargets.hasAnyCandidate
                && BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: comment) == nil
        }
        guard !pending.isEmpty else { return }
        for comment in pending {
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                let isLottery = await self.api.verifyPinnedCommentLinksToLotteryDynamic(comment)
                guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation,
                    self.commentPageLoadGeneration == generation,
                    self.libraryStore.blocksPinnedLotteryComments, isLottery
                else { return }
                self.removeCommentLocally(rpid: comment.rpid)
            }
            trackBackgroundTask(task)
        }
    }
    func scheduleFilteredCommentsReload() {
        cancelCommentsLoadingTask()
        clearCommentThreadLoads()
        let anchor = deepLinkCommentThreadAnchor
        clearCommentThreadCaches()
        deepLinkCommentThreadAnchor = anchor
        commentListState.needsThreadReload = true
        let generation = commentPageLoadGeneration
        let reloadTask = Task { @MainActor [weak self] in
            guard let self, !self.isPlaybackInvalidatedForNavigation, self.commentPageLoadGeneration == generation
            else { return }
            await self.loadInitialComments()
        }
        trackBackgroundTask(reloadTask)
    }
    func dialogKey(root: Comment, reply: Comment) -> String {
        VideoDetailCommentThreadResolver.dialogKey(root: root, reply: reply)
    }
    func localDialogReplies(root: Comment, reply: Comment) -> [Comment] {
        VideoDetailCommentThreadResolver.localDialogReplies(reply, siblings: replies(for: root))
    }
    func uniqueComments(_ comments: [Comment]) -> [Comment] {
        VideoDetailCommentThreadResolver.uniqueComments(comments)
    }
    func removeCommentLocally(rpid: Int) {
        comments = comments.compactMap { comment in
            guard comment.id != rpid else { return nil }
            return comment.removingReplies(matching: rpid)
        }
        var updatedReplies = replyThreads
        updatedReplies[rpid] = nil
        for key in updatedReplies.keys { updatedReplies[key] = updatedReplies[key]?.filter { $0.id != rpid } }
        replyThreads = updatedReplies
        dialogThreads = dialogThreads.mapValues { $0.filter { $0.id != rpid } }
    }
    func updatePinnedCommentLocally(rpid: Int, pinned: Bool) {
        var updated = comments.map { comment -> Comment in
            if comment.id == rpid { return comment.withPinned(pinned) }
            return pinned && comment.isPinned ? comment.withPinned(false) : comment
        }
        if pinned, let index = updated.firstIndex(where: { $0.id == rpid }), index > 0 {
            let item = updated.remove(at: index)
            updated.insert(item, at: 0)
        }
        comments = updated
    }
    func removeCommentsByAuthorLocally(mid: Int64) {
        let midText = String(mid)
        func matchesAuthor(_ comment: Comment) -> Bool {
            comment.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) == midText
        }
        comments = comments.filter { !matchesAuthor($0) }
        replyThreads = replyThreads.mapValues { $0.filter { !matchesAuthor($0) } }
        dialogThreads = dialogThreads.mapValues { $0.filter { !matchesAuthor($0) } }
    }
    func makeCommentModerationContext() -> CommentModerationContext? {
        guard let commentTarget else { return nil }
        let bvid = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let referer = bvid.isEmpty ? "https://www.bilibili.com" : "https://www.bilibili.com/video/\(bvid)"
        guard let likeTarget = CommentLikeTarget(oid: commentTarget.oid, type: commentTarget.type, referer: referer)
        else { return nil }
        return CommentModerationContext(
            target: likeTarget, api: api, contentOwnerMID: detail.owner?.mid,
            onDeleteLocal: { [weak self] comment in self?.removeCommentLocally(rpid: comment.rpid) },
            onPinLocal: { [weak self] comment, pinned in
                self?.updatePinnedCommentLocally(rpid: comment.rpid, pinned: pinned)
            }, onBlockAuthorLocal: { [weak self] mid in self?.removeCommentsByAuthorLocally(mid: mid) },
            onToast: { [weak self] message in self?.transientFeedbackToast = VideoDetailTransientToast(message: message)
            })
    }
    func makeRichCommentComposerExtras() -> RichCommentComposerExtras {
        var suggestions = [RichCommentMentionSuggestion]()
        if let owner = detail.owner, owner.mid > 0, !owner.name.isEmpty {
            suggestions.append(
                RichCommentMentionSuggestion(
                    mid: owner.mid, name: owner.name, face: owner.face?.normalizedBiliURL(), roleLabel: "UP 主"))
        }
        return RichCommentComposerExtras(
            suggestedMentions: suggestions,
            currentPlaybackSeconds: { [weak self] in self?.stablePlayerViewModel?.currentTime },
            captureVideoFrameJPEGData: { [weak self] in
                self?.stablePlayerViewModel?.captureVideoFrameImage()?.jpegData(compressionQuality: 0.88)
            })
    }
    func makeCommentRepliesSheet(
        presentation: VideoDetailCommentThreadSheetPresentation,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    ) -> CommentRepliesSheet {
        let comment = presentation.rootComment
        let resolvedTargetReply =
            presentation.targetReply
            ?? presentation.secondaryID.flatMap { id in replies(for: comment).first { $0.id == id } }
        let initialDialogReply =
            presentation.opensDialogDirectly
            ? VideoDetailCommentReplyDialogEligibility.initialDialogReply(
                for: resolvedTargetReply, rootComment: comment,
                viewMode: libraryStore.defaultCommentReplySheetViewMode) : nil
        return CommentRepliesSheet(
            rootComment: comment, store: commentThreadRenderStore, initialReplyID: presentation.secondaryID,
            initialDialogReply: initialDialogReply,
            loadReplies: { [weak self] in
                await self?.loadReplies(
                    for: $0, focusReplyID: presentation.secondaryID, fallbackReply: resolvedTargetReply)
            },
            reloadReplies: { [weak self] in await self?.reloadReplies(for: $0) },
            loadMoreReplies: { [weak self] in await self?.loadMoreReplies(for: $0) },
            loadFoldedReplies: { [weak self] in await self?.loadFoldedReplies(for: $0) },
            selectReplySort: { [weak self] in await self?.selectReplySort($0, for: $1) },
            loadDialog: { [weak self] in await self?.loadDialog(for: $0, reply: $1) },
            reloadDialog: { [weak self] in await self?.reloadDialog(for: $0, reply: $1) },
            loadMoreDialog: { [weak self] in await self?.loadMoreDialog(for: $0, reply: $1) },
            composerExtras: makeRichCommentComposerExtras(), submitReply: submitReply,
            submitReplyWithMetadata: submitReplyWithMetadata)
    }
    var comments: [Comment] {
        get { commentListState.comments }
        set {
            commentListState.comments = newValue
            commentsRenderStore.updateSnapshot { $0.setComments(newValue) }
        }
    }
    var commentState: LoadingState {
        get { commentListState.state }
        set {
            commentListState.state = newValue
            commentsRenderStore.updateState(newValue)
        }
    }
    var commentLoadMoreState: LoadingState {
        get { commentListState.loadMoreState }
        set {
            commentListState.loadMoreState = newValue
            commentsRenderStore.updateSnapshot { $0.loadMoreState = newValue }
        }
    }
    var didCompleteInitialCommentLoad: Bool {
        get { commentListState.didCompleteInitialLoad }
        set {
            commentListState.didCompleteInitialLoad = newValue
            commentsRenderStore.updateSnapshot { $0.didCompleteInitialLoad = newValue }
        }
    }
    var selectedCommentSort: CommentSort {
        get { commentListState.selectedSort }
        set {
            commentListState.selectedSort = newValue
            commentsRenderStore.updateSnapshot { $0.selectedSort = newValue }
        }
    }
    var commentCursor: String {
        get { commentListState.cursor }
        set { commentListState.cursor = newValue }
    }
    var commentsEnd: Bool {
        get { commentListState.end }
        set {
            commentListState.end = newValue
            commentsRenderStore.updateSnapshot { $0.hasMoreComments = !newValue }
        }
    }
    var commentFoldCard: CommentFoldCard? {
        get { commentListState.foldCard }
        set {
            commentListState.foldCard = newValue
            commentsRenderStore.updateSnapshot { $0.foldCard = newValue }
        }
    }
    var isLoadingFoldedComments: Bool {
        get { commentListState.isLoadingFoldedComments }
        set {
            commentListState.isLoadingFoldedComments = newValue
            commentsRenderStore.updateSnapshot { $0.isLoadingFoldedComments = newValue }
        }
    }
    var commentPageLoadGeneration: Int {
        get { commentListState.pageLoadGeneration }
        set { commentListState.pageLoadGeneration = newValue }
    }
    private var lastCommentPageLoadStartedAt: CFTimeInterval {
        get { commentListState.lastPageLoadStartedAt }
        set { commentListState.lastPageLoadStartedAt = newValue }
    }
    private var lastCommentPageLoadCursor: String? {
        get { commentListState.lastPageLoadCursor }
        set { commentListState.lastPageLoadCursor = newValue }
    }
    func loadMoreComments() async {
        guard !commentState.isLoading, !commentLoadMoreState.isLoading else { return }
        if commentsEnd {
            if commentFoldCard != nil {
                commentLoadMoreState = .idle
                await loadFoldedComments()
            }
            return
        }
        let now = CACurrentMediaTime()
        let currentCursor = commentCursor
        if lastCommentPageLoadCursor == currentCursor, now - lastCommentPageLoadStartedAt < 0.35 {
            return
        }
        if let totalReplyCount = detail.stat?.reply, totalReplyCount > 0, comments.count >= totalReplyCount {
            commentsEnd = true
            return
        }
        lastCommentPageLoadStartedAt = now
        lastCommentPageLoadCursor = currentCursor
        await loadCommentsPage(presentsErrors: false, emptyPageSkipLimit: 2)
    }
    func retryComments() async {
        cancelCommentsLoadingTask()
        await loadInitialComments(bypassCache: true)
    }
    func selectCommentSort(_ sort: CommentSort) async {
        guard selectedCommentSort != sort else { return }
        selectedCommentSort = sort
        cancelCommentsLoadingTask()
        await loadInitialComments()
    }
    func resetCommentStateAfterCancellation(isInitialPage: Bool, wasLoadingMore: Bool) {
        if comments.isEmpty, isInitialPage, !didCompleteInitialCommentLoad {
            commentState = .idle
        } else {
            commentState = .loaded
        }
        commentLoadMoreState = wasLoadingMore ? .failed("评论加载已中断，点击重试") : .idle
    }
    func failCommentPageLoad(_ error: Error, presentsErrors: Bool) {
        if !presentsErrors || !comments.isEmpty {
            commentState = .loaded
            commentLoadMoreState = .failed(error.localizedDescription)
        } else {
            commentState = .failed(error.localizedDescription)
            commentLoadMoreState = .idle
        }
    }
    func loadCommentsPage(presentsErrors: Bool, emptyPageSkipLimit: Int = 0, bypassInitialCache: Bool = false) async {
        if PlaybackDiagnosticsExperiment.skipCommentLoading {
            commentState = .idle
            return
        }
        guard let target = commentTarget else {
            if comments.isEmpty { commentState = .idle }
            return
        }
        let sort = selectedCommentSort
        let generation = advanceCommentPageLoadGeneration()
        let isInitialPage = comments.isEmpty && commentCursor.isEmpty
        let viewer = BiliCommentFirstPageCache.Viewer.current(for: api)
        if isInitialPage, !bypassInitialCache,
            let cachedPage = BiliCommentFirstPageCache.shared.page(oid: target.oid, type: target.type, sort: sort, viewer: viewer)
        {
            applyLoadedCommentPage(cachedPage, isInitialPage: true)
            let pageComments = (cachedPage.topReplies ?? []) + (cachedPage.replies ?? [])
            scheduleCommentMediaPrefetch(for: pageComments)
            finishCommentPageLoadWithoutSkip(previousCount: 0, previousCursor: "")
            return
        }
        let isLoadingMore = !isInitialPage
        var remainingEmptyPageSkips = emptyPageSkipLimit
        var didResolveLoadingState = false
        beginCommentPageLoad(isLoadingMore: isLoadingMore)
        defer {
            if !didResolveLoadingState, isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) {
                resetCommentStateAfterCancellation(isInitialPage: isInitialPage, wasLoadingMore: isLoadingMore)
            }
        }
        while true {
            guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else { return }
            let previousCount = comments.count
            let previousCursor = commentCursor
            do {
                let page = try await fetchCommentsWithTimeout(
                    target: target, cursor: commentCursor, sort: sort, timeout: isInitialPage ? 15 : nil)
                guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else { return }
                guard !Task.isCancelled, viewer == .current(for: api) else { return }
                applyLoadedCommentPage(page, isInitialPage: isInitialPage)
                if isInitialPage {
                    BiliCommentFirstPageCache.shared.store(page, oid: target.oid, type: target.type, sort: sort, viewer: viewer)
                }
                let pageComments = (page.topReplies ?? []) + (page.replies ?? [])
                scheduleCommentMediaPrefetch(for: pageComments)
                let pageImageCount = pageComments.reduce(0) { $0 + ($1.content?.pictures.count ?? 0) }
                PlayerMetricsLog.record(
                    .manifestStage, metricsID: detail.bvid,
                    message: "commentPageLoaded total=\(comments.count)" + " page=\(pageComments.count)"
                        + " images=\(pageImageCount)" + " end=\(commentsEnd)")
                guard
                    shouldSkipEmptyCommentPage(
                        previousCount: previousCount, previousCursor: previousCursor,
                        remainingEmptyPageSkips: remainingEmptyPageSkips)
                else {
                    finishCommentPageLoadWithoutSkip(previousCount: previousCount, previousCursor: previousCursor)
                    didResolveLoadingState = true
                    return
                }
                remainingEmptyPageSkips -= 1
                continueCommentPageLoadAfterEmptySkip(isLoadingMore: isLoadingMore)
            } catch {
                guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation),
                    !(error is CancellationError), !Task.isCancelled, viewer == .current(for: api)
                else { return }
                didResolveLoadingState = true
                failCommentPageLoad(error, presentsErrors: presentsErrors)
                return
            }
        }
    }
    func loadFoldedComments() async {
        guard let target = commentTarget, let foldCard = commentFoldCard, !isLoadingFoldedComments else { return }
        let sort = selectedCommentSort
        let generation = commentPageLoadGeneration
        isLoadingFoldedComments = true
        defer { isLoadingFoldedComments = false }
        do {
            let page = try await api.fetchFoldedComments(oid: target.oid, type: target.type, foldCard: foldCard)
            guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation), !Task.isCancelled else {
                return
            }
            let replies = filteredComments(page.replies ?? [])
            appendUniqueComments(replies)
            let nextFoldOffset = page.cursor?.nextOffset ?? ""
            if page.cursor?.isEnd == false, !nextFoldOffset.isEmpty, nextFoldOffset != foldCard.offset, !replies.isEmpty {
                commentFoldCard = CommentFoldCard(
                    bottomText: foldCard.bottomText, pageSize: foldCard.pageSize, offset: nextFoldOffset)
            } else {
                commentFoldCard = nil
            }
            if let title = page.subjectControl?.title, !title.isEmpty {
                transientFeedbackToast = VideoDetailTransientToast(message: title)
            }
        } catch {
            if !Self.isCommentLoadCancellation(error) {
                transientFeedbackToast = VideoDetailTransientToast(message: error.localizedDescription)
            }
        }
    }
    func shouldSkipEmptyCommentPage(previousCount: Int, previousCursor: String, remainingEmptyPageSkips: Int) -> Bool {
        let didAppendComments = comments.count > previousCount
        return !didAppendComments && !commentsEnd && remainingEmptyPageSkips > 0 && !commentCursor.isEmpty
            && commentCursor != previousCursor
    }
    func finishCommentPageLoadWithoutSkip(previousCount: Int, previousCursor: String) {
        let didAppendComments = comments.count > previousCount
        if !commentsEnd, commentCursor.isEmpty || !didAppendComments {
            if commentCursor.isEmpty { commentCursor = previousCursor }
            commentLoadMoreState = .failed("评论分页暂未推进，点击继续加载")
        }
    }
    func continueCommentPageLoadAfterEmptySkip(isLoadingMore: Bool) {
        if isLoadingMore { commentLoadMoreState = .loading } else { commentState = .loading }
    }
    var resolvedCommentTimestampDurationSeconds: Int? {
        let candidate = stablePlayerViewModel?.duration ?? detail.duration.map(TimeInterval.init)
        guard let candidate, candidate.isFinite, candidate > 0 else { return nil }
        return Int(candidate.rounded(.down))
    }
    var commentTimestampJumpContext: CommentTimestampJumpContext? {
        CommentTimestampJumpContext(videoDurationSeconds: resolvedCommentTimestampDurationSeconds) {
            [weak self] seconds, label in self?.seekFromCommentTimestamp(to: seconds, label: label)
        }
    }
    @discardableResult func seekFromCommentTimestamp(to seconds: TimeInterval, label: String) -> Bool {
        guard let player = stablePlayerViewModel, !player.isTerminated else { return false }
        let duration = player.duration ?? detail.duration.map(TimeInterval.init)
        guard let duration, duration.isFinite, duration > 0 else { return false }
        let clampedSeconds = min(max(seconds, 0), duration)
        let progress = min(max(clampedSeconds / duration, 0), 1)
        Haptics.light()
        player.seekAfterSliderCommit(to: progress)
        transientFeedbackToast = VideoDetailTransientToast(message: "已跳转至 \(label)")
        return true
    }
    func beginCommentPageLoad(isLoadingMore: Bool) {
        if isLoadingMore {
            commentLoadMoreState = .loading
        } else {
            replyPreviewHydrator.reset()
            commentState = .loading
            commentLoadMoreState = .idle
        }
    }
    func applyLoadedCommentPage(_ page: CommentPage, isInitialPage: Bool) {
        if let subjectControl = page.subjectControl { commentListState.subjectControl = subjectControl }
        let pageComments =
            commentListState.comments.isEmpty ? (page.topReplies ?? []) + (page.replies ?? []) : (page.replies ?? [])
        let filtered = filteredComments(pageComments)
        var seen = Set(commentListState.comments.map(\.id))
        let addedComments = filtered.filter { seen.insert($0.id).inserted }
        if !addedComments.isEmpty { commentListState.comments.append(contentsOf: addedComments) }
        if let foldCard = page.foldCard {
            commentListState.foldCard = foldCard
        } else if isInitialPage {
            commentListState.foldCard = nil
        }
        commentListState.cursor = page.cursor?.effectiveNext ?? ""
        commentListState.cursorSource = page.source
        commentListState.end = page.cursor?.isEnd ?? ((page.replies ?? []).isEmpty && commentListState.cursor.isEmpty)
        if isInitialPage { commentListState.didCompleteInitialLoad = true }
        commentListState.state = .loaded
        commentListState.loadMoreState = .idle
        let nextFoldCard = commentListState.foldCard
        let nextHasMore = !commentListState.end
        let nextDidCompleteInitial = commentListState.didCompleteInitialLoad
        let nextInputDisable = commentListState.subjectControl?.inputDisable ?? false
        let nextInputDisableText = commentListState.subjectControl?.rootText
        commentsRenderStore.updateSnapshot { snapshot in
            if !addedComments.isEmpty { snapshot.appendComments(addedComments) }
            snapshot.foldCard = nextFoldCard
            snapshot.hasMoreComments = nextHasMore
            snapshot.didCompleteInitialLoad = nextDidCompleteInitial
            snapshot.inputDisable = nextInputDisable
            snapshot.inputDisableText = nextInputDisableText
            snapshot.state = .loaded
            snapshot.loadMoreState = .idle
        }
        if isInitialPage {
            schedulePinnedLotteryDynamicVerificationIfNeeded(for: addedComments, generation: commentPageLoadGeneration)
            refreshLocalSponsorBlockSegmentsIfNeeded()
        }
    }
    func insertSubmittedComment(_ submitted: Comment, target: DynamicCommentComposerTarget) {
        if let rootID = target.rootID, rootID > 0 {
            if let rootIndex = comments.firstIndex(where: { $0.id == rootID }) {
                var updatedComments = comments
                updatedComments[rootIndex] = updatedComments[rootIndex].withInsertedSubReply(submitted)
                comments = updatedComments
            }
            var replies = replyThreads[rootID] ?? comments.first(where: { $0.id == rootID })?.replies ?? []
            if !replies.contains(where: { $0.id == submitted.id }) {
                if let parentID = target.parentID, parentID != rootID,
                    let parentIndex = replies.firstIndex(where: { $0.id == parentID })
                {
                    replies.insert(submitted, at: parentIndex + 1)
                } else {
                    replies.insert(submitted, at: 0)
                }
            }
            replyThreads[rootID] = replies
            if replyThreadStates[rootID] == nil || replyThreadStates[rootID] == .idle {
                replyThreadStates[rootID] = .loaded
            }
            let matchingKeys = dialogThreads.keys.filter { key in
                let belongsToRoot =
                    key.hasPrefix("dialog-\(rootID)-") || key.hasPrefix("parent-\(rootID)-")
                    || key.hasPrefix("reply-\(rootID)-")
                guard belongsToRoot, let existing = dialogThreads[key] else { return false }
                if let submittedDialog = submitted.dialogID, submittedDialog > 0,
                    key == "dialog-\(rootID)-\(submittedDialog)"
                {
                    return true
                }
                if let parentID = target.parentID, existing.contains(where: { $0.id == parentID }) { return true }
                return false
            }
            if !matchingKeys.isEmpty {
                var updatedDialogs = dialogThreads
                for key in matchingKeys {
                    var existing = updatedDialogs[key] ?? []
                    if !existing.contains(where: { $0.id == submitted.id }) {
                        existing.append(submitted)
                        updatedDialogs[key] = existing
                    }
                }
                dialogThreads = updatedDialogs
            }
        } else {
            var updatedComments = comments
            if !updatedComments.contains(where: { $0.id == submitted.id }) {
                let insertIndex = updatedComments.firstIndex(where: { !$0.isPinned }) ?? updatedComments.count
                updatedComments.insert(submitted, at: insertIndex)
            }
            comments = updatedComments
            commentState = .loaded
        }
    }
    private func commentSubmissionReferer(for target: VideoDetailCommentTarget) -> String {
        if let episodeID = detail.pgcEpisodeID, episodeID > 0 {
            return "https://www.bilibili.com/bangumi/play/ep\(episodeID)"
        }
        if target.type == 33 {
            return "https://www.bilibili.com/bangumi/play/ep\(target.oid)"
        }
        let bvid = detail.bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bvid.isEmpty {
            return "https://www.bilibili.com/video/\(bvid)/"
        }
        return "https://www.bilibili.com/video/av\(target.oid)/"
    }
    func submitCommentDraft(
        target composerTarget: DynamicCommentComposerTarget, message: String, pictures: [DynamicCommentImage]?,
        metadata: RichCommentSubmissionMetadata = .empty
    ) async throws {
        guard let target = commentTarget else { throw BiliAPIError.missingPayload }
        let inserted = try await api.addDynamicComment(
            oid: target.oid, type: target.type, message: message, root: composerTarget.rootID,
            parent: composerTarget.parentID, pictures: composerTarget.rootID == nil ? pictures : nil,
            atNameToMid: metadata.atNameToMid.isEmpty ? nil : metadata.atNameToMid,
            syncToDynamic: metadata.syncToDynamic, referer: commentSubmissionReferer(for: target))
        if let inserted {
            insertSubmittedComment(inserted, target: composerTarget)
            transientFeedbackToast = VideoDetailTransientToast(message: "评论已发送")
        } else {
            await retryComments()
        }
    }
    func loadReplyPage(
        for comment: Comment, reset: Bool, focusReplyID: Int? = nil, fallbackReply: Comment? = nil
    ) async {
        guard let target = commentTarget else {
            replyThreadStates[comment.id] = .failed("没有找到评论对象，无法加载回复")
            return
        }
        let token = beginReplyThreadLoad(for: comment.id)
        defer { clearReplyThreadLoadIfCurrent(commentID: comment.id, token: token) }
        replyThreadStates[comment.id] = .loading
        do {
            let nextPage = reset ? 1 : (replyThreadPages[comment.id] ?? 1) + 1
            let requestOffset = reset ? nil : replyThreadOffsets[comment.id]
            let sort = replySort(for: comment)
            let page = try await api.fetchCommentReplies(
                oid: target.oid, type: target.type, root: comment.rpid, page: nextPage, sort: sort,
                offset: requestOffset, rpid: reset ? focusReplyID : nil)
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else { return }
            let fetchedReplies = filteredComments(page.replies ?? [])
            let existingCount: Int
            var replies: [Comment]
            if reset {
                existingCount = 0
                replies =
                    fetchedReplies.isEmpty ? filteredComments(comment.replies ?? []) : uniqueComments(fetchedReplies)
                if let focusReplyID, !replies.contains(where: { $0.id == focusReplyID }),
                    let preview = filteredComments(comment.replies ?? []).first(where: { $0.id == focusReplyID })
                        ?? fallbackReply.flatMap({ $0.id == focusReplyID ? filteredComments([$0]).first : nil })
                {
                    replies.append(preview)
                }
            } else {
                let existingReplies = filteredComments(replyThreads[comment.id] ?? comment.replies ?? [])
                existingCount = existingReplies.count
                replies = uniqueComments(existingReplies + fetchedReplies)
            }
            let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
                page: page, requestedPage: nextPage, requestOffset: requestOffset, reset: reset,
                existingCount: existingCount, mergedCount: replies.count)
            batchCommentThreadUpdates {
                replyThreads[comment.id] = replies
                replyThreadPages[comment.id] = nextPage
                replyThreadOffsets[comment.id] = hasMore ? page.cursor?.effectiveNext : nil
                if let foldCard = page.foldCard {
                    replyThreadFoldCards[comment.id] = foldCard
                } else if reset {
                    replyThreadFoldCards[comment.id] = nil
                }
                replyThreadHasMore[comment.id] = hasMore
                replyThreadStates[comment.id] = .loaded
            }
        } catch {
            if Self.isCommentLoadCancellation(error) {
                if isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target),
                    replyThreadStates[comment.id]?.isLoading == true
                {
                    replyThreadStates[comment.id] = .idle
                }
                return
            }
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else { return }
            if reset, replyThreads[comment.id] == nil {
                replyThreads[comment.id] = filteredComments(comment.replies ?? [])
            }
            replyThreadStates[comment.id] = .failed(error.localizedDescription)
        }
    }
    func loadFoldedReplies(for comment: Comment) async {
        guard let target = commentTarget, let foldCard = replyThreadFoldCards[comment.id],
            !replyThreadLoadingFoldIDs.contains(comment.id)
        else { return }
        let token = beginReplyThreadLoad(for: comment.id)
        replyThreadLoadingFoldIDs.insert(comment.id)
        defer {
            replyThreadLoadingFoldIDs.remove(comment.id)
            clearReplyThreadLoadIfCurrent(commentID: comment.id, token: token)
        }
        do {
            let page = try await api.fetchFoldedComments(oid: target.oid, type: target.type, foldCard: foldCard)
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else { return }
            let existing = filteredComments(replyThreads[comment.id] ?? comment.replies ?? [])
            replyThreads[comment.id] = uniqueComments(existing + filteredComments(page.replies ?? []))
            replyThreadFoldCards[comment.id] = nil
            if let title = page.subjectControl?.title, !title.isEmpty {
                transientFeedbackToast = VideoDetailTransientToast(message: title)
            }
        } catch {
            if !Self.isCommentLoadCancellation(error) {
                transientFeedbackToast = VideoDetailTransientToast(message: error.localizedDescription)
            }
        }
    }
    static func isCommentLoadCancellation(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return true }
        if nsError.domain == "Swift.CancellationError" { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isCommentLoadCancellation(underlying)
        }
        return false
    }
    func hydrateReplyPreviewsIfNeeded(for comment: Comment) {
        guard let target = commentTarget else { return }
        let threshold = libraryStore.commentInlineReplyExpandThreshold
        let latestComment = comments.first(where: { $0.id == comment.id }) ?? comment
        let embeddedCount = latestComment.replies?.count ?? 0
        let visibleCount = latestComment.replyCount ?? embeddedCount
        guard
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: embeddedCount, visibleReplyCount: visibleCount, threshold: threshold)
        else { return }
        if let cached = replyThreads[latestComment.id], !cached.isEmpty {
            applyHydratedPreviewReplies(cached, forCommentID: latestComment.id)
            return
        }
        replyPreviewHydrator.enqueue(rootID: latestComment.id) { [weak self] in
            guard let self, self.commentTarget == target, self.replyThreadStates[latestComment.id]?.isLoading != true
            else { return }
            if let cached = self.replyThreads[latestComment.id], !cached.isEmpty {
                self.applyHydratedPreviewReplies(cached, forCommentID: latestComment.id)
                return
            }
            do {
                let page = try await self.api.fetchCommentReplies(
                    oid: target.oid, type: target.type, root: latestComment.rpid, page: 1,
                    sort: self.replySort(for: latestComment), offset: nil, rpid: nil)
                guard self.commentTarget == target, !Task.isCancelled else { return }
                let fetchedReplies = self.filteredComments(page.replies ?? [])
                guard !fetchedReplies.isEmpty else { return }
                let merged = self.uniqueComments(fetchedReplies)
                let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
                    page: page, requestedPage: 1, requestOffset: nil, reset: true, existingCount: 0,
                    mergedCount: merged.count)
                self.batchCommentThreadUpdates {
                    self.replyThreads[latestComment.id] = merged
                    self.replyThreadPages[latestComment.id] = 1
                    self.replyThreadOffsets[latestComment.id] = hasMore ? page.cursor?.effectiveNext : nil
                    self.replyThreadFoldCards[latestComment.id] = page.foldCard
                    self.replyThreadHasMore[latestComment.id] = hasMore
                    self.replyThreadStates[latestComment.id] = .loaded
                }
                self.applyHydratedPreviewReplies(merged, forCommentID: latestComment.id)
            } catch {}
        }
    }
    private func applyHydratedPreviewReplies(_ replies: [Comment], forCommentID commentID: Int) {
        let previewSlice = Array(replies.prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount))
        guard !previewSlice.isEmpty, let index = commentListState.comments.firstIndex(where: { $0.id == commentID })
        else { return }
        let updated = commentListState.comments[index].withReplies(previewSlice)
        if updated != commentListState.comments[index] {
            commentListState.comments[index] = updated
            commentsRenderStore.replaceComment(at: index, with: updated)
        }
    }
    func fetchCommentsWithTimeout(
        target: VideoDetailCommentTarget, cursor: String, sort: CommentSort, timeout: TimeInterval?
    ) async throws -> CommentPage {
        let source = cursor.isEmpty ? nil : commentListState.cursorSource
        guard let timeout else {
            return try await api.fetchComments(
                oid: target.oid, type: target.type, cursor: cursor, sort: sort, cursorSource: source)
        }
        return try await withThrowingTaskGroup(of: CommentPage.self) { group in
            group.addTask(priority: .userInitiated) {
                try await self.api.fetchComments(
                    oid: target.oid, type: target.type, cursor: cursor, sort: sort, cursorSource: source)
            }
            group.addTask(priority: .utility) {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw BiliAPIError.api(code: -1, message: "评论加载超时，请稍后重试")
            }
            guard let page = try await group.next() else {
                group.cancelAll()
                throw BiliAPIError.emptyData
            }
            group.cancelAll()
            return page
        }
    }
    var commentTarget: VideoDetailCommentTarget? { VideoDetailCommentTarget(detail: detail) }
    func isCurrentCommentTarget(_ target: VideoDetailCommentTarget) -> Bool {
        guard let current = commentTarget else { return false }
        return current == target && isCurrentVideoContext(bvid: target.bvid)
    }
    func cancelCommentsLoadingTask(advancesGeneration: Bool = true) {
        commentsLoadingTask?.cancel()
        commentsLoadingTask = nil
        commentsLoadingToken = nil
        if advancesGeneration { advanceCommentPageLoadGeneration() }
    }
    func clearCommentThreadLoads() {
        replyThreadLoadTokens.removeAll()
        dialogThreadLoadTokens.removeAll()
    }
    func clearCommentThreadCaches(preservingRootID: Int? = nil) {
        batchCommentThreadUpdates {
            if let id = preservingRootID {
                func keep<V>(_ dict: [Int: V]) -> [Int: V] { dict[id].map { [id: $0] } ?? [:] }
                replyThreads = keep(replyThreads)
                replyThreadStates = keep(replyThreadStates)
                replyThreadPages = keep(replyThreadPages)
                replyThreadOffsets = keep(replyThreadOffsets)
                replyThreadHasMore = keep(replyThreadHasMore)
                replyThreadFoldCards = keep(replyThreadFoldCards)
                replyThreadLoadingFoldIDs = replyThreadLoadingFoldIDs.contains(id) ? [id] : []
            } else {
                replyThreads = [:]
                replyThreadStates = [:]
                replyThreadPages = [:]
                replyThreadOffsets = [:]
                replyThreadHasMore = [:]
                replyThreadFoldCards = [:]
                replyThreadLoadingFoldIDs = []
                deepLinkCommentThreadAnchor = nil
            }
            dialogThreads = [:]
            dialogThreadStates = [:]
            dialogThreadOffsets = [:]
            dialogThreadHasMore = [:]
        }
    }
    func resetCommentThreadStateForNewComments() {
        clearCommentThreadLoads()
        guard let anchor = deepLinkCommentThreadAnchor, anchor.contextKey == commentTarget?.contextKey else {
            clearCommentThreadCaches()
            return
        }
        clearCommentThreadCaches(preservingRootID: anchor.rootID)
    }
    func clearDeepLinkCommentThreadAnchor() { deepLinkCommentThreadAnchor = nil }
    @discardableResult func beginReplyThreadLoad(for commentID: Int) -> UUID {
        let token = UUID()
        replyThreadLoadTokens[commentID] = token
        return token
    }
    func isCurrentReplyThreadLoad(commentID: Int, token: UUID, target: VideoDetailCommentTarget) -> Bool {
        replyThreadLoadTokens[commentID] == token
            && (comments.contains { $0.id == commentID } || replyThreadStates[commentID] != nil)
            && isCurrentCommentTarget(target)
    }
    func clearReplyThreadLoadIfCurrent(commentID: Int, token: UUID) {
        guard replyThreadLoadTokens[commentID] == token else { return }
        replyThreadLoadTokens[commentID] = nil
    }
    @discardableResult func beginDialogThreadLoad(for key: String) -> UUID {
        let token = UUID()
        dialogThreadLoadTokens[key] = token
        return token
    }
    func isCurrentDialogThreadLoad(key: String, rootID: Int, token: UUID, target: VideoDetailCommentTarget) -> Bool {
        dialogThreadLoadTokens[key] == token
            && (comments.contains { $0.id == rootID } || replyThreadStates[rootID] != nil)
            && isCurrentCommentTarget(target)
    }
    func clearDialogThreadLoadIfCurrent(key: String, token: UUID) {
        guard dialogThreadLoadTokens[key] == token else { return }
        dialogThreadLoadTokens[key] = nil
    }
    func loadCommentRoot(for anchor: VideoCommentAnchor) async -> VideoDetailCommentDeepLinkLoadResult? {
        guard let target = commentTarget else { return nil }
        do {
            let page = try await api.fetchCommentReplies(
                oid: target.oid, type: target.type, root: anchor.rootID, page: 1, sort: .time, rpid: anchor.secondaryID)
            guard !Task.isCancelled, isCurrentCommentTarget(target) else { return nil }
            guard let rootComment = page.root ?? page.replies?.first(where: { $0.id == anchor.rootID }) else {
                return nil
            }
            var rawReplies = page.replies ?? []
            var replies = uniqueComments(filteredComments(rawReplies))
            var lastLoadedPage = 1
            var latestCursor = page.cursor
            var latestFoldCard = page.foldCard
            var reachedEmptyPage = rawReplies.isEmpty
            let additionalPages = VideoDetailCommentDeepLinkResolution.additionalPageNumbers(
                replyCount: rootComment.replyCount, knownReplyIDs: Set(replies.map(\.id)),
                targetReplyID: anchor.secondaryID)
            for pageNumber in additionalPages {
                guard
                    VideoDetailCommentDeepLinkResolution.focusedReplyID(
                        requestedReplyID: anchor.secondaryID, rootID: rootComment.id, replies: replies) == nil
                else { break }
                if latestCursor?.isEnd == true { break }
                let cursorOffset = latestCursor?.effectiveNext
                if latestCursor != nil, cursorOffset == nil { break }
                do {
                    let nextPage = try await api.fetchCommentReplies(
                        oid: target.oid, type: target.type, root: anchor.rootID, page: pageNumber, sort: .time,
                        offset: cursorOffset)
                    guard !Task.isCancelled, isCurrentCommentTarget(target) else { return nil }
                    let nextRawReplies = nextPage.replies ?? []
                    latestCursor = nextPage.cursor ?? latestCursor
                    if let foldCard = nextPage.foldCard { latestFoldCard = foldCard }
                    guard !nextRawReplies.isEmpty else {
                        reachedEmptyPage = true
                        break
                    }
                    rawReplies += nextRawReplies
                    replies = uniqueComments(filteredComments(rawReplies))
                    lastLoadedPage = pageNumber
                } catch { break }
            }
            cacheDeepLinkedReplyThread(
                rootComment: rootComment, replies: replies, lastLoadedPage: lastLoadedPage, cursor: latestCursor,
                foldCard: latestFoldCard, reachedEmptyPage: reachedEmptyPage, target: target)
            return VideoDetailCommentDeepLinkLoadResult(
                rootComment: rootComment,
                focusedReplyID: VideoDetailCommentDeepLinkResolution.focusedReplyID(
                    requestedReplyID: anchor.secondaryID, rootID: rootComment.id, replies: replies))
        } catch { return nil }
    }
    private func cacheDeepLinkedReplyThread(
        rootComment: Comment, replies: [Comment], lastLoadedPage: Int, cursor: CommentCursor?,
        foldCard: CommentFoldCard?, reachedEmptyPage: Bool, target: VideoDetailCommentTarget
    ) {
        deepLinkCommentThreadAnchor = VideoDetailCommentThreadAnchor(
            contextKey: target.contextKey, rootID: rootComment.id)
        batchCommentThreadUpdates {
            replyThreads[rootComment.id] = replies
            replyThreadPages[rootComment.id] = lastLoadedPage
            if let offset = cursor?.effectiveNext {
                replyThreadOffsets[rootComment.id] = offset
            } else {
                replyThreadOffsets[rootComment.id] = nil
            }
            replyThreadFoldCards[rootComment.id] = foldCard
            if let isEnd = cursor?.isEnd {
                replyThreadHasMore[rootComment.id] = !isEnd && !(cursor?.effectiveNext ?? "").isEmpty
            } else {
                replyThreadHasMore[rootComment.id] = VideoDetailCommentDeepLinkResolution.hasMoreReplies(
                    replyCount: rootComment.replyCount, loadedReplyCount: replies.count, reachedEmptyPage: reachedEmptyPage)
            }
            replyThreadStates[rootComment.id] = .loaded
        }
    }
    func replies(for comment: Comment) -> [Comment] { replyThreads[comment.id] ?? comment.replies ?? [] }
    func hasMoreReplies(for comment: Comment) -> Bool {
        if let hasMore = replyThreadHasMore[comment.id] { return hasMore }
        let loadedCount = replies(for: comment).count
        let totalCount = comment.replyCount ?? comment.replies?.count ?? loadedCount
        return loadedCount < totalCount
    }
    func replyState(for comment: Comment) -> LoadingState { replyThreadStates[comment.id] ?? .idle }
    func replySort(for comment: Comment) -> CommentSort {
        replyThreadSorts[comment.id] ?? libraryStore.defaultCommentReplySort
    }
    func loadReplies(for comment: Comment, focusReplyID: Int? = nil, fallbackReply: Comment? = nil) async {
        guard !(replyThreadStates[comment.id]?.isLoading ?? false) else { return }
        if let existing = replyThreads[comment.id], replyThreadStates[comment.id] == .loaded {
            if let focusReplyID, !existing.contains(where: { $0.id == focusReplyID }) {} else { return }
        }
        await resetAndLoadReplyPage(for: comment, focusReplyID: focusReplyID, fallbackReply: fallbackReply)
    }
    func reloadReplies(for comment: Comment) async { await resetAndLoadReplyPage(for: comment) }
    func selectReplySort(_ sort: CommentSort, for comment: Comment) async {
        guard replySort(for: comment) != sort else { return }
        replyThreadSorts[comment.id] = sort
        await resetAndLoadReplyPage(for: comment)
    }
    private func resetAndLoadReplyPage(
        for comment: Comment, focusReplyID: Int? = nil, fallbackReply: Comment? = nil
    ) async {
        batchCommentThreadUpdates {
            replyThreadPages[comment.id] = 0
            replyThreadOffsets[comment.id] = nil
            replyThreadFoldCards[comment.id] = nil
            replyThreadHasMore[comment.id] = true
        }
        await loadReplyPage(for: comment, reset: true, focusReplyID: focusReplyID, fallbackReply: fallbackReply)
    }
    func loadMoreReplies(for comment: Comment) async {
        guard replyThreadHasMore[comment.id] != false, !(replyThreadStates[comment.id]?.isLoading ?? false) else {
            return
        }
        await loadReplyPage(for: comment, reset: replyThreadPages[comment.id] == 0)
    }
    nonisolated static func postFirstFrameCommentDelayNanoseconds(shouldPreferConservativePlayback: Bool) -> UInt64 {
        shouldPreferConservativePlayback ? 700_000_000 : 260_000_000
    }
    func beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: Bool = true) {
        guard commentTarget != nil else {
            if comments.isEmpty, !commentState.isLoading { commentState = .idle }
            return
        }
        if commentState.isLoading, commentsLoadingTask == nil { commentState = comments.isEmpty ? .idle : .loaded }
        guard comments.isEmpty, !commentState.isLoading else { return }
        cancelCommentsLoadingTask()
        let waitsForPlaybackStart =
            waitForPlaybackStart && !isAwaitingInitialManualPlayback && !isAwaitingRelatedVideoReturnPlayback
        let shouldPreferConservativePlayback = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let taskPriority: TaskPriority =
            (!waitsForPlaybackStart || !shouldPreferConservativePlayback) ? .userInitiated : .utility
        let token = UUID()
        commentsLoadingToken = token
        commentsLoadingTask = Task(priority: taskPriority) { [weak self] in
            guard let self else { return }
            defer { self.clearCommentsLoadingTaskIfCurrent(token) }
            if waitsForPlaybackStart {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true), !Task.isCancelled,
                    !self.isPlaybackInvalidatedForNavigation
                else { return }
                if case .firstFrame = release {
                    let delayNanoseconds = Self.postFirstFrameCommentDelayNanoseconds(
                        shouldPreferConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback)
                    if delayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: delayNanoseconds)
                        guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation else { return }
                    }
                }
            }
            await self.loadInitialComments()
        }
    }
    func loadInitialComments(bypassCache: Bool = false) async {
        guard commentTarget != nil else {
            if comments.isEmpty { commentState = .idle }
            return
        }
        if bypassCache, let target = commentTarget {
            BiliCommentFirstPageCache.shared.invalidate(oid: target.oid, type: target.type)
        }
        commentCursor = ""
        commentListState.cursorSource = nil
        commentsEnd = false
        commentFoldCard = nil
        isLoadingFoldedComments = false
        resetCommentThreadStateForNewComments()
        comments = []
        if commentListState.needsThreadReload {
            commentListState.needsThreadReload = false
            commentThreadRenderStore.invalidateContent()
        }
        commentLoadMoreState = .idle
        didCompleteInitialCommentLoad = false
        await loadCommentsPage(presentsErrors: true, bypassInitialCache: bypassCache)
    }
    func scheduleCommentMediaPrefetch(for incomingComments: [Comment]) {
        guard !incomingComments.isEmpty, !isPlaybackInvalidatedForNavigation else { return }
        let conservative = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let commentLimit = conservative ? 6 : 12
        let pictureLimit = conservative ? 3 : 6
        let emoteLimit = conservative ? 8 : 18
        var seenAvatars = Set<String>()
        var avatarSources: [RemoteImageSource] = []
        var seenEmotes = Set<String>()
        var emoteURLs: [URL] = []
        var seenPictures = Set<String>()
        var pictureSources: [RemoteImageSource] = []
        func collect(from comment: Comment) {
            if avatarSources.count < commentLimit,
                let rawAvatar = comment.member?.avatar?.normalizedBiliURL(),
                seenAvatars.insert(rawAvatar).inserted,
                let thumb = URL(string: rawAvatar.biliAvatarThumbnailURL(size: 96))
            {
                avatarSources.append(RemoteImageSource(url: thumb, fallbackURL: URL(string: rawAvatar)))
            }
            if emoteURLs.count < emoteLimit, let emotes = comment.content?.emotes {
                for emote in emotes.values {
                    guard emoteURLs.count < emoteLimit else { break }
                    guard let rawURL = emote.displayURL,
                        seenEmotes.insert(rawURL).inserted,
                        let url = URL(string: rawURL)
                    else { continue }
                    emoteURLs.append(url)
                }
            }
            if pictureSources.count < pictureLimit, let pictures = comment.content?.pictures {
                for picture in pictures {
                    guard pictureSources.count < pictureLimit else { break }
                    let rawPic = picture.url.normalizedBiliURL()
                    guard seenPictures.insert(rawPic).inserted,
                        let thumb = URL(string: rawPic.biliImageThumbnailURL(maxSide: 360))
                    else { continue }
                    pictureSources.append(RemoteImageSource(url: thumb, fallbackURL: URL(string: rawPic)))
                }
            }
        }
        for comment in incomingComments.prefix(commentLimit) {
            collect(from: comment)
            for preview in (comment.replies ?? []).prefix(2) { collect(from: preview) }
        }
        guard !avatarSources.isEmpty || !emoteURLs.isEmpty || !pictureSources.isEmpty else { return }
        let concurrency = conservative ? 2 : 5
        commentMediaPrefetchTask?.cancel()
        commentMediaPrefetchTask = Task(priority: .utility) { [avatarSources, emoteURLs, pictureSources] in
            async let avatarsTask: Void = RemoteImageCache.shared.prefetch(
                avatarSources, targetPixelSize: 96, maximumConcurrentLoads: concurrency)
            async let emotesTask: Void = BiliEmoteImageStore.shared.prefetch(
                emoteURLs, maximumConcurrentLoads: concurrency)
            async let picturesTask: Void = RemoteImageCache.shared.prefetch(
                pictureSources, targetPixelSize: 360, maximumConcurrentLoads: conservative ? 1 : 3)
            _ = await (avatarsTask, emotesTask, picturesTask)
        }
    }
}

@MainActor extension VideoDetailCommentsRenderStore {
    func updateState(_ state: LoadingState) { updateSnapshot { $0.state = state } }
    func update(
        detail: VideoItem, comments: [Comment], state: LoadingState, loadMoreState: LoadingState,
        selectedSort: CommentSort, didCompleteInitialLoad: Bool, hasMoreComments: Bool,
        foldCard: CommentFoldCard? = nil, isLoadingFoldedComments: Bool = false,
        inputDisable: Bool = false, inputDisableText: String? = nil
    ) {
        updateSnapshot { next in
            next.detail = detail
            next.replyCountText = VideoDetailCommentsRenderSnapshot.makeReplyCountText(detail: detail)
            next.setComments(comments)
            next.state = state
            next.loadMoreState = loadMoreState
            next.selectedSort = selectedSort
            next.didCompleteInitialLoad = didCompleteInitialLoad
            next.hasMoreComments = hasMoreComments
            next.foldCard = foldCard
            next.isLoadingFoldedComments = isLoadingFoldedComments
            next.inputDisable = inputDisable
            next.inputDisableText = inputDisableText
        }
    }
    func appendComments(_ newComments: [Comment]) {
        guard !newComments.isEmpty else { return }
        updateSnapshot { $0.appendComments(newComments) }
    }
    func replaceComment(at index: Int, with comment: Comment) {
        updateSnapshot { $0.replaceComment(at: index, with: comment) }
    }
}

@MainActor extension VideoDetailCommentThreadRenderStore {
    func dialogReplies(for root: Comment, reply: Comment) -> [Comment] {
        let key = VideoDetailCommentThreadResolver.dialogKey(root: root, reply: reply)
        return dialogReplies(for: root, reply: reply, key: key)
    }
    func dialogState(for root: Comment, reply: Comment) -> LoadingState {
        let key = VideoDetailCommentThreadResolver.dialogKey(root: root, reply: reply)
        return snapshot.dialogThreadStates[key] ?? .idle
    }
    func dialogSnapshot(for root: Comment, reply: Comment) -> VideoDetailCommentThreadDialogSnapshot {
        let key = VideoDetailCommentThreadResolver.dialogKey(root: root, reply: reply)
        let replies = dialogReplies(for: root, reply: reply, key: key)
        return VideoDetailCommentThreadDialogSnapshot(
            state: snapshot.dialogThreadStates[key] ?? .idle,
            items: dialogDisplays(for: root, key: key, replies: replies),
            hasMore: snapshot.dialogThreadHasMore[key] ?? false)
    }
    func replies(for comment: Comment) -> [Comment] { snapshot.replyThreads[comment.id] ?? comment.replies ?? [] }
    func repliesSnapshot(for comment: Comment) -> VideoDetailCommentThreadRepliesSnapshot {
        let replies = replies(for: comment)
        return VideoDetailCommentThreadRepliesSnapshot(
            state: snapshot.replyThreadStates[comment.id] ?? .idle, replies: replies,
            replyDisplays: replyDisplays(for: comment, replies: replies),
            hasMoreReplies: hasMoreReplies(for: comment, loadedCount: replies.count),
            foldCard: snapshot.replyThreadFoldCards[comment.id],
            isLoadingFoldedReplies: snapshot.replyThreadLoadingFoldIDs.contains(comment.id))
    }
    func replyDisplays(for comment: Comment) -> [VideoDetailCommentReplyDisplayItem] {
        replyDisplays(for: comment, replies: replies(for: comment))
    }
    func hasMoreReplies(for comment: Comment) -> Bool {
        if let hasMore = snapshot.replyThreadHasMore[comment.id] { return hasMore }
        let loadedCount = replies(for: comment).count
        return hasMoreReplies(for: comment, loadedCount: loadedCount)
    }
    func replyState(for comment: Comment) -> LoadingState { snapshot.replyThreadStates[comment.id] ?? .idle }
    func replySort(for comment: Comment) -> CommentSort { snapshot.replyThreadSorts[comment.id] ?? .hot }
    func replyDisplays(for comment: Comment, replies: [Comment]) -> [VideoDetailCommentReplyDisplayItem] {
        let signature = VideoDetailCommentReplyDisplaySignature(rootComment: comment, replies: replies)
        if let cached = replyDisplayCache[comment.id] {
            if cached.signature == signature { return cached.items }
            if cached.signature.rootID == comment.id, !cached.items.isEmpty {
                var sharedPrefix = 0
                let minCount = min(cached.items.count, replies.count)
                while sharedPrefix < minCount, cached.items[sharedPrefix].reply == replies[sharedPrefix] {
                    sharedPrefix += 1
                }
                var items: [VideoDetailCommentReplyDisplayItem] = []
                items.reserveCapacity(replies.count)
                if sharedPrefix > 0 {
                    items.append(contentsOf: cached.items[0..<sharedPrefix])
                }
                if sharedPrefix < replies.count {
                    var cachedByID: [Int: VideoDetailCommentReplyDisplayItem] = [:]
                    if sharedPrefix < cached.items.count {
                        cachedByID.reserveCapacity(cached.items.count - sharedPrefix)
                        for idx in sharedPrefix..<cached.items.count where cachedByID[cached.items[idx].id] == nil {
                            cachedByID[cached.items[idx].id] = cached.items[idx]
                        }
                    }
                    for idx in sharedPrefix..<replies.count {
                        let reply = replies[idx]
                        if let existing = cachedByID[reply.id], existing.reply == reply {
                            items.append(existing)
                        } else {
                            replyDisplayBuildItemCountForTesting += 1
                            items.append(
                                VideoDetailCommentReplyDisplayItem(
                                    id: reply.id, reply: reply, display: VideoDetailCommentDisplayModel(comment: reply),
                                    canShowDialog: VideoDetailCommentReplyDialogEligibility.canShowDialog(
                                        for: reply, rootComment: comment)))
                        }
                    }
                }
                replyDisplayCache[comment.id] = VideoDetailCommentReplyDisplayCacheEntry(
                    signature: signature, items: items)
                return items
            }
        }
        let items = VideoDetailCommentReplyDisplayItems.make(replies: replies, rootComment: comment)
        replyDisplayBuildItemCountForTesting += items.count
        replyDisplayCache[comment.id] = VideoDetailCommentReplyDisplayCacheEntry(signature: signature, items: items)
        return items
    }
    func hasMoreReplies(for comment: Comment, loadedCount: Int) -> Bool {
        if let hasMore = snapshot.replyThreadHasMore[comment.id] { return hasMore }
        let totalCount = comment.replyCount ?? comment.replies?.count ?? loadedCount
        return loadedCount < totalCount
    }
    func dialogReplies(for root: Comment, reply: Comment, key: String) -> [Comment] {
        snapshot.dialogThreads[key]
            ?? VideoDetailCommentThreadResolver.localDialogReplies(reply, siblings: replies(for: root))
    }
    func dialogDisplays(for root: Comment, key: String, replies: [Comment]) -> [VideoDetailCommentDialogDisplayItem] {
        let signature = VideoDetailCommentReplyDisplaySignature(rootComment: root, replies: replies)
        if let cached = dialogDisplayCache[key] {
            if cached.signature == signature { return cached.items }
            if cached.signature.rootID == root.id, !cached.items.isEmpty {
                var sharedPrefix = 0
                let minCount = min(cached.items.count, replies.count)
                while sharedPrefix < minCount, cached.items[sharedPrefix].reply == replies[sharedPrefix] {
                    sharedPrefix += 1
                }
                var items: [VideoDetailCommentDialogDisplayItem] = []
                items.reserveCapacity(replies.count)
                if sharedPrefix > 0 {
                    items.append(contentsOf: cached.items[0..<sharedPrefix])
                }
                if sharedPrefix < replies.count {
                    var cachedByID: [Int: VideoDetailCommentDialogDisplayItem] = [:]
                    if sharedPrefix < cached.items.count {
                        cachedByID.reserveCapacity(cached.items.count - sharedPrefix)
                        for idx in sharedPrefix..<cached.items.count where cachedByID[cached.items[idx].id] == nil {
                            cachedByID[cached.items[idx].id] = cached.items[idx]
                        }
                    }
                    for idx in sharedPrefix..<replies.count {
                        let reply = replies[idx]
                        if let existing = cachedByID[reply.id], existing.reply == reply {
                            items.append(existing)
                        } else {
                            items.append(VideoDetailCommentDialogDisplayItem(reply: reply))
                        }
                    }
                }
                dialogDisplayCache[key] = VideoDetailCommentDialogDisplayCacheEntry(signature: signature, items: items)
                return items
            }
        }
        let items = replies.map(VideoDetailCommentDialogDisplayItem.init(reply:))
        dialogDisplayCache[key] = VideoDetailCommentDialogDisplayCacheEntry(signature: signature, items: items)
        return items
    }
}
