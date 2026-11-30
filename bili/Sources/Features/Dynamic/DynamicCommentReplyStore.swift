import Combine
import Foundation

@MainActor
final class DynamicCommentReplyStore: ObservableObject {
    @Published private(set) var contentRevision = 0
    @Published private var snapshot = DynamicCommentReplyStoreSnapshot()
    private var replyItemCache: [Int: DynamicCommentReplyItemCacheEntry] = [:]
    private var dialogItemCache: [String: DynamicCommentDialogItemCacheEntry] = [:]
    private var replyLoadGenerations: [Int: Int] = [:]
    private var dialogLoadGenerations: [String: Int] = [:]

    private let commentOID: String?
    private let commentType: Int?
    private let api: BiliAPIClient
    private var filterPolicy: BiliCommentFilterPolicy

    init(
        commentOID: String?,
        commentType: Int?,
        api: BiliAPIClient,
        filterPolicy: BiliCommentFilterPolicy
    ) {
        self.commentOID = commentOID
        self.commentType = commentType
        self.api = api
        self.filterPolicy = filterPolicy
    }

    convenience init(commentOID: String?, commentType: Int?, api: BiliAPIClient, blocksGoodsComments: Bool) {
        let base = api.libraryStore.commentFilterPolicy
        self.init(
            commentOID: commentOID,
            commentType: commentType,
            api: api,
            filterPolicy: BiliCommentFilterPolicy(
                blocksGoodsComments: blocksGoodsComments,
                blocksAtOnlyComments: base.blocksAtOnlyComments,
                blockedAtMentionLimit: base.blockedAtMentionLimit,
                blockedKeywords: base.blockedKeywords,
                blockedAuthorMIDs: base.blockedAuthorMIDs
            )
        )
    }

    convenience init(item: DynamicFeedItem, api: BiliAPIClient, blocksGoodsComments: Bool) {
        self.init(
            commentOID: item.commentOID,
            commentType: item.commentType,
            api: api,
            blocksGoodsComments: blocksGoodsComments
        )
    }

    private func updateSnapshot(_ transform: (inout DynamicCommentReplyStoreSnapshot) -> Void) {
        var next = snapshot
        transform(&next)
        setSnapshot(next)
    }

    private func setSnapshot(_ next: DynamicCommentReplyStoreSnapshot) {
        guard next.changeSignature != snapshot.changeSignature else { return }
        snapshot = next
    }

    func setBlocksGoodsComments(_ isEnabled: Bool) {
        let updated = BiliCommentFilterPolicy(
            blocksGoodsComments: isEnabled,
            blocksAtOnlyComments: filterPolicy.blocksAtOnlyComments,
            blockedAtMentionLimit: filterPolicy.blockedAtMentionLimit,
            blockedKeywords: filterPolicy.blockedKeywords,
            blockedAuthorMIDs: filterPolicy.blockedAuthorMIDs
        )
        setFilterPolicy(updated)
    }

