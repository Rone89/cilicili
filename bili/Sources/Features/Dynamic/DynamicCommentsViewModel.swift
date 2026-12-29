import Combine
import Foundation

// MARK: - Signatures & Row/Reply Models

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

struct DynamicCommentRowItem: Identifiable, Equatable {
    let id: Int
    let comment: Comment
    let display: DynamicCommentRowDisplayModel
    init(comment: Comment) {
        id = comment.id
        self.comment = comment
        display = DynamicCommentRowDisplayModel(comment: comment)
    }
}

struct DynamicCommentRowDisplayModel: Equatable {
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
        authorName = comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "未知用户"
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
}

struct DynamicCommentRepliesSnapshot: Equatable {
    let state: LoadingState
    let replies: [Comment]
    let replyItems: [DynamicCommentReplyItem]
    let hasMoreReplies: Bool
    let foldCard: CommentFoldCard?
    let isLoadingFoldedReplies: Bool
    var hasLoadedReplies: Bool { !replies.isEmpty }
}

struct DynamicCommentDialogSnapshot: Equatable {
    let state: LoadingState
    let items: [DynamicCommentDialogItem]
    let hasMore: Bool
}

struct DynamicCommentReplyStoreSnapshot {
    var replyThreads: [Int: [Comment]] = [:]
    var replyStates: [Int: LoadingState] = [:]
    var replyPages: [Int: Int] = [:]
    var replyOffsets: [Int: String] = [:]
    var replyHasMore: [Int: Bool] = [:]
    var replySorts: [Int: CommentSort] = [:]
    var replyFoldCards: [Int: CommentFoldCard] = [:]
    var replyLoadingFoldIDs: Set<Int> = []
    var dialogThreads: [String: [Comment]] = [:]
    var dialogStates: [String: LoadingState] = [:]
    var dialogOffsets: [String: String] = [:]
    var dialogHasMore: [String: Bool] = [:]
    var changeSignature: DynamicCommentReplyStoreChangeSignature {
        DynamicCommentReplyStoreChangeSignature(
            replyThreadSignatures: replyThreads.mapValues(DynamicCommentListSignature.init), replyStates: replyStates,
            replyPages: replyPages, replyHasMore: replyHasMore, replySorts: replySorts, replyFoldCards: replyFoldCards,
            replyLoadingFoldIDs: replyLoadingFoldIDs,
            dialogThreadSignatures: dialogThreads.mapValues(DynamicCommentListSignature.init),
            dialogStates: dialogStates, dialogHasMore: dialogHasMore)
    }
}

nonisolated struct DynamicCommentReplyStoreChangeSignature: Equatable {
    let replyThreadSignatures: [Int: DynamicCommentListSignature]
    let replyStates: [Int: LoadingState]
    let replyPages: [Int: Int]
    let replyHasMore: [Int: Bool]
    let replySorts: [Int: CommentSort]
    let replyFoldCards: [Int: CommentFoldCard]
    let replyLoadingFoldIDs: Set<Int>
    let dialogThreadSignatures: [String: DynamicCommentListSignature]
    let dialogStates: [String: LoadingState]
    let dialogHasMore: [String: Bool]
}

struct DynamicCommentReplyItem: Identifiable, Equatable {
    let id: Int
    let reply: Comment
    let display: DynamicCommentRowDisplayModel
    let canShowDialog: Bool
    init(reply: Comment, rootComment: Comment) {
        id = reply.id
        self.reply = reply
        display = DynamicCommentRowDisplayModel(comment: reply)
        if reply.id == rootComment.id {
            canShowDialog = false
        } else if (reply.dialogID ?? 0) > 0 {
            canShowDialog = true
        } else if let parentID = reply.parentID, parentID > 0, parentID != rootComment.rpid {
            canShowDialog = true
        } else {
            canShowDialog = DynamicCommentTextBuilder.hasReplyTarget(in: reply.content?.message)
        }
    }
}

struct DynamicCommentDialogItem: Identifiable, Equatable {
    let id: Int
    let reply: Comment
    let display: DynamicCommentRowDisplayModel
    init(reply: Comment) {
        id = reply.id
        self.reply = reply
        display = DynamicCommentRowDisplayModel(comment: reply)
    }
}

