import Foundation

extension VideoDetailViewModel {
    var resolvedCommentTimestampDurationSeconds: Int? {
        let candidate = stablePlayerViewModel?.duration
            ?? detail.duration.map(TimeInterval.init)
        guard let candidate, candidate.isFinite, candidate > 0 else { return nil }
        return Int(candidate.rounded(.down))
    }

    var commentTimestampJumpContext: CommentTimestampJumpContext? {
        CommentTimestampJumpContext(
            videoDurationSeconds: resolvedCommentTimestampDurationSeconds
        ) { [weak self] seconds, label in
            self?.seekFromCommentTimestamp(to: seconds, label: label)
        }
    }

    @discardableResult
    func seekFromCommentTimestamp(to seconds: TimeInterval, label: String) -> Bool {
        guard let player = stablePlayerViewModel, !player.isTerminated else { return false }
        let duration = player.duration
            ?? detail.duration.map(TimeInterval.init)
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
        if let subjectControl = page.subjectControl {
            commentListState.subjectControl = subjectControl
        }
        let pageComments = commentListState.comments.isEmpty
            ? (page.topReplies ?? []) + (page.replies ?? [])
            : (page.replies ?? [])
        let filtered = filteredComments(pageComments)
        var seen = Set(commentListState.comments.map(\.id))
        let addedComments = filtered.filter { seen.insert($0.id).inserted }
        if !addedComments.isEmpty {
            commentListState.comments.append(contentsOf: addedComments)
        }

        if let foldCard = page.foldCard {
            commentListState.foldCard = foldCard
        } else if isInitialPage {
            commentListState.foldCard = nil
        }
        commentListState.cursor = page.cursor?.effectiveNext ?? ""
        commentListState.end = page.cursor?.isEnd ?? ((page.replies ?? []).isEmpty && commentListState.cursor.isEmpty)
        if isInitialPage {
            commentListState.didCompleteInitialLoad = true
        }
        commentListState.state = .loaded
        commentListState.loadMoreState = .idle

        let nextFoldCard = commentListState.foldCard
        let nextHasMore = !commentListState.end
        let nextDidCompleteInitial = commentListState.didCompleteInitialLoad
        commentsRenderStore.updateSnapshot { snapshot in
            if !addedComments.isEmpty {
                snapshot.appendComments(addedComments)
            }
            snapshot.foldCard = nextFoldCard
            snapshot.hasMoreComments = nextHasMore
            snapshot.didCompleteInitialLoad = nextDidCompleteInitial
            snapshot.state = .loaded
            snapshot.loadMoreState = .idle
        }
    }

    func insertSubmittedComment(
        _ submitted: Comment,
        target: DynamicCommentComposerTarget
    ) {
        if let rootID = target.rootID, rootID > 0 {
            if let rootIndex = comments.firstIndex(where: { $0.id == rootID }) {
                var updatedComments = comments
                updatedComments[rootIndex] = updatedComments[rootIndex].withInsertedSubReply(submitted)
                comments = updatedComments
            }

            var replies = replyThreads[rootID]
                ?? comments.first(where: { $0.id == rootID })?.replies
                ?? []
            if !replies.contains(where: { $0.id == submitted.id }) {
                if let parentID = target.parentID,
                   parentID != rootID,
                   let parentIndex = replies.firstIndex(where: { $0.id == parentID }) {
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
                let belongsToRoot = key.hasPrefix("dialog-\(rootID)-")
                    || key.hasPrefix("parent-\(rootID)-")
                    || key.hasPrefix("reply-\(rootID)-")
                guard belongsToRoot, let existing = dialogThreads[key] else {
                    return false
                }
                if let submittedDialog = submitted.dialogID,
                   submittedDialog > 0,
                   key == "dialog-\(rootID)-\(submittedDialog)" {
                    return true
                }
                if let parentID = target.parentID,
                   existing.contains(where: { $0.id == parentID }) {
                    return true
                }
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
                let insertIndex = updatedComments.firstIndex(where: { !$0.isPinned })
                    ?? updatedComments.count
                updatedComments.insert(submitted, at: insertIndex)
            }
            comments = updatedComments
            commentState = .loaded
        }
    }

    func submitCommentDraft(
        target composerTarget: DynamicCommentComposerTarget,
        message: String,
        pictures: [DynamicCommentImage]?,
        metadata: RichCommentSubmissionMetadata = .empty
    ) async throws {
        guard let target = commentTarget else { throw BiliAPIError.missingPayload }
        let inserted = try await api.addDynamicComment(
            oid: target.oid,
            type: target.type,
            message: message,
            root: composerTarget.rootID,
            parent: composerTarget.parentID,
            pictures: composerTarget.rootID == nil ? pictures : nil,
            atNameToMid: metadata.atNameToMid.isEmpty ? nil : metadata.atNameToMid,
            syncToDynamic: metadata.syncToDynamic
        )
        if let inserted {
            insertSubmittedComment(inserted, target: composerTarget)
            transientFeedbackToast = VideoDetailTransientToast(message: "评论已发送")
        } else {
            await retryComments()
        }
    }
}