    func setFilterPolicy(_ policy: BiliCommentFilterPolicy) {
        guard filterPolicy != policy else { return }
        filterPolicy = policy
        resetFilteredContent()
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
        func matchesAuthor(_ comment: Comment) -> Bool {
            comment.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) == midText
        }
        updateSnapshot { state in
            for key in state.replyThreads.keys {
                state.replyThreads[key] = state.replyThreads[key]?.filter { !matchesAuthor($0) }
            }
            for key in state.dialogThreads.keys {
                state.dialogThreads[key] = state.dialogThreads[key]?.filter { !matchesAuthor($0) }
            }
        }
    }

    private func resetFilteredContent() {
        // Invalidate, rather than remove, generations so an old request cannot
        // collide with the first request for a newly opened thread.
        replyLoadGenerations = replyLoadGenerations.mapValues { $0 &+ 1 }
        dialogLoadGenerations = dialogLoadGenerations.mapValues { $0 &+ 1 }
        setSnapshot(DynamicCommentReplyStoreSnapshot())
        replyItemCache.removeAll()
        dialogItemCache.removeAll()
        contentRevision &+= 1
    }

    func replies(for comment: Comment) -> [Comment] {
        let replies = snapshot.replyThreads[comment.id] ?? comment.replies ?? []
        return filteredComments(replies)
    }

    func repliesSnapshot(for comment: Comment) -> DynamicCommentRepliesSnapshot {
        let replies = replies(for: comment)
        return DynamicCommentRepliesSnapshot(
            state: snapshot.replyStates[comment.id] ?? .idle,
            replies: replies,
            replyItems: replyItems(for: comment, replies: replies),
            hasMoreReplies: hasMoreReplies(for: comment, loadedCount: replies.count),
            foldCard: snapshot.replyFoldCards[comment.id],
            isLoadingFoldedReplies: snapshot.replyLoadingFoldIDs.contains(comment.id)
        )
    }

    func replyItems(for comment: Comment) -> [DynamicCommentReplyItem] {
        replyItems(for: comment, replies: replies(for: comment))
    }

    private func replyItems(for comment: Comment, replies: [Comment]) -> [DynamicCommentReplyItem] {
        let signature = DynamicCommentReplyItemSignature(rootComment: comment, replies: replies)
        if let cached = replyItemCache[comment.id], cached.signature == signature {
            return cached.items
        }

        let items = replies.map { DynamicCommentReplyItem(reply: $0, rootComment: comment) }
        replyItemCache[comment.id] = DynamicCommentReplyItemCacheEntry(signature: signature, items: items)
        return items
    }

    func hasMoreReplies(for comment: Comment) -> Bool {
        if let hasMore = snapshot.replyHasMore[comment.id] {
            return hasMore
        }
        let loadedCount = replies(for: comment).count
        return hasMoreReplies(for: comment, loadedCount: loadedCount)
    }

    private func hasMoreReplies(for comment: Comment, loadedCount: Int) -> Bool {
        if let hasMore = snapshot.replyHasMore[comment.id] {
            return hasMore
        }
        let totalCount = comment.replyCount ?? comment.replies?.count ?? loadedCount
        return loadedCount < totalCount
    }

    func replyState(for comment: Comment) -> LoadingState {
        snapshot.replyStates[comment.id] ?? .idle
    }

    func replySort(for comment: Comment) -> CommentSort {
        snapshot.replySorts[comment.id] ?? api.libraryStore.defaultCommentReplySort
    }

    func loadReplies(for comment: Comment, focusReplyID: Int? = nil) async {
        if let existing = snapshot.replyThreads[comment.id] {
            if let focusReplyID, !existing.contains(where: { $0.id == focusReplyID }) {
                // 需要按指定回复重新锚定加载第一页
            } else {
                return
            }
        }
        let generation = nextReplyLoadGeneration(for: comment.id)
        updateSnapshot {
            $0.replyPages[comment.id] = 0
            $0.replyHasMore[comment.id] = true
        }
        _ = await loadReplyPage(for: comment, reset: true, generation: generation, focusReplyID: focusReplyID)
    }

    func hydratePreviewRepliesIfNeeded(for comment: Comment) async -> [Comment]? {
        if let cached = snapshot.replyThreads[comment.id], !cached.isEmpty {
            return filteredComments(cached)
        }
        if snapshot.replyStates[comment.id]?.isLoading == true {
            return nil
        }
        guard let oid = commentOID,
              !oid.isEmpty,
              let type = commentType
        else {
            return nil
        }

        let sort = replySort(for: comment)
        let generation = replyLoadGenerations[comment.id] ?? 0
        guard let page = try? await api.fetchCommentReplies(
            oid: oid,
            type: type,
            root: comment.rpid,
            page: 1,
            sort: sort,
            offset: nil,
            rpid: nil
        ) else {
            return nil
        }
        guard (replyLoadGenerations[comment.id] ?? 0) == generation else {
            return nil
        }
        if let existing = snapshot.replyThreads[comment.id], !existing.isEmpty {
            return filteredComments(existing)
        }
        let fetched = filteredComments(page.replies ?? [])
        guard !fetched.isEmpty else { return nil }

        let merged = uniqueComments(fetched)
        let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
            page: page,
            requestedPage: 1,
            requestOffset: nil,
            reset: true,
            existingCount: 0,
            mergedCount: merged.count
        )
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
        guard snapshot.replyHasMore[comment.id] != false,
              !(snapshot.replyStates[comment.id]?.isLoading ?? false)
        else { return }
        let generation = replyLoadGenerations[comment.id] ?? nextReplyLoadGeneration(for: comment.id)
        _ = await loadReplyPage(for: comment, reset: snapshot.replyPages[comment.id] == 0, generation: generation)
    }

    func dialogItems(for root: Comment, reply: Comment) -> [DynamicCommentDialogItem] {
        let key = dialogKey(root: root, reply: reply)
        let replies = dialogReplies(for: root, reply: reply)
        return dialogItems(for: root, key: key, replies: replies)
    }

    private func dialogItems(for root: Comment, key: String, replies: [Comment]) -> [DynamicCommentDialogItem] {
        let signature = DynamicCommentReplyItemSignature(rootComment: root, replies: replies)
        if let cached = dialogItemCache[key], cached.signature == signature {
            return cached.items
        }

        let items = replies.map(DynamicCommentDialogItem.init)
        dialogItemCache[key] = DynamicCommentDialogItemCacheEntry(signature: signature, items: items)
        return items
    }

    func dialogState(for root: Comment, reply: Comment) -> LoadingState {
        snapshot.dialogStates[dialogKey(root: root, reply: reply)] ?? .idle
    }

    func dialogSnapshot(for root: Comment, reply: Comment) -> DynamicCommentDialogSnapshot {
        let key = dialogKey(root: root, reply: reply)
        let replies = dialogReplies(for: root, reply: reply)
        return DynamicCommentDialogSnapshot(
            state: snapshot.dialogStates[key] ?? .idle,
            items: dialogItems(for: root, key: key, replies: replies),
            hasMore: snapshot.dialogHasMore[key] ?? false
        )
    }

    func loadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard snapshot.dialogThreads[key] == nil else { return }
        let generation = nextDialogLoadGeneration(for: key)
        await loadDialogPage(for: root, reply: reply, reset: true, generation: generation)
    }

    func reloadDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        let generation = nextDialogLoadGeneration(for: key)
        await loadDialogPage(for: root, reply: reply, reset: true, generation: generation)
    }

    func loadMoreDialog(for root: Comment, reply: Comment) async {
        let key = dialogKey(root: root, reply: reply)
        guard snapshot.dialogHasMore[key] == true,
              !(snapshot.dialogStates[key]?.isLoading ?? false)
        else { return }
        let generation = dialogLoadGenerations[key] ?? nextDialogLoadGeneration(for: key)
        await loadDialogPage(for: root, reply: reply, reset: false, generation: generation)
    }

    func insertSubmittedReply(
        _ submitted: Comment,
        rootID: Int,
        parentID: Int?
    ) {
        updateSnapshot { state in
            var existing = state.replyThreads[rootID] ?? []
            if !existing.contains(where: { $0.id == submitted.id }) {
                if let parentID,
                   parentID != rootID,
                   let parentIndex = existing.firstIndex(where: { $0.id == parentID }) {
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
                guard matchesDialogID || matchesParent else { continue }
                if !dialogReplies.contains(where: { $0.id == submitted.id }) {
                    var updated = dialogReplies
                    updated.append(submitted)
                    state.dialogThreads[key] = updated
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
        for comment: Comment,
        reset: Bool,
        sort: CommentSort? = nil,
        generation: Int,
        cookieHeader: String? = nil,
        focusReplyID: Int? = nil
    ) async -> DynamicCommentRefreshOutcome {
        guard generation == replyLoadGenerations[comment.id] else { return .superseded }
        guard let oid = commentOID, let type = commentType else {
            updateSnapshot { $0.replyStates[comment.id] = .failed("这条动态没有返回评论入口") }
            return .failed
        }

        updateSnapshot { $0.replyStates[comment.id] = .loading }
        do {
            let nextPage = reset ? 1 : (snapshot.replyPages[comment.id] ?? 1) + 1
            let requestOffset = reset ? nil : snapshot.replyOffsets[comment.id]
            guard generation == replyLoadGenerations[comment.id] else { return .superseded }
            let page = try await api.fetchCommentReplies(
                oid: oid,
                type: type,
                root: comment.rpid,
                page: nextPage,
                sort: sort ?? replySort(for: comment),
                cookieHeader: cookieHeader,
                offset: requestOffset,
                rpid: reset ? focusReplyID : nil
            )
            guard generation == replyLoadGenerations[comment.id] else { return .superseded }
            let fetchedReplies = filteredComments(page.replies ?? [])
            let existingCount: Int
            var replies: [Comment]
            if reset {
                existingCount = 0
                replies = fetchedReplies.isEmpty
                    ? filteredComments(comment.replies ?? [])
                    : uniqueComments(fetchedReplies)
                if let focusReplyID,
                   !replies.contains(where: { $0.id == focusReplyID }),
                   let preview = filteredComments(comment.replies ?? []).first(where: { $0.id == focusReplyID }) {
                    replies.append(preview)
                }
            } else {
                let existingReplies = filteredComments(snapshot.replyThreads[comment.id] ?? comment.replies ?? [])
                existingCount = existingReplies.count
                replies = uniqueComments(existingReplies + fetchedReplies)
            }
            let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
                page: page,
                requestedPage: nextPage,
                requestOffset: requestOffset,
                reset: reset,
                existingCount: existingCount,
                mergedCount: replies.count
            )
            updateSnapshot {
                $0.replyThreads[comment.id] = replies
                $0.replyPages[comment.id] = nextPage
                if hasMore, let nextOffset = page.cursor?.effectiveNext {
                    $0.replyOffsets[comment.id] = nextOffset
                } else {
                    $0.replyOffsets[comment.id] = nil
                }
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
                    $0.replyThreads[comment.id] = filteredComments(comment.replies ?? [])
                }
                // Keep replies and pagination intact for the footer's retry action.
                $0.replyStates[comment.id] = .failed(error.localizedDescription)
            }
            return .failed
        }
    }

    func loadFoldedReplies(for comment: Comment) async {
        guard let oid = commentOID,
              let type = commentType,
              let foldCard = snapshot.replyFoldCards[comment.id],
              !snapshot.replyLoadingFoldIDs.contains(comment.id)
        else { return }
        let generation = replyLoadGenerations[comment.id] ?? nextReplyLoadGeneration(for: comment.id)
        updateSnapshot { _ = $0.replyLoadingFoldIDs.insert(comment.id) }
        defer { updateSnapshot { _ = $0.replyLoadingFoldIDs.remove(comment.id) } }
        do {
            let page = try await api.fetchFoldedComments(oid: oid, type: type, foldCard: foldCard)
            guard generation == replyLoadGenerations[comment.id], !Task.isCancelled else { return }
            let existing = filteredComments(snapshot.replyThreads[comment.id] ?? comment.replies ?? [])
            let merged = uniqueComments(existing + filteredComments(page.replies ?? []))
            updateSnapshot {
                $0.replyThreads[comment.id] = merged
                $0.replyFoldCards[comment.id] = nil
            }
        } catch {
            if !Task.isCancelled {
                updateSnapshot { $0.replyStates[comment.id] = .failed(error.localizedDescription) }
            }
        }
    }

    private func loadDialogPage(
        for root: Comment,
        reply: Comment,
        reset: Bool = true,
        generation: Int
    ) async {
        let key = dialogKey(root: root, reply: reply)
        guard generation == dialogLoadGenerations[key] else { return }
        guard let oid = commentOID, let type = commentType else {
            updateSnapshot { $0.dialogStates[key] = .failed("这条动态没有返回评论入口") }
            return
        }
        if reset {
            updateSnapshot {
                $0.dialogOffsets[key] = nil
                $0.dialogHasMore[key] = false
            }
        }

        let fallbackReplies = filteredComments(localDialogReplies(root: root, reply: reply))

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
                oid: oid,
                type: type,
                root: root.rpid,
                dialog: dialogID,
                offset: offset
            )
            guard generation == dialogLoadGenerations[key] else { return }
            let fetchedReplies = filteredComments(page.replies ?? [])
            let existingCount: Int
            let resolvedReplies: [Comment]
            if reset {
                existingCount = 0
                let merged = uniqueComments(fetchedReplies + fallbackReplies)
                resolvedReplies = merged.isEmpty ? fallbackReplies : merged
            } else {
                let existing = snapshot.dialogThreads[key] ?? fallbackReplies
                existingCount = existing.count
                resolvedReplies = uniqueComments(existing + fetchedReplies)
            }
            let nextOffset = page.cursor?.effectiveNext
            let hasMore = CommentThreadPaginationPolicy.hasMoreDialogReplies(
                page: page,
                requestOffset: offset,
                reset: reset,
                existingCount: existingCount,
                mergedCount: resolvedReplies.count
            )
            updateSnapshot {
                $0.dialogThreads[key] = resolvedReplies
                $0.dialogOffsets[key] = hasMore ? nextOffset : nil
                $0.dialogHasMore[key] = hasMore
                $0.dialogStates[key] = .loaded
            }
        } catch {
            guard generation == dialogLoadGenerations[key] else { return }
            updateSnapshot {
                $0.dialogThreads[key] = uniqueComments(filteredComments($0.dialogThreads[key] ?? []) + fallbackReplies)
                $0.dialogStates[key] = .failed(error.localizedDescription)
            }
        }
    }

    private func dialogReplies(for root: Comment, reply: Comment) -> [Comment] {
        let key = dialogKey(root: root, reply: reply)
        return snapshot.dialogThreads[key] ?? localDialogReplies(root: root, reply: reply)
    }

    private func dialogKey(root: Comment, reply: Comment) -> String {
        let dialogID = reply.dialogID ?? 0
        if dialogID > 0 {
            return "\(root.id)-\(dialogID)"
        }
        let parentID = reply.parentID ?? 0
        if parentID > 0 {
            return "\(root.id)-p-\(parentID)-\(reply.id)"
        }
        return "\(root.id)-r-\(reply.id)"
    }

    private func localDialogReplies(root: Comment, reply: Comment) -> [Comment] {
        let siblings = replies(for: root)
        let dialogID = reply.dialogID ?? 0
        if dialogID > 0 {
            let matches = siblings.filter {
                $0.dialogID == dialogID || $0.id == dialogID || $0.parentID == dialogID
            }
            let merged = uniqueComments([reply] + matches)
            if merged.count > 1 {
                return merged
            }
        }

        let parentID = reply.parentID ?? 0
        if parentID > 0 {
            let matches = siblings.filter {
                $0.parentID == parentID || $0.id == parentID || $0.id == reply.id
            }
            let merged = uniqueComments([reply] + matches)
            if merged.count > 1 {
                return merged
            }
        }

        return [reply]
    }

    private func filteredComments(_ values: [Comment]) -> [Comment] {
        filterPolicy.filter(values)
    }

    private func uniqueComments(_ comments: [Comment]) -> [Comment] {
        var seen = Set<Int>()
        return comments.filter { seen.insert($0.id).inserted }
    }
}
