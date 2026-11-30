import Foundation

nonisolated struct VideoDetailCommentDeepLinkLoadResult: Equatable {
    let rootComment: Comment
    let focusedReplyID: Int?
}

extension VideoDetailViewModel {
    func loadCommentRoot(for anchor: VideoCommentAnchor) async -> VideoDetailCommentDeepLinkLoadResult? {
        guard let target = commentTarget else { return nil }

        do {
            let page = try await api.fetchCommentReplies(
                oid: target.oid,
                type: target.type,
                root: anchor.rootID,
                page: 1,
                sort: .time,
                rpid: anchor.secondaryID
            )
            guard !Task.isCancelled,
                  isCurrentCommentTarget(target)
            else {
                return nil
            }

            guard let rootComment = page.root
                ?? page.replies?.first(where: { $0.id == anchor.rootID })
            else {
                return nil
            }

            var rawReplies = page.replies ?? []
            var replies = uniqueComments(filteredComments(rawReplies))
            var lastLoadedPage = 1
            var latestCursor = page.cursor
            var latestFoldCard = page.foldCard
            var reachedEmptyPage = rawReplies.isEmpty
            let additionalPages = VideoDetailCommentDeepLinkResolution.additionalPageNumbers(
                replyCount: rootComment.replyCount,
                knownReplyIDs: Set(replies.map(\.id)),
                targetReplyID: anchor.secondaryID
            )

            for pageNumber in additionalPages {
                guard VideoDetailCommentDeepLinkResolution.focusedReplyID(
                    requestedReplyID: anchor.secondaryID,
                    rootID: rootComment.id,
                    replies: replies
                ) == nil
                else {
                    break
                }
                if latestCursor?.isEnd == true {
                    break
                }
                let cursorOffset = latestCursor?.effectiveNext
                if latestCursor != nil, cursorOffset == nil {
                    break
                }

                do {
                    let nextPage = try await api.fetchCommentReplies(
                        oid: target.oid,
                        type: target.type,
                        root: anchor.rootID,
                        page: pageNumber,
                        sort: .time,
                        offset: cursorOffset
                    )
                    guard !Task.isCancelled,
                          isCurrentCommentTarget(target)
                    else {
                        return nil
                    }

                    let nextRawReplies = nextPage.replies ?? []
                    latestCursor = nextPage.cursor ?? latestCursor
                    if let foldCard = nextPage.foldCard {
                        latestFoldCard = foldCard
                    }
                    guard !nextRawReplies.isEmpty else {
                        reachedEmptyPage = true
                        break
                    }
                    rawReplies += nextRawReplies
                    replies = uniqueComments(filteredComments(rawReplies))
                    lastLoadedPage = pageNumber
                } catch {
                    break
                }
            }

            cacheDeepLinkedReplyThread(
                rootComment: rootComment,
                replies: replies,
                lastLoadedPage: lastLoadedPage,
                cursor: latestCursor,
                foldCard: latestFoldCard,
                reachedEmptyPage: reachedEmptyPage,
                target: target
            )
            return VideoDetailCommentDeepLinkLoadResult(
                rootComment: rootComment,
                focusedReplyID: VideoDetailCommentDeepLinkResolution.focusedReplyID(
                    requestedReplyID: anchor.secondaryID,
                    rootID: rootComment.id,
                    replies: replies
                )
            )
        } catch {
            return nil
        }
    }

    private func cacheDeepLinkedReplyThread(
        rootComment: Comment,
        replies: [Comment],
        lastLoadedPage: Int,
        cursor: CommentCursor?,
        foldCard: CommentFoldCard?,
        reachedEmptyPage: Bool,
        target: VideoDetailCommentTarget
    ) {
        commentThreadState.deepLinkAnchor = VideoDetailCommentThreadAnchor(
            contextKey: target.contextKey,
            rootID: rootComment.id
        )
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
                replyCount: rootComment.replyCount,
                loadedReplyCount: replies.count,
                reachedEmptyPage: reachedEmptyPage
            )
        }
        replyThreadStates[rootComment.id] = .loaded
    }

    func replies(for comment: Comment) -> [Comment] {
        replyThreads[comment.id] ?? comment.replies ?? []
    }

    func hasMoreReplies(for comment: Comment) -> Bool {
        if let hasMore = replyThreadHasMore[comment.id] {
            return hasMore
        }
        let loadedCount = replies(for: comment).count
        let totalCount = comment.replyCount ?? comment.replies?.count ?? loadedCount
        return loadedCount < totalCount
    }

    func replyState(for comment: Comment) -> LoadingState {
        replyThreadStates[comment.id] ?? .idle
    }

    func replySort(for comment: Comment) -> CommentSort {
        replyThreadSorts[comment.id] ?? libraryStore.defaultCommentReplySort
    }

    func loadReplies(for comment: Comment, focusReplyID: Int? = nil) async {
        guard !(replyThreadStates[comment.id]?.isLoading ?? false) else { return }
        if let existing = replyThreads[comment.id], replyThreadStates[comment.id] == .loaded {
            if let focusReplyID, !existing.contains(where: { $0.id == focusReplyID }) {
                // 重新以 focusReplyID 锚定拉取第一页
            } else {
                return
            }
        }
        replyThreadPages[comment.id] = 0
        replyThreadOffsets[comment.id] = nil
        replyThreadFoldCards[comment.id] = nil
        replyThreadHasMore[comment.id] = true
        await loadReplyPage(for: comment, reset: true, focusReplyID: focusReplyID)
    }

    func reloadReplies(for comment: Comment) async {
        replyThreadPages[comment.id] = 0
        replyThreadOffsets[comment.id] = nil
        replyThreadFoldCards[comment.id] = nil
        replyThreadHasMore[comment.id] = true
        await loadReplyPage(for: comment, reset: true)
    }

    func selectReplySort(_ sort: CommentSort, for comment: Comment) async {
        guard replySort(for: comment) != sort else { return }
        replyThreadSorts[comment.id] = sort
        replyThreadPages[comment.id] = 0
        replyThreadOffsets[comment.id] = nil
        replyThreadFoldCards[comment.id] = nil
        replyThreadHasMore[comment.id] = true
        await loadReplyPage(for: comment, reset: true)
    }

    func loadMoreReplies(for comment: Comment) async {
        guard replyThreadHasMore[comment.id] != false,
              !(replyThreadStates[comment.id]?.isLoading ?? false) else { return }
        await loadReplyPage(for: comment, reset: replyThreadPages[comment.id] == 0)
    }
}
