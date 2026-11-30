import Foundation

extension VideoDetailViewModel {
    func loadInitialCommentsIfNeeded() async {
        guard comments.isEmpty, !commentState.isLoading else { return }
        await loadInitialComments()
    }

    nonisolated static func postFirstFrameCommentDelayNanoseconds(
        shouldPreferConservativePlayback: Bool
    ) -> UInt64 {
        shouldPreferConservativePlayback ? 240_000_000 : 0
    }

    func beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: Bool = true) {
        guard commentTarget != nil else {
            if comments.isEmpty, !commentState.isLoading {
                commentState = .idle
            }
            return
        }
        if commentState.isLoading, commentsLoadingTask == nil {
            commentState = comments.isEmpty ? .idle : .loaded
        }
        guard comments.isEmpty, !commentState.isLoading else { return }
        cancelCommentsLoadingTask()
        let waitsForPlaybackStart = waitForPlaybackStart
            && !isAwaitingInitialManualPlayback
            && !isAwaitingRelatedVideoReturnPlayback
        let shouldPreferConservativePlayback = PlaybackEnvironment.current.shouldPreferConservativePlayback
        let taskPriority: TaskPriority = (!waitsForPlaybackStart || !shouldPreferConservativePlayback)
            ? .userInitiated
            : .utility
        let token = UUID()
        commentsLoadingToken = token
        commentsLoadingTask = Task(priority: taskPriority) { [weak self] in
            guard let self else { return }
            defer {
                self.clearCommentsLoadingTaskIfCurrent(token)
            }
            if waitsForPlaybackStart {
                guard let release = await self.waitForPlaybackStartupRelease(acceptsFailure: true),
                      !Task.isCancelled,
                      !self.isPlaybackInvalidatedForNavigation
                else { return }
                if case .firstFrame = release {
                    let delayNanoseconds = Self.postFirstFrameCommentDelayNanoseconds(
                        shouldPreferConservativePlayback: PlaybackEnvironment.current.shouldPreferConservativePlayback
                    )
                    if delayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: delayNanoseconds)
                        guard !Task.isCancelled, !self.isPlaybackInvalidatedForNavigation else { return }
                    }
                }
            }
            await self.loadInitialComments()
        }
    }

    func loadInitialComments() async {
        guard commentTarget != nil else {
            if comments.isEmpty {
                commentState = .idle
            }
            return
        }
        commentCursor = ""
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
        await loadCommentsPage(presentsErrors: true)
    }
}
