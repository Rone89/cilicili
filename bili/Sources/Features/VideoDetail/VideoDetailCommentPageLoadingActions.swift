import Foundation

extension VideoDetailViewModel {
    func loadCommentsPage(presentsErrors: Bool, emptyPageSkipLimit: Int = 0) async {
        if PlaybackDiagnosticsExperiment.skipCommentLoading {
            commentState = .idle
            return
        }
        guard let target = commentTarget else {
            if comments.isEmpty {
                commentState = .idle
            }
            return
        }
        let sort = selectedCommentSort
        let generation = advanceCommentPageLoadGeneration()
        let isInitialPage = comments.isEmpty && commentCursor.isEmpty
        let isLoadingMore = !isInitialPage
        var remainingEmptyPageSkips = emptyPageSkipLimit
        var didResolveLoadingState = false
        beginCommentPageLoad(isLoadingMore: isLoadingMore)
        defer {
            if !didResolveLoadingState,
               isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) {
                resetCommentStateAfterCancellation(isInitialPage: isInitialPage, wasLoadingMore: isLoadingMore)
            }
        }
        while true {
            guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else {
                return
            }
            let previousCount = comments.count
            let previousCursor = commentCursor
            do {
                let page = try await fetchCommentsWithTimeout(
                    target: target,
                    cursor: commentCursor,
                    sort: sort,
                    timeout: isInitialPage ? 15 : nil
                )
                guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else {
                    return
                }
                guard !Task.isCancelled else {
                    didResolveLoadingState = true
                    resetCommentStateAfterCancellation(isInitialPage: isInitialPage, wasLoadingMore: isLoadingMore)
                    return
                }
                applyLoadedCommentPage(page, isInitialPage: isInitialPage)
                let pageComments = (page.topReplies ?? []) + (page.replies ?? [])
                let pageImageCount = pageComments.reduce(0) { $0 + ($1.content?.pictures.count ?? 0) }
                PlayerMetricsLog.record(
                    .manifestStage,
                    metricsID: detail.bvid,
                    message: "commentPageLoaded total=\(comments.count)"
                        + " page=\(pageComments.count)"
                        + " images=\(pageImageCount)"
                        + " end=\(commentsEnd)"
                )

                guard shouldSkipEmptyCommentPage(
                    previousCount: previousCount,
                    previousCursor: previousCursor,
                    remainingEmptyPageSkips: remainingEmptyPageSkips
                ) else {
                    finishCommentPageLoadWithoutSkip(
                        previousCount: previousCount,
                        previousCursor: previousCursor
                    )
                    didResolveLoadingState = true
                    return
                }
                remainingEmptyPageSkips -= 1
                continueCommentPageLoadAfterEmptySkip(isLoadingMore: isLoadingMore)
            } catch is CancellationError {
                guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else {
                    return
                }
                didResolveLoadingState = true
                resetCommentStateAfterCancellation(isInitialPage: isInitialPage, wasLoadingMore: isLoadingMore)
                return
            } catch {
                guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation) else {
                    return
                }
                guard !Task.isCancelled else {
                    didResolveLoadingState = true
                    resetCommentStateAfterCancellation(isInitialPage: isInitialPage, wasLoadingMore: isLoadingMore)
                    return
                }
                didResolveLoadingState = true
                failCommentPageLoad(error, presentsErrors: presentsErrors)
                return
            }
        }
    }

    func loadFoldedComments() async {
        guard let target = commentTarget,
              let foldCard = commentFoldCard,
              !isLoadingFoldedComments
        else { return }
        let sort = selectedCommentSort
        let generation = commentPageLoadGeneration
        isLoadingFoldedComments = true
        defer { isLoadingFoldedComments = false }
        do {
            let page = try await api.fetchFoldedComments(
                oid: target.oid,
                type: target.type,
                foldCard: foldCard
            )
            guard isCurrentCommentPageLoad(target: target, sort: sort, generation: generation),
                  !Task.isCancelled
            else { return }
            appendUniqueComments(filteredComments(page.replies ?? []))
            commentFoldCard = nil
            if let title = page.subjectControl?.title, !title.isEmpty {
                transientFeedbackToast = VideoDetailTransientToast(message: title)
            }
        } catch {
            if !Self.isCommentLoadCancellation(error) {
                transientFeedbackToast = VideoDetailTransientToast(message: error.localizedDescription)
            }
        }
    }
}
