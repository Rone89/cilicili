import Foundation

extension VideoDetailViewModel {
    func loadReplyPage(for comment: Comment, reset: Bool, focusReplyID: Int? = nil) async {
        guard let target = commentTarget else {
            replyThreadStates[comment.id] = .failed("没有找到评论对象，无法加载回复")
            return
        }
        let token = beginReplyThreadLoad(for: comment.id)
        defer {
            clearReplyThreadLoadIfCurrent(commentID: comment.id, token: token)
        }
        replyThreadStates[comment.id] = .loading
        do {
            let nextPage = reset ? 1 : (replyThreadPages[comment.id] ?? 1) + 1
            let requestOffset = reset ? nil : replyThreadOffsets[comment.id]
            let sort = replySort(for: comment)
            let page = try await api.fetchCommentReplies(
                oid: target.oid,
                type: target.type,
                root: comment.rpid,
                page: nextPage,
                sort: sort,
                offset: requestOffset,
                rpid: reset ? focusReplyID : nil
            )
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else {
                return
            }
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
                let existingReplies = filteredComments(replyThreads[comment.id] ?? comment.replies ?? [])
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
        } catch {
            if Self.isCommentLoadCancellation(error) {
                if isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target),
                   replyThreadStates[comment.id]?.isLoading == true {
                    replyThreadStates[comment.id] = .idle
                }
                return
            }
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else {
                return
            }
            if reset, replyThreads[comment.id] == nil {
                replyThreads[comment.id] = filteredComments(comment.replies ?? [])
            }
            // Preserve the last successful page so retry requests the same next page.
            replyThreadStates[comment.id] = .failed(error.localizedDescription)
        }
    }

    func loadFoldedReplies(for comment: Comment) async {
        guard let target = commentTarget,
              let foldCard = replyThreadFoldCards[comment.id],
              !replyThreadLoadingFoldIDs.contains(comment.id)
        else { return }
        let token = beginReplyThreadLoad(for: comment.id)
        replyThreadLoadingFoldIDs.insert(comment.id)
        defer {
            replyThreadLoadingFoldIDs.remove(comment.id)
            clearReplyThreadLoadIfCurrent(commentID: comment.id, token: token)
        }
        do {
            let page = try await api.fetchFoldedComments(
                oid: target.oid,
                type: target.type,
                foldCard: foldCard
            )
            guard isCurrentReplyThreadLoad(commentID: comment.id, token: token, target: target) else {
                return
            }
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
        if Task.isCancelled || error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        if nsError.domain == "Swift.CancellationError" {
            return true
        }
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
        guard CommentInlineReplyExpandPolicy.needsPreviewHydration(
            embeddedReplyCount: embeddedCount,
            visibleReplyCount: visibleCount,
            threshold: threshold
        ) else {
            return
        }

        if let cached = replyThreads[latestComment.id], !cached.isEmpty {
            applyHydratedPreviewReplies(cached, forCommentID: latestComment.id)
            return
        }

        replyPreviewHydrator.enqueue(rootID: latestComment.id) { [weak self] in
            guard let self,
                  self.commentTarget == target,
                  self.replyThreadStates[latestComment.id]?.isLoading != true
            else { return }

            if let cached = self.replyThreads[latestComment.id], !cached.isEmpty {
                self.applyHydratedPreviewReplies(cached, forCommentID: latestComment.id)
                return
            }

            do {
                let page = try await self.api.fetchCommentReplies(
                    oid: target.oid,
                    type: target.type,
                    root: latestComment.rpid,
                    page: 1,
                    sort: self.replySort(for: latestComment),
                    offset: nil,
                    rpid: nil
                )
                guard self.commentTarget == target, !Task.isCancelled else { return }
                let fetchedReplies = self.filteredComments(page.replies ?? [])
                guard !fetchedReplies.isEmpty else { return }

                let merged = self.uniqueComments(fetchedReplies)
                let hasMore = CommentThreadPaginationPolicy.hasMoreReplies(
                    page: page,
                    requestedPage: 1,
                    requestOffset: nil,
                    reset: true,
                    existingCount: 0,
                    mergedCount: merged.count
                )
                self.replyThreads[latestComment.id] = merged
                self.replyThreadPages[latestComment.id] = 1
                self.replyThreadOffsets[latestComment.id] = hasMore ? page.cursor?.effectiveNext : nil
                self.replyThreadFoldCards[latestComment.id] = page.foldCard
                self.replyThreadHasMore[latestComment.id] = hasMore
                self.replyThreadStates[latestComment.id] = .loaded
                self.applyHydratedPreviewReplies(merged, forCommentID: latestComment.id)
            } catch {
                // Background preview hydration fails silently so tapping into the sheet still loads normally.
            }
        }
    }

    private func applyHydratedPreviewReplies(_ replies: [Comment], forCommentID commentID: Int) {
        let previewSlice = Array(replies.prefix(CommentInlineReplyExpandPolicy.maximumEmbeddedPreviewCount))
        guard !previewSlice.isEmpty,
              let index = commentListState.comments.firstIndex(where: { $0.id == commentID })
        else { return }
        let updated = commentListState.comments[index].withReplies(previewSlice)
        if updated != commentListState.comments[index] {
            commentListState.comments[index] = updated
            commentsRenderStore.replaceComment(at: index, with: updated)
        }
    }
}
