import Combine
import Foundation

nonisolated enum DynamicCommentRefreshOutcome: Equatable, Sendable {
    case refreshed
    case superseded
    case failed
}

@MainActor
final class DynamicCommentsViewModel: ObservableObject {
    private(set) var comments: [Comment] = [] {
        didSet {
            syncCommentItems()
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
    private var commentsEnd = false
    private var commentItemsSignature = DynamicCommentListSignature([])
    private let replyPreviewHydrator = CommentReplyPreviewHydrator()
    private var loadGeneration = 0

    var canLoadComments: Bool {
        commentOID != nil && commentType != nil
    }

    var hasMoreComments: Bool {
        !commentsEnd
    }

    init(commentOID: String?, commentType: Int?, replyCount: Int?, api: BiliAPIClient) {
        self.commentOID = commentOID
        self.commentType = commentType
        self.api = api
        let policy = api.libraryStore.commentFilterPolicy
        self.filterPolicy = policy
        self.selectedSort = api.libraryStore.defaultCommentSort
        self.displayedReplyCount = replyCount
        self.replyStore = DynamicCommentReplyStore(
            commentOID: commentOID,
            commentType: commentType,
            api: api,
            filterPolicy: policy
        )
    }

    convenience init(item: DynamicFeedItem, api: BiliAPIClient) {
        self.init(
            commentOID: item.commentOID,
            commentType: item.commentType,
            replyCount: item.replyCount,
            api: api
        )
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
        replyPreviewHydrator.reset()
        filterPolicy = policy
        replyStore.setFilterPolicy(policy)
        comments = filteredComments(comments)
        scheduleFilteredCommentsReload()
    }

    func removeCommentLocally(rpid: Int) {
        comments = comments.compactMap { comment in
            guard comment.id != rpid else { return nil }
            return comment.removingReplies(matching: rpid)
        }
        if let count = displayedReplyCount, count > 0 {
            displayedReplyCount = max(comments.count, count - 1)
        }
        replyStore.removeReplyLocally(rpid: rpid)
    }

    func updatePinnedCommentLocally(rpid: Int, pinned: Bool) {
        var updated = comments.map { comment -> Comment in
            if comment.id == rpid {
                return comment.withPinned(pinned)
            }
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
        comments = comments.filter {
            $0.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines) != midText
        }
        replyStore.removeRepliesByAuthorLocally(mid: mid)
    }

    func makeCommentModerationContext(
        contentOwnerMID: Int?,
        referer: String,
        onToast: @escaping @MainActor (String) -> Void
    ) -> CommentModerationContext? {
        guard let target = CommentLikeTarget(oid: commentOID, type: commentType, referer: referer) else {
            return nil
        }
        return CommentModerationContext(
            target: target,
            api: api,
            contentOwnerMID: contentOwnerMID,
            onDeleteLocal: { [weak self] comment in
                self?.removeCommentLocally(rpid: comment.rpid)
            },
            onPinLocal: { [weak self] comment, pinned in
                self?.updatePinnedCommentLocally(rpid: comment.rpid, pinned: pinned)
            },
            onBlockAuthorLocal: { [weak self] mid in
                self?.removeCommentsByAuthorLocally(mid: mid)
            },
            onToast: onToast
        )
    }

    private func scheduleFilteredCommentsReload() {
        loadGeneration &+= 1
        let generation = loadGeneration
        Task { @MainActor [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            await self.reload()
        }
    }

    func loadInitial() async {
        guard comments.isEmpty, state != .loading else { return }
        await reload()
    }

    func reload() async {
        _ = await reload(cookieHeader: nil)
    }

    private func reload(cookieHeader: String?) async -> DynamicCommentRefreshOutcome {
        replyPreviewHydrator.reset()
        loadGeneration &+= 1
        let generation = loadGeneration
        let previousCursor = cursor
        let previousCommentsEnd = commentsEnd
        cursor = ""
        commentsEnd = false
        foldCard = nil
        isLoadingFoldedComments = false
        loadMoreState = .idle
        let outcome = await loadPage(
            emptyPageSkipLimit: 2,
            generation: generation,
            cookieHeader: cookieHeader,
            replacesExistingComments: true
        )
        if outcome == .failed, generation == loadGeneration, !comments.isEmpty {
            cursor = previousCursor
            commentsEnd = previousCommentsEnd
            state = .loaded
        }
        return outcome
    }

    func selectSort(_ sort: CommentSort) async {
        guard selectedSort != sort else { return }
        selectedSort = sort
        await reload()
    }

    func loadMore() async {
        guard !state.isLoading, !loadMoreState.isLoading, !commentsEnd else { return }
        _ = await loadPage(
            emptyPageSkipLimit: 2,
            generation: loadGeneration,
            replacesExistingComments: false
        )
    }

    func loadFoldedComments() async {
        guard let oid = commentOID,
              let type = commentType,
              let foldCard,
              !isLoadingFoldedComments
        else { return }
        let generation = loadGeneration
        isLoadingFoldedComments = true
        defer { isLoadingFoldedComments = false }
        do {
            let page = try await api.fetchFoldedComments(oid: oid, type: type, foldCard: foldCard)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            appendUniqueComments(filteredComments(page.replies ?? []))
            self.foldCard = nil
        } catch {
            if !Task.isCancelled {
                loadMoreState = .failed(error.localizedDescription)
            }
        }
    }

    func registerSubmittedComment() {
        displayedReplyCount = max(0, (displayedReplyCount ?? comments.count) + 1)
    }

    func insertSubmittedComment(
        _ submitted: Comment,
        target: DynamicCommentComposerTarget
    ) {
        registerSubmittedComment()
        if let rootID = target.rootID, rootID > 0 {
            if let rootIndex = comments.firstIndex(where: { $0.id == rootID }) {
                var updated = comments
                updated[rootIndex] = updated[rootIndex].withInsertedSubReply(submitted)
                comments = updated
            }
            replyStore.insertSubmittedReply(
                submitted,
                rootID: rootID,
                parentID: target.parentID
            )
        } else {
            var updated = comments
            if !updated.contains(where: { $0.id == submitted.id }) {
                let insertIndex = updated.firstIndex(where: { !$0.isPinned })
                    ?? updated.count
                updated.insert(submitted, at: insertIndex)
                comments = updated
            }
            state = .loaded
        }
    }

    private func loadPage(
        emptyPageSkipLimit: Int = 0,
        generation: Int,
        cookieHeader: String? = nil,
        replacesExistingComments: Bool
    ) async -> DynamicCommentRefreshOutcome {
        guard generation == loadGeneration else { return .superseded }
        guard let oid = commentOID, let type = commentType else {
            state = .failed("这条动态没有返回评论入口")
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
                    oid: oid,
                    type: type,
                    cursor: cursor,
                    sort: selectedSort,
                    cookieHeader: cookieHeader
                )
                guard generation == loadGeneration else { return .superseded }
                try Task.checkCancellation()
                let pageComments = isInitialPage
                    ? (page.topReplies ?? []) + (page.replies ?? [])
                    : (page.replies ?? [])
                let filteredPageComments = filteredComments(pageComments)
                if replacesExistingComments {
                    if !filteredPageComments.isEmpty || comments.isEmpty {
                        comments = uniqueComments(filteredPageComments)
                    }
                } else {
                    appendUniqueComments(filteredPageComments)
                }
                if let pageFoldCard = page.foldCard {
                    foldCard = pageFoldCard
                } else if isInitialPage {
                    foldCard = nil
                }
                cursor = page.cursor?.effectiveNext ?? ""
                commentsEnd = page.cursor?.isEnd ?? ((page.replies ?? []).isEmpty && cursor.isEmpty)
                state = .loaded
                loadMoreState = .idle

                let didAppendComments = replacesExistingComments
                    ? !filteredPageComments.isEmpty
                    : comments.count > previousCount
                let canSkipEmptyPage = !didAppendComments
                    && !commentsEnd
                    && remainingEmptyPageSkips > 0
                    && !cursor.isEmpty
                    && cursor != previousCursor
                guard canSkipEmptyPage else {
                    if !commentsEnd,
                       cursor.isEmpty || cursor == previousCursor || !didAppendComments {
                        if cursor.isEmpty { cursor = previousCursor }
                        loadMoreState = .failed("评论分页暂未推进，点击继续加载")
                    }
                    return .refreshed
                }
                remainingEmptyPageSkips -= 1
                if isInitialPage {
                    state = .loading
                } else {
                    loadMoreState = .loading
                }
            } catch is CancellationError {
                guard generation == loadGeneration else { return .superseded }
                if isInitialPage, comments.isEmpty {
                    state = .idle
                } else {
                    state = .loaded
                }
                loadMoreState = !isInitialPage
                    ? .failed("评论加载已中断，点击重试") : .idle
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

    private func uniqueComments(_ comments: [Comment]) -> [Comment] {
        var seen = Set<Int>()
        return comments.filter { seen.insert($0.id).inserted }
    }

    private func fetchCommentsWithTimeout(
        oid: String,
        type: Int,
        cursor: String,
        sort: CommentSort,
        cookieHeader: String? = nil
    ) async throws -> CommentPage {
        try await withThrowingTaskGroup(of: CommentPage.self) { group in
            group.addTask(priority: .userInitiated) {
                try await self.api.fetchComments(
                    oid: oid,
                    type: type,
                    cursor: cursor,
                    sort: sort,
                    cookieHeader: cookieHeader
                )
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

    private func syncCommentItems() {
        let nextSignature = DynamicCommentListSignature(comments)
        guard nextSignature != commentItemsSignature else { return }
        commentItemsSignature = nextSignature
        commentItems = comments.map(DynamicCommentRowItem.init)
    }

    private func filteredComments(_ values: [Comment]) -> [Comment] {
        filterPolicy.filter(values)
    }

    func hydrateReplyPreviewsIfNeeded(for comment: Comment) {
        let threshold = api.libraryStore.commentInlineReplyExpandThreshold
        let latestComment = comments.first(where: { $0.id == comment.id }) ?? comment
        let embeddedCount = latestComment.replies?.count ?? 0
        let visibleCount = latestComment.replyCount ?? embeddedCount
        guard CommentInlineReplyExpandPolicy.needsPreviewHydration(
            embeddedReplyCount: embeddedCount,
            visibleReplyCount: visibleCount,
            threshold: threshold
        ) else {
            return
        }

        let currentGeneration = loadGeneration
        replyPreviewHydrator.enqueue(rootID: latestComment.id) { [weak self] in
            guard let self, self.loadGeneration == currentGeneration else { return }
            guard let fetched = await self.replyStore.hydratePreviewRepliesIfNeeded(for: latestComment),
                  self.loadGeneration == currentGeneration,
                  !fetched.isEmpty
            else { return }

            let previewSlice = Array(fetched.prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount))
            guard !previewSlice.isEmpty,
                  let index = self.comments.firstIndex(where: { $0.id == latestComment.id })
            else { return }
            let updated = self.comments[index].withReplies(previewSlice)
            if updated != self.comments[index] {
                self.comments[index] = updated
            }
        }
    }
}