nonisolated struct DynamicCommentReplyItemSignature: Equatable {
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

extension Array where Element == Comment {
    fileprivate func uniqueByCommentID() -> [Comment] {
        var seen = Set<Int>()
        return filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Reply Store

@MainActor final class DynamicCommentReplyStore: ObservableObject {
    @Published private(set) var contentRevision = 0
    @Published private var snapshot = DynamicCommentReplyStoreSnapshot()
    private var replyItemCache: [Int: (signature: DynamicCommentReplyItemSignature, items: [DynamicCommentReplyItem])] =
        [:]
    private var dialogItemCache:
        [String: (signature: DynamicCommentReplyItemSignature, items: [DynamicCommentDialogItem])] = [:]
    private var replyLoadGenerations: [Int: Int] = [:]
    private var dialogLoadGenerations: [String: Int] = [:]
    private let commentOID: String?
    private let commentType: Int?
    private let api: BiliAPIClient
    private var filterPolicy: BiliCommentFilterPolicy
    init(commentOID: String?, commentType: Int?, api: BiliAPIClient, filterPolicy: BiliCommentFilterPolicy) {
        self.commentOID = commentOID
        self.commentType = commentType
        self.api = api
        self.filterPolicy = filterPolicy
    }
    convenience init(commentOID: String?, commentType: Int?, api: BiliAPIClient, blocksGoodsComments: Bool) {
        let base = api.libraryStore.commentFilterPolicy
        self.init(
            commentOID: commentOID, commentType: commentType, api: api,
            filterPolicy: BiliCommentFilterPolicy(
                blocksGoodsComments: blocksGoodsComments,
                blocksPinnedLotteryComments: base.blocksPinnedLotteryComments,
                blocksAtOnlyComments: base.blocksAtOnlyComments,
                blockedAtMentionLimit: base.blockedAtMentionLimit, blockedKeywords: base.blockedKeywords,
                blockedAuthorMIDs: base.blockedAuthorMIDs))
    }
    convenience init(item: DynamicFeedItem, api: BiliAPIClient, blocksGoodsComments: Bool) {
        self.init(
            commentOID: item.commentOID, commentType: item.commentType, api: api,
            blocksGoodsComments: blocksGoodsComments)
    }
    private func updateSnapshot(_ transform: (inout DynamicCommentReplyStoreSnapshot) -> Void) {
        var next = snapshot
        transform(&next)
        if next.changeSignature != snapshot.changeSignature { snapshot = next }
    }
    func setBlocksGoodsComments(_ isEnabled: Bool) {
        setFilterPolicy(
            BiliCommentFilterPolicy(
                blocksGoodsComments: isEnabled,
                blocksPinnedLotteryComments: filterPolicy.blocksPinnedLotteryComments,
                blocksAtOnlyComments: filterPolicy.blocksAtOnlyComments,
                blockedAtMentionLimit: filterPolicy.blockedAtMentionLimit,
                blockedKeywords: filterPolicy.blockedKeywords, blockedAuthorMIDs: filterPolicy.blockedAuthorMIDs))
    }
    func setFilterPolicy(_ policy: BiliCommentFilterPolicy) {
        guard filterPolicy != policy else { return }
        filterPolicy = policy
        replyLoadGenerations = replyLoadGenerations.mapValues { $0 &+ 1 }
        dialogLoadGenerations = dialogLoadGenerations.mapValues { $0 &+ 1 }
        let empty = DynamicCommentReplyStoreSnapshot()
        if empty.changeSignature != snapshot.changeSignature { snapshot = empty }
        replyItemCache.removeAll()
        dialogItemCache.removeAll()
        contentRevision &+= 1
    }
    func removeReplyLocally(rpid: Int) {
        updateSnapshot { state in
            state.replyThreads[rpid] = nil
            for key in state.replyThreads.keys {
                state.replyThreads[key] = state.replyThreads[key]?.filter { $0.id != rpid }
            }
            for key in state.dialogThreads.keys {
                state.dialogThreads[key] = state.dialogThreads[key]?.filter { $0.id != rpid }
            }
        }
    }
    func removeRepliesByAuthorLocally(mid: Int64) {
        let midText = String(mid)
        let matches: (Comment) -> Bool = { $0.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) == midText }
        updateSnapshot { state in
            for key in state.replyThreads.keys {
                state.replyThreads[key] = state.replyThreads[key]?.filter { !matches($0) }
            }
            for key in state.dialogThreads.keys {
                state.dialogThreads[key] = state.dialogThreads[key]?.filter { !matches($0) }
            }
        }
    }
    func replies(for comment: Comment) -> [Comment] {
        filterPolicy.filter(snapshot.replyThreads[comment.id] ?? comment.replies ?? [])
    }
    func repliesSnapshot(for comment: Comment) -> DynamicCommentRepliesSnapshot {
        let replies = replies(for: comment)
        return DynamicCommentRepliesSnapshot(
            state: snapshot.replyStates[comment.id] ?? .idle, replies: replies,
            replyItems: replyItems(for: comment, replies: replies),
            hasMoreReplies: hasMoreReplies(for: comment, loadedCount: replies.count),
            foldCard: snapshot.replyFoldCards[comment.id],
            isLoadingFoldedReplies: snapshot.replyLoadingFoldIDs.contains(comment.id))
    }
    func replyItems(for comment: Comment) -> [DynamicCommentReplyItem] {
        replyItems(for: comment, replies: replies(for: comment))
    }
    private func replyItems(for comment: Comment, replies: [Comment]) -> [DynamicCommentReplyItem] {
        let signature = DynamicCommentReplyItemSignature(rootComment: comment, replies: replies)
        if let cached = replyItemCache[comment.id], cached.signature == signature { return cached.items }
        let items = replies.map { DynamicCommentReplyItem(reply: $0, rootComment: comment) }
        replyItemCache[comment.id] = (signature, items)
        return items
    }
    func hasMoreReplies(for comment: Comment) -> Bool {
        hasMoreReplies(for: comment, loadedCount: replies(for: comment).count)
    }
    private func hasMoreReplies(for comment: Comment, loadedCount: Int) -> Bool {
        if let hasMore = snapshot.replyHasMore[comment.id] { return hasMore }
        return loadedCount < (comment.replyCount ?? comment.replies?.count ?? loadedCount)
    }
    func replyState(for comment: Comment) -> LoadingState { snapshot.replyStates[comment.id] ?? .idle }
    func replySort(for comment: Comment) -> CommentSort {
        snapshot.replySorts[comment.id] ?? api.libraryStore.defaultCommentReplySort
    }
    func loadReplies(for comment: Comment, focusReplyID: Int? = nil) async {
        if let existing = snapshot.replyThreads[comment.id],
            focusReplyID == nil || existing.contains(where: { $0.id == focusReplyID })
        {
            return
        }
        let generation = nextReplyLoadGeneration(for: comment.id)
        updateSnapshot {
            $0.replyPages[comment.id] = 0
            $0.replyHasMore[comment.id] = true
        }
        _ = await loadReplyPage(for: comment, reset: true, generation: generation, focusReplyID: focusReplyID)
    }
    func hydratePreviewRepliesIfNeeded(for comment: Comment) async -> [Comment]? {
        if let cached = snapshot.replyThreads[comment.id], !cached.isEmpty { return filterPolicy.filter(cached) }
        guard snapshot.replyStates[comment.id]?.isLoading != true, let oid = commentOID, !oid.isEmpty,
            let type = commentType
        else { return nil }
        let sort = replySort(for: comment)
        let generation = replyLoadGenerations[comment.id] ?? 0
        guard
            let page = try? await api.fetchCommentReplies(
                oid: oid, type: type, root: comment.rpid, page: 1, sort: sort, offset: nil, rpid: nil),
            (replyLoadGenerations[comment.id] ?? 0) == generation
        else { return nil }
        if let existing = snapshot.replyThreads[comment.id], !existing.isEmpty { return filterPolicy.filter(existing) }
        let merged = filterPolicy.filter(page.replies ?? []).uniqueByCommentID()
        guard !merged.isEmpty else { return nil }
        let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
            page: page, requestedPage: 1, requestOffset: nil, reset: true, existingCount: 0, mergedCount: merged.count)
        updateSnapshot {
            $0.replyThreads[comment.id] = merged
            $0.replyPages[comment.id] = 1
            $0.replyOffsets[comment.id] = hasMore ? page.cursor?.effectiveNext : nil
            $0.replyFoldCards[comment.id] = page.foldCard
            $0.replyHasMore[comment.id] = hasMore
            $0.replyStates[comment.id] = .loaded
        }
        return merged
    }
    func reloadReplies(for comment: Comment) async {
        let generation = nextReplyLoadGeneration(for: comment.id)
        updateSnapshot {
            $0.replyPages[comment.id] = 0
            $0.replyHasMore[comment.id] = true
        }
        _ = await loadReplyPage(for: comment, reset: true, generation: generation)
    }
    func selectReplySort(_ sort: CommentSort, for comment: Comment) async {
        guard replySort(for: comment) != sort else { return }
        let generation = nextReplyLoadGeneration(for: comment.id)
        updateSnapshot {
            $0.replySorts[comment.id] = sort
            $0.replyPages[comment.id] = 0
            $0.replyHasMore[comment.id] = true
        }
        _ = await loadReplyPage(for: comment, reset: true, sort: sort, generation: generation)
    }
    func loadMoreReplies(for comment: Comment) async {
        guard snapshot.replyHasMore[comment.id] != false, !(snapshot.replyStates[comment.id]?.isLoading ?? false) else {
            return
        }
        let generation = replyLoadGenerations[comment.id] ?? nextReplyLoadGeneration(for: comment.id)
        _ = await loadReplyPage(for: comment, reset: snapshot.replyPages[comment.id] == 0, generation: generation)
    }
    func dialogItems(for root: Comment, reply: Comment) -> [DynamicCommentDialogItem] {
        let key = dialogKey(root: root, reply: reply)
        return dialogItems(for: root, key: key, replies: dialogReplies(for: root, reply: reply))
    }
    private func dialogItems(for root: Comment, key: String, replies: [Comment]) -> [DynamicCommentDialogItem] {
        let signature = DynamicCommentReplyItemSignature(rootComment: root, replies: replies)
        if let cached = dialogItemCache[key], cached.signature == signature { return cached.items }
        let items = replies.map(DynamicCommentDialogItem.init)
        dialogItemCache[key] = (signature, items)
        return items
    }
    func dialogState(for root: Comment, reply: Comment) -> LoadingState {
        snapshot.dialogStates[dialogKey(root: root, reply: reply)] ?? .idle
    }
    func dialogSnapshot(for root: Comment, reply: Comment) -> DynamicCommentDialogSnapshot {
        let key = dialogKey(root: root, reply: reply)
        let replies = dialogReplies(for: root, reply: reply)
        return DynamicCommentDialogSnapshot(
            state: snapshot.dialogStates[key] ?? .idle, items: dialogItems(for: root, key: key, replies: replies),
            hasMore: snapshot.dialogHasMore[key] ?? false)
    }
    func loadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard snapshot.dialogThreads[key] == nil else { return }
        await loadDialogPage(for: root, reply: reply, reset: true, generation: nextDialogLoadGeneration(for: key))
    }
    func reloadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        await loadDialogPage(for: root, reply: reply, reset: true, generation: nextDialogLoadGeneration(for: key))
    }
    func loadMoreDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard snapshot.dialogHasMore[key] == true, !(snapshot.dialogStates[key]?.isLoading ?? false) else { return }
        let generation = dialogLoadGenerations[key] ?? nextDialogLoadGeneration(for: key)
        await loadDialogPage(for: root, reply: reply, reset: false, generation: generation)
    }
    func insertSubmittedReply(_ submitted: Comment, rootID: Int, parentID: Int?) {
        updateSnapshot { state in
            var existing = state.replyThreads[rootID] ?? []
            if !existing.contains(where: { $0.id == submitted.id }) {
                if let parentID, parentID != rootID, let parentIndex = existing.firstIndex(where: { $0.id == parentID })
                {
                    existing.insert(submitted, at: parentIndex + 1)
                } else {
                    existing.insert(submitted, at: 0)
                }
            }
            state.replyThreads[rootID] = existing
            if state.replyStates[rootID] == nil || state.replyStates[rootID] == .idle {
                state.replyStates[rootID] = .loaded
            }
            let rootPrefix = "\(rootID)-"
            for (key, dialogReplies) in state.dialogThreads where key.hasPrefix(rootPrefix) {
                let matchesDialogID = submitted.dialogID.map { $0 > 0 && key == "\(rootID)-\($0)" } ?? false
                let matchesParent = parentID.map { id in dialogReplies.contains(where: { $0.id == id }) } ?? false
                if matchesDialogID || matchesParent, !dialogReplies.contains(where: { $0.id == submitted.id }) {
                    state.dialogThreads[key] = dialogReplies + [submitted]
                }
            }
        }
    }
    private func nextReplyLoadGeneration(for commentID: Int) -> Int {
        let generation = (replyLoadGenerations[commentID] ?? 0) &+ 1
        replyLoadGenerations[commentID] = generation
        return generation
    }
    private func nextDialogLoadGeneration(for key: String) -> Int {
        let generation = (dialogLoadGenerations[key] ?? 0) &+ 1
        dialogLoadGenerations[key] = generation
        return generation
    }
    private func loadReplyPage(
        for comment: Comment, reset: Bool, sort: CommentSort? = nil, generation: Int, cookieHeader: String? = nil,
        focusReplyID: Int? = nil
    ) async -> DynamicCommentRefreshOutcome {
        guard generation == replyLoadGenerations[comment.id] else { return .superseded }
        guard let oid = commentOID, let type = commentType else {
            updateSnapshot { $0.replyStates[comment.id] = .failed("该动态暂未开放评论") }
            return .failed
        }
        updateSnapshot { $0.replyStates[comment.id] = .loading }
        do {
            let nextPage = reset ? 1 : (snapshot.replyPages[comment.id] ?? 1) + 1
            let requestOffset = reset ? nil : snapshot.replyOffsets[comment.id]
            guard generation == replyLoadGenerations[comment.id] else { return .superseded }
            let page = try await api.fetchCommentReplies(
                oid: oid, type: type, root: comment.rpid, page: nextPage, sort: sort ?? replySort(for: comment),
                cookieHeader: cookieHeader, offset: requestOffset, rpid: reset ? focusReplyID : nil)
            guard generation == replyLoadGenerations[comment.id] else { return .superseded }
            let fetchedReplies = filterPolicy.filter(page.replies ?? [])
            let existingCount: Int
            var replies: [Comment]
            if reset {
                existingCount = 0
                let embedded = filterPolicy.filter(comment.replies ?? [])
                replies = fetchedReplies.isEmpty ? embedded : fetchedReplies.uniqueByCommentID()
                if let focusReplyID, !replies.contains(where: { $0.id == focusReplyID }),
                    let preview = embedded.first(where: { $0.id == focusReplyID })
                {
                    replies.append(preview)
                }
            } else {
                let existingReplies = filterPolicy.filter(snapshot.replyThreads[comment.id] ?? comment.replies ?? [])
                existingCount = existingReplies.count
                replies = (existingReplies + fetchedReplies).uniqueByCommentID()
            }
            let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
                page: page, requestedPage: nextPage, requestOffset: requestOffset, reset: reset,
                existingCount: existingCount, mergedCount: replies.count)
            updateSnapshot {
                $0.replyThreads[comment.id] = replies
                $0.replyPages[comment.id] = nextPage
                $0.replyOffsets[comment.id] = hasMore ? page.cursor?.effectiveNext : nil
                if let foldCard = page.foldCard {
                    $0.replyFoldCards[comment.id] = foldCard
                } else if reset {
                    $0.replyFoldCards[comment.id] = nil
                }
                $0.replyHasMore[comment.id] = hasMore
                $0.replyStates[comment.id] = .loaded
            }
            return .refreshed
        } catch {
            guard generation == replyLoadGenerations[comment.id] else { return .superseded }
            updateSnapshot {
                if reset, $0.replyThreads[comment.id] == nil {
                    $0.replyThreads[comment.id] = filterPolicy.filter(comment.replies ?? [])
                }
                $0.replyStates[comment.id] = .failed(error.localizedDescription)
            }
            return .failed
        }
    }
    func loadFoldedReplies(for comment: Comment) async {
        guard let oid = commentOID, let type = commentType, let foldCard = snapshot.replyFoldCards[comment.id],
            !snapshot.replyLoadingFoldIDs.contains(comment.id)
        else { return }
        let generation = replyLoadGenerations[comment.id] ?? nextReplyLoadGeneration(for: comment.id)
        updateSnapshot { _ = $0.replyLoadingFoldIDs.insert(comment.id) }
        defer { updateSnapshot { _ = $0.replyLoadingFoldIDs.remove(comment.id) } }
        do {
            let page = try await api.fetchFoldedComments(oid: oid, type: type, foldCard: foldCard)
            guard generation == replyLoadGenerations[comment.id], !Task.isCancelled else { return }
            let existing = filterPolicy.filter(snapshot.replyThreads[comment.id] ?? comment.replies ?? [])
            let merged = (existing + filterPolicy.filter(page.replies ?? [])).uniqueByCommentID()
            updateSnapshot {
                $0.replyThreads[comment.id] = merged
                $0.replyFoldCards[comment.id] = nil
            }
        } catch {
            if !Task.isCancelled { updateSnapshot { $0.replyStates[comment.id] = .failed(error.localizedDescription) } }
        }
    }
    private func loadDialogPage(for root: Comment, reply: Comment, reset: Bool = true, generation: Int) async {
        let key = dialogKey(root: root, reply: reply)
        guard generation == dialogLoadGenerations[key] else { return }
        guard let oid = commentOID, let type = commentType else {
            updateSnapshot { $0.dialogStates[key] = .failed("该动态暂未开放评论") }
            return
        }
        if reset {
            updateSnapshot {
                $0.dialogOffsets[key] = nil
                $0.dialogHasMore[key] = false
            }
        }
        let fallbackReplies = filterPolicy.filter(localDialogReplies(root: root, reply: reply))
        guard let dialogID = reply.dialogID, dialogID > 0 else {
            updateSnapshot {
                $0.dialogThreads[key] = fallbackReplies
                $0.dialogHasMore[key] = false
                $0.dialogStates[key] = .loaded
            }
            return
        }
        updateSnapshot { $0.dialogStates[key] = .loading }
        do {
            let offset = reset ? nil : snapshot.dialogOffsets[key]
            guard generation == dialogLoadGenerations[key] else { return }
            let page = try await api.fetchCommentDialog(
                oid: oid, type: type, root: root.rpid, dialog: dialogID, offset: offset)
            guard generation == dialogLoadGenerations[key] else { return }
            let fetchedReplies = filterPolicy.filter(page.replies ?? [])
            let existingCount: Int
            let resolvedReplies: [Comment]
            if reset {
                existingCount = 0
                let merged = (fetchedReplies + fallbackReplies).uniqueByCommentID()
                resolvedReplies = merged.isEmpty ? fallbackReplies : merged
            } else {
                let existing = snapshot.dialogThreads[key] ?? fallbackReplies
                existingCount = existing.count
                resolvedReplies = (existing + fetchedReplies).uniqueByCommentID()
            }
            let hasMore = CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: page, requestOffset: offset, reset: reset, existingCount: existingCount,
                mergedCount: resolvedReplies.count)
            updateSnapshot {
                $0.dialogThreads[key] = resolvedReplies
                $0.dialogOffsets[key] = hasMore ? page.cursor?.effectiveNext : nil
                $0.dialogHasMore[key] = hasMore
                $0.dialogStates[key] = .loaded
            }
        } catch {
            guard generation == dialogLoadGenerations[key] else { return }
            updateSnapshot {
                $0.dialogThreads[key] = (filterPolicy.filter($0.dialogThreads[key] ?? []) + fallbackReplies)
                    .uniqueByCommentID()
                $0.dialogStates[key] = .failed(error.localizedDescription)
            }
        }
    }
    private func dialogReplies(for root: Comment, reply: Comment) -> [Comment] {
        snapshot.dialogThreads[dialogKey(root: root, reply: reply)] ?? localDialogReplies(root: root, reply: reply)
    }
    private func dialogKey(root: Comment, reply: Comment) -> String {
        if let dialogID = reply.dialogID, dialogID > 0 { return "\(root.id)-\(dialogID)" }
        if let parentID = reply.parentID, parentID > 0 { return "\(root.id)-p-\(parentID)-\(reply.id)" }
        return "\(root.id)-r-\(reply.id)"
    }
    private func localDialogReplies(root: Comment, reply: Comment) -> [Comment] {
        let siblings = replies(for: root)
        if let dialogID = reply.dialogID, dialogID > 0 {
            let merged =
                ([reply] + siblings.filter { $0.dialogID == dialogID || $0.id == dialogID || $0.parentID == dialogID })
                .uniqueByCommentID()
            if merged.count > 1 { return merged }
        }
        if let parentID = reply.parentID, parentID > 0 {
            let merged =
                ([reply] + siblings.filter { $0.parentID == parentID || $0.id == parentID || $0.id == reply.id })
                .uniqueByCommentID()
            if merged.count > 1 { return merged }
        }
        return [reply]
    }
}

// MARK: - Comments ViewModel

nonisolated enum DynamicCommentRefreshOutcome: Equatable, Sendable { case refreshed, superseded, failed }

@MainActor final class DynamicCommentsViewModel: ObservableObject {
    private(set) var comments: [Comment] = [] {
        didSet {
            let nextSignature = DynamicCommentListSignature(comments)
            guard nextSignature != commentItemsSignature else { return }
            commentItemsSignature = nextSignature
            commentItems = comments.map(DynamicCommentRowItem.init)
        }
    }
    @Published private(set) var commentItems: [DynamicCommentRowItem] = []
    @Published var state: LoadingState = .idle
    @Published var loadMoreState: LoadingState = .idle
    @Published var selectedSort: CommentSort = .hot
    @Published private(set) var displayedReplyCount: Int?
    @Published private(set) var foldCard: CommentFoldCard?
    @Published private(set) var isLoadingFoldedComments = false
    let replyStore: DynamicCommentReplyStore
    private let commentOID: String?
    private let commentType: Int?
    private let api: BiliAPIClient
    private var filterPolicy: BiliCommentFilterPolicy
    private var cursor = ""
    private var cursorSource: CommentPageSource?
    private var commentsEnd = false
    private var commentItemsSignature = DynamicCommentListSignature([])
    private let replyPreviewHydrator = CommentReplyPreviewHydrator()
    private var loadGeneration = 0
    var canLoadComments: Bool { commentOID != nil && commentType != nil }
    var hasMoreComments: Bool { !commentsEnd }
    init(commentOID: String?, commentType: Int?, replyCount: Int?, api: BiliAPIClient) {
        self.commentOID = commentOID
        self.commentType = commentType
        self.api = api
        let policy = api.libraryStore.commentFilterPolicy
        self.filterPolicy = policy
        self.selectedSort = api.libraryStore.defaultCommentSort
        self.displayedReplyCount = replyCount
        self.replyStore = DynamicCommentReplyStore(
            commentOID: commentOID, commentType: commentType, api: api, filterPolicy: policy)
    }
    convenience init(item: DynamicFeedItem, api: BiliAPIClient) {
        self.init(commentOID: item.commentOID, commentType: item.commentType, replyCount: item.replyCount, api: api)
    }
    func setBlocksGoodsComments(_ isEnabled: Bool) {
        setFilterPolicy(
            BiliCommentFilterPolicy(
                blocksGoodsComments: isEnabled,
                blocksPinnedLotteryComments: filterPolicy.blocksPinnedLotteryComments,
                blocksAtOnlyComments: filterPolicy.blocksAtOnlyComments,
                blockedAtMentionLimit: filterPolicy.blockedAtMentionLimit,
                blockedKeywords: filterPolicy.blockedKeywords, blockedAuthorMIDs: filterPolicy.blockedAuthorMIDs))
    }
    func setFilterPolicy(_ policy: BiliCommentFilterPolicy) {
        guard filterPolicy != policy else { return }
        replyPreviewHydrator.reset()
        filterPolicy = policy
        replyStore.setFilterPolicy(policy)
        comments = applyCommentFilter(comments, policy: policy)
        loadGeneration &+= 1
        let generation = loadGeneration
        Task { @MainActor [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            await self.reload()
        }
    }
    private func applyCommentFilter(_ values: [Comment], policy: BiliCommentFilterPolicy) -> [Comment] {
        let filtered = policy.filter(values)
        guard policy.blocksPinnedLotteryComments else { return filtered }
        return filtered.filter { comment in
            !(comment.isPinned && BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: comment) == true)
        }
    }
    private func hideCommentLocally(rpid: Int) {
        comments = comments.compactMap { $0.id == rpid ? nil : $0.removingReplies(matching: rpid) }
        replyStore.removeReplyLocally(rpid: rpid)
    }
    private func schedulePinnedLotteryDynamicVerificationIfNeeded(for candidates: [Comment], generation: Int) {
        guard filterPolicy.blocksPinnedLotteryComments else { return }
        let pending = candidates.filter { comment in
            comment.isPinned && comment.pinnedDynamicLinkTargets.hasAnyCandidate
                && BiliAPIClient.cachedPinnedLotteryDynamicVerdict(for: comment) == nil
        }
        guard !pending.isEmpty else { return }
        for comment in pending {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let isLottery = await self.api.verifyPinnedCommentLinksToLotteryDynamic(comment)
                guard !Task.isCancelled, self.loadGeneration == generation,
                    self.filterPolicy.blocksPinnedLotteryComments, isLottery
                else { return }
                self.hideCommentLocally(rpid: comment.rpid)
            }
        }
    }
    func removeCommentLocally(rpid: Int) {
        comments = comments.compactMap { $0.id == rpid ? nil : $0.removingReplies(matching: rpid) }
        if let count = displayedReplyCount, count > 0 { displayedReplyCount = max(comments.count, count - 1) }
        replyStore.removeReplyLocally(rpid: rpid)
    }
    func updatePinnedCommentLocally(rpid: Int, pinned: Bool) {
        var updated = comments.map { comment -> Comment in
            if comment.id == rpid { return comment.withPinned(pinned) }
            return pinned && comment.isPinned ? comment.withPinned(false) : comment
        }
        if pinned, let index = updated.firstIndex(where: { $0.id == rpid }), index > 0 {
            updated.insert(updated.remove(at: index), at: 0)
        }
        comments = updated
    }
    func removeCommentsByAuthorLocally(mid: Int64) {
        let midText = String(mid)
        comments = comments.filter { $0.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) != midText }
        replyStore.removeRepliesByAuthorLocally(mid: mid)
    }
    func makeCommentModerationContext(
        contentOwnerMID: Int?, referer: String, onToast: @escaping @MainActor (String) -> Void
    ) -> CommentModerationContext? {
        guard let target = CommentLikeTarget(oid: commentOID, type: commentType, referer: referer) else { return nil }
        return CommentModerationContext(
            target: target, api: api, contentOwnerMID: contentOwnerMID,
            onDeleteLocal: { [weak self] comment in self?.removeCommentLocally(rpid: comment.rpid) },
            onPinLocal: { [weak self] comment, pinned in
                self?.updatePinnedCommentLocally(rpid: comment.rpid, pinned: pinned)
            }, onBlockAuthorLocal: { [weak self] mid in self?.removeCommentsByAuthorLocally(mid: mid) },
            onToast: onToast)
    }
    func loadInitial() async { if comments.isEmpty, state != .loading { await reload() } }
    func reload() async {
        replyPreviewHydrator.reset()
        loadGeneration &+= 1
        let generation = loadGeneration
        let previousCursor = cursor
        let previousCursorSource = cursorSource
        let previousCommentsEnd = commentsEnd
        cursor = ""
        cursorSource = nil
        commentsEnd = false
        foldCard = nil
        isLoadingFoldedComments = false
        loadMoreState = .idle
        let outcome = await loadPage(
            emptyPageSkipLimit: 2, generation: generation, cookieHeader: nil, replacesExistingComments: true)
        if outcome == .failed, generation == loadGeneration, !comments.isEmpty {
            cursor = previousCursor
            cursorSource = previousCursorSource
            commentsEnd = previousCommentsEnd
            state = .loaded
        }
    }
    func selectSort(_ sort: CommentSort) async {
        guard selectedSort != sort else { return }
        selectedSort = sort
        await reload()
    }
    func loadMore() async {
        guard !state.isLoading, !loadMoreState.isLoading else { return }
        if commentsEnd {
            if foldCard != nil {
                loadMoreState = .idle
                await loadFoldedComments()
            }
            return
        }
        _ = await loadPage(emptyPageSkipLimit: 2, generation: loadGeneration, replacesExistingComments: false)
    }
    func loadFoldedComments() async {
        guard let oid = commentOID, let type = commentType, let foldCard, !isLoadingFoldedComments else { return }
        let generation = loadGeneration
        loadMoreState = .idle
        isLoadingFoldedComments = true
        defer { isLoadingFoldedComments = false }
        do {
            let page = try await api.fetchFoldedComments(oid: oid, type: type, foldCard: foldCard)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            let replies = filterPolicy.filter(page.replies ?? [])
            appendUniqueComments(replies)
            let nextFoldOffset = page.cursor?.nextOffset ?? ""
            if page.cursor?.isEnd == false, !nextFoldOffset.isEmpty, nextFoldOffset != foldCard.offset, !replies.isEmpty {
                self.foldCard = CommentFoldCard(
                    bottomText: foldCard.bottomText, pageSize: foldCard.pageSize, offset: nextFoldOffset)
            } else {
                self.foldCard = nil
            }
        } catch { if !Task.isCancelled { loadMoreState = .failed(error.localizedDescription) } }
    }
    func registerSubmittedComment() { displayedReplyCount = max(0, (displayedReplyCount ?? comments.count) + 1) }
    func insertSubmittedComment(_ submitted: Comment, target: DynamicCommentComposerTarget) {
        registerSubmittedComment()
        if let rootID = target.rootID, rootID > 0 {
            if let rootIndex = comments.firstIndex(where: { $0.id == rootID }) {
                var updated = comments
                updated[rootIndex] = updated[rootIndex].withInsertedSubReply(submitted)
                comments = updated
            }
            replyStore.insertSubmittedReply(submitted, rootID: rootID, parentID: target.parentID)
        } else {
            var updated = comments
            if !updated.contains(where: { $0.id == submitted.id }) {
                updated.insert(submitted, at: updated.firstIndex(where: { !$0.isPinned }) ?? updated.count)
                comments = updated
            }
            state = .loaded
        }
    }
    private func loadPage(
        emptyPageSkipLimit: Int = 0, generation: Int, cookieHeader: String? = nil, replacesExistingComments: Bool
    ) async -> DynamicCommentRefreshOutcome {
        guard generation == loadGeneration else { return .superseded }
        guard let oid = commentOID, let type = commentType else {
            state = .failed("该动态暂未开放评论")
            commentsEnd = true
            return .failed
        }
        let isInitialPage = replacesExistingComments && cursor.isEmpty
        var remainingEmptyPageSkips = emptyPageSkipLimit
        if isInitialPage {
            state = .loading
            loadMoreState = .idle
        } else {
            loadMoreState = .loading
        }
        while true {
            let previousCount = comments.count
            let previousCursor = cursor
            do {
                let page = try await fetchCommentsWithTimeout(
                    oid: oid, type: type, cursor: cursor, sort: selectedSort, cookieHeader: cookieHeader)
                guard generation == loadGeneration else { return .superseded }
                try Task.checkCancellation()
                let pageComments = isInitialPage ? (page.topReplies ?? []) + (page.replies ?? []) : (page.replies ?? [])
                let filteredPageComments = applyCommentFilter(pageComments, policy: filterPolicy)
                if replacesExistingComments {
                    if !filteredPageComments.isEmpty || comments.isEmpty {
                        comments = filteredPageComments.uniqueByCommentID()
                    }
                } else {
                    appendUniqueComments(filteredPageComments)
                }
                if isInitialPage {
                    schedulePinnedLotteryDynamicVerificationIfNeeded(for: filteredPageComments, generation: generation)
                }
                if let pageFoldCard = page.foldCard { foldCard = pageFoldCard } else if isInitialPage { foldCard = nil }
                cursor = page.cursor?.effectiveNext ?? ""
                cursorSource = page.source
                commentsEnd = page.cursor?.isEnd ?? ((page.replies ?? []).isEmpty && cursor.isEmpty)
                state = .loaded
                loadMoreState = .idle
                let didAppendComments =
                    replacesExistingComments ? !filteredPageComments.isEmpty : comments.count > previousCount
                guard
                    !didAppendComments && !commentsEnd && remainingEmptyPageSkips > 0 && !cursor.isEmpty
                        && cursor != previousCursor
                else {
                    if !commentsEnd, cursor.isEmpty || !didAppendComments {
                        if cursor.isEmpty { cursor = previousCursor }
                        loadMoreState = .failed("暂未加载到更多评论，轻点继续")
                    }
                    return .refreshed
                }
                remainingEmptyPageSkips -= 1
                if isInitialPage { state = .loading } else { loadMoreState = .loading }
            } catch is CancellationError {
                guard generation == loadGeneration else { return .superseded }
                state = (isInitialPage && comments.isEmpty) ? .idle : .loaded
                loadMoreState = !isInitialPage ? .failed("评论加载已中断，轻点重试") : .idle
                return .failed
            } catch {
                guard generation == loadGeneration else { return .superseded }
                if !isInitialPage || !comments.isEmpty {
                    state = .loaded
                    loadMoreState = .failed(error.localizedDescription)
                } else {
                    state = .failed(error.localizedDescription)
                    loadMoreState = .idle
                }
                return .failed
            }
        }
    }
    private func appendUniqueComments(_ more: [Comment]) {
        var seen = Set(comments.map(\.id))
        comments.append(contentsOf: more.filter { seen.insert($0.id).inserted })
    }
    private func fetchCommentsWithTimeout(
        oid: String, type: Int, cursor: String, sort: CommentSort, cookieHeader: String? = nil
    ) async throws -> CommentPage {
        let source = cursor.isEmpty ? nil : cursorSource
        return try await withThrowingTaskGroup(of: CommentPage.self) { group in
            group.addTask(priority: .userInitiated) {
                try await self.api.fetchComments(
                    oid: oid, type: type, cursor: cursor, sort: sort, cookieHeader: cookieHeader,
                    cursorSource: source)
            }
            group.addTask(priority: .utility) {
                try await Task.sleep(nanoseconds: 8_000_000_000)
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
    func hydrateReplyPreviewsIfNeeded(for comment: Comment) {
        let latestComment = comments.first(where: { $0.id == comment.id }) ?? comment
        let embeddedCount = latestComment.replies?.count ?? 0
        guard
            CommentInlineReplyExpandPolicy.needsPreviewHydration(
                embeddedReplyCount: embeddedCount, visibleReplyCount: latestComment.replyCount ?? embeddedCount,
                threshold: api.libraryStore.commentInlineReplyExpandThreshold)
        else { return }
        let currentGeneration = loadGeneration
        replyPreviewHydrator.enqueue(rootID: latestComment.id) { [weak self] in
            guard let self, self.loadGeneration == currentGeneration,
                let fetched = await self.replyStore.hydratePreviewRepliesIfNeeded(for: latestComment),
                self.loadGeneration == currentGeneration, !fetched.isEmpty
            else { return }
            let previewSlice = Array(fetched.prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount))
            guard !previewSlice.isEmpty, let index = self.comments.firstIndex(where: { $0.id == latestComment.id })
            else { return }
            let updated = self.comments[index].withReplies(previewSlice)
            if updated != self.comments[index] { self.comments[index] = updated }
        }
    }
}
